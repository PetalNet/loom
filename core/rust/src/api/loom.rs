//! The FFI surface Dart sees. Thin: every call hops onto the core's tokio
//! runtime and converts core types into plain records.

use std::sync::Arc;

use anyhow::Result;
use flutter_rust_bridge::{DartFnFuture, frb};
#[cfg(not(target_family = "wasm"))]
use loom_core::local::{
    connector::{Engine, Parcel},
    imessage::IMessage,
};
use loom_core::{ChatView, LoomClient, beeper, edits::ListEdits};
use tokio::sync::Notify;

use crate::frb_generated::StreamSink;

/// A message the homeserver's search found (#256).
#[frb]
pub struct MessageHit {
    pub room_id: String,
    /// The message's event ID; a hit on an edit names the message edited.
    pub event_id: String,
    pub sender: String,
    /// Plain text, without a reply's quoted fallback.
    pub body: String,
    pub ts: u64,
}

/// One page of server search hits, newest first.
#[frb]
pub struct MessageSearchPage {
    pub hits: Vec<MessageHit>,
    /// Passed back for the next, older page; None on the last.
    pub next_batch: Option<String>,
    /// The rooms the server was asked about. The rest are for the device to
    /// search: encrypted, not known not to be, or not joined.
    pub rooms: Vec<String>,
}

// `frb` here only so the field defaults below reach the Dart constructor.
#[frb]
pub struct RoomSummary {
    pub id: String,
    pub name: String,
    /// The user ID of whoever sent `last_message`.
    pub last_sender: Option<String>,
    pub last_message: Option<String>,
    pub last_ts: Option<u64>,
    /// Done looking for `last_message`: false only while a room without
    /// one is still being filled (#330).
    pub preview_settled: bool,
    /// Someone else has read `last_message`, which is this account's own.
    pub last_read: bool,
    pub unread: u64,
    pub encrypted: bool,
    /// `m.bridge` protocol ID (gvoice, instagramgo, googlechat, …) or "matrix".
    pub network: String,
    /// The bridge's own name and icon (a source for `media_bytes`), for
    /// networks Loom has no mark for.
    pub bridge_name: Option<String>,
    pub bridge_icon: Option<String>,
    pub bridge_account: Option<String>,
    /// The network of the login in `bridge_account`, as its own bridge gives
    /// it: `network` can be another member's claim.
    pub login_network: Option<String>,
    /// Who runs the bridge: "beeper", "self" (self-hosted) or "local"
    /// (on-device); None when the room doesn't say.
    pub bridge_host: Option<String>,
    /// The bridged DM person's handles: `tel:+1…`, `mailto:…`, `instagram:…`.
    pub dm_identifiers: Vec<String>,
    /// The other person's user ID in a DM, when there is exactly one.
    pub dm_user: Option<String>,
    /// The other person in a Matrix direct chat, when this account's own
    /// `m.direct` lists the room under their ID and they are its only other
    /// member, joined or invited, by the membership event's state key. What
    /// says who someone is (the app badge, #434) reads this, not `dm_user`.
    pub direct_member: Option<String>,
    /// The one other member, joined or invited, of a joined chat that is no
    /// bridge's portal (#437): whose bot chat it would be.
    pub lone_member: Option<String>,
    /// How many people have joined, bridge bots and this account included.
    pub member_count: Option<u32>,
    pub is_direct: bool,
    pub marked_unread: bool,
    /// An invite not answered yet: its name is the inviter's word, and it
    /// carries no avatar, bridge or people.
    pub invite: bool,
    /// With `invite`: no invite yet, but a request to join that this account
    /// made and nobody has answered (#242).
    #[frb(default = false)]
    pub asked: bool,
    /// Who sent the invite, as a full Matrix ID. None when it does not say:
    /// such an invite can only be declined.
    pub inviter: Option<String>,
    /// A space, not a chat; the inbox hides these.
    pub is_space: bool,
    /// In the Channels tab unless the user has chosen otherwise: a Discord
    /// guild's or Slack workspace's channel, a GroupMe group with topics or
    /// one of its topics, a Matrix space's room or a Telegram broadcast channel.
    pub is_channel: bool,
    /// The Discord server, Slack workspace or GroupMe group of a channel, or
    /// the Matrix space of a Matrix room. Also the community of another network's
    /// group, which stays a chat until sent to Channels by hand.
    pub server: Option<String>,
    /// A bridge bot's management chat; kept out of Chats.
    pub is_bridge_bot: bool,
    /// Tagged `m.favourite` (pinned).
    pub favourite: bool,
    /// Beeper's pin order (`m.favourite` tag `order`), lowest first.
    pub pin_order: Option<f64>,
    /// Tagged `m.lowpriority`.
    pub low_priority: bool,
    pub muted: bool,
    /// Archived in Beeper, with no activity since.
    pub archived: bool,
    /// A Beeper on-device bridge's room, to `network`: its messages are on
    /// another device.
    #[frb(default = false)]
    pub local_bridge: bool,
    /// Nothing can be sent here: a chat on this device that is only history.
    #[frb(default = false)]
    pub read_only: bool,
    /// The room's (or DM partner's) avatar, a source for `media_bytes`.
    pub avatar: Option<String>,
    /// A group without an avatar: up to two of its people, most recently
    /// active first, for a stacked-faces avatar.
    pub faces: Vec<Typer>,
    /// The network takes reactions (`com.beeper.room_features`).
    pub reactions: bool,
    /// The network carries text formatting; without it, text goes out as
    /// typed (#402). Like the four below, from `com.beeper.room_features`.
    #[frb(default = true)]
    pub formatting: bool,
    #[frb(default = true)]
    pub replies: bool,
    #[frb(default = true)]
    pub edits: bool,
    /// Removal for everyone in the chat.
    #[frb(default = true)]
    pub deletes: bool,
    #[frb(default = true)]
    pub locations: bool,
    /// A message can have a thread under it (#236).
    #[frb(default = true)]
    pub threads: bool,
    /// Polls can be started (#237), ended, and keep their results until
    /// they end.
    #[frb(default = true)]
    pub polls: bool,
    #[frb(default = true)]
    pub poll_ends: bool,
    #[frb(default = true)]
    pub hidden_polls: bool,
    /// The most answers a poll may have, the most characters in each, and
    /// whether two may read the same.
    #[frb(default = 20)]
    pub poll_max_answers: u32,
    #[frb(default = 200)]
    pub poll_answer_length: u32,
    #[frb(default = true)]
    pub poll_repeats: bool,
    /// Joined members who may be agents by what `watch_agents` was last
    /// told. None while that cannot be said.
    pub agent_members: Option<Vec<String>>,
    pub agent_updates: Option<Vec<AgentUpdate>>,
}

pub struct AgentUpdate {
    pub sender: String,
    pub event_id: String,
    pub ts: u64,
    pub claim: String,
}

/// Someone typing; `avatar` is a media source for `LoomSession.mediaBytes`.
pub struct Typer {
    pub user_id: String,
    pub name: String,
    pub avatar: Option<String>,
}

/// What a chat's details page shows beyond its row (#244). `topic` is plain
/// text, already cleaned; each `can_` flag is whether this account's power
/// level allows the change, so the page leaves out what would be refused.
pub struct RoomDetails {
    pub topic: Option<String>,
    /// All of the topic, for editing it: `topic` is cut when it is long.
    /// Only given with the power to change it.
    pub topic_text: Option<String>,
    pub can_rename: bool,
    pub can_set_avatar: bool,
    pub can_invite: bool,
    /// Never in a bridged room.
    pub can_set_topic: bool,
    /// The room is not encrypted and this account may change that. Never
    /// in a room that may be bridged.
    pub can_encrypt: bool,
    /// Whose ID alone keeps `can_encrypt` from being true, since it looks
    /// like a bridge's bot. Safe to draw.
    pub bridge_bot: Option<String>,
}

/// One of a room's pinned messages (#247), as the conversation's banner
/// shows it: `body` and `sender_name` are single lines, already cleaned.
/// `text` is all of what a text message says, cleaned, or None.
pub struct PinnedMessage {
    pub event_id: String,
    pub sender: String,
    pub sender_name: Option<String>,
    pub is_own: bool,
    pub body: String,
    pub text: Option<String>,
    pub ts: u64,
}

/// A room's pinned messages, oldest message first, and whether this
/// account's power level lets it pin and unpin.
pub struct RoomPins {
    pub messages: Vec<PinnedMessage>,
    pub can_pin: bool,
}

/// Where a chat went when its room was upgraded (#246): the room that
/// replaced it, whether this account is in that room yet, and whether that
/// room names this one back (`linked`). Without `linked` the new room is
/// only the old room's claim.
pub struct RoomMove {
    pub successor: String,
    pub joined: bool,
    pub linked: bool,
}

/// What another person's server says of them (#251): online now, or when
/// they were last active (milliseconds since 1970; None while online).
pub struct PersonPresence {
    pub online: bool,
    pub last_active: Option<u64>,
}

fn room_move(m: loom_core::upgrade::RoomMove) -> RoomMove {
    RoomMove {
        successor: m.successor,
        joined: m.joined,
        linked: m.linked,
    }
}

fn typer(t: loom_core::Typer) -> Typer {
    Typer {
        user_id: t.user_id,
        name: t.name,
        avatar: t.avatar,
    }
}

/// A space a room can be limited to: its ID, which is what the join rule
/// names, and the name the space gives itself (anyone's to choose).
pub struct RoomSpace {
    pub room_id: String,
    pub name: Option<String>,
}

/// What this account may do in a room and the room's access settings
/// (#245), read from the room's power levels.
pub struct RoomPowers {
    /// A Matrix room, not a bridge's: the only kind with settings.
    pub native: bool,
    /// "public", "invite", "knock", "restricted", or the rule's own name
    /// for one Loom doesn't set.
    pub join_rule: String,
    /// The rules this account may switch to; empty without the power.
    pub join_rule_choices: Vec<String>,
    /// The spaces "restricted" would let in, verified from room state. Show
    /// each by ID before the rule is set, and hand them to `set_join_rule`.
    pub restricted_spaces: Vec<RoomSpace>,
    /// "shared", "invited", "joined" or "world_readable".
    pub history_visibility: String,
    pub can_set_history: bool,
    /// The room's main address (`#name:server`).
    pub alias: Option<String>,
    pub can_set_alias: bool,
    /// May send messages, so may edit its own.
    pub can_edit: bool,
    pub can_delete_own: bool,
    /// May delete other people's messages. Never in a bridged room.
    pub can_delete_others: bool,
    pub can_unban: bool,
}

/// Someone in a Matrix room, asking to join it or banned from it, and what
/// this account may do to them. `avatar` is a media source for `LoomSession.mediaBytes`.
pub struct RoomPerson {
    pub user_id: String,
    pub name: String,
    pub avatar: Option<String>,
    /// "join", "invite", "knock" (asking to join) or "ban".
    pub membership: String,
    /// "owner", "admin", "moderator" or "member".
    pub role: String,
    /// Why they were banned, or why they ask to join, when either says: one
    /// line, already cleaned, that anyone can have typed.
    pub reason: Option<String>,
    /// The roles this account may give them, other than the one they have.
    pub roles: Vec<String>,
    pub can_kick: bool,
    pub can_ban: bool,
    pub can_unban: bool,
    /// They ask to join, and this account may let them in.
    pub can_accept: bool,
    /// They ask to join, and this account may turn them down.
    pub can_decline: bool,
    /// The membership event this was read from: someone who asks again asks
    /// with another one.
    pub event_id: Option<String>,
    /// This account itself.
    pub me: bool,
    /// On this account's own entry: nobody else is at its level or above,
    /// so a role it gives up no one can give back.
    pub only_admin: bool,
}

/// `source` is opaque JSON: hand it back to `LoomSession.mediaBytes`.
pub struct MediaInfo {
    pub source: String,
    pub thumbnail: Option<String>,
    pub filename: String,
    pub mimetype: Option<String>,
    pub width: Option<u32>,
    pub height: Option<u32>,
    pub size: Option<u64>,
    pub caption: Option<String>,
    pub duration_ms: Option<u64>,
    /// A voice note's loudness over time: one hex digit per bar.
    pub waveform: Option<String>,
}

/// A small preview sent with a photo or video: an image (`mimetype`) of
/// `width` x `height` pixels. Encrypted with the file in an encrypted room.
pub struct MediaThumbnail {
    pub bytes: Vec<u8>,
    pub mimetype: String,
    pub width: u32,
    pub height: u32,
}

