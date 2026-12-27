//! Messages waiting in the SDK's send queue whose content depends on something
//! that has not happened yet.
//!
//! A reply to a message that is itself still queued (#459) has no event ID to
//! point at. It is queued at once with a stand-in for that ID and parked:
//! marked as wedged, so the queue, which only ever sends its first request,
//! neither sends it nor passes it. Once the original is sent the reply gets
//! the real ID and goes out; if the original is cancelled it goes out as an
//! ordinary message. The stand-in and the mark are stored with the request, so
//! this survives a restart. For a file the stand-in waits in the request that
//! finishes its upload, and the upload is what is parked.
//!
//! A message held up by a lost connection gets the server's time of when it
//! finally went out. When a room's queue stops, everything waiting in it gets
//! the time it was written, in its content (#461), and so does what is still
//! waiting when Loom starts. What sends straight away doesn't carry it.
use std::{
    collections::{HashMap, HashSet},
    sync::{Arc, Mutex},
};

use anyhow::Result;
use matrix_sdk::{
    Client, Room,
    ruma::{
        OwnedEventId, OwnedTransactionId, TransactionId,
        events::{
            AnyMessageLikeEventContent,
            relation::{InReplyTo, Thread},
            room::message::{
                FormattedBody, MessageType, Relation, RoomMessageEventContent,
                RoomMessageEventContentWithoutRelation,
            },
        },
        serde::Raw,
    },
    send_queue::{LocalEchoContent, RoomSendQueueUpdate, SendQueueUpdate},
};
use matrix_sdk_base::store::{
    DependentQueuedRequest, DependentQueuedRequestKind, QueueWedgeError, QueuedRequest,
    QueuedRequestKind, SerializableEventContent,
};
use matrix_sdk_common::sleep::sleep;
use serde_json::Value;
use tokio::sync::broadcast::{Receiver, error::RecvError};
use tracing::warn;

use crate::SdkResult;

/// Stands in for the event ID of an original that is not sent yet, followed
/// by its transaction ID.
const UNSENT: &str = "$loom-unsent-";

/// The wedge error of a parked reply.
const PARKED: &str = "loom: waiting for the original to be sent";

/// When a message that had to wait was written, in milliseconds since the
/// epoch. No proposal defines this yet; the name is from
/// <https://github.com/matrix-org/matrix-spec/issues/2043>.
const WRITTEN: &str = "dev.petalnet.loom.origin_client_ts";

/// When `event` was written, if it says so. The sender's client claims this,
/// so nothing at or after the server's own time for it counts.
pub(crate) fn written<T>(event: &Raw<T>, server_ts: u64) -> Option<u64> {
    // Every event of a timeline comes through here for each snapshot.
    if !event.json().get().contains(WRITTEN) {
        return None;
    }
    let content: Value = event.get_field("content").ok()??;
    content[WRITTEN].as_u64().filter(|ts| *ts < server_ts)
}

/// `content` with the time it was written, or None if it needs none: it has
/// it, or it is not a message of its own.
fn dated(
    content: &SerializableEventContent,
    created_at: u64,
) -> Result<Option<Raw<AnyMessageLikeEventContent>>> {
    let (raw, event_type) = content.raw();
    if !["m.room.message", "org.matrix.msc3381.poll.start"].contains(&event_type) {
        return Ok(None);
    }
    let mut content: Value = serde_json::from_str(raw.json().get())?;
    if content.get(WRITTEN).is_some() || content["m.relates_to"]["rel_type"] == "m.replace" {
        return Ok(None);
    }
    content[WRITTEN] = created_at.into();
    Ok(Some(Raw::new(&content)?.cast_unchecked()))
}

/// The transaction ID of the unsent original `event_id` stands in for.
pub(crate) fn unsent_original(event_id: &str) -> Option<&str> {
    event_id.strip_prefix(UNSENT)
}

/// Whether a send error only says that a reply waits for its original.
pub(crate) fn is_parked(error: &matrix_sdk::Error) -> bool {
    matches!(error, matrix_sdk::Error::SendQueueWedgeError(e) if parked(e))
}

fn parked(error: &QueueWedgeError) -> bool {
    matches!(error, QueueWedgeError::GenericApiError { msg } if msg == PARKED)
}

/// `content` as a reply to the queued message `original`, in the original's
/// thread if it has one. Queue it through [`Outbox::park_replies`].
pub(crate) fn reply_to_unsent(
    content: RoomMessageEventContentWithoutRelation,
    original: &TransactionId,
    thread_root: Option<OwnedEventId>,
) -> Result<RoomMessageEventContent> {
    let id = OwnedEventId::try_from(format!("{UNSENT}{original}"))?;
    Ok(content.with_relation(Some(match thread_root {
        Some(root) => Relation::Thread(Thread::reply(root, id)),
        None => Relation::Reply(matrix_sdk::ruma::events::relation::Reply::new(
            InReplyTo::new(id),
        )),
    })))
}

/// What makes a file a reply to the queued message `original`: extra content
/// for its event. Queue it through [`Outbox::park_replies`].
pub(crate) fn file_reply_to_unsent(
    original: &TransactionId,
    thread_root: Option<OwnedEventId>,
) -> Result<serde_json::Map<String, Value>> {
    let reply = RoomMessageEventContent::text_plain("").into();
    relation_of(reply_to_unsent(reply, original, thread_root)?)
}

/// What puts a new file in a thread: extra content for its event.
pub(crate) fn file_relation(thread: Thread) -> Result<serde_json::Map<String, Value>> {
    let mut file = RoomMessageEventContent::text_plain("");
    file.relates_to = Some(Relation::Thread(thread));
    relation_of(file)
}

/// The content's relation alone.
fn relation_of(content: RoomMessageEventContent) -> Result<serde_json::Map<String, Value>> {
    let relation = serde_json::to_value(content)?["m.relates_to"].take();
    Ok([("m.relates_to".to_owned(), relation)]
        .into_iter()
        .collect())
}

/// The unsent original that a queued message, or the file a queued upload is
/// for, replies to.
fn original_of(
    request: &QueuedRequest,
    dependents: &[DependentQueuedRequest],
) -> Option<OwnedTransactionId> {
    match &request.kind {
        QueuedRequestKind::Event { content, .. } => {
            original_in(&serde_json::from_str(content.raw().0.json().get()).ok()?)
        }
        QueuedRequestKind::MediaUpload { related_to, .. } => {
            let file = dependents
                .iter()
                .find(|d| *d.own_transaction_id == **related_to)?;
            match &file.kind {
                DependentQueuedRequestKind::FinishUpload {
                    extra_content: Some(extra),
                    ..
                } => original_in(&extra.clone().into()),
                _ => None,
            }
        }
        _ => None,
    }
}