/// A bridge's latest com.beeper.message_send_status for one event.
pub struct BridgeStatus {
    /// SUCCESS, PENDING, FAIL_RETRIABLE or FAIL_PERMANENT.
    pub status: String,
    pub reason: Option<String>,
    pub message: Option<String>,
}

/// The chat of a room or, with the event ID of its root, one of its threads.
fn view<'a>(room: &'a str, thread: &'a Option<String>) -> ChatView<'a> {
    ChatView {
        room,
        thread: thread.as_deref(),
    }
}

fn read_mark(mark: loom_core::ReadMark) -> ReadMark {
    match mark {
        loom_core::ReadMark::Sent => ReadMark::Sent,
        loom_core::ReadMark::Nothing => ReadMark::Nothing,
        loom_core::ReadMark::Unreachable => ReadMark::Unreachable,
    }
}

fn bridge(b: loom_core::BridgeStatus) -> BridgeStatus {
    BridgeStatus {
        status: b.status,
        reason: b.reason,
        message: b.message,
    }
}

fn media(m: loom_core::MediaInfo) -> MediaInfo {
    MediaInfo {
        source: m.source,
        thumbnail: m.thumbnail,
        filename: m.filename,
        mimetype: m.mimetype,
        width: m.width,
        height: m.height,
        size: m.size,
        caption: m.caption,
        duration_ms: m.duration_ms,
        waveform: m.waveform,
    }
}

/// Tapback receipt step for one of this account's reactions (mock #5).
pub struct Tapback {
    /// "sending", "sent", "delivered", "seen" or "failed".
    pub step: String,
    /// Why it failed, or why Retry is offered.
    pub reason: Option<String>,
    /// Bridge FAIL_RETRIABLE: stays "sent"; offer an explicit Retry.
    pub retry: bool,
}

pub struct ReadReceipt {
    pub user_id: String,
    pub ts: Option<u64>,
}

/// The event an account has read up to in a room, and when it was sent
/// (milliseconds), if this device holds the event (#250).
pub struct ReadMarker {
    pub event_id: String,
    pub ts: Option<u64>,
}

/// `body` and `sender` are None until the SDK has fetched the replied-to event.
pub struct ReplyQuote {
    pub event_id: String,
    pub sender: Option<String>,
    pub sender_name: Option<String>,
    pub body: Option<String>,
    /// The original's photo, video or file, for a thumbnail in the quote.
    pub media: Option<MediaInfo>,
}

/// One answer of a poll and who chose it.
pub struct PollAnswer {
    /// What a vote names it by.
    pub id: String,
    pub text: String,
    /// Who chose it, once each. Empty while the poll keeps its results
    /// until it ends.
    pub voters: Vec<String>,
    /// This account chose it.
    pub mine: bool,
}

/// A poll in the timeline (#237).
pub struct Poll {
    pub question: String,
    pub answers: Vec<PollAnswer>,
    /// How many answers one person may choose.
    pub max_selections: u32,
    /// Whether results are out: once it ended, or before that unless the
    /// poll keeps them until then.
    pub revealed: bool,
    pub ended: bool,
}

/// What a message's thread holds, for the summary under it (#236). It
/// leaves out people this account ignores and what it deleted for itself.
pub struct ThreadSummary {
    /// The replies, with those still being sent.
    pub count: u32,
    /// The first people who replied, at most three.
    pub people: Vec<Typer>,
    /// None while this device has not got it.
    pub latest: Option<ThreadReply>,
}

/// The newest reply in a thread.
pub struct ThreadReply {
    /// None while it is being sent.
    pub event_id: Option<String>,
    pub sender: String,
    pub sender_name: Option<String>,
    /// As the inbox would put it: "Photo" for a photo.
    pub body: String,
    pub ts: u64,
}

// `frb` here only so the field default below reaches the Dart constructor.
#[frb]
pub struct TimelineEntry {
    pub id: String,
    pub sender: String,
    pub sender_name: Option<String>,
    /// The sender's avatar, a media source for `LoomSession.mediaBytes`.
    pub sender_avatar: Option<String>,
    pub body: String,
    /// The server's time, or for one not sent yet, when it was written.
    pub ts: u64,
    /// When it was written, if it waited for a connection before it was sent
    /// (#461). Always before `ts`.
    pub written: Option<u64>,
    pub is_own: bool,
    pub kind: String,
    pub send_state: Option<String>,
    pub event_id: Option<String>,
    pub reply_to: Option<String>,
    pub edited: bool,
    /// Someone else's message that mentions this account or the whole room,
    /// or that the account's push rules highlight (#239).
    #[frb(default = false)]
    pub mentions_me: bool,
    /// Who reacted with each key, oldest reaction first.
    pub reactions: std::collections::HashMap<String, Vec<String>>,
    pub my_reactions: Vec<String>,
    /// This account's reactions by key; same values as `delivery`.
    pub reaction_states: std::collections::HashMap<String, String>,
    pub reaction_bridge: std::collections::HashMap<String, BridgeStatus>,
    /// This account's reactions by key, as tapback receipt steps.
    pub tapbacks: std::collections::HashMap<String, Tapback>,
    /// Own events: "sending", "sent", "delivered" (bridge SUCCESS), "failed"
    /// (retry) or "failed_permanent" (show `bridge_status`, no retry).
    pub delivery: Option<String>,
    pub bridge_status: Option<BridgeStatus>,
    pub edit_status: Option<BridgeStatus>,
    pub redaction_status: Option<BridgeStatus>,
    pub read_by: Vec<String>,
    /// Each reader whose receipt sits on this event, with the receipt time.
    pub read_receipts: Vec<ReadReceipt>,
    pub media: Option<MediaInfo>,
    pub reply: Option<ReplyQuote>,
    /// The root of the thread this message is in.
    pub thread_root: Option<String>,
    /// In a chat, what the thread under this message holds. None without
    /// one, and for everything inside a thread.
    pub thread: Option<ThreadSummary>,
    /// m.location only: the `geo:` URI.
    pub geo_uri: Option<String>,
    /// The message's sanitized HTML `formatted_body`, if it has one.
    pub html: Option<String>,
    pub agent_json: Option<String>,
    pub agent_parts: Option<String>,

    /// `kind` "poll" only: its answers and votes; `body` is the question.
    pub poll: Option<Poll>,
    /// A shared reel, post or story, drawn as a card around `media`.
    pub share: Option<SharedPost>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ShareKind {
    Reel,
    Post,
    Story,
    /// A reply to a story, which only Messenger tells apart.
    StoryReply,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SharedPost {
    pub kind: ShareKind,
    /// The post on its network, without the codes that say who shared it.
    pub url: Option<String>,
    /// What the post's author wrote on it.
    pub caption: Option<String>,
    /// What the sender wrote with it, shown as a message of its own.
    pub words: Option<String>,
}

fn share(s: loom_core::shares::SharedPost) -> SharedPost {
    use loom_core::shares::ShareKind as K;
    SharedPost {
        kind: match s.kind {
            K::Reel => ShareKind::Reel,
            K::Post => ShareKind::Post,
            K::Story => ShareKind::Story,
            K::StoryReply => ShareKind::StoryReply,
        },
        url: s.url,
        caption: s.caption,
        words: s.words,
    }
}

/// A change to the room list: at `start`, drop `remove` rooms and put
/// `insert` in their place.
pub struct RoomsEdit {
    pub start: u32,
    pub remove: u32,
    pub insert: Vec<RoomSummary>,
}

/// The same for a room's timeline.
pub struct TimelineEdit {
    pub start: u32,
    pub remove: u32,
    pub insert: Vec<TimelineEntry>,
}

pub struct E2eeStatus {
    pub device_id: String,
    pub recovery: String,
    pub backup: String,
    pub cross_signing_complete: bool,
    pub device_verified: bool,
    /// False only on an account no client has set up encryption for.
    pub has_identity: bool,
}

pub enum KeyUploadState {
    /// This device uploads to no key backup.
    Off,
    /// The server no longer has the backup this device uploaded to, and no
    /// other.
    Gone,
    /// The account has another backup than the one this device uploads to.
    Replaced,
    /// Being worked on: some keys are not backed up, or it is not known yet.
    Uploading,
    /// Every key this device has now is in the backup, which the server had
    /// when it was asked.
    Done,
    /// Every key was uploaded, but the server could not be asked whether it
    /// still has the backup.
    Unchecked,
    /// Some keys are still not backed up, or it could not be found out.
    Unfinished,
}

/// Whether all this device's message keys are in the key backup.
pub struct KeyUpload {
    pub state: KeyUploadState,
    /// How many are not, when that is known.
    pub left: Option<u32>,
}

/// Runs `fut` on the core runtime (matrix-sdk needs tokio).
#[cfg(not(target_family = "wasm"))]
async fn on_rt<T: Send + 'static>(
    fut: impl Future<Output = Result<T>> + Send + 'static,
) -> Result<T> {
    loom_core::runtime().spawn(fut).await?
}

/// The core worker has one thread: FRB already polls this on its event loop.
#[cfg(target_family = "wasm")]
async fn on_rt<T>(fut: impl Future<Output = Result<T>>) -> Result<T> {
    fut.await
}

/// One media request's cancellation signal, including cancellation before it starts.
#[frb(opaque)]
pub struct MediaCancellation(Arc<Notify>);

impl MediaCancellation {
    pub async fn create() -> Self {
        Self(Arc::new(Notify::new()))
    }

    pub async fn cancel(&self) {
        self.0.notify_one();
    }
}

/// One cancellation handle per subscription. A closed Dart port alone isn't
/// observable by a Rust sink until a new snapshot is sent.
#[frb(opaque)]
pub struct SubscriptionCancellation(loom_core::SubscriptionStop);

impl SubscriptionCancellation {
    pub async fn create() -> Self {
        Self(Default::default())
    }

    pub async fn cancel(&self) {
        self.0.cancel();
    }
}

/// What a network's engine answered, and a file with it if any.
pub struct EngineAnswer {
    pub answer: String,
    pub file: Vec<u8>,
}

/// An engine the app speaks to.
#[cfg(not(target_family = "wasm"))]
struct AppEngine<F>(F);

#[cfg(not(target_family = "wasm"))]
impl<F> Engine for AppEngine<F>
where
    F: Fn(String, Vec<u8>) -> DartFnFuture<Option<EngineAnswer>> + Send + Sync,
{
    fn ask(&self, (question, file): Parcel) -> DartFnFuture<Result<Parcel>> {
        let asked = (self.0)(question.to_string(), file);
        Box::pin(async move {
            let answer = asked.await.ok_or_else(|| anyhow::anyhow!("no answer"))?;
            Ok((serde_json::from_str(&answer.answer)?, answer.file))
        })
    }
}

#[frb(opaque)]
pub struct LoomSession {
    inner: Arc<Shared>,
}

#[cfg(not(target_family = "wasm"))]
type Shared = LoomClient;

#[cfg(all(target_family = "wasm", target_feature = "atomics"))]
compile_error!("The Loom session bridge requires single-threaded wasm without atomics");

/// On the web, matrix-sdk's client is not `Send`/`Sync`, but FRB opaques must
/// be. Every call into it is an `async fn`, polled by FRB with `spawn_local`
/// on the core worker's event loop, and Dart's releases of the handle arrive
/// on that worker too, so it never crosses a thread.
#[cfg(target_family = "wasm")]
struct Shared(LoomClient);

#[cfg(target_family = "wasm")]
unsafe impl Send for Shared {}
#[cfg(target_family = "wasm")]
unsafe impl Sync for Shared {}

#[cfg(target_family = "wasm")]
impl std::ops::Deref for Shared {
    type Target = LoomClient;
    fn deref(&self) -> &LoomClient {
        &self.0
    }
}

/// The account's client. See `loom_core::current`.
static CURRENT: std::sync::Mutex<loom_core::current::Current<Shared>> =
    std::sync::Mutex::new(loom_core::current::Current::new());

fn shared(c: LoomClient) -> Arc<Shared> {
    #[cfg(not(target_family = "wasm"))]
    let shared = c;
    #[cfg(target_family = "wasm")]
    let shared = Shared(c);
    Arc::new(shared)
}

/// The session of a login that succeeded.
fn session(data_dir: &str, c: LoomClient) -> LoomSession {
    let inner = shared(c);
    CURRENT.lock().unwrap().signed_in(data_dir, inner.clone());
    LoomSession { inner }
}

/// `c` is over: nothing that asks for the current session gets it.
fn forget(c: &Arc<Shared>) {
    CURRENT.lock().unwrap().forget(c);
}

fn current(data_dir: &str) -> Option<LoomSession> {
    let inner = CURRENT.lock().unwrap().get(data_dir)?;
    Some(LoomSession { inner })
}

/// Which saved session record is a session's own.
pub struct SavedAs {
    pub user: String,
    pub device: String,
    pub store: String,
}

pub async fn beeper_request_code(email: String) -> Result<String> {
    on_rt(async move { beeper::request_email_code(&email).await }).await
}

pub async fn beeper_login(
    data_dir: String,
    request: String,
    code: String,
    device_name: String,
) -> Result<(LoomSession, String)> {
    on_rt(async move {
        let jwt = beeper::submit_code(&request, &code).await?;
        let (c, record) =
            LoomClient::login_jwt(&data_dir, beeper::HOMESERVER, &jwt, &device_name).await?;
        Ok((session(&data_dir, c), record))
    })
    .await
}

/// An `m.login.sso` identity provider to sign in through.
pub struct SsoProvider {
    pub id: String,
    pub name: String,
}

/// Where a sign-in goes. See `loom_core::discover_login`.
pub struct LoginServer {
    pub homeserver: String,
    pub password: bool,
    /// The server signs in on its own web page: `browser_sign_in_url`.
    pub browser: bool,
    /// The server that page is on, to show before it opens and to hand to
    /// `browser_sign_in_url`; None without one.
    pub page: Option<String>,
    /// Providers to offer one button each for; empty for a single button.
    pub providers: Vec<SsoProvider>,
}

pub async fn discover_login(user: String, homeserver: String) -> Result<LoginServer> {
    on_rt(async move {
        let s = loom_core::discover_login(&user, &homeserver).await?;
        Ok(LoginServer {
            homeserver: s.homeserver,
            password: s.password,
            browser: s.browser,
            page: s.page,
            providers: s
                .providers
                .into_iter()
                .map(|(id, name)| SsoProvider { id, name })
                .collect(),
        })
    })
    .await
}

/// Starts a sign-in on the homeserver's own web page (OAuth, else
/// `m.login.sso`) and returns the URL to open in the browser. `redirect` is
/// where the browser comes back to and `client_uri` the app's home page;
/// `web` says the app is the web app. `shown` is the `LoginServer::page` the
/// person was shown: a page on any other server is refused. See `loom_core::signin`.
pub async fn browser_sign_in_url(
    data_dir: String,
    homeserver: String,
    shown: String,
    redirect: String,
    client_uri: String,
    web: bool,
    provider: Option<String>,
) -> Result<String> {
    on_rt(async move {
        loom_core::signin::begin(
            data_dir.as_ref(),
            &homeserver,
            &shown,
            &redirect,
            &client_uri,
            web,
            provider.as_deref(),
        )
        .await
    })
    .await
}

/// Finishes that sign-in with the URL (or its query) the browser came back
/// with. Fails with `loom_core::signin::NOT_OURS`, and keeps waiting, for
/// a callback that is not the waiting sign-in's own.
pub async fn browser_sign_in_finish(
    data_dir: String,
    callback: String,
    device_name: String,
) -> Result<(LoomSession, String)> {
    on_rt(async move {
        let (c, record) = loom_core::signin::finish(&callback, &device_name).await?;
        Ok((session(&data_dir, c), record))
    })
    .await
}

/// Stops waiting for the browser: a later callback is refused.
pub async fn browser_sign_in_cancel() {
    loom_core::signin::cancel();
}

/// Saves the record a login returned, then deletes the stores it does not
/// name (see `loom_core::keep_sign_in`), and stops the client the login
/// replaced. The web app has sealed and saved the record itself by now.
pub async fn keep_sign_in(data_dir: String, record: String) -> Result<()> {
    on_rt(async move {
        #[cfg(not(target_family = "wasm"))]
        loom_core::keep_sign_in(data_dir.as_ref(), &record)?;
        #[cfg(target_family = "wasm")]
        drop(record);
        if let Some(now) = current(&data_dir) {
            now.inner.record_kept();
        }
        let before = CURRENT.lock().unwrap().kept(&data_dir);
        if let Some(before) = before {
            before.replaced().await;
        }
        Ok(())
    })
    .await
}

/// Matrix password login (m.login.password) against any homeserver URL.
/// Like `beeper_login`, returns the session record for the app to keep and
/// pass back to `restore_session`.
pub async fn password_login(
    data_dir: String,
    homeserver: String,
    user: String,
    password: String,
    device_name: String,
) -> Result<(LoomSession, String)> {
    on_rt(async move {
        let (c, record) =
            LoomClient::login_password(&data_dir, &homeserver, &user, &password, &device_name)
                .await?;
        Ok((session(&data_dir, c), record))
    })
    .await
}

/// Restores the session from the record a login returned.
pub async fn restore_session(data_dir: String, record: String) -> Result<LoomSession> {
    if let Some(s) = current(&data_dir) {
        return Ok(s);
    }
    // One restore at a time: a burst of pushes must not open the crypto
    // store twice.
    static RESTORE: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());
    on_rt(async move {
        let _g = RESTORE.lock().await;
        if let Some(s) = current(&data_dir) {
            return Ok(s);
        }
        let restored = shared(LoomClient::restore(&data_dir, &record).await?);
        let inner = CURRENT
            .lock()
            .unwrap()
            .restored(&data_dir, restored.clone());
        if !Arc::ptr_eq(&inner, &restored) {
            // Someone signed in meanwhile.
            restored.replaced().await;
        }
        Ok(LoomSession { inner })
    })
    .await
}