fn original_in(content: &Value) -> Option<OwnedTransactionId> {
    unsent_original(content["m.relates_to"]["m.in_reply_to"]["event_id"].as_str()?).map(Into::into)
}

/// Points a parked reply at its sent original, or without one makes it an
/// ordinary message, still in its thread.
fn settle_content(content: &mut Value, original: Option<&OwnedEventId>) {
    let relation = &mut content["m.relates_to"];
    if let Some(id) = original {
        relation["m.in_reply_to"]["event_id"] = id.as_str().into();
    } else if relation["rel_type"] == "m.thread" {
        relation["m.in_reply_to"]["event_id"] = relation["event_id"].clone();
        relation["is_falling_back"] = true.into();
    } else if let Some(content) = content.as_object_mut() {
        content.remove("m.relates_to");
    }
}

#[derive(Default)]
pub(crate) struct Outbox {
    /// Held while a room's queue is paused, and to resume queues, so a queue
    /// stays paused until its new replies are parked.
    gate: tokio::sync::Mutex<()>,
    /// Event IDs of what this run has sent.
    sent: Mutex<HashMap<OwnedTransactionId, OwnedEventId>>,
    /// Originals that parked replies wait for.
    awaited: Mutex<HashSet<OwnedTransactionId>>,
}

impl Outbox {
    /// Resumes the queues a network failure stopped: with `rooms`, every
    /// room's own queue too.
    pub(crate) async fn resume(&self, client: &Client, rooms: bool) {
        let _gate = self.gate.lock().await;
        if !client.send_queue().is_enabled() {
            client.send_queue().set_enabled(true).await;
        }
        if rooms {
            for room in client.joined_rooms() {
                let queue = room.send_queue();
                if !queue.is_enabled() {
                    // The connection can be back before its loss was handled.
                    self.date_waiting(&room).await;
                    queue.set_enabled(true);
                }
            }
        }
    }

    /// Runs `change`, which may queue or edit a reply to an unsent message,
    /// and parks such replies before the room's queue can reach them.
    pub(crate) async fn park_replies<T>(
        &self,
        room: &Room,
        change: impl Future<Output = Result<T>>,
    ) -> Result<T> {
        let (result, orphans) = {
            let _gate = self.gate.lock().await;
            let queue = room.send_queue();
            let running = queue.is_enabled();
            queue.set_enabled(false);
            let waited = dated_requests(room).await?;
            let result = change.await;
            // Editing a message replaces its content, and the time in it.
            if !waited.is_empty() {
                date_requests(room, Some(&waited)).await?;
            }
            // On an error the queue stays paused rather than send a stand-in.
            let orphans = self.park(room).await?;
            if running {
                queue.set_enabled(true);
            }
            (result, orphans)
        };
        self.settle_orphans(room, orphans).await;
        result
    }

    /// Notes when each message a stopped queue holds was written.
    async fn hold(&self, room: &Room) {
        let _gate = self.gate.lock().await;
        // Paused only to park a reply, or running again.
        if !room.send_queue().is_enabled() {
            self.date_waiting(room).await;
        }
    }

    /// Notes when each message an earlier run left was written, in case it
    /// closed before it could. Must run before anything asks for a room's
    /// queue, which starts it: what it sends first would go without.
    pub(crate) async fn date_left(client: &Client) {
        let rooms = match client.state_store().load_rooms_with_unsent_requests().await {
            Ok(rooms) => rooms,
            Err(e) => return warn!("load unsent rooms: {e}"),
        };
        // `recover` finds the parked replies again once Loom runs.
        let outbox = Self::default();
        for room in rooms.iter().filter_map(|id| client.get_room(id)) {
            outbox.date_waiting(&room).await;
        }
    }

    /// The queue must be stopped, so nothing in it is being sent.
    async fn date_waiting(&self, room: &Room) {
        if let Err(e) = date_requests(room, None).await {
            warn!("date messages in {}: {e}", room.room_id());
        }
        // Changing a request also takes the mark off a parked reply.
        if let Err(e) = self.park(room).await {
            warn!("park replies in {}: {e}", room.room_id());
        }
    }

    /// Parks the room's replies that still carry a stand-in, and returns the
    /// originals that are no longer queued. The queue must be paused.
    async fn park(&self, room: &Room) -> Result<Vec<OwnedTransactionId>> {
        let client = room.client();
        let store = client.state_store();
        let requests = store.load_send_queue_requests(room.room_id()).await.sdk()?;
        // A photo's own event waits as a dependent of its upload.
        let dependents = store
            .load_dependent_queued_requests(room.room_id())
            .await
            .sdk()?;
        let mut originals = HashSet::new();
        for request in &requests {
            let Some(original) = original_of(request, &dependents) else {
                continue;
            };
            if !request.error.as_ref().is_some_and(parked) {
                let error = QueueWedgeError::GenericApiError {
                    msg: PARKED.to_owned(),
                };
                store
                    .update_send_queue_request_status(
                        room.room_id(),
                        &request.transaction_id,
                        Some(error),
                    )
                    .await
                    .sdk()?;
            }
            originals.insert(original);
        }
        if originals.is_empty() {
            return Ok(Vec::new());
        }
        self.awaited
            .lock()
            .unwrap()
            .extend(originals.iter().cloned());
        originals.retain(|original| {
            !requests.iter().any(|r| r.transaction_id == *original)
                && !dependents
                    .iter()
                    .any(|d| *d.own_transaction_id == **original)
        });
        Ok(originals.into_iter().collect())
    }

    /// Releases the replies whose original left the queue unnoticed: sent just
    /// before the reply was queued, or before Loom last closed.
    async fn settle_orphans(&self, room: &Room, orphans: Vec<OwnedTransactionId>) {
        if orphans.is_empty() {
            return;
        }
        // The queue drops a sent request a moment before it says so.
        sleep(std::time::Duration::from_secs(1)).await;
        for original in orphans {
            let known = self.sent.lock().unwrap().get(&original).cloned();
            let id = match known {
                Some(id) => Some(id),
                None => synced_id(room, &original).await,
            };
            self.settle(room, &original, id.as_ref()).await;
        }
    }

    /// Releases the replies parked for `original`.
    async fn settle(&self, room: &Room, original: &OwnedTransactionId, id: Option<&OwnedEventId>) {
        let _gate = self.gate.lock().await;
        if !self.awaited.lock().unwrap().remove(original) {
            return;
        }
        if let Err(e) = release(room, original, id).await {
            warn!("release replies to {original}: {e}");
        }
    }

    /// Follows every room's queue for as long as the client lives.
    pub(crate) async fn run(
        self: Arc<Self>,
        client: Client,
        mut updates: Receiver<SendQueueUpdate>,
    ) {
        // After missed updates, look at every queue again.
        while futures_util::join!(self.follow(&client, &mut updates), self.recover(&client)).0 {}
    }

    /// Returns true when it missed updates, false when there are no more.
    async fn follow(&self, client: &Client, updates: &mut Receiver<SendQueueUpdate>) -> bool {
        loop {
            let SendQueueUpdate { room_id, update } = match updates.recv().await {
                Ok(update) => update,
                Err(RecvError::Lagged(_)) => return true,
                Err(RecvError::Closed) => return false,
            };
            let Some(room) = client.get_room(&room_id) else {
                continue;
            };
            let (original, id) = match update {
                RoomSendQueueUpdate::SentEvent {
                    transaction_id,
                    event_id,
                } => {
                    self.sent
                        .lock()
                        .unwrap()
                        .insert(transaction_id.clone(), event_id.clone());
                    (transaction_id, Some(event_id))
                }
                RoomSendQueueUpdate::CancelledLocalEvent { transaction_id } => {
                    (transaction_id, None)
                }
                RoomSendQueueUpdate::SendError {
                    is_recoverable: true,
                    ..
                }
                | RoomSendQueueUpdate::NewLocalEvent(_)
                | RoomSendQueueUpdate::ReplacedLocalEvent { .. } => {
                    self.hold(&room).await;
                    continue;
                }
                _ => continue,
            };
            self.settle(&room, &original, id.as_ref()).await;
        }
    }

    /// Picks up the replies parked in an earlier run.
    async fn recover(&self, client: &Client) {
        let store = client.state_store();
        let rooms = match store.load_rooms_with_unsent_requests().await {
            Ok(rooms) => rooms,
            Err(e) => return warn!("load unsent rooms: {e}"),
        };
        for room in rooms.iter().filter_map(|id| client.get_room(id)) {
            // Asking for a room's queue starts it, so leave the others alone.
            let requests = store.load_send_queue_requests(room.room_id()).await;
            let dependents = store.load_dependent_queued_requests(room.room_id()).await;
            let dependents = dependents.unwrap_or_default();
            let mut requests = requests.iter().flatten();
            if !requests.any(|r| original_of(r, &dependents).is_some()) {
                continue;
            }
            if let Err(e) = self.park_replies(&room, async { Ok(()) }).await {
                warn!("recover replies in {}: {e}", room.room_id());
            }
        }
    }
}

/// The queued messages that say when they were written.
async fn dated_requests(room: &Room) -> Result<HashSet<OwnedTransactionId>> {
    let client = room.client();
    let requests = client
        .state_store()
        .load_send_queue_requests(room.room_id());
    let requests = requests.await.sdk()?.into_iter();
    let dated = requests.filter(|r| {
        r.as_event()
            .is_some_and(|content| content.raw().0.json().get().contains(WRITTEN))
    });
    Ok(dated.map(|r| r.transaction_id).collect())
}

/// Adds the time they were written to the room's queued messages, or to those
/// in `only`.
async fn date_requests(room: &Room, only: Option<&HashSet<OwnedTransactionId>>) -> Result<()> {
    let client = room.client();
    let store = client.state_store();
    for request in store.load_send_queue_requests(room.room_id()).await.sdk()? {
        if only.is_some_and(|only| !only.contains(&request.transaction_id)) {
            continue;
        }
        // Changing a request the server refused would send it again.
        if request.error.as_ref().is_some_and(|e| !parked(e)) {
            continue;
        }
        let mut kind = request.kind;
        if let QueuedRequestKind::Event { content, .. } = &mut kind
            && let Some(dated) = dated(content, request.created_at.0.into())?
        {
            let event_type = content.raw().1.to_owned();
            *content = SerializableEventContent::from_raw(dated, event_type);
            store
                .update_send_queue_request(room.room_id(), &request.transaction_id, kind)
                .await
                .sdk()?;
        }
    }
    if only.is_some() {
        return Ok(());
    }
    // A photo's message waits for its upload.
    let dependents = store.load_dependent_queued_requests(room.room_id()).await;
    for request in dependents.sdk()? {
        let mut kind = request.kind;
        if let DependentQueuedRequestKind::FinishUpload { extra_content, .. } = &mut kind {
            let extra = extra_content.get_or_insert_default();
            if !extra.contains_key(WRITTEN) {
                let created_at = u64::from(request.created_at.0);
                extra.insert(WRITTEN.to_owned(), created_at.into());
                store
                    .update_dependent_queued_request(
                        room.room_id(),
                        &request.own_transaction_id,
                        kind,
                    )
                    .await
                    .sdk()?;
            }
        }
    }
    Ok(())
}

async fn release(room: &Room, original: &TransactionId, id: Option<&OwnedEventId>) -> Result<()> {
    let client = room.client();
    let store = client.state_store();
    let dependents = store.load_dependent_queued_requests(room.room_id()).await;
    let dependents = dependents.sdk()?;
    let (echoes, _) = room.send_queue().subscribe().await.sdk()?;
    for echo in echoes {
        let LocalEchoContent::Event {
            serialized_event,
            send_handle,
            ..
        } = echo.content
        else {
            continue;
        };
        let (raw, event_type) = serialized_event.raw();
        let mut content: Value = serde_json::from_str(raw.json().get())?;
        if original_in(&content).as_deref() != Some(original) {
            continue;
        }
        let file = dependents
            .iter()
            .find(|d| *d.own_transaction_id == *echo.transaction_id);
        if let Some(file) = file {
            let mut kind = file.kind.clone();
            let DependentQueuedRequestKind::FinishUpload {
                local_echo,
                extra_content: Some(extra),
                ..
            } = &mut kind
            else {
                continue;
            };
            let mut settled = Value::from(std::mem::take(extra));
            settle_content(&mut settled, id);
            if let Value::Object(settled) = settled {
                *extra = settled;
            }
            let (caption, formatted) = caption_in(&local_echo.msgtype);
            let mentions = local_echo.mentions.clone();
            store
                .update_dependent_queued_request(room.room_id(), &file.own_transaction_id, kind)
                .await
                .sdk()?;
            // The caption stays as it is; this shows the timeline the rest.
            send_handle
                .edit_media_caption(caption, formatted, mentions)
                .await
                .sdk()?;
            send_handle.unwedge().await.sdk()?;
            continue;
        }
        settle_content(&mut content, id);
        // Replacing the content also takes the mark off and wakes the queue.
        send_handle
            .edit_raw(Raw::new(&content)?.cast_unchecked(), event_type.to_owned())
            .await
            .sdk()?;
    }
    Ok(())
}