impl LoomSession {
    /// Counts this window of the app, which may be on screen, for as long as
    /// Dart listens. Each event is its number, for `say_presence`.
    pub async fn open_window(&self, sink: StreamSink<u32>) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move {
            c.open_window(move |id| sink.add(id).is_ok());
            Ok(())
        })
        .await
    }

    /// Taken before Ghost Mode is looked up, for `say_presence`.
    pub async fn presence_ticket(&self) -> u32 {
        self.inner.presence_ticket()
    }

    /// See `LoomClient::say_presence`: false if another window turned Ghost
    /// Mode on since `ticket`.
    pub async fn say_presence(
        &self,
        window: Option<u32>,
        on_screen: bool,
        ghost: Option<bool>,
        ticket: u32,
    ) -> bool {
        self.inner.say_presence(window, on_screen, ghost, ticket)
    }

    pub async fn account_profile(&self) -> Result<String> {
        let c = self.inner.clone();
        on_rt(async move { c.account_profile().await }).await
    }

    pub async fn update_display_name(&self, name: String) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.update_display_name(name).await }).await
    }

    pub async fn update_avatar(&self, bytes: Vec<u8>) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.update_avatar(bytes).await }).await
    }

    pub async fn account_devices(&self) -> Result<String> {
        let c = self.inner.clone();
        on_rt(async move { c.account_devices().await }).await
    }

    /// Where the server signs each of the devices `ids` out, by ID, on an
    /// account that signed in with OAuth: null when it names no page. Fails
    /// when the server could not be asked.
    pub async fn account_device_pages(&self, ids: Vec<String>) -> Result<String> {
        let c = self.inner.clone();
        let ids = ids.into_iter().map(Into::into).collect();
        on_rt(async move { c.account_device_pages(ids).await }).await
    }

    pub async fn rename_session(&self, id: String, name: String) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.rename_session(id, name).await }).await
    }

    pub async fn revoke_session(
        &self,
        id: String,
        session: Option<String>,
        password: Option<String>,
        dummy: bool,
    ) -> Result<String> {
        let c = self.inner.clone();
        on_rt(async move { c.revoke_session(id, session, password, dummy).await }).await
    }

    pub async fn logout_here(&self) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move {
            c.logout_here().await?;
            forget(&c);
            Ok(())
        })
        .await
    }

    /// For a login that succeeded but is not wanted after all, before its
    /// record is saved. See `LoomClient::abandon`.
    pub async fn abandon(&self) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move {
            forget(&c);
            c.abandon().await;
            Ok(())
        })
        .await
    }

    pub async fn user_id(&self) -> String {
        self.inner.user_id()
    }

    /// Which saved session record is this session's own.
    pub async fn saved_as(&self) -> SavedAs {
        let (user, device, store) = self.inner.saved_as();
        SavedAs {
            user,
            device,
            store,
        }
    }

    /// Has this device's own iMessage chats stand among the others, kept
    /// encrypted with `key`, which is for them alone. `engine` is asked
    /// whatever is to be done on iMessage; no answer means nobody knows
    /// whether it was. See `docs/local-networks.md`.
    pub async fn open_imessage(
        &self,
        key: Vec<u8>,
        engine: impl Fn(String, Vec<u8>) -> DartFnFuture<Option<EngineAnswer>> + Send + Sync + 'static,
    ) -> Result<()> {
        #[cfg(not(target_family = "wasm"))]
        {
            let c = self.inner.clone();
            let key: [u8; 32] = key.try_into().map_err(|_| anyhow::anyhow!("not a key"))?;
            on_rt(async move {
                c.open_local(Arc::new(IMessage), Arc::new(AppEngine(engine)), &key)
                    .await
            })
            .await
        }
        #[cfg(target_family = "wasm")]
        {
            let _ = (key, engine);
            anyhow::bail!("iMessage needs the Android app")
        }
    }

    /// What iMessage's engine says, in its own words. The rooms it is about
    /// are there afterwards.
    pub async fn imessage_news(&self, news: String) -> Result<()> {
        #[cfg(not(target_family = "wasm"))]
        {
            let c = self.inner.clone();
            on_rt(async move {
                c.hear_local("imessage", &serde_json::from_str(&news)?)?;
                c.local_shown("imessage").await;
                Ok(())
            })
            .await
        }
        #[cfg(target_family = "wasm")]
        {
            let _ = news;
            anyhow::bail!("iMessage needs the Android app")
        }
    }

    /// The room of the iMessage chat between the login's own address `me`
    /// and `peer`, made if it is not there.
    pub async fn imessage_chat(&self, login: String, me: String, peer: String) -> Result<String> {
        #[cfg(not(target_family = "wasm"))]
        {
            let c = self.inner.clone();
            let chat = IMessage.direct(&login, &me, &peer);
            on_rt(async move { c.begin_local("imessage", chat).await }).await
        }
        #[cfg(target_family = "wasm")]
        {
            let _ = (login, me, peer);
            anyhow::bail!("iMessage needs the Android app")
        }
    }

    /// Hides messages of an iMessage chat, by iMessage's own IDs for them, as
    /// `hide_for_me` does.
    pub async fn hide_imessages(&self, room_id: String, messages: Vec<String>) -> Result<()> {
        #[cfg(not(target_family = "wasm"))]
        {
            let c = self.inner.clone();
            on_rt(async move { c.hide_local(&room_id, &messages).await }).await
        }
        #[cfg(target_family = "wasm")]
        {
            let _ = (room_id, messages);
            Ok(())
        }
    }

    /// Takes a chat away again that `imessage_chat` made, if nothing was
    /// done in it.
    pub async fn drop_unused_imessage_chat(&self, room_id: String) -> Result<()> {
        #[cfg(not(target_family = "wasm"))]
        {
            let c = self.inner.clone();
            on_rt(async move { c.drop_unused_local(&room_id).await }).await
        }
        #[cfg(target_family = "wasm")]
        {
            let _ = room_id;
            Ok(())
        }
    }

    /// Takes the iMessage chats off this device, with all Loom keeps of them.
    pub async fn erase_imessage(&self) -> Result<()> {
        #[cfg(not(target_family = "wasm"))]
        {
            let c = self.inner.clone();
            on_rt(async move { c.erase_local("imessage").await }).await
        }
        #[cfg(target_family = "wasm")]
        Ok(())
    }

    pub async fn start_sync(&self, sink: StreamSink<String>) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.observe_sync(move |s| sink.add(s).is_ok()).await }).await
    }

    /// Tells the sync loop that the device's network changed or returned from
    /// sleep: cancels any idle `/sync` HTTP wait (never an in-progress
    /// response apply) and immediately probes with `timeout=0`.
    pub async fn network_changed(&self) {
        self.inner.network_changed();
    }

    pub async fn rooms(
        &self,
        cancellation: &SubscriptionCancellation,
        sink: StreamSink<RoomsEdit>,
    ) -> Result<()> {
        let stop = cancellation.0.clone();
        let c = self.inner.clone();
        on_rt(async move {
            let edits = ListEdits::default();
            c.subscribe_rooms_until(stop, move |rooms| {
                let Some(edit) = edits.next(rooms) else {
                    return true;
                };
                sink.add(RoomsEdit {
                    start: edit.start as u32,
                    remove: edit.remove as u32,
                    insert: edit
                        .insert
                        .into_iter()
                        .map(|r| RoomSummary {
                            id: r.id,
                            name: r.name,
                            last_sender: r.last_sender,
                            last_message: r.last_message,
                            last_ts: r.last_ts,
                            preview_settled: r.preview_settled,
                            last_read: r.last_read,
                            unread: r.unread,
                            encrypted: r.encrypted,
                            network: r.network,
                            bridge_name: r.bridge_name,
                            bridge_icon: r.bridge_icon,
                            bridge_account: r.bridge_account,
                            login_network: r.login_network,
                            bridge_host: r.bridge_host,
                            dm_identifiers: r.dm_identifiers,
                            dm_user: r.dm_user,
                            direct_member: r.direct_member,
                            lone_member: r.lone_member,
                            member_count: r.member_count,
                            is_direct: r.is_direct,
                            marked_unread: r.marked_unread,
                            invite: r.invite,
                            asked: r.asked,
                            inviter: r.inviter,
                            is_space: r.is_space,
                            is_channel: r.is_channel,
                            server: r.server,
                            is_bridge_bot: r.is_bridge_bot,
                            favourite: r.favourite,
                            pin_order: r.pin_order,
                            low_priority: r.low_priority,
                            muted: r.muted,
                            archived: r.archived,
                            local_bridge: r.local_bridge,
                            read_only: r.read_only,
                            avatar: r.avatar,
                            faces: r.faces.into_iter().map(typer).collect(),
                            reactions: r.reactions,
                            formatting: r.formatting,
                            replies: r.replies,
                            edits: r.edits,
                            deletes: r.deletes,
                            locations: r.locations,
                            threads: r.threads,
                            polls: r.polls,
                            poll_ends: r.poll_ends,
                            hidden_polls: r.hidden_polls,
                            poll_max_answers: r.poll_max_answers,
                            poll_answer_length: r.poll_answer_length,
                            poll_repeats: r.poll_repeats,
                            agent_members: r.agent_members,
                            agent_updates: r.agent_updates.map(|events| {
                                events
                                    .into_iter()
                                    .map(|e| AgentUpdate {
                                        sender: e.sender,
                                        event_id: e.event_id,
                                        ts: e.ts,
                                        claim: e.claim,
                                    })
                                    .collect()
                            }),
                        })
                        .collect(),
                })
                .is_ok()
            })
            .await
        })
        .await
    }

    /// The room's chat or, with a message's event ID as `thread`, the thread
    /// under it (#236). A thread loads its newest replies by itself; its root
    /// comes with the oldest of them. In the calls below too, `thread` says
    /// that something is shown, sent or acted on there. An item's ID is only
    /// good in the view it came from.
    pub async fn timeline(
        &self,
        room_id: String,
        thread: Option<String>,
        cancellation: &SubscriptionCancellation,
        sink: StreamSink<TimelineEdit>,
    ) -> Result<()> {
        let stop = cancellation.0.clone();
        let c = self.inner.clone();
        on_rt(async move {
            let edits = ListEdits::default();
            c.subscribe_timeline_until(view(&room_id, &thread), stop, move |items| {
                let Some(edit) = edits.next(items) else {
                    return true;
                };
                sink.add(TimelineEdit {
                    start: edit.start as u32,
                    remove: edit.remove as u32,
                    insert: edit
                        .insert
                        .into_iter()
                        .map(|i| TimelineEntry {
                            id: i.id,
                            sender: i.sender,
                            sender_name: i.sender_name,
                            sender_avatar: i.sender_avatar,
                            body: i.body,
                            ts: i.ts,
                            written: i.written,
                            is_own: i.is_own,
                            kind: i.kind,
                            send_state: i.send_state,
                            event_id: i.event_id,
                            reply_to: i.reply_to,
                            edited: i.edited,
                            mentions_me: i.mentions_me,
                            reactions: i.reactions,
                            my_reactions: i.my_reactions,
                            reaction_states: i.reaction_states,
                            reaction_bridge: i
                                .reaction_bridge
                                .into_iter()
                                .map(|(k, b)| (k, bridge(b)))
                                .collect(),
                            tapbacks: i
                                .tapbacks
                                .into_iter()
                                .map(|(k, t)| {
                                    (
                                        k,
                                        Tapback {
                                            step: t.step,
                                            reason: t.reason,
                                            retry: t.retry,
                                        },
                                    )
                                })
                                .collect(),
                            delivery: i.delivery,
                            bridge_status: i.bridge_status.map(bridge),
                            edit_status: i.edit_status.map(bridge),
                            redaction_status: i.redaction_status.map(bridge),
                            read_by: i.read_by,
                            read_receipts: i
                                .read_receipts
                                .into_iter()
                                .map(|r| ReadReceipt {
                                    user_id: r.user_id,
                                    ts: r.ts,
                                })
                                .collect(),
                            media: i.media.map(media),
                            reply: i.reply.map(|r| ReplyQuote {
                                event_id: r.event_id,
                                sender: r.sender,
                                sender_name: r.sender_name,
                                body: r.body,
                                media: r.media.map(media),
                            }),
                            thread_root: i.thread_root,
                            thread: i.thread.map(|t| ThreadSummary {
                                count: t.count,
                                people: t.people.into_iter().map(typer).collect(),
                                latest: t.latest.map(|l| ThreadReply {
                                    event_id: l.event_id,
                                    sender: l.sender,
                                    sender_name: l.sender_name,
                                    body: l.body,
                                    ts: l.ts,
                                }),
                            }),
                            geo_uri: i.geo_uri,
                            html: i.html,
                            agent_json: i.agent_json,
                            agent_parts: i.agent_parts,
                            poll: i.poll.map(|p| Poll {
                                question: p.question,
                                answers: p
                                    .answers
                                    .into_iter()
                                    .map(|a| PollAnswer {
                                        id: a.id,
                                        text: a.text,
                                        voters: a.voters,
                                        mine: a.mine,
                                    })
                                    .collect(),
                                max_selections: p.max_selections,
                                revealed: p.revealed,
                                ended: p.ended,
                            }),
                            share: i.share.map(share),
                        })
                        .collect(),
                })
                .is_ok()
            })
            .await
        })
        .await
    }

    pub async fn paginate_back(
        &self,
        room_id: String,
        count: u16,
        thread: Option<String>,
    ) -> Result<bool> {
        let c = self.inner.clone();
        on_rt(async move { c.paginate_back(view(&room_id, &thread), count).await }).await
    }

    /// Leaves the replies in threads out of the chats they are in (#236), or
    /// puts them back; open chats follow. Off until this is called: only an
    /// app that shows `TimelineEntry.thread` and opens threads may hide them.
    pub async fn set_thread_replies_hidden(&self, hidden: bool) {
        self.inner.set_thread_replies_hidden(hidden);
    }

    /// Marks a thread read, up to `up_to` or its newest message, with a
    /// receipt for this thread alone. The chat's unread count includes
    /// replies in threads until `mark_read` covers them.
    pub async fn mark_thread_read(
        &self,
        room_id: String,
        thread: String,
        private: bool,
        up_to: Option<String>,
    ) -> Result<ReadMark> {
        let c = self.inner.clone();
        on_rt(async move {
            c.mark_thread_read(&room_id, &thread, private, up_to.as_deref())
                .await
        })
        .await
        .map(read_mark)
    }

    /// The event ID of the root of the thread a message is in, or None for a
    /// message that is in the chat: what opens a message found by search, a
    /// pin or a notification in the view that has it.
    pub async fn thread_of(&self, room_id: String, event_id: String) -> Result<Option<String>> {
        let c = self.inner.clone();
        on_rt(async move { c.thread_of(&room_id, &event_id).await }).await
    }

    /// Asks the homeserver for messages containing `term` in `room_ids`,
    /// newest first (#256). Only joined rooms known not to be encrypted are
    /// asked about, and the page names them: a server cannot read the
    /// others, which the UI searches from what is loaded on the device.
    /// `next_batch` continues a search.
    pub async fn search_messages(
        &self,
        room_ids: Vec<String>,
        term: String,
        next_batch: Option<String>,
    ) -> Result<MessageSearchPage> {
        let c = self.inner.clone();
        on_rt(async move {
            let page = c.search_messages(&room_ids, &term, next_batch).await?;
            Ok(MessageSearchPage {
                hits: page
                    .hits
                    .into_iter()
                    .map(|h| MessageHit {
                        room_id: h.room_id,
                        event_id: h.event_id,
                        sender: h.sender,
                        body: h.body,
                        ts: h.ts,
                    })
                    .collect(),
                next_batch: page.next_batch,
                rooms: page.rooms,
            })
        })
        .await
    }

    pub async fn send_agent_message(
        &self,
        room_id: String,
        body: String,
        field: String,
        data: String,
        thread: Option<String>,
        reply_to: Option<String>,
    ) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move {
            c.send_agent_message(
                view(&room_id, &thread),
                &body,
                &field,
                &data,
                reply_to.as_deref(),
            )
            .await
        })
        .await
    }

    pub async fn send_text(
        &self,
        room_id: String,
        body: String,
        thread: Option<String>,
    ) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.send_text(view(&room_id, &thread), &body).await }).await
    }

    /// Whether "@room" can be offered in a room: a Matrix group where this
    /// account's power level lets it notify everyone (#239).
    pub async fn can_mention_room(&self, room_id: String) -> Result<bool> {
        let c = self.inner.clone();
        on_rt(async move { c.can_mention_room(&room_id).await }).await
    }

    /// People who can be @mentioned in a room, sorted by name.
    pub async fn mention_candidates(&self, room_id: String) -> Result<Vec<Typer>> {
        let c = self.inner.clone();
        on_rt(async move {
            Ok(c.mention_candidates(&room_id)
                .await?
                .into_iter()
                .map(typer)
                .collect())
        })
        .await
    }

    /// Everyone joined to a room by their own name in it, this account and
    /// bots included, or their Matrix ID: who a mention names (#239).
    pub async fn room_people(&self, room_id: String) -> Result<Vec<Typer>> {
        let c = self.inner.clone();
        on_rt(async move {
            Ok(c.room_people(&room_id)
                .await?
                .into_iter()
                .map(typer)
                .collect())
        })
        .await
    }

    /// The people a search finds to start a chat with: the owner of a
    /// Matrix ID typed in full first, then the homeserver's directory.
    /// `name` is the user ID for someone with no display name.
    pub async fn find_people(&self, term: String) -> Result<Vec<Typer>> {
        let c = self.inner.clone();
        on_rt(async move {
            Ok(c.find_people(&term, 20)
                .await?
                .into_iter()
                .map(|u| Typer {
                    name: u
                        .name
                        .unwrap_or_else(|| loom_core::pins::shown_id(&u.user_id)),
                    user_id: u.user_id,
                    avatar: u.avatar,
                })
                .collect())
        })
        .await
    }

    /// The room ID of the direct chat with a Matrix user: the existing one,
    /// or a new encrypted one listed in `m.direct`.
    pub async fn start_direct_chat(&self, user_id: String) -> Result<String> {
        let c = self.inner.clone();
        on_rt(async move { c.start_direct_chat(&user_id).await }).await
    }

    /// The bots of this account's own bridges, by its own bridge state.
    pub async fn own_bridge_bots(&self) -> Result<Vec<OwnBridgeBot>> {
        let c = self.inner.clone();
        on_rt(async move {
            Ok(c.own_bridge_bots()
                .await
                .into_iter()
                .map(|b| OwnBridgeBot {
                    user_id: b.user_id,
                    network: b.network,
                    host: b.host,
                })
                .collect())
        })
        .await
    }

    /// The bridges that are down, by this account's own bridge state.
    pub async fn bridges_down(&self) -> Result<Vec<BridgeDown>> {
        let c = self.inner.clone();
        on_rt(async move {
            Ok(c.bridges_down()
                .await
                .into_iter()
                .map(|b| BridgeDown {
                    network: b.network,
                    bot: b.bot,
                    signed_out: b.signed_out,
                    code: b.code,
                    message: b.message,
                    since: b.since,
                })
                .collect())
        })
        .await
    }

    /// Whether the server has nobody but this account and `user_id` in the
    /// room, invited people included.
    pub async fn only_bot_in(&self, room_id: String, user_id: String) -> Result<bool> {
        let c = self.inner.clone();
        on_rt(async move { c.only_bot_in(&room_id, &user_id).await }).await
    }

    /// The room of the chat with a bridge's bot alone: the existing one,
    /// encrypted or not, or a new encrypted one.
    pub async fn bot_chat(&self, user_id: String) -> Result<String> {
        let c = self.inner.clone();
        on_rt(async move { c.bot_chat(&user_id).await }).await
    }

    /// Sends one command to a bridge's bot, if the server says the chat
    /// holds nobody else now. `encrypted` is what the person was shown.
    pub async fn send_bot_command(
        &self,
        room_id: String,
        user_id: String,
        command: String,
        encrypted: bool,
    ) -> Result<BotCommand> {
        use loom_core::bridge_bots::BotCommand as Core;
        let c = self.inner.clone();
        on_rt(async move {
            let sent = c.send_bot_command(&room_id, &user_id, &command, encrypted);
            Ok(match sent.await? {
                Core::Sent => BotCommand::Sent,
                Core::NotAlone => BotCommand::NotAlone,
                Core::NotEncrypted => BotCommand::NotEncrypted,
                Core::Open => BotCommand::Open,
                Core::NotChecked => BotCommand::NotChecked,
            })
        })
        .await
    }

    /// Creates an encrypted private group and returns its room ID. `avatar`
    /// is a PNG or JPEG.
    pub async fn create_group(
        &self,
        name: String,
        avatar: Option<Vec<u8>>,
        invite: Vec<String>,
    ) -> Result<String> {
        let c = self.inner.clone();
        on_rt(async move { c.create_group(&name, avatar, &invite).await }).await
    }

    /// What this account may do in a room, and who may join it, read its
    /// history and find it by address.
    pub async fn room_powers(&self, room_id: String) -> Result<RoomPowers> {
        let c = self.inner.clone();
        on_rt(async move {
            let p = c.room_powers(&room_id).await?;
            Ok(RoomPowers {
                native: p.native,
                join_rule: p.join_rule,
                join_rule_choices: p.join_rule_choices,
                restricted_spaces: p
                    .restricted_spaces
                    .into_iter()
                    .map(|s| RoomSpace {
                        room_id: s.room_id,
                        name: s.name,
                    })
                    .collect(),
                history_visibility: p.history_visibility,
                can_set_history: p.can_set_history,
                alias: p.alias,
                can_set_alias: p.can_set_alias,
                can_edit: p.can_edit,
                can_delete_own: p.can_delete_own,
                can_delete_others: p.can_delete_others,
                can_unban: p.can_unban,
            })
        })
        .await
    }

    /// Everyone joined, invited, asking to join or banned in a Matrix room,
    /// highest role first. Fails for a bridged room.
    pub async fn moderated_people(&self, room_id: String) -> Result<Vec<RoomPerson>> {
        let c = self.inner.clone();
        on_rt(async move {
            Ok(c.moderated_people(&room_id)
                .await?
                .into_iter()
                .map(|p| RoomPerson {
                    user_id: p.user_id,
                    name: p.name,
                    avatar: p.avatar,
                    membership: p.membership,
                    role: p.role,
                    reason: p.reason,
                    roles: p.roles,
                    can_kick: p.can_kick,
                    can_ban: p.can_ban,
                    can_unban: p.can_unban,
                    can_accept: p.can_accept,
                    can_decline: p.can_decline,
                    event_id: p.event_id,
                    me: p.me,
                    only_admin: p.only_admin,
                })
                .collect())
        })
        .await
    }

    /// Sets who may join: "public", "invite", "knock" or "restricted".
    /// For "restricted", `spaces` are the room IDs the person was shown and
    /// agreed to, from `RoomPowers.restricted_spaces`; empty otherwise.
    pub async fn set_join_rule(
        &self,
        room_id: String,
        rule: String,
        spaces: Vec<String>,
    ) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.set_join_rule(&room_id, &rule, &spaces).await }).await
    }

    /// Sets who may read history: "shared", "invited", "joined" or
    /// "world_readable".
    pub async fn set_history_visibility(&self, room_id: String, visibility: String) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.set_history_visibility(&room_id, &visibility).await }).await
    }

    /// Sets the room's main address (`#name:server`, or just the name), or
    /// with None removes it. Returns the address now set.
    pub async fn set_room_alias(
        &self,
        room_id: String,
        alias: Option<String>,
    ) -> Result<Option<String>> {
        let c = self.inner.clone();
        on_rt(async move { c.set_room_alias(&room_id, alias.as_deref()).await }).await
    }

    /// Gives someone a role: "member", "moderator" or "admin".
    pub async fn set_role(&self, room_id: String, user_id: String, role: String) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.set_role(&room_id, &user_id, &role).await }).await
    }

    /// Lets in someone who asks to join, by inviting them. False, with
    /// nothing sent, when the server says they no longer ask.
    pub async fn accept_knock(&self, room_id: String, user_id: String) -> Result<bool> {
        let c = self.inner.clone();
        on_rt(async move { c.accept_knock(&room_id, &user_id).await }).await
    }

    /// Turns down someone who asks to join; they may ask again. False, with
    /// nothing sent, when the server says they no longer ask.
    pub async fn decline_knock(
        &self,
        room_id: String,
        user_id: String,
        reason: Option<String>,
    ) -> Result<bool> {
        let c = self.inner.clone();
        on_rt(async move { c.decline_knock(&room_id, &user_id, reason.as_deref()).await }).await
    }

    /// Removes someone from a room; they may come back if it lets them.
    pub async fn kick(
        &self,
        room_id: String,
        user_id: String,
        reason: Option<String>,
    ) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.kick(&room_id, &user_id, reason.as_deref()).await }).await
    }

    /// Removes someone and keeps them out until the ban is lifted.
    pub async fn ban(
        &self,
        room_id: String,
        user_id: String,
        reason: Option<String>,
    ) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.ban(&room_id, &user_id, reason.as_deref()).await }).await
    }

    /// Lifts a ban.
    pub async fn unban(&self, room_id: String, user_id: String) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.unban(&room_id, &user_id).await }).await
    }

    /// Sends an m.location message with a `geo:` URI (RFC 5870).
    pub async fn send_location(
        &self,
        room_id: String,
        body: String,
        geo_uri: String,
        thread: Option<String>,
    ) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move {
            c.send_location(view(&room_id, &thread), &body, &geo_uri)
                .await
        })
        .await
    }

    /// Starts a poll (#237). A person may choose up to `max_selections` of
    /// the `answers`, of which there are 20 at most and the empty ones are
    /// left out. One that is not `disclosed` keeps its results until it ends.
    pub async fn send_poll(
        &self,
        room_id: String,
        question: String,
        answers: Vec<String>,
        max_selections: u32,
        disclosed: bool,
        thread: Option<String>,
    ) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move {
            c.send_poll(
                view(&room_id, &thread),
                &question,
                &answers,
                max_selections,
                disclosed,
            )
            .await
        })
        .await
    }

    /// Use `TimelineEntry.id` from this view's snapshot. For a reaction the result
    /// means added vs removed; receipt and retry return whether any work was needed.
    pub async fn timeline_action(
        &self,
        room_id: String,
        item_id: String,
        action: TimelineAction,
        thread: Option<String>,
    ) -> Result<bool> {
        use loom_core::actions::ItemAction as A;
        let action = match action {
            TimelineAction::Edit { body } => A::Edit(body),
            TimelineAction::Reply { body } => A::Reply(body),
            TimelineAction::Reaction { key } => A::React(key),
            TimelineAction::Vote { answers } => A::Vote(answers),
            TimelineAction::EndPoll => A::EndPoll,
            TimelineAction::Read { private } => A::Read { private },
            TimelineAction::Retry => A::Retry,
            TimelineAction::RetryReaction { key } => A::RetryReaction(key),
            TimelineAction::RetryEdit => A::RetryEdit,
            TimelineAction::RetryRedaction => A::RetryRedaction,
            TimelineAction::Redact { reason } => A::Redact { reason },
        };
        let c = self.inner.clone();
        on_rt(async move {
            c.item_action(view(&room_id, &thread), &item_id, action)
                .await
        })
        .await
    }

    pub async fn resolve_notification(
        &self,
        room_id: String,
        event_id: String,
    ) -> Result<PushPreview> {
        let c = self.inner.clone();
        Ok(preview(
            on_rt(async move { c.notification(&room_id, &event_id).await }).await?,
        ))
    }

    /// New messages the account's push rules say should notify, while the
    /// app is open (web notifications, #95). Subscribe once per session.
    pub async fn notifications(&self, sink: StreamSink<InAppNotice>) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move {
            c.subscribe_notifications_until(move |room_id, event_id, r| {
                sink.add(InAppNotice {
                    room_id,
                    event_id,
                    preview: preview(r),
                })
                .is_ok()
            })
            .await;
            Ok(())
        })
        .await
    }

    /// Beeper's Archive (`com.beeper.inbox.done`); new activity brings it back.
    pub async fn set_archived(&self, room_id: String, on: bool) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.set_archived(&room_id, on).await }).await
    }

    /// Names of the people typing in the room, now and on every change. The
    /// SDK handler goes away once Dart cancels the stream.
    pub async fn typing(&self, room_id: String, sink: StreamSink<Vec<Typer>>) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move {
            c.subscribe_typing(&room_id, move |typers| {
                sink.add(typers.into_iter().map(typer).collect()).is_ok()
            })
            .await
        })
        .await
    }

    /// Joins a room this account was invited to, for the user's own tap.
    pub async fn accept_invite(&self, room_id: String) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.accept_invite(&room_id).await }).await
    }

    /// Joins `room_id` without a tap, if it is still an invite from
    /// `inviter`. False when it may not be joined.
    pub async fn auto_join(&self, room_id: String, inviter: String) -> Result<bool> {
        let c = self.inner.clone();
        on_rt(async move { c.auto_join(&room_id, &inviter).await }).await
    }

    /// Declines an invite: leaves the room and forgets it.
    pub async fn decline_invite(&self, room_id: String) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.decline_invite(&room_id).await }).await
    }

    /// The room an address (`#name:server` or `!id:server`) leads to, for
    /// the person to be asked about (#260). `via` is what a link to it said
    /// of servers that know the room. Joins nothing.
    pub async fn find_room(&self, address: String, via: Vec<String>) -> Result<RoomLookup> {
        use loom_core::joining::Entry;
        let c = self.inner.clone();
        on_rt(async move {
            Ok(match c.find_room(&address, &via).await? {
                Ok(r) => RoomLookup::Found(FoundRoom {
                    room_id: r.room_id,
                    via: r.via,
                    name: r.name,
                    topic: r.topic,
                    is_space: r.is_space,
                    entry: match r.entry {
                        Entry::Join => RoomEntry::Join,
                        Entry::Ask => RoomEntry::Ask,
                        Entry::InviteOnly => RoomEntry::InviteOnly,
                    },
                }),
                Err(why) => RoomLookup::Refused(refusal(why)),
            })
        })
        .await
    }

    /// Joins the room found and agreed to; None once this account is in it.
    /// Only for the person's own tap.
    pub async fn join_room(
        &self,
        room_id: String,
        via: Vec<String>,
    ) -> Result<Option<JoinRefusal>> {
        let c = self.inner.clone();
        on_rt(async move { Ok(c.join_room(&room_id, &via).await?.err().map(refusal)) }).await
    }

    /// Asks to be let into a room; None once asked. Only for the person's
    /// own tap. Everyone in the room can read the reason.
    pub async fn ask_to_join(
        &self,
        room_id: String,
        via: Vec<String>,
        reason: Option<String>,
    ) -> Result<Option<JoinRefusal>> {
        let c = self.inner.clone();
        on_rt(async move {
            let asked = c.ask_to_join(&room_id, &via, reason.as_deref()).await?;
            Ok(asked.err().map(refusal))
        })
        .await
    }

    /// Takes back a request to join, and forgets that room.
    pub async fn withdraw_request(&self, room_id: String) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.withdraw_request(&room_id).await }).await
    }

    pub async fn hidden_invite(&self, room_id: String) -> Result<bool> {
        let c = self.inner.clone();
        on_rt(async move { c.hidden_invite(&room_id).await }).await
    }

    /// Low (`m.lowpriority`), Mute and Mark unread from the chat-row
    /// long-press.
    pub async fn set_low_priority(&self, room_id: String, on: bool) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.set_low_priority(&room_id, on).await }).await
    }

    pub async fn set_muted(&self, room_id: String, on: bool) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.set_muted(&room_id, on).await }).await
    }

    /// The account's push rules (#253): what alerts by default in chats of
    /// two people and in larger ones, and the keywords.
    pub async fn alert_rules(&self) -> Result<AlertRules> {
        let c = self.inner.clone();
        on_rt(async move { Ok(c.alert_rules().await.into()) }).await
    }

    /// Each change answers with the rules as they now stand.
    pub async fn set_default_alerts(&self, direct: bool, level: AlertLevel) -> Result<AlertRules> {
        let c = self.inner.clone();
        on_rt(async move { Ok(c.set_default_alerts(direct, level.into()).await?.into()) }).await
    }

    /// Keeps these senders, and no others, to mentions and keywords (#537).
    pub async fn set_quiet_senders(&self, senders: Vec<String>) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.set_quiet_senders(senders).await }).await
    }

    pub async fn add_alert_keyword(&self, word: String) -> Result<AlertRules> {
        let c = self.inner.clone();
        on_rt(async move { Ok(c.add_alert_keyword(&word).await?.into()) }).await
    }

    pub async fn remove_alert_keyword(&self, word: String) -> Result<AlertRules> {
        let c = self.inner.clone();
        on_rt(async move { Ok(c.remove_alert_keyword(&word).await?.into()) }).await
    }

    /// The room's own alert level: true for mentions and keywords only,
    /// false for every message, null when it has none.
    pub async fn mentions_only(&self, room_id: String) -> Result<Option<bool>> {
        let c = self.inner.clone();
        on_rt(async move { c.mentions_only(&room_id).await }).await
    }

    pub async fn set_mentions_only(&self, room_id: String, on: Option<bool>) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.set_mentions_only(&room_id, on).await }).await
    }

    pub async fn mark_unread(&self, room_id: String) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.mark_unread(&room_id).await }).await
    }

    /// The newest event the server has given the room, which `mark_read`
    /// reads up to by default.
    pub async fn newest_event(&self, room_id: String) -> Result<Option<String>> {
        let c = self.inner.clone();
        on_rt(async move { c.newest_event(&room_id).await }).await
    }

    /// Fully-read marker and read receipt (private when `private`) on the
    /// event `up_to`, or the newest, plus clearing "marked unread".
    pub async fn mark_read(
        &self,
        room_id: String,
        private: bool,
        up_to: Option<String>,
    ) -> Result<ReadMark> {
        let c = self.inner.clone();
        on_rt(async move { c.mark_read(&room_id, private, up_to.as_deref()).await })
            .await
            .map(read_mark)
    }

    /// The room's `m.fully_read` marker as the server holds it: where the
    /// account last read up to, on any device (#250).
    pub async fn fully_read(&self, room_id: String) -> Result<Option<ReadMarker>> {
        let c = self.inner.clone();
        on_rt(async move {
            Ok(c.fully_read(&room_id).await?.map(|m| ReadMarker {
                event_id: m.event_id,
                ts: m.ts,
            }))
        })
        .await
    }

    /// Starts or stops this account's typing notice in the room (#249).
    pub async fn send_typing(&self, room_id: String, typing: bool) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.send_typing(&room_id, typing).await }).await
    }

    /// Sends a photo, video or file through the SDK send queue; `width`/`height`
    /// for images and videos. `thumbnail` is the small preview other clients
    /// show first (a video's poster frame); see `MediaThumbnail`. `waveform`
    /// is a recorded voice note's loudness over time, each level from 0 to 1.
    /// `reply_to` is the message it answers, by item ID or event ID.
    #[expect(clippy::too_many_arguments)]
    pub async fn send_media(
        &self,
        room_id: String,
        bytes: Vec<u8>,
        filename: String,
        mimetype: String,
        caption: Option<String>,
        width: Option<u32>,
        height: Option<u32>,
        duration_ms: Option<u64>,
        waveform: Option<Vec<f32>>,
        thumbnail: Option<MediaThumbnail>,
        reply_to: Option<String>,
        thread: Option<String>,
    ) -> Result<()> {
        let c = self.inner.clone();
        let thumbnail = thumbnail.map(|t| loom_core::MediaThumbnail {
            bytes: t.bytes,
            mimetype: t.mimetype,
            width: t.width,
            height: t.height,
        });
        on_rt(async move {
            c.send_media(
                view(&room_id, &thread),
                bytes,
                &filename,
                &mimetype,
                caption,
                width,
                height,
                duration_ms,
                waveform,
                thumbnail,
                reply_to,
            )
            .await
        })
        .await
    }

    /// Downloads and decrypts `MediaInfo.source` (or `.thumbnail`). A size asks
    /// the server for a thumbnail when the source is unencrypted.
    pub async fn media_bytes(
        &self,
        source: String,
        width: Option<u32>,
        height: Option<u32>,
        cancellation: &MediaCancellation,
    ) -> Result<Vec<u8>> {
        let c = self.inner.clone();
        let thumb = width.zip(height);
        let signal = cancellation.0.clone();
        on_rt(async move {
            // Race on the core's runtime so cancellation drops the SDK
            // download itself, even when on_rt spawned a native task.
            tokio::select! {
                biased;
                _ = signal.notified() => anyhow::bail!("media load cancelled"),
                result = c.media_bytes(&source, thumb) => result,
            }
        })
        .await
    }

    /// Sends a message of `room_id` to the chat `to_room`, as a new message
    /// with no reply, thread or mentions. Its file is uploaded again, so it is
    /// encrypted exactly when `to_room` is.
    pub async fn forward(
        &self,
        room_id: String,
        item_id: String,
        to_room: String,
        thread: Option<String>,
    ) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.forward(view(&room_id, &thread), &item_id, &to_room).await }).await
    }

    /// "Delete for me": hides a message on this account's devices only.
    pub async fn hide_for_me(
        &self,
        room_id: String,
        item_id: String,
        thread: Option<String>,
    ) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.hide_for_me(view(&room_id, &thread), &item_id).await }).await
    }

    /// Contacts combined or split by hand, as account-data JSON (#111).
    pub async fn people_links(&self) -> Result<String> {
        let c = self.inner.clone();
        on_rt(async move { c.people_links().await }).await
    }

    pub async fn unlock_contacts(&self, key: String) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.unlock_contacts(&key).await }).await
    }

    pub async fn read_contacts(&self) -> Result<Option<String>> {
        let c = self.inner.clone();
        on_rt(async move { c.read_contacts().await }).await
    }

    pub async fn write_contacts(&self, data: String) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.write_contacts(&data).await }).await
    }

    /// Read a local widget or replace its sealed state on this device.
    pub async fn piece_state(
        &self,
        fingerprint: String,
        update: Option<String>,
    ) -> Result<Option<String>> {
        let c = self.inner.clone();
        on_rt(async move { c.piece_state(&fingerprint, update).await }).await
    }

    /// The room's unsent draft as synced through the account (#413), as the
    /// app's JSON; `None` when there is none.
    pub async fn read_draft(&self, room_id: String) -> Result<Option<String>> {
        let c = self.inner.clone();
        on_rt(async move { c.read_draft(&room_id).await }).await
    }

    /// The same, asked of the server.
    pub async fn fetch_draft(&self, room_id: String) -> Result<Option<String>> {
        let c = self.inner.clone();
        on_rt(async move { c.fetch_draft(&room_id).await }).await
    }

    /// Whether the account still has this device's identity, asked of the
    /// server. After a reset on another device it has a new one, whose devices
    /// can't read the drafts this one can.
    pub async fn identity_is_published(&self) -> Result<bool> {
        let c = self.inner.clone();
        on_rt(async move { c.identity_is_published().await }).await
    }

    /// Who wrote the message a draft replies to and what it says; `None` where
    /// it can't be shown. Fails when it can't be found.
    pub async fn quoted_message(
        &self,
        room_id: String,
        event_id: String,
    ) -> Result<Option<ReplyQuote>> {
        let c = self.inner.clone();
        on_rt(async move {
            let quoted = c.quoted_message(&room_id, &event_id).await?;
            Ok(quoted.map(|r| ReplyQuote {
                event_id: r.event_id,
                sender: r.sender,
                sender_name: r.sender_name,
                body: r.body,
                media: r.media.map(media),
            }))
        })
        .await
    }

    /// Emits a room when a sync brought a new draft for it, and null when any
    /// room's may be new or readable only now.
    pub async fn draft_changes(
        &self,
        cancellation: &SubscriptionCancellation,
        sink: StreamSink<Option<String>>,
    ) -> Result<()> {
        let stop = cancellation.0.clone();
        let c = self.inner.clone();
        on_rt(async move {
            c.subscribe_drafts_until(stop, move |room| sink.add(room).is_ok())
                .await
        })
        .await
    }

    pub async fn write_draft(&self, room_id: String, data: String) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.write_draft(&room_id, &data).await }).await
    }

    /// The session record to keep in place of the saved one, each time an
    /// OAuth session's tokens are renewed.
    pub async fn session_records(
        &self,
        cancellation: &SubscriptionCancellation,
        sink: StreamSink<String>,
    ) -> Result<()> {
        let stop = cancellation.0.clone();
        let c = self.inner.clone();
        on_rt(async move {
            c.subscribe_session_record_until(stop, move |r| sink.add(r).is_ok())
                .await
        })
        .await
    }

    /// Web: the record another tab saved for this session. False if it holds
    /// nothing this tab has not had.
    pub async fn adopt_session_record(&self, record: String) -> Result<bool> {
        self.inner.adopt_session_record(&record)
    }

    pub async fn contacts_updates(
        &self,
        cancellation: &SubscriptionCancellation,
        sink: StreamSink<u64>,
    ) -> Result<()> {
        let stop = cancellation.0.clone();
        let c = self.inner.clone();
        on_rt(async move {
            c.subscribe_contacts_until(stop, move |v| sink.add(v).is_ok())
                .await
        })
        .await
    }

    /// Has every room's row name the members that match one of `rules`
    /// (`@<glob>:<server>`) or are one of `users`.
    pub async fn watch_agents(&self, rules: Vec<String>, users: Vec<String>) {
        self.inner.watch_agents(rules, users);
    }

    /// Every room this account left or declined, here or in another client:
    /// now and as it grows. None of them is joined without a tap.
    pub async fn left_rooms(
        &self,
        cancellation: &SubscriptionCancellation,
        sink: StreamSink<Vec<String>>,
    ) -> Result<()> {
        let stop = cancellation.0.clone();
        let c = self.inner.clone();
        on_rt(async move {
            c.subscribe_left_rooms_until(stop, move |v| sink.add(v).is_ok())
                .await
        })
        .await
    }

    /// The Matrix user IDs this account ignores (`m.ignored_user_list`),
    /// sorted: now and on every change, from this device or another.
    pub async fn ignored_users(
        &self,
        cancellation: &SubscriptionCancellation,
        sink: StreamSink<Vec<String>>,
    ) -> Result<()> {
        let stop = cancellation.0.clone();
        let c = self.inner.clone();
        on_rt(async move {
            c.subscribe_ignored_until(stop, move |v| sink.add(v).is_ok())
                .await
        })
        .await
    }

    /// Ignores a Matrix user or stops ignoring them. Their messages leave
    /// every chat while they are ignored.
    pub async fn set_ignored(&self, user_id: String, on: bool) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.set_ignored(&user_id, on).await }).await
    }

    /// The room's topic and what this account may change in it (#244).
    pub async fn room_details(&self, room_id: String) -> Result<RoomDetails> {
        let c = self.inner.clone();
        on_rt(async move {
            let d = c.room_details(&room_id).await?;
            Ok(RoomDetails {
                topic: d.topic,
                topic_text: d.topic_text,
                can_rename: d.can_rename,
                can_set_avatar: d.can_set_avatar,
                can_invite: d.can_invite,
                can_set_topic: d.can_set_topic,
                can_encrypt: d.can_encrypt,
                bridge_bot: d.bridge_bot,
            })
        })
        .await
    }

    /// Emits once it is listening, then whenever the room's people, power
    /// levels, topic or encryption change: ask `room_details` and
    /// `moderated_people` again.
    pub async fn room_changes(
        &self,
        room_id: String,
        cancellation: &SubscriptionCancellation,
        sink: StreamSink<bool>,
    ) -> Result<()> {
        let stop = cancellation.0.clone();
        let c = self.inner.clone();
        on_rt(async move {
            c.subscribe_room_changes_until(&room_id, stop, move || sink.add(true).is_ok())
                .await
        })
        .await
    }

    /// Sets the room's topic for everyone in it, or takes it away with an
    /// empty one. `was` is the topic it was typed over: when the server has
    /// another by now, nothing is sent and that one is returned, empty when
    /// it was taken away.
    pub async fn set_room_topic(
        &self,
        room_id: String,
        topic: String,
        was: String,
    ) -> Result<Option<String>> {
        let c = self.inner.clone();
        on_rt(async move { c.set_room_topic(&room_id, &topic, &was).await }).await
    }

    /// Turns on end-to-end encryption in the room, for everyone and for
    /// good. The room's row says so once sync does.
    pub async fn enable_encryption(&self, room_id: String) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.enable_encryption(&room_id).await }).await
    }

    /// Renames the room for everyone in it. `was` is the name it was typed
    /// over: when the server has another by now, nothing is sent and that one
    /// is returned.
    pub async fn set_room_name(
        &self,
        room_id: String,
        name: String,
        was: String,
    ) -> Result<Option<String>> {
        let c = self.inner.clone();
        on_rt(async move { c.set_room_name(&room_id, &name, &was).await }).await
    }

    /// Sets the room's photo for everyone in it from a PNG or JPEG.
    pub async fn set_room_avatar(&self, room_id: String, bytes: Vec<u8>) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.set_room_avatar(&room_id, bytes).await }).await
    }

    /// Invites a Matrix account to the room.
    pub async fn invite_to_room(&self, room_id: String, user_id: String) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.invite_to_room(&room_id, &user_id).await }).await
    }

    /// Leaves the room, and no other room its state names.
    pub async fn leave_room(&self, room_id: String) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.leave_room(&room_id).await }).await
    }

    /// The room's pinned messages (`m.room.pinned_events`), now and on
    /// every change (#247).
    pub async fn pins(
        &self,
        room_id: String,
        cancellation: &SubscriptionCancellation,
        sink: StreamSink<RoomPins>,
    ) -> Result<()> {
        let stop = cancellation.0.clone();
        let c = self.inner.clone();
        on_rt(async move {
            c.subscribe_pins_until(&room_id, stop, move |pins| {
                sink.add(RoomPins {
                    messages: pins
                        .messages
                        .into_iter()
                        .map(|m| PinnedMessage {
                            event_id: m.event_id,
                            sender: m.sender,
                            sender_name: m.sender_name,
                            is_own: m.is_own,
                            body: m.body,
                            text: m.text,
                            ts: m.ts,
                        })
                        .collect(),
                    can_pin: pins.can_pin,
                })
                .is_ok()
            })
            .await
        })
        .await
    }

    /// Pins a message for everyone in the room, or unpins it (#247).
    pub async fn set_pinned(&self, room_id: String, event_id: String, on: bool) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.set_pinned(&room_id, &event_id, on).await }).await
    }

    /// Where this chat moved to when its room was upgraded (#246), now and
    /// on every change; None while it has not moved. Only a tombstone from
    /// someone with the power to send one counts.
    pub async fn room_move(
        &self,
        room_id: String,
        cancellation: &SubscriptionCancellation,
        sink: StreamSink<Option<RoomMove>>,
    ) -> Result<()> {
        let stop = cancellation.0.clone();
        let c = self.inner.clone();
        on_rt(async move {
            c.subscribe_room_move_until(&room_id, stop, move |to| {
                sink.add(to.map(room_move)).is_ok()
            })
            .await
        })
        .await
    }

    /// Whether the Matrix account `user_id` is online, or when it was last
    /// active (#251): once its server has answered and on every change.
    /// None when there is nothing to show: the server keeps no presence or
    /// would not say, or this account ignores them.
    pub async fn presence(
        &self,
        user_id: String,
        cancellation: &SubscriptionCancellation,
        sink: StreamSink<Option<PersonPresence>>,
    ) -> Result<()> {
        let stop = cancellation.0.clone();
        let c = self.inner.clone();
        on_rt(async move {
            c.subscribe_presence_until(&user_id, stop, move |p| {
                sink.add(p.map(|p| PersonPresence {
                    online: p.online,
                    last_active: p.last_active,
                }))
                .is_ok()
            })
            .await
        })
        .await
    }

    /// Joins the room that replaced this one. Only for the user's own
    /// request: an upgraded room is never joined unasked. `confirmed` is the
    /// ID of the room the user agreed to; no other room is joined.
    pub async fn join_successor(
        &self,
        room_id: String,
        confirmed: String,
    ) -> Result<SuccessorJoin> {
        use loom_core::upgrade::SuccessorJoin as Core;
        let c = self.inner.clone();
        on_rt(async move {
            Ok(match c.join_successor(&room_id, &confirmed).await? {
                Core::Joined(room_id) => SuccessorJoin::Joined { room_id },
                Core::Changed(to) => SuccessorJoin::Changed { to: room_move(to) },
            })
        })
        .await
    }

    /// Replaces the account's manual contact links.
    pub async fn set_people_links(&self, json: String) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.set_people_links(&json).await }).await
    }

    /// Registers this device's pusher; `gateway` None removes it.
    pub async fn set_pusher(
        &self,
        app_id: String,
        pushkey: String,
        gateway: Option<String>,
        device_name: String,
    ) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move {
            c.set_pusher(&app_id, &pushkey, gateway.as_deref(), &device_name)
                .await
        })
        .await
    }

    /// This account's avatar, a source for `media_bytes`.
    pub async fn own_avatar(&self) -> Result<Option<String>> {
        let c = self.inner.clone();
        on_rt(async move { c.own_avatar().await }).await
    }

    /// Fills the preview of every room without one, eight at a time, each
    /// given up after 15 s.
    pub async fn fill_previews(&self) {
        let c = self.inner.clone();
        on_rt(async move {
            c.fill_previews().await;
            anyhow::Ok(())
        })
        .await
        .ok();
    }

    /// Chats done and total while recovery decrypts history; empty when idle.
    pub async fn history_progress(&self) -> Vec<u32> {
        self.inner
            .history_progress()
            .map(|(d, t)| vec![d, t])
            .unwrap_or_default()
    }

    /// Asks every other device of this account; the first to accept wins.
    pub async fn request_self_verification(&self) -> Result<String> {
        let c = self.inner.clone();
        on_rt(async move { c.request_self_verification().await }).await
    }

    /// A pending request from another of this account's devices, or from
    /// someone else.
    pub async fn incoming_verification(&self) -> Result<Option<String>> {
        let c = self.inner.clone();
        on_rt(async move { Ok::<_, anyhow::Error>(c.incoming_verification().await) }).await
    }

    pub async fn verification_state(&self, flow_id: String) -> Result<VerificationSnapshot> {
        let c = self.inner.clone();
        let ((state, numbers, emoji), peer) = on_rt(async move {
            anyhow::Ok((
                c.sas_state(&flow_id).await?,
                c.verification_peer(&flow_id).await,
            ))
        })
        .await?;
        let (peer, peer_name) = peer.unzip();
        Ok(VerificationSnapshot {
            peer,
            peer_name,
            state: state.into(),
            decimals: numbers.map(|(a, b, c)| vec![a, b, c]),
            emoji: emoji.iter().map(|(s, _)| s.clone()).collect(),
            emoji_names: emoji.into_iter().map(|(_, d)| d).collect(),
        })
    }

    /// ConfirmMatch must come from a person comparing all three numbers, never a timer.
    pub async fn verification_action(
        &self,
        flow_id: String,
        action: VerificationAction,
    ) -> Result<()> {
        use loom_core::actions::SasAction as A;
        let action = match action {
            VerificationAction::AcceptRequest => A::AcceptRequest,
            VerificationAction::Start => A::Start,
            VerificationAction::AcceptSas => A::AcceptSas,
            VerificationAction::ConfirmMatch => A::ConfirmMatch,
            VerificationAction::Cancel => A::Cancel,
        };
        let c = self.inner.clone();
        on_rt(async move { c.advance_sas(&flow_id, action).await }).await
    }

    pub async fn recover(&self, recovery_key: String) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.recover(&recovery_key).await }).await
    }

    /// Sets encryption up on an account that has none: cross-signing keys,
    /// a key backup and a new recovery key. `password` answers a server
    /// that asks for it before taking the keys; `approved` says the person
    /// has approved them on the page an earlier call named.
    pub async fn setup_recovery(
        &self,
        password: Option<String>,
        approved: bool,
    ) -> Result<RecoverySetup> {
        use RecoverySetupState as S;
        use loom_core::RecoverySetup as R;
        let c = self.inner.clone();
        on_rt(async move {
            let ended = if approved {
                c.setup_recovery_approved().await?
            } else {
                c.setup_recovery(password.as_deref()).await?
            };
            let (state, recovery_key, page) = match ended {
                R::Done(key) => (S::Done, Some(key), None),
                R::PasswordNeeded => (S::PasswordNeeded, None, None),
                R::ApprovalNeeded(page) => (S::ApprovalNeeded, None, Some(page)),
                R::Exists => (S::Exists, None, None),
                R::Unsupported => (S::Unsupported, None, None),
            };
            Ok(RecoverySetup {
                state,
                recovery_key,
                page,
            })
        })
        .await
    }

    /// Whether someone else is verified, and whether this device can verify
    /// them.
    pub async fn user_trust(&self, user_id: String) -> Result<UserTrust> {
        let c = self.inner.clone();
        on_rt(async move {
            let t = c.user_trust(&user_id).await?;
            Ok(UserTrust {
                verified: t.verified,
                can_verify: t.can_verify,
            })
        })
        .await
    }

    /// Who else is in a room and whether each is verified, with this
    /// device's own keys, for the chat's lock.
    pub async fn room_trust(&self, room_id: String) -> Result<RoomTrust> {
        let c = self.inner.clone();
        on_rt(async move {
            let t = c.room_trust(&room_id).await?;
            Ok(RoomTrust {
                people: t
                    .people
                    .into_iter()
                    .map(|p| PersonTrust {
                        user_id: p.user_id,
                        name: p.name,
                        verified: p.verified,
                        changed: p.changed,
                        on_bridge: p.on_bridge,
                        can_verify: p.can_verify,
                        unsigned_devices: p.unsigned_devices,
                        identity_key: p.identity_key,
                    })
                    .collect(),
                complete: t.complete,
                unreadable: t.unreadable,
                current: t.current,
                own_changed: t.own_changed,
                own_unsigned_devices: t.own_unsigned_devices,
                device_id: t.device_id,
                device_key: t.device_key,
            })
        })
        .await
    }

    /// Emits once it is listening, then each time anyone's identity or
    /// devices change or someone joins, leaves or is invited: ask
    /// `room_trust` again.
    pub async fn trust_changes(&self, sink: StreamSink<bool>) -> Result<()> {
        let c = self.inner.clone();
        on_rt(async move { c.subscribe_trust(move || sink.add(true).is_ok()).await }).await
    }

    /// Asks someone else to compare emoji, in the direct chat with them.
    pub async fn request_user_verification(&self, user_id: String) -> Result<String> {
        let c = self.inner.clone();
        on_rt(async move { c.request_user_verification(&user_id).await }).await
    }

    /// Has the message keys uploaded that are not in the key backup yet, for
    /// a limited time. Emits how that stands, now and whenever it changes.
    pub async fn key_upload(
        &self,
        cancellation: &SubscriptionCancellation,
        sink: StreamSink<KeyUpload>,
    ) -> Result<()> {
        use loom_core::key_upload::KeyUploadState as Core;
        let stop = cancellation.0.clone();
        let c = self.inner.clone();
        on_rt(async move {
            c.subscribe_key_upload_until(stop, move |now| {
                let state = match now.state {
                    Core::Off => KeyUploadState::Off,
                    Core::Gone => KeyUploadState::Gone,
                    Core::Replaced => KeyUploadState::Replaced,
                    Core::Unchecked => KeyUploadState::Unchecked,
                    Core::Uploading => KeyUploadState::Uploading,
                    Core::Done => KeyUploadState::Done,
                    Core::Unfinished => KeyUploadState::Unfinished,
                };
                let left = now.left;
                sink.add(KeyUpload { state, left }).is_ok()
            });
            Ok(())
        })
        .await
    }

    pub async fn e2ee_status(&self) -> Result<E2eeStatus> {
        let c = self.inner.clone();
        on_rt(async move {
            let s = c.e2ee_status().await?;
            Ok(E2eeStatus {
                device_id: s.device_id,
                recovery: s.recovery,
                backup: s.backup,
                cross_signing_complete: s.cross_signing_complete,
                device_verified: s.device_verified,
                has_identity: s.has_identity,
            })
        })
        .await
    }
}

/// The bot of one of this account's own bridges (#437).
#[derive(Clone, Debug)]
pub struct OwnBridgeBot {
    pub user_id: String,
    /// The bridge's protocol ID, as in `RoomSummary::network`.
    pub network: String,
    /// Who runs it, as in `RoomSummary::bridge_host`.
    pub host: String,
}

/// A bridge that is down, in the words of its own state.
#[derive(Clone, Debug)]
pub struct BridgeDown {
    /// The bridge's protocol ID, as in `RoomSummary::network`.
    pub network: String,
    /// The Matrix ID of its bot.
    pub bot: String,
    /// Someone has to sign in to it again.
    pub signed_out: bool,
    /// The bridge's name for the error.
    pub code: Option<String>,
    /// What the bridge says went wrong.
    pub message: Option<String>,
    /// When it said so, in milliseconds since 1970.
    pub since: Option<i64>,
}

/// What became of a command for a bridge's bot.
#[derive(Clone, Copy, Debug)]
pub enum BotCommand {
    Sent,
    /// Someone else is in the chat: nothing was sent.
    NotAlone,
    /// The chat was shown as encrypted and is not: nothing was sent.
    NotEncrypted,
    /// The chat is not encrypted, and people outside it can come in or read
    /// it, or the server does not say that they can't: nothing was sent.
    Open,
    /// The server did not say in time who can read the chat: nothing was
    /// sent, and nothing will be.
    NotChecked,
}