fn caption_in(file: &MessageType) -> (Option<String>, Option<FormattedBody>) {
    let (caption, formatted) = match file {
        MessageType::Image(m) => (m.caption(), m.formatted_caption()),
        MessageType::Video(m) => (m.caption(), m.formatted_caption()),
        MessageType::Audio(m) => (m.caption(), m.formatted_caption()),
        MessageType::File(m) => (m.caption(), m.formatted_caption()),
        _ => (None, None),
    };
    (caption.map(ToOwned::to_owned), formatted.cloned())
}

/// The event ID the server gave a transaction of this device, if the event
/// has come back in a sync.
async fn synced_id(room: &Room, transaction: &TransactionId) -> Option<OwnedEventId> {
    let client = room.client();
    let (cache, _drop) = client.event_cache()?.room(room.room_id()).await.ok()?;
    let events = cache.events().await.ok()?;
    events.iter().rev().find_map(|event| {
        let unsigned: Value = event.raw().get_field("unsigned").ok()??;
        (unsigned["transaction_id"].as_str()? == transaction.as_str())
            .then(|| event.event_id())
            .flatten()
            .map(|id| id.to_owned())
    })
}

#[cfg(all(test, not(target_family = "wasm")))]
mod tests {
    use std::{
        sync::atomic::{AtomicBool, Ordering},
        time::Duration,
    };

    use matrix_sdk::{ruma::RoomId, test_utils::mocks::MatrixMockServer};
    use serde_json::json;
    use wiremock::{
        Mock, Request, ResponseTemplate,
        matchers::{method, path_regex},
    };

    use super::*;
    use crate::{ChatView, LoomClient, TimelineEntry, actions::ItemAction};

    const ROOM: &str = "!outbox:loom.test";

    /// A homeserver that can go away, and records what it accepts, in order.
    /// It never sends anything back in a sync.
    struct Homeserver {
        server: MatrixMockServer,
        online: Arc<AtomicBool>,
        /// Whether it turns down a message that says "refused".
        refuse: Arc<AtomicBool>,
        /// The request path, which ends in the transaction ID, and content.
        sent: Arc<Mutex<Vec<(String, Value)>>>,
        store: std::path::PathBuf,
    }

    impl Homeserver {
        /// Starts offline.
        async fn new() -> Self {
            let server = MatrixMockServer::new().await;
            let online = Arc::new(AtomicBool::new(false));
            let refuse = Arc::new(AtomicBool::new(true));
            let sent = Arc::new(Mutex::new(Vec::<(String, Value)>::new()));
            server.mock_room_state_encryption().plain().mount().await;
            let up = online.clone();
            Mock::given(method("GET"))
                .and(path_regex(r"/media/config$"))
                .respond_with(move |_: &Request| {
                    if up.load(Ordering::SeqCst) {
                        ResponseTemplate::new(200)
                            .set_body_json(json!({"m.upload.size": 1_000_000}))
                    } else {
                        ResponseTemplate::new(503)
                    }
                })
                .mount(server.server())
                .await;
            let (up, refusing, log) = (online.clone(), refuse.clone(), sent.clone());
            Mock::given(method("PUT"))
                .and(path_regex(r"/rooms/.*/send/"))
                .respond_with(move |request: &Request| {
                    if !up.load(Ordering::SeqCst) {
                        return ResponseTemplate::new(503);
                    }
                    let content: Value = request.body_json().unwrap();
                    if content["body"] == "refused" && refusing.load(Ordering::SeqCst) {
                        return ResponseTemplate::new(403)
                            .set_body_json(json!({"errcode": "M_FORBIDDEN", "error": "no"}));
                    }
                    let mut log = log.lock().unwrap();
                    // A transaction repeated is the same event.
                    let transaction = request.url.path().to_owned();
                    let at = log.iter().position(|(t, _)| *t == transaction);
                    let at = at.unwrap_or_else(|| {
                        log.push((transaction, content));
                        log.len() - 1
                    });
                    ResponseTemplate::new(200)
                        .set_body_json(json!({"event_id": format!("$sent{}", at + 1)}))
                })
                .mount(server.server())
                .await;
            let up = online.clone();
            Mock::given(method("POST"))
                .and(path_regex(r"/media/v3/upload"))
                .respond_with(move |_: &Request| {
                    if up.load(Ordering::SeqCst) {
                        ResponseTemplate::new(200).set_body_json(json!({
                            "content_uri": format!("mxc://loom.test/{}", TransactionId::new())
                        }))
                    } else {
                        ResponseTemplate::new(503)
                    }
                })
                .mount(server.server())
                .await;
            let store = std::env::temp_dir().join(format!("loom-outbox-{}", TransactionId::new()));
            Self {
                server,
                online,
                refuse,
                sent,
                store,
            }
        }

        /// Loom as it starts, with what earlier runs left on the device.
        async fn open(&self) -> LoomClient {
            let client = self
                .server
                .client_builder()
                .on_builder(|b| b.sqlite_store(self.store.join("store"), None))
                .build()
                .await;
            let room = <&RoomId>::try_from(ROOM).unwrap();
            if client.get_room(room).is_none() {
                let _sync = self
                    .server
                    .mock_sync()
                    .respond_with_code_and_json(
                        200,
                        json!({"next_batch": "s1", "rooms": {"join": {ROOM: {"timeline": {
                            "events": [{
                                "type": "m.room.message", "sender": "@bob:loom.test",
                                "event_id": "$hello", "origin_server_ts": 100,
                                "content": {"msgtype": "m.text", "body": "hello"}
                            }]
                        }}}}}),
                    )
                    .mount_as_scoped()
                    .await;
                client.sync_once(Default::default()).await.unwrap();
            }
            Outbox::date_left(&client).await;
            LoomClient::new(client, self.store.clone())
        }