/// What became of `LoomSession.mark_read`.
pub enum ReadMark {
    Sent,
    /// The room has no event to read up to.
    Nothing,
    /// The server could not be reached, or could not answer: worth sending
    /// again later.
    Unreachable,
}

/// How a room lets this account in.
pub enum RoomEntry {
    /// Joining may work.
    Join,
    /// Only by asking someone in it.
    Ask,
    /// Only by an invite.
    InviteOnly,
}

/// The room an address leads to (#260). Its name and topic are what it says
/// of itself.
pub struct FoundRoom {
    pub room_id: String,
    /// The servers to ask for it, for `join_room` and `ask_to_join`.
    pub via: Vec<String>,
    pub name: Option<String>,
    pub topic: Option<String>,
    pub is_space: bool,
    pub entry: RoomEntry,
}

/// Why the server let nobody in.
pub enum JoinRefusal {
    /// No room has the address, or no server asked knows the room.
    NotFound,
    /// The room does not let this account in.
    Forbidden,
    /// Too many tries.
    TooMany,
    /// This account's server can't take part in this kind of room.
    Unsupported,
}

pub enum RoomLookup {
    Found(FoundRoom),
    Refused(JoinRefusal),
}

fn refusal(why: loom_core::joining::Refusal) -> JoinRefusal {
    use loom_core::joining::Refusal as R;
    match why {
        R::NotFound => JoinRefusal::NotFound,
        R::Forbidden => JoinRefusal::Forbidden,
        R::TooMany => JoinRefusal::TooMany,
        R::Unsupported => JoinRefusal::Unsupported,
    }
}

/// How `LoomSession.join_successor` ended.
pub enum SuccessorJoin {
    /// This account is in the new room.
    Joined { room_id: String },
    /// The chat now leads to another room than the one agreed to, and
    /// nothing was joined.
    Changed { to: RoomMove },
}

pub enum TimelineAction {
    Edit {
        body: String,
    },
    Reply {
        body: String,
    },
    Reaction {
        key: String,
    },
    /// Votes in a poll for these answer IDs, replacing this account's
    /// earlier vote; none takes the vote back.
    Vote {
        answers: Vec<String>,
    },
    /// Ends a poll this account started or, as someone who may delete other
    /// people's messages, anyone's.
    EndPoll,
    Read {
        private: bool,
    },
    /// Re-sends a failed message with its original transaction ID.
    Retry,
    /// Re-sends this account's failed reaction (same transaction ID).
    RetryReaction {
        key: String,
    },
    /// Re-sends this account's failed edit or redaction of the item.
    RetryEdit,
    RetryRedaction,
    /// Deletes a message, or drops one that has not been sent.
    Redact {
        reason: Option<String>,
    },
}
fn preview(r: loom_core::actions::PushResult) -> PushPreview {
    use loom_core::actions::PushResult as P;
    match r {
        P::Message {
            room,
            sender,
            sender_id,
            sender_avatar,
            room_avatar,
            body,
            image,
            is_direct,
            ts,
            agent,
        } => PushPreview::Message {
            room,
            sender,
            sender_id,
            sender_avatar,
            room_avatar,
            body,
            image,
            is_direct,
            ts,
            agent: agent.map(|a| {
                Box::new(PushAgent {
                    json: a.json,
                    edit_of: a.edit_of,
                })
            }),
        },
        P::Filtered => PushPreview::Filtered,
        P::Redacted => PushPreview::Redacted,
        P::NotFound => PushPreview::NotFound,
    }
}