        async fn reopen(&self, loom: LoomClient) -> LoomClient {
            self.close(loom).await;
            self.open().await
        }

        /// Loom as the app starts it for an account that is signed in.
        async fn restore(&self) -> LoomClient {
            self.server.mock_versions().ok().mount().await;
            let record = json!({
                "homeserver": self.server.uri(), "user_id": "@example:localhost",
                "device_id": "MYD3V1C31D", "access_token": "1234", "store": "store",
            });
            LoomClient::restore(&self.store, &record.to_string())
                .await
                .unwrap()
        }

        async fn close(&self, loom: LoomClient) {
            // A request still being retried would outlive the client.
            let queue = loom.room(ROOM).unwrap().send_queue();
            while queue.is_enabled() {
                sleep(Duration::from_millis(50)).await;
            }
            loom.stop().await;
            drop(loom);
        }

        async fn reconnect(&self, loom: &LoomClient) {
            self.online.store(true, Ordering::SeqCst);
            loom.outbox.resume(&loom.client, true).await;
        }

        async fn accepted(&self, count: usize) -> Vec<Value> {
            for _ in 0..200 {
                if self.sent.lock().unwrap().len() >= count {
                    break;
                }
                sleep(Duration::from_millis(50)).await;
            }
            // Anything sent twice or late shows up too.
            sleep(Duration::from_millis(300)).await;
            let sent = self.sent.lock().unwrap();
            sent.iter().map(|(_, content)| content.clone()).collect()
        }
    }

    impl Drop for Homeserver {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.store);
        }
    }

    /// The timeline once it is `ready` and has settled, or as it stands after
    /// ten seconds, for the caller to fail on.
    async fn entries(
        loom: &LoomClient,
        ready: impl Fn(&[TimelineEntry]) -> bool,
    ) -> Vec<TimelineEntry> {
        let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
        loom.subscribe_timeline(ROOM, move |entries| {
            let _ = tx.send(entries);
        })
        .await
        .unwrap();
        // The first snapshot can predate the last change.
        let mut last = Vec::new();
        let _ = tokio::time::timeout(Duration::from_secs(10), async {
            while let Some(entries) = rx.recv().await {
                last = entries;
                if ready(&last) {
                    break;
                }
            }
        })
        .await;
        sleep(Duration::from_millis(200)).await;
        while let Ok(entries) = rx.try_recv() {
            last = entries;
        }
        last
    }

    async fn entry(loom: &LoomClient, body: &str) -> TimelineEntry {
        let entries = entries(loom, |all| all.iter().any(|e| e.body == body)).await;
        let found = entries.iter().find(|e| e.body == body);
        found
            .unwrap_or_else(|| panic!("no {body}: {entries:#?}"))
            .clone()
    }

    /// The room's messages after the one it starts with.
    async fn listed(loom: &LoomClient, count: usize) -> Vec<String> {
        let entries = entries(loom, |all| all.len() > count).await;
        entries.into_iter().skip(1).map(|e| e.body).collect()
    }

    async fn act(loom: &LoomClient, body: &str, action: ItemAction) {
        let id = entry(loom, body).await.id;
        loom.item_action(ROOM, &id, action).await.unwrap();
    }

    fn bodies(sent: &[Value]) -> Vec<&str> {
        sent.iter().map(|c| c["body"].as_str().unwrap()).collect()
    }

    fn original(content: &Value) -> Option<&str> {
        content["m.relates_to"]["m.in_reply_to"]["event_id"].as_str()
    }

    /// Sends a photo with a caption, as a reply to the message `to`.
    async fn answer_with_photo(loom: &LoomClient, caption: &str, to: &str, thumbnail: bool) {
        let thumbnail = thumbnail.then(|| crate::MediaThumbnail {
            bytes: vec![1; 40],
            mimetype: "image/jpeg".into(),
            width: 32,
            height: 18,
        });
        loom.send_media(
            ROOM,
            vec![1; 100],
            "p.jpg",
            "image/jpeg",
            Some(caption.into()),
            None,
            None,
            None,
            None,
            thumbnail,
            Some(to.into()),
        )
        .await
        .unwrap();
    }

    /// What goes out for "/me " (#260), as a message and as a reply, and that
    /// rewording an action keeps it one.
    #[tokio::test]
    async fn an_action_goes_out_as_an_emote_and_stays_one_when_edited() {
        let home = Homeserver::new().await;
        let loom = home.open().await;
        home.online.store(true, Ordering::SeqCst);
        loom.send_text(ROOM, "/me waves").await.unwrap();
        loom.send_text(ROOM, "say /me waves").await.unwrap();
        home.accepted(2).await;
        act(&loom, "say /me waves", ItemAction::Reply("/me nods".into())).await;
        home.accepted(3).await;
        let all = entries(&loom, |all| all.iter().any(|e| e.kind == "emote")).await;
        let action = all.iter().find(|e| e.kind == "emote").unwrap();
        assert!(action.body.ends_with("waves"), "{action:?}");
        let edit = ItemAction::Edit("waves twice".into());
        loom.item_action(ROOM, &action.id, edit).await.unwrap();
        let sent = home.accepted(4).await;
        let kinds: Vec<_> = sent[..3]
            .iter()
            .map(|c| (c["msgtype"].as_str().unwrap(), c["body"].as_str().unwrap()))
            .collect();
        assert_eq!(
            kinds,
            [
                ("m.emote", "waves"),
                ("m.text", "say /me waves"),
                ("m.emote", "nods")
            ]
        );
        assert_eq!(original(&sent[2]), Some("$sent2"));
        let edited = &sent[3]["m.new_content"];
        assert_eq!(
            (&edited["msgtype"], &edited["body"]),
            (&json!("m.emote"), &json!("waves twice"))
        );
        loom.stop().await;
    }

    #[tokio::test]
    async fn photos_wait_for_the_unsent_messages_they_answer() {
        let home = Homeserver::new().await;
        let loom = home.open().await;
        loom.send_text(ROOM, "one").await.unwrap();
        answer_with_photo(&loom, "two", &entry(&loom, "one").await.id, true).await;
        // One answers a photo that still has to upload.
        answer_with_photo(&loom, "three", &entry(&loom, "two").await.id, false).await;
        answer_with_photo(&loom, "four", "$hello", false).await;
        loom.send_text(ROOM, "five").await.unwrap();
        // Editing the caption keeps it waiting, and a reply.
        act(&loom, "two", ItemAction::Edit("two **!**".into())).await;

        let check = |reply: &TimelineEntry| {
            assert_eq!(reply.delivery.as_deref(), Some("sending"));
            let quote = reply.reply.as_ref().unwrap();
            assert_eq!(quote.body.as_deref(), Some("one"));
        };
        check(&entry(&loom, "two **!**").await);
        let loom = home.reopen(loom).await;
        check(&entry(&loom, "two **!**").await);

        home.reconnect(&loom).await;
        let sent = home.accepted(5).await;
        assert_eq!(bodies(&sent), ["one", "two **!**", "three", "four", "five"]);
        assert_eq!(
            sent.iter().map(original).collect::<Vec<_>>(),
            [None, Some("$sent1"), Some("$sent2"), Some("$hello"), None]
        );
        for photo in &sent[1..4] {
            assert_eq!(photo["msgtype"], "m.image");
            assert!(
                photo["url"]
                    .as_str()
                    .unwrap()
                    .starts_with("mxc://loom.test/")
            );
        }
        assert_eq!(sent[1]["formatted_body"], "two <strong>!</strong>");
        assert!(sent[1]["info"]["thumbnail_url"].is_string());
        let quote = entry(&loom, "three").await.reply.unwrap();
        assert_eq!(quote.event_id, "$sent2");
        loom.stop().await;
    }

    #[tokio::test]
    async fn a_photo_outlives_the_unsent_message_it_answers() {
        let home = Homeserver::new().await;
        let loom = home.open().await;
        loom.send_text(ROOM, "refused").await.unwrap();
        answer_with_photo(&loom, "kept", &entry(&loom, "refused").await.id, false).await;
        answer_with_photo(&loom, "dropped", &entry(&loom, "kept").await.id, true).await;
        home.reconnect(&loom).await;
        assert!(home.accepted(1).await.is_empty());
        act(&loom, "dropped", ItemAction::Redact { reason: None }).await;
        act(&loom, "refused", ItemAction::Redact { reason: None }).await;
        let sent = home.accepted(1).await;
        assert_eq!(bodies(&sent), ["kept"]);
        assert!(sent[0].get("m.relates_to").is_none());
        loom.stop().await;
    }

    /// An edit of a photo changes its caption, sent or still waiting.
    #[tokio::test]
    async fn editing_a_photo_changes_its_caption_and_keeps_the_photo() {
        let home = Homeserver::new().await;
        let loom = home.open().await;
        let photo = async |name: &str, caption: Option<&str>| {
            loom.send_media(
                ROOM,
                vec![1; 100],
                name,
                "image/jpeg",
                caption.map(ToOwned::to_owned),
                None,
                None,
                None,
                None,
                None,
                None,
            )
            .await
            .unwrap();
        };
        home.online.store(true, Ordering::SeqCst);
        photo("sent.jpg", None).await;
        let sent = home.accepted(1).await[0].clone();
        act(&loom, "sent.jpg", ItemAction::Edit("**sunset**".into())).await;
        let edit = home.accepted(2).await[1]["m.new_content"].clone();
        assert_eq!(edit["msgtype"], "m.image");
        assert_eq!(edit["url"], sent["url"]);
        assert_eq!(edit["filename"], "sent.jpg");
        assert_eq!(edit["body"], "**sunset**");
        assert_eq!(edit["formatted_body"], "<strong>sunset</strong>");

        home.online.store(false, Ordering::SeqCst);
        photo("waiting.jpg", None).await;
        act(&loom, "waiting.jpg", ItemAction::Edit("sunrise".into())).await;
        home.reconnect(&loom).await;
        let late = home.accepted(3).await[2].clone();
        assert_eq!(late["msgtype"], "m.image");
        assert_eq!(late["filename"], "waiting.jpg");
        assert_eq!(late["body"], "sunrise");

        // A caption mentions people as a message does.
        photo(
            "ann.jpg",
            Some("[Ann](https://matrix.to/#/@ann:loom.test) look"),
        )
        .await;
        let mention = home.accepted(4).await[3].clone();
        assert_eq!(mention["msgtype"], "m.image");
        assert_eq!(mention["body"], "Ann look");
        assert_eq!(mention["m.mentions"]["user_ids"], json!(["@ann:loom.test"]));
    }

    #[tokio::test]
    async fn replies_to_unsent_messages_wait_for_them_across_a_restart() {
        let home = Homeserver::new().await;
        let loom = home.open().await;
        loom.send_text(ROOM, "one").await.unwrap();
        act(&loom, "one", ItemAction::Reply("two".into())).await;
        act(&loom, "two", ItemAction::Reply("three".into())).await;
        loom.send_text(ROOM, "four").await.unwrap();
        // Editing a waiting reply keeps it waiting, and a reply.
        act(&loom, "two", ItemAction::Edit("two!".into())).await;

        let check = |reply: &TimelineEntry| {
            assert_eq!(reply.delivery.as_deref(), Some("sending"));
            let quote = reply.reply.as_ref().unwrap();
            assert_eq!(quote.body.as_deref(), Some("one"));
        };
        check(&entry(&loom, "two!").await);
        let loom = home.reopen(loom).await;
        check(&entry(&loom, "two!").await);

        home.reconnect(&loom).await;
        let sent = home.accepted(4).await;
        assert_eq!(bodies(&sent), ["one", "two!", "three", "four"]);
        assert_eq!(
            sent.iter().map(original).collect::<Vec<_>>(),
            [None, Some("$sent1"), Some("$sent2"), None]
        );
        loom.stop().await;
    }

    /// Everything that can wait in the queue goes out as it was written (#460),
    /// and Loom lists it that way before, while and after it does.
    #[tokio::test]
    async fn a_long_offline_run_keeps_its_order() {
        let home = Homeserver::new().await;
        let mut loom = home.open().await;
        let mut written: Vec<String> = Vec::new();
        for n in 0..24 {
            let body = format!("m{n:02}");
            match n {
                0 | 5 | 11 | 17 => {
                    let thumbnail = (n == 11).then(|| crate::MediaThumbnail {
                        bytes: vec![1; 40],
                        mimetype: "image/jpeg".into(),
                        width: 32,
                        height: 18,
                    });
                    let name = body.as_str();
                    let photo = vec![n as u8; 100];
                    loom.send_media(
                        ROOM,
                        photo,
                        name,
                        "image/jpeg",
                        None,
                        None,
                        None,
                        None,
                        None,
                        thumbnail,
                        None,
                    )
                    .await
                    .unwrap();
                }
                7 | 18 => {
                    let original = written.last().cloned().unwrap();
                    act(&loom, &original, ItemAction::Reply(body.clone())).await;
                }
                9 => {
                    loom.send_text(ROOM, "refused").await.unwrap();
                    sleep(Duration::from_millis(2)).await;
                    written.push("refused".into());
                    loom.send_text(ROOM, &body).await.unwrap();
                }
                _ => loom.send_text(ROOM, &body).await.unwrap(),
            }
            written.push(body);
            // Loom tells them apart by when they were written.
            sleep(Duration::from_millis(2)).await;
            if n == 14 {
                loom = home.reopen(loom).await;
            }
        }
        assert_eq!(listed(&loom, written.len()).await, written);
        home.reconnect(&loom).await;
        let before = written.iter().position(|b| b == "refused").unwrap();
        home.accepted(before).await;
        assert_eq!(listed(&loom, written.len()).await, written);
        home.refuse.store(false, Ordering::SeqCst);
        act(&loom, "refused", ItemAction::Retry).await;
        let sent = home.accepted(written.len()).await;
        assert_eq!(bodies(&sent), written);
        assert_eq!(listed(&loom, written.len()).await, written);
        loom.stop().await;
    }

    /// Only what had to wait says when it was written (#461).
    #[tokio::test]
    async fn messages_held_offline_keep_when_they_were_written() {
        let home = Homeserver::new().await;
        let loom = home.open().await;
        home.online.store(true, Ordering::SeqCst);
        loom.send_text(ROOM, "online").await.unwrap();
        home.accepted(1).await;

        // The first is already on its way out when the connection fails.
        home.online.store(false, Ordering::SeqCst);
        loom.send_text(ROOM, "dropped").await.unwrap();
        loom.send_text(ROOM, "typo").await.unwrap();
        let photo = vec![1; 100];
        loom.send_media(
            ROOM,
            photo,
            "photo",
            "image/jpeg",
            None,
            None,
            None,
            None,
            None,
            None,
            None,
        )
        .await
        .unwrap();
        act(&loom, "typo", ItemAction::Reply("reply".into())).await;
        act(&loom, "online", ItemAction::Edit("online!".into())).await;
        let loom = home.reopen(loom).await;
        act(&loom, "typo", ItemAction::Edit("fixed".into())).await;
        let waiting = ["dropped", "fixed", "photo", "reply"];
        let mut written = Vec::new();
        for body in waiting {
            written.push(entry(&loom, body).await.ts);
        }

        home.reconnect(&loom).await;
        home.accepted(6).await;
        loom.send_text(ROOM, "after").await.unwrap();
        let sent = home.accepted(7).await;
        let dates: Vec<_> = sent
            .iter()
            .map(|c| {
                (
                    c["body"].as_str().unwrap(),
                    c.get(WRITTEN).map(|t| t.as_u64().unwrap()),
                )
            })
            .collect();
        let mut expected = vec![("online", None)];
        expected.extend(waiting.into_iter().zip(written.iter().copied().map(Some)));
        expected.extend([("* online!", None), ("after", None)]);
        assert_eq!(dates, expected);
        assert_eq!(original(&sent[4]), Some("$sent3"));

        // Everyone, this device included, reads it back from the event.
        for (body, written) in waiting.into_iter().zip(written) {
            let entry = entry(&loom, body).await;
            assert_eq!(entry.written, Some(written));
            assert!(entry.ts > written);
        }
        assert_eq!(entry(&loom, "after").await.written, None);
        loom.stop().await;
    }

    /// A poll waits its turn and is dated like any other message (#237).
    #[tokio::test]
    async fn a_poll_held_offline_keeps_its_place_and_when_it_was_written() {
        let home = Homeserver::new().await;
        let loom = home.open().await;
        loom.send_text(ROOM, "before").await.unwrap();
        let answers = ["Noodles", "Soup"].map(String::from);
        let poll = loom.send_poll(ROOM, "Lunch?", &answers, 1, true);
        poll.await.unwrap();
        loom.send_text(ROOM, "after").await.unwrap();
        let held = entry(&loom, "Lunch?").await;
        assert_eq!(held.kind, "poll");
        let loom = home.reopen(loom).await;
        home.reconnect(&loom).await;
        let sent = home.accepted(3).await;
        assert_eq!(
            (&sent[0]["body"], &sent[2]["body"]),
            (&json!("before"), &json!("after"))
        );
        let question = &sent[1]["org.matrix.msc3381.poll.start"]["question"];
        assert_eq!(question["org.matrix.msc1767.text"], "Lunch?");
        assert_eq!(sent[1][WRITTEN], held.ts);
        loom.stop().await;
    }

    /// Loom can close before it has noted when the messages were written.
    #[tokio::test]
    async fn messages_loom_closed_on_keep_when_they_were_written() {
        let home = Homeserver::new().await;
        let loom = home.open().await;
        // From here on nothing notes the times, however long it takes.
        loom.stop().await;
        loom.send_text(ROOM, "text").await.unwrap();
        answer_with_photo(&loom, "photo", "$hello", false).await;
        act(&loom, "text", ItemAction::Reply("reply".into())).await;
        let waiting = ["text", "photo", "reply"];
        let mut written = Vec::new();
        for body in waiting {
            written.push(entry(&loom, body).await.ts);
        }
        home.close(loom).await;
        let loom = home.restore().await;

        // The connection is back before Loom, so no queue stops again.
        home.online.store(true, Ordering::SeqCst);
        // Opening the chat starts its queue.
        listed(&loom, waiting.len()).await;
        let sent = home.accepted(waiting.len()).await;
        assert_eq!(bodies(&sent), waiting);
        let dates: Vec<_> = sent.iter().map(|c| c[WRITTEN].as_u64()).collect();
        let written: Vec<_> = written.into_iter().map(Some).collect();
        assert_eq!(dates, written);
        assert_eq!(original(&sent[2]), Some("$sent1"));
        loom.stop().await;
    }

    #[test]
    fn a_written_time_the_server_contradicts_is_ignored() {
        let read = |ts: Value| {
            let event = json!({"content": {"body": "hi", WRITTEN: ts}});
            written(
                &Raw::<Value>::from_json(serde_json::value::to_raw_value(&event).unwrap()),
                1000,
            )
        };
        assert_eq!(read(json!(999)), Some(999));
        for bad in [
            json!(1000),
            json!(1001),
            json!(-5),
            json!(9.5),
            json!("999"),
            json!(null),
        ] {
            assert_eq!(read(bad.clone()), None, "{bad}");
        }
        // A body that only mentions the field.
        let event = json!({"content": {"body": WRITTEN}});
        let raw = Raw::<Value>::from_json(serde_json::value::to_raw_value(&event).unwrap());
        assert_eq!(written(&raw, 1000), None);
    }

    #[tokio::test]
    async fn a_reply_outlives_an_original_that_failed() {
        let home = Homeserver::new().await;
        let loom = home.open().await;
        loom.send_text(ROOM, "refused").await.unwrap();
        act(&loom, "refused", ItemAction::Reply("reply".into())).await;
        home.reconnect(&loom).await;
        assert!(home.accepted(1).await.is_empty());
        assert_eq!(
            entry(&loom, "refused").await.delivery.as_deref(),
            Some("failed")
        );
        act(&loom, "refused", ItemAction::Redact { reason: None }).await;
        let sent = home.accepted(1).await;
        assert_eq!(bodies(&sent), ["reply"]);
        assert!(sent[0].get("m.relates_to").is_none());
        loom.stop().await;
    }

    #[tokio::test]
    async fn a_reply_finds_an_original_sent_while_it_was_written() {
        let home = Homeserver::new().await;
        let loom = home.open().await;
        loom.send_text(ROOM, "one").await.unwrap();
        let item = entry(&loom, "one").await.id;
        let queue = loom.room(ROOM).unwrap().send_queue();
        let (echoes, _) = queue.subscribe().await.unwrap();
        let original_id = echoes[0].transaction_id.clone();
        home.reconnect(&loom).await;
        home.accepted(1).await;
        let reply =
            reply_to_unsent(crate::text_message("two", false, false), &original_id, None).unwrap();
        let room = loom.room(ROOM).unwrap();
        let send = async { queue.send(reply.into()).await.sdk() };
        loom.outbox.park_replies(&room, send).await.unwrap();
        home.accepted(2).await;
        // The composer still holds the original as it was when queued.
        let reply = ItemAction::Reply("three".into());
        loom.item_action(ROOM, &item, reply).await.unwrap();
        let sent = home.accepted(3).await;
        assert_eq!(bodies(&sent), ["one", "two", "three"]);
        assert_eq!(original(&sent[1]), Some("$sent1"));
        assert_eq!(original(&sent[2]), Some("$sent1"));
        loom.stop().await;
    }

    /// Everything written offline in the thread of `$hello` is sent there
    /// (#236), after a restart too.
    #[tokio::test]
    async fn what_waits_in_a_thread_is_sent_in_it() {
        let thread = ChatView {
            room: ROOM,
            thread: Some("$hello"),
        };
        /// The ID of a message in the thread, once it is there.
        async fn item(loom: &LoomClient, thread: ChatView<'_>, body: &str) -> String {
            let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
            loom.subscribe_timeline_until(thread, Default::default(), move |entries| {
                tx.send(entries).is_ok()
            })
            .await
            .unwrap();
            let find = async {
                loop {
                    let entries = rx.recv().await.unwrap();
                    if let Some(e) = entries.iter().find(|e| e.body == body) {
                        assert_eq!(e.thread_root.as_deref(), Some("$hello"));
                        return e.id.clone();
                    }
                }
            };
            let found = tokio::time::timeout(Duration::from_secs(10), find).await;
            found.unwrap_or_else(|_| panic!("no {body} in the thread"))
        }
        let home = Homeserver::new().await;
        let loom = home.open().await;
        let act = async |loom: &LoomClient, body: &str, action| {
            let id = item(loom, thread, body).await;
            loom.item_action(thread, &id, action).await.unwrap();
        };
        // The first is already on its way out, too late to change.
        loom.send_text(thread, "zero").await.unwrap();
        loom.send_text(thread, "typo").await.unwrap();
        act(&loom, "typo", ItemAction::Edit("one".into())).await;
        act(&loom, "one", ItemAction::Reply("two".into())).await;
        let to = item(&loom, thread, "one").await;
        loom.send_media(
            thread,
            vec![1; 100],
            "p.jpg",
            "image/jpeg",
            Some("three".into()),
            None,
            None,
            None,
            None,
            None,
            Some(to),
        )
        .await
        .unwrap();
        loom.send_text(thread, "never mind").await.unwrap();
        act(&loom, "never mind", ItemAction::Redact { reason: None }).await;
        loom.send_text(thread, "refused").await.unwrap();

        let loom = home.reopen(loom).await;
        act(&loom, "two", ItemAction::Edit("two!".into())).await;
        home.reconnect(&loom).await;
        let sent = home.accepted(4).await;
        assert_eq!(bodies(&sent), ["zero", "one", "two!", "three"]);
        let answered = [None, None, Some("$sent2"), Some("$sent2")];
        for (content, original_id) in sent.iter().zip(answered) {
            let relation = &content["m.relates_to"];
            assert_eq!(relation["rel_type"], "m.thread", "{content}");
            assert_eq!(relation["event_id"], "$hello", "{content}");
            let answers = original_id.is_some();
            assert_ne!(relation["is_falling_back"], answers, "{content}");
            if answers {
                assert_eq!(original(content), original_id);
            }
        }
        // One that failed is tried again, still in the thread.
        home.refuse.store(false, Ordering::SeqCst);
        act(&loom, "refused", ItemAction::Retry).await;
        let sent = home.accepted(5).await;
        assert_eq!(bodies(&sent)[4], "refused");
        assert_eq!(sent[4]["m.relates_to"]["event_id"], "$hello");
        loom.stop().await;
    }

    #[test]
    fn a_reply_in_a_thread_stays_there_without_its_original() {
        let root = OwnedEventId::try_from("$root").unwrap();
        let reply = reply_to_unsent(
            crate::text_message("hi", false, false),
            "txn".into(),
            Some(root.clone()),
        )
        .unwrap();
        let mut content = serde_json::to_value(reply).unwrap();
        assert_eq!(original_in(&content).unwrap(), "txn");
        settle_content(&mut content, None);
        assert_eq!(
            content["m.relates_to"],
            json!({
                "rel_type": "m.thread", "event_id": "$root", "is_falling_back": true,
                "m.in_reply_to": {"event_id": "$root"}
            })
        );
    }
}