/// What alerts by default in one kind of chat (#253).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AlertLevel {
    All,
    /// Mentions and keywords only.
    Mentions,
    Off,
}

/// The account's push rules the Notifications page edits.
#[derive(Clone, Debug)]
pub struct AlertRules {
    pub direct: AlertLevel,
    pub groups: AlertLevel,
    pub keywords: Vec<String>,
}

impl From<AlertLevel> for loom_core::actions::AlertLevel {
    fn from(level: AlertLevel) -> Self {
        match level {
            AlertLevel::All => Self::All,
            AlertLevel::Mentions => Self::Mentions,
            AlertLevel::Off => Self::Off,
        }
    }
}

impl From<loom_core::actions::AlertRules> for AlertRules {
    fn from(r: loom_core::actions::AlertRules) -> Self {
        use loom_core::actions::AlertLevel as L;
        let level = |l| match l {
            L::All => AlertLevel::All,
            L::Mentions => AlertLevel::Mentions,
            L::Off => AlertLevel::Off,
        };
        Self {
            direct: level(r.direct),
            groups: level(r.groups),
            keywords: r.keywords,
        }
    }
}

/// A message to notify about in the open app, from `notifications`.
pub struct InAppNotice {
    pub room_id: String,
    /// Tags the browser notification, so a repeat of the event replaces it.
    pub event_id: String,
    pub preview: PushPreview,
}

#[derive(Clone)]
pub struct PushAgent {
    /// Bounded MSC4564 claim evaluated by the account's contact book.
    pub json: String,
    /// Edits stay silent unless the client confirms a trusted transition.
    pub edit_of: Option<String>,
}

pub enum PushPreview {
    Message {
        room: String,
        sender: String,
        sender_id: String,
        /// `MediaSource` JSON for `media_bytes`.
        sender_avatar: Option<String>,
        room_avatar: Option<String>,
        /// A photo's caption, or "Photo" when it has none.
        body: Option<String>,
        /// A photo's thumbnail as `MediaSource` JSON for `media_bytes`.
        image: Option<String>,
        is_direct: bool,
        ts: u64,
        agent: Option<Box<PushAgent>>,
    },
    Filtered,
    Redacted,
    NotFound,
}
pub enum VerificationAction {
    AcceptRequest,
    Start,
    AcceptSas,
    ConfirmMatch,
    Cancel,
}
/// How `setup_recovery` ended.
pub enum RecoverySetupState {
    Done,
    /// The server wants the account password, or the one given was wrong.
    PasswordNeeded,
    /// The account already has a key backup; its recovery key unlocks it.
    Exists,
    /// The server wants the keys approved on its own `page`, in the browser.
    ApprovalNeeded,
    /// The server approves new keys in some way Loom can't offer.
    Unsupported,
}
pub struct RecoverySetup {
    pub state: RecoverySetupState,
    /// The new recovery key, when done. Shown once, never stored.
    pub recovery_key: Option<String>,
    /// Where to approve the new keys, when the server asks for that.
    pub page: Option<String>,
}
pub struct UserTrust {
    pub verified: bool,
    /// They have cross-signing keys and this device can sign them.
    pub can_verify: bool,
}
pub struct PersonTrust {
    pub user_id: String,
    pub name: Option<String>,
    /// The SDK's `is_verified` for their identity.
    pub verified: bool,
    /// They were verified and their identity has changed since.
    pub changed: bool,
    /// The user's own bridge that runs the room: its bot or a ghost of its
    /// own, not a Matrix account of its own and not another bridge.
    pub on_bridge: bool,
    pub can_verify: bool,
    /// Verified, with a device that identity has not signed. It gets the
    /// room's keys too.
    pub unsigned_devices: bool,
    /// Their master cross-signing key.
    pub identity_key: Option<String>,
}
pub struct RoomTrust {
    /// Everyone else the SDK knows has joined or been invited: the people
    /// this room's keys are sent to.
    pub people: Vec<PersonTrust>,
    /// `people` is all of them; false while members load.
    pub complete: bool,
    /// People the server has in the room whose member events cannot be read,
    /// by the ID the event gives. `complete` is false with any.
    pub unreadable: Vec<String>,
    /// This run's sync is current. When false the rest is what the store
    /// last knew, and only its warnings count.
    pub current: bool,
    /// This account's own identity was replaced after this device verified
    /// it, which makes everyone it had verified read as changed.
    pub own_changed: bool,
    /// One of this account's own devices is not signed by its identity.
    pub own_unsigned_devices: bool,
    pub device_id: Option<String>,
    /// This device's Ed25519 fingerprint.
    pub device_key: Option<String>,
}
pub struct VerificationSnapshot {
    /// The other person's user ID and name; None between own devices.
    pub peer: Option<String>,
    pub peer_name: Option<String>,
    pub state: String,
    pub decimals: Option<Vec<u16>>,
    /// The seven SAS emoji and their spec names, once both sides have keys.
    pub emoji: Vec<String>,
    pub emoji_names: Vec<String>,
}

#[frb(init)]
pub async fn init_app() {
    #[cfg(target_family = "wasm")]
    crate::web_logging::init();
    #[cfg(not(target_family = "wasm"))]
    init_native_logging();
    // After the bridge's own hook, which prints the panic.
    loom_core::faults::report_panics();
}

/// One place in the core that warned, failed or panicked: the module, the
/// source file and the line, and none of the log's text. See
/// `loom_core::faults`.
pub struct CoreFault {
    /// "warning", "error" or "fatal".
    pub level: String,
    pub target: String,
    pub file: String,
    pub line: u32,
}

/// Starts handing the core's faults to `sink`, for error reports the person
/// has turned on (#96). Until this is called nothing is collected.
// Async, like every function here: on the web a plain one runs on FRB's
// thread pool, which panics on a page without cross-origin isolation.
pub async fn core_faults(sink: StreamSink<CoreFault>) {
    loom_core::faults::listen(move |f| {
        sink.add(CoreFault {
            level: f.level.to_owned(),
            target: f.target,
            file: f.file,
            line: f.line,
        })
        .is_ok()
    });
}

/// Stops what `core_faults` started.
pub async fn stop_core_faults() {
    loom_core::faults::stop();
}

#[cfg(not(target_family = "wasm"))]
fn init_native_logging() {
    flutter_rust_bridge::setup_default_user_utils();
    use loom_core::log_text::Fields;
    use tracing_subscriber::{EnvFilter, filter::filter_fn, prelude::*};
    let filter = EnvFilter::new("loom_core=info,warn");
    let noise = filter_fn(|m| !loom_core::log_text::left_out(m));
    #[cfg(target_os = "android")]
    let _ = tracing_subscriber::registry()
        .with(
            paranoid_android::layer("loom")
                .fmt_fields(Fields)
                .with_filter(noise),
        )
        .with(
            loom_core::faults::Faults.with_filter(filter_fn(|m| !loom_core::log_text::left_out(m))),
        )
        .with(loom_core::stale_keys::KeyConflicts)
        .with(filter)
        .try_init();
    #[cfg(not(target_os = "android"))]
    let _ = tracing_subscriber::registry()
        .with(
            tracing_subscriber::fmt::layer()
                .fmt_fields(Fields)
                .with_filter(noise),
        )
        .with(
            loom_core::faults::Faults.with_filter(filter_fn(|m| !loom_core::log_text::left_out(m))),
        )
        .with(loom_core::stale_keys::KeyConflicts)
        .with(filter)
        .try_init();
}
