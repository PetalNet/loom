//! Threads (#236): a chat's roots with what their threads hold, one thread
//! as a view of its own, and what is sent and read there. How it is meant to
//! look and behave is in `docs/threads.md`.
//!
//! A room keeps one timeline, with every reply of its threads in it, and
//! [`fold`] leaves the replies out of what the chat is given. The SDK can
//! build a timeline without them, but then the newest event it knows is not
//! the room's, its receipts are for the main chat alone, and a room whose
//! newest event is a reply in a thread could never be marked read.
//!
//! A thread's own timeline can miss replies: the SDK gives it what a sync
//! brings, and not what the room loads to close the gap after one that left
//! some out. So a thread is shown with the replies its room's timeline has
//! ([`complete`]), and nothing the chat leaves out is missing there.

use std::{
    collections::{HashMap, HashSet},
    sync::{
        Arc, Mutex,
        atomic::{AtomicU64, Ordering},
    },
};

use anyhow::{Context, Result, ensure};
use eyeball_im::{Vector, VectorDiff};
use matrix_sdk::{
    Client, Room,
    deserialized_responses::TimelineEvent,
    event_cache::{EventCacheError, RoomEventCacheUpdate},
    ruma::{
        EventId, OwnedEventId, RoomId,
        api::client::receipt::create_receipt::v3::ReceiptType,
        events::{receipt::ReceiptThread, relation::Thread},
    },
};
use matrix_sdk_ui::timeline::{
    EventTimelineItem, Timeline, TimelineBuilder, TimelineDetails, TimelineEventItemId,
    TimelineFocus, TimelineItem,
};
use serde_json::Value;
use tokio::sync::broadcast::error::RecvError;
use tracing::warn;

use crate::{
    Hidden, LoomClient, Muted, ReadMark, ReadReceipt, SdkResult, TimelineEntry, Typer,
    polls::Polls, quote_text, sender_name, shown_localpart,
};

/// Where messages are shown, sent and acted on: a room's chat, or one thread
/// in it. A room ID alone is its chat.
#[derive(Clone, Copy, Debug)]
pub struct ChatView<'a> {
    pub room: &'a str,
    /// The event ID of the thread's root. A reply in a thread stands for the
    /// thread it is in: threads do not nest.
    pub thread: Option<&'a str>,
}

impl<'a> From<&'a str> for ChatView<'a> {
    fn from(room: &'a str) -> Self {
        Self { room, thread: None }
    }
}

impl<'a> From<&'a String> for ChatView<'a> {
    fn from(room: &'a String) -> Self {
        room.as_str().into()
    }
}

/// What a message's thread holds, for the summary under it in the chat.
#[derive(Clone, Debug, PartialEq)]
pub struct ThreadSummary {
    /// The replies, with those still being sent.
    pub count: u32,
    /// The first people who replied, at most [`FACES`] of them.
    pub people: Vec<Typer>,
    /// None while this device has not got it.
    pub latest: Option<ThreadReply>,
}

/// The newest reply in a thread.
#[derive(Clone, Debug, PartialEq)]
pub struct ThreadReply {
    /// None while it is being sent.
    pub event_id: Option<String>,
    pub sender: String,
    pub sender_name: Option<String>,
    /// As the inbox would put it: "Photo" for a photo.
    pub body: String,
    pub ts: u64,
}

/// What chats have shown of threads since Loom started, which the SDK does
/// not keep.
#[derive(Default)]
pub(crate) struct Seen {
    /// The root of each reply. Deleting one also takes the thread out of it.
    roots: HashMap<String, String>,
    /// By root, the most replies the server counted, and the latest of them.
    /// The SDK replaces its number with that of the replies it has as soon
    /// as it gets a new one.
    counts: HashMap<String, (u32, Option<Latest>)>,
}

/// The event ID of a reply, if it is sent, and when it was.
type Latest = (Option<String>, u64);

/// How a chat's entries are folded.
pub(crate) struct Folding {
    /// Whether the replies are left out.
    hide: bool,
    /// How far those who replied in threads have read, by their receipts for
    /// the chat, and when.
    read_to: HashMap<String, (String, Option<u64>)>,
}

/// How many of the people who replied a summary names.
const FACES: usize = 3;

/// The replies a thread loads as it is opened.
const FIRST_PAGE: u16 = 30;

/// The most pages one request for older replies loads. The SDK keeps a gap
/// before each reply that came by itself, and the page that closes one can
/// bring nothing new.
const PAGES: usize = 10;

/// Numbers the thread timelines of this run. Items are numbered from zero in
/// every timeline, so without this an ID from one could name another message
/// in the next.
static BUILT: AtomicU64 = AtomicU64::new(0);

/// What the item IDs of thread timelines start with; a room's are numbers.
const OWN: &str = "thread";

/// `builder`, for the thread of `root`.
pub(crate) fn focused(builder: TimelineBuilder, root: OwnedEventId) -> TimelineBuilder {
    let built = BUILT.fetch_add(1, Ordering::Relaxed);
    builder
        .with_focus(TimelineFocus::Thread { thread_id: root })
        .with_internal_id_prefix(format!("{OWN}{built}-"))
}

fn relation(
    event: &matrix_sdk::ruma::serde::Raw<matrix_sdk::ruma::events::AnySyncTimelineEvent>,
) -> Value {
    let content = event.get_field::<Value>("content").ok().flatten();
    content.map_or(Value::Null, |mut c| c["m.relates_to"].take())
}

/// The root of the thread `event` is in.
pub(crate) fn root_in(event: &TimelineEvent) -> Option<OwnedEventId> {
    root_of_relation(&relation(event.raw()))
}

/// The event that this one is an edit of.
pub(crate) fn edited_by(event: &TimelineEvent) -> Option<OwnedEventId> {
    let relation = relation(event.raw());
    (relation["rel_type"] == "m.replace")
        .then(|| relation["event_id"].as_str()?.try_into().ok())
        .flatten()
}

fn root_of_relation(relation: &Value) -> Option<OwnedEventId> {
    (relation["rel_type"] == "m.thread")
        .then(|| relation["event_id"].as_str()?.try_into().ok())
        .flatten()
}

/// The root of the thread the event is in, or the event itself when it is in
/// none. None when this device does not have the event.
pub(crate) async fn root_of(room: &Room, id: &EventId) -> Option<OwnedEventId> {
    let client = room.client();
    let (cache, _keep) = client.event_cache()?.room(room.room_id()).await.ok()?;
    let event = cache.find_event(id).await.ok()??;
    Some(root_in(&event).unwrap_or_else(|| id.to_owned()))
}

/// `events`, which are the room's as its event cache holds them, after the
/// older ones that only the cache of the thread has. What a bridge said, how
/// a poll went and who reacted is read from these.
pub(crate) async fn with_thread(
    client: &Client,
    room: &RoomId,
    thread: Option<&EventId>,
    mut events: Vec<TimelineEvent>,
) -> Vec<TimelineEvent> {
    let Some((caches, root)) = client.event_cache().zip(thread) else {
        return events;
    };
    let replies = async {
        let (cache, _keep) = caches.thread(room, root).await?;
        cache.subscribe().await
    };
    let (mut older, _updates) = match replies.await {
        Ok(replies) => replies,
        Err(e) => {
            warn!("events of a thread: {e}");
            return events;
        }
    };
    let known: HashSet<_> = events.iter().filter_map(|e| e.event_id()).collect();
    older.retain(|e| e.event_id().is_some_and(|id| !known.contains(id)));
    older.append(&mut events);
    older
}

/// The root of the thread a timeline item is in. The SDK reads it only of the
/// types it draws, so that of an `m.poll.*` poll is read from its event.
pub(crate) fn root_of_item(event: &EventTimelineItem) -> Option<OwnedEventId> {
    let content = event.content();
    content.thread_root().or_else(|| {
        if !unread_poll(event) {
            return None;
        }
        root_of_relation(&relation(event.original_json()?))
    })
}

/// Whether this is a poll of the `m.poll.*` types, which the SDK only names.
fn unread_poll(event: &EventTimelineItem) -> bool {
    event.content().as_poll().is_none() && crate::is_poll(event.content())
}

/// Whether `event` is `root` or a reply in its thread.
fn belongs(event: &EventTimelineItem, root: &EventId) -> bool {
    event.event_id() == Some(root) || root_of_item(event).as_deref() == Some(root)
}

/// Whether `chat`, the timeline of the room, goes back to the root of a
/// thread. Then nothing of the thread is missing: a room's timeline has no
/// gaps, and replies are newer than the root. The thread's own timeline does
/// not tell, as it can have the root and a gap after it.
pub(crate) async fn has_root(chat: &Timeline, root: &EventId) -> bool {
    let items = chat.items().await;
    let mut events = items.iter().filter_map(|i| i.as_event());
    events.any(|e| e.event_id() == Some(root))
}

/// The newest reply somebody else sent, in the items of a thread's own
/// timeline. The SDK stores what is sent from here without the gap before it.
pub(crate) fn newest_received(items: &Vector<Arc<TimelineItem>>) -> Option<OwnedEventId> {
    let mut events = items.iter().rev().filter_map(|i| i.as_event());
    let newest = events.find(|e| e.is_remote_event() && !e.is_own())?;
    newest.event_id().map(ToOwned::to_owned)
}

/// Whether a sync left out some of the room: the SDK then starts its timeline
/// anew. Missed updates may have said so.
pub(crate) fn left_some_out(update: &Result<RoomEventCacheUpdate, RecvError>) -> bool {
    match update {
        Ok(RoomEventCacheUpdate::UpdateTimelineEvents(new)) => {
            new.diffs.iter().any(|d| matches!(d, VectorDiff::Clear))
        }
        Ok(_) | Err(RecvError::Closed) => false,
        Err(RecvError::Lagged(_)) => true,
    }
}

/// The items of the thread of `root`: `own`, which its timeline has, with
/// those only the timeline of the room (`chat`) has where they belong.
pub(crate) fn complete(
    own: Vector<Arc<TimelineItem>>,
    chat: &Vector<Arc<TimelineItem>>,
    root: &EventId,
) -> Vector<Arc<TimelineItem>> {
    // The same message can be sent in one timeline and still on its way in
    // the other.
    let ids = |e: &EventTimelineItem| {
        let sent = e.event_id().map(ToString::to_string);
        let local = e.transaction_id().map(ToString::to_string);
        sent.into_iter().chain(local)
    };
    let mut known = HashMap::new();
    // What is not sent yet stays last.
    let mut next = 0;
    for (at, e) in own.iter().enumerate() {
        let Some(e) = e.as_event() else { continue };
        known.extend(ids(e).map(|id| (id, at)));
        if e.event_id().is_some() {
            next = at + 1;
        }
    }
    let mut all = own;
    for item in chat.iter().rev() {
        let Some(e) = item.as_event() else { continue };
        if e.event_id().is_none() || !belongs(e, root) {
            continue;
        }
        // Each goes before the next newer one, so what is still to come
        // stands where it stood.
        match ids(e).find_map(|id| known.get(&id)) {
            Some(at) => next = next.min(*at),
            None => all.insert(next, item.clone()),
        }
    }
    all
}

/// What a view shows of `own`, its timeline's items. A thread has the room's
/// timeline and its root in `chat`.
pub(crate) async fn shown_items(
    own: &Vector<Arc<TimelineItem>>,
    chat: Option<&(Arc<Timeline>, OwnedEventId)>,
) -> Vector<Arc<TimelineItem>> {
    match chat {
        Some((chat, root)) => complete(own.clone(), &chat.items().await, root),
        None => own.clone(),
    }
}

/// Those of a thread's items that only the room's timeline has.
pub(crate) fn from_chat(items: &Vector<Arc<TimelineItem>>) -> Vector<Arc<TimelineItem>> {
    let own = |i: &&Arc<TimelineItem>| i.unique_id().0.starts_with(OWN);
    items.iter().filter(|i| !own(i)).cloned().collect()
}

/// Loads `count` older replies of a thread into its timeline, or as many as
/// [`PAGES`] bring; returns true once it goes back to its root.
async fn more(room: &Room, root: &EventId, count: u16) -> Result<bool, EventCacheError> {
    let client = room.client();
    let Some(caches) = client.event_cache() else {
        return Ok(false);
    };
    let (cache, _keep) = caches.thread(room.room_id(), root).await?;
    let mut got = 0;
    for _ in 0..PAGES {
        let page = match cache.pagination().run_backwards_once(count).await {
            Ok(page) => page,
            // What did come is shown.
            Err(e) if got > 0 => {
                warn!("more replies in {root}: {e}");
                break;
            }
            Err(e) => return Err(e),
        };
        // The SDK also says so of the oldest page it has stored.
        if page.reached_start {
            let (events, _updates) = cache.subscribe().await?;
            if events.first().and_then(|e| e.event_id()) == Some(root) {
                return Ok(true);
            }
        }
        let replies = page.events.iter().filter_map(root_in);
        got += replies.filter(|of| of == root).count();
        if got >= count.into() {
            break;
        }
    }
    Ok(false)
}

/// Loads the newest replies of a thread that is being opened, or those that a
/// sync left out of an open one. Without a connection it tries again after
/// each sync that ends well, which `sync` tells.
pub(crate) async fn first_page(
    tl: Arc<Timeline>,
    root: OwnedEventId,
    mut sync: tokio::sync::watch::Receiver<String>,
) {
    while let Err(e) = more(tl.room(), &root, FIRST_PAGE).await {
        warn!("replies in {root}: {e}");
        loop {
            if sync.changed().await.is_err() {
                return;
            }
            if *sync.borrow_and_update() == "synced" {
                break;
            }
        }
    }
}

/// The relation of a new message in the thread. It names the newest message
/// there for apps without threads, which show it as a reply to that one. The
/// SDK can work this out too, but it asks the server for that message, so
/// nothing could be written offline.
pub(crate) fn new_reply(items: &Vector<Arc<TimelineItem>>, root: OwnedEventId) -> Thread {
    let newest = items
        .iter()
        .rev()
        .filter_map(|i| i.as_event())
        .find_map(|e| e.event_id().map(ToOwned::to_owned));
    let newest = newest.unwrap_or_else(|| root.clone());
    Thread::plain(root, newest)
}

/// The thread under `ev` as the server counts it.
pub(crate) fn declared(ev: &EventTimelineItem, polls: &Polls) -> Option<ThreadSummary> {
    let summary = ev.content().thread_summary()?;
    let id = match &summary.latest_event {
        TimelineDetails::Ready(e) => match &e.identifier {
            TimelineEventItemId::EventId(id) => Some(id.as_ref()),
            TimelineEventItemId::TransactionId(_) => None,
        },
        _ => None,
    };
    let latest = match &summary.latest_event {
        TimelineDetails::Ready(e) => Some(ThreadReply {
            event_id: id.map(ToString::to_string),
            sender: e.sender.to_string(),
            sender_name: sender_name(&e.sender_profile, &e.sender),
            body: quote_text(&e.content, id, polls),
            ts: e.timestamp.0.into(),
        }),
        _ => None,
    };
    Some(ThreadSummary {
        count: summary.num_replies,
        people: Vec::new(),
        latest,
    })
}

/// What was deleted since `root` was sent.
fn deleted_since(root: &str, events: &[TimelineEvent]) -> HashSet<String> {
    let deleted = |e: &TimelineEvent| {
        let kind = e.raw().get_field::<&str>("type").ok().flatten();
        if kind != Some("m.room.redaction") {
            return None;
        }
        // Where the target is depends on the room's version.
        let target = e.raw().get_field::<String>("redacts").ok().flatten();
        target.or_else(|| {
            let content = e.raw().get_field::<Value>("content").ok().flatten()?;
            Some(content["redacts"].as_str()?.to_owned())
        })
    };
    let since = events
        .iter()
        .rev()
        .take_while(|e| e.event_id().is_none_or(|id| id != root));
    since.filter_map(deleted).collect()
}

/// Whether a thread can be opened from this entry of the chat. A reply is in
/// a thread itself, and they do not nest; room changes are not always shown.
fn leads(e: &TimelineEntry) -> bool {
    e.thread_root.is_none() && !e.kind.starts_with("state")
}

/// A chat's entries with each thread's summary on its root and, if they are
/// to be hidden, without the replies. `entries` are those of `items` the chat
/// may show. `folding` is None inside a thread, which is all replies and has
/// no summary.
///
/// A reply is newer than its root and history loads from the newest back, so
/// a chat that holds a root mostly holds its replies, and those it shows are
/// what is counted. The server's number (`declared`) adds the ones that are
/// not here. It can be from before a message was deleted.
///
/// A reply stays in the chat until its root is shown there: nothing else
/// would lead to it. The sender alone says what the root is, so it can be an
/// event that is never shown, or none at all.
pub(crate) fn fold(
    mut entries: Vec<TimelineEntry>,
    items: &Vector<Arc<TimelineItem>>,
    events: &[TimelineEvent],
    polls: &Polls,
    (hidden, muted): (&Hidden, &Muted),
    seen: &Mutex<Seen>,
    folding: Option<&Folding>,
) -> Vec<TimelineEntry> {
    let Some(folding) = folding else {
        let falls_back = |id: &Option<String>| {
            let mut events = events.iter().rev();
            let event = events.find(|e| e.event_id().map(|id| id.as_str()) == id.as_deref());
            event.is_some_and(|e| relation(e.raw())["is_falling_back"] == true)
        };
        for e in &mut entries {
            e.thread = None;
            // The room's timeline takes what a reply names for apps without
            // threads for a quote.
            if e.reply.is_some() && falls_back(&e.event_id) {
                (e.reply, e.reply_to) = (None, None);
            }
        }
        return entries;
    };
    let mut seen = seen.lock().unwrap();
    let Seen { roots, counts } = &mut *seen;
    for e in &mut entries {
        match (&e.event_id, &e.thread_root) {
            (Some(id), Some(root)) => {
                roots.insert(id.clone(), root.clone());
            }
            (Some(id), None) if e.kind == "redacted" => {
                e.thread_root = roots.get(id).cloned();
            }
            _ => {}
        }
    }
    // By root: where each reply the server has stands and when it was sent,
    // and those shown, oldest first.
    let mut threads = HashMap::<String, (Vec<(usize, u64)>, Vec<usize>)>::new();
    let mut sent_at = HashMap::<&str, (usize, u64)>::new();
    for (at, item) in items.iter().enumerate() {
        let Some(ev) = item.as_event() else { continue };
        let Some(id) = ev.event_id() else { continue };
        let sent = (at, ev.timestamp().0.into());
        sent_at.insert(id.as_str(), sent);
        let root = root_of_item(ev).map(|r| r.to_string());
        if let Some(root) = root.or_else(|| roots.get(id.as_str()).cloned()) {
            threads.entry(root).or_default().0.push(sent);
        }
    }
    for (at, e) in entries.iter().enumerate() {
        if let Some(root) = &e.thread_root
            && e.kind != "redacted"
        {
            threads.entry(root.clone()).or_default().1.push(at);
        }
    }
    for at in 0..entries.len() {
        let mut declared = entries[at].thread.take();
        let Some(id) = entries[at]
            .event_id
            .as_ref()
            .filter(|_| leads(&entries[at]))
        else {
            continue;
        };
        if let Some(d) = &declared {
            let most = counts.entry(id.clone()).or_default();
            if d.count >= most.0 {
                let latest = d.latest.as_ref().map(|l| (l.event_id.clone(), l.ts));
                *most = (d.count, latest);
            }
        }
        let (held, shown) = threads.remove(id).unwrap_or_default();
        let (all, latest) = counts.get(id).cloned().unwrap_or_default();
        // The server counts up to its latest reply, in the room's order:
        // servers' clocks differ. Without that reply there is only its time,
        // and without either no telling.
        let last = latest
            .as_ref()
            .and_then(|(id, _)| sent_at.get(id.as_deref()?));
        // The SDK counts a poll it cannot read, and does not take it for the
        // latest reply.
        let polls_after = |last: usize| {
            let after = held.iter().map(|(at, _)| *at).filter(|at| *at > last);
            let unread = |at: &usize| items[*at].as_event().is_some_and(unread_poll);
            after.take_while(unread).last().unwrap_or(last)
        };
        let last = last.map(|(at, _)| polls_after(*at));
        let covered = |(at, ts): &(usize, u64)| match (last, &latest) {
            (Some(last), _) => *at <= last,
            (None, Some((_, last))) => ts <= last,
            (None, None) => true,
        };
        let held = held.iter().filter(|sent| covered(sent)).count() as u32;
        let mut more = all.saturating_sub(held);
        if more > 0 {
            let start = sent_at.get(id.as_str()).map_or(0, |(at, _)| *at);
            let deleted = deleted_since(id, events);
            // Any of these may be one of those that are not here.
            let unknown = deleted.iter().filter(|of| {
                let sent = sent_at.get(of.as_str());
                !roots.contains_key(*of) && sent.is_none_or(|sent| sent.0 >= start && covered(sent))
            });
            more = more.saturating_sub(unknown.count() as u32);
            let latest = declared.as_mut().map(|d| &mut d.latest);
            if let Some(latest) = latest {
                latest.take_if(|l| l.event_id.as_ref().is_some_and(|id| deleted.contains(id)));
            }
        }
        // The server can say any number.
        let count = more.saturating_add(shown.len() as u32);
        if count == 0 {
            continue;
        }
        let mut people = Vec::<Typer>::new();
        for e in shown.iter().map(|&at| &entries[at]) {
            if people.len() < FACES && people.iter().all(|p| p.user_id != e.sender) {
                people.push(Typer {
                    user_id: e.sender.clone(),
                    name: (e.sender_name.clone()).unwrap_or_else(|| shown_localpart(&e.sender)),
                    avatar: e.sender_avatar.clone(),
                });
            }
        }
        let latest = match shown.last().map(|&at| &entries[at]) {
            Some(e) => {
                let item = items.iter().rev().find(|i| i.unique_id().0 == e.id);
                let item = item.and_then(|i| i.as_event());
                Some(ThreadReply {
                    event_id: e.event_id.clone(),
                    sender: e.sender.clone(),
                    sender_name: e.sender_name.clone(),
                    body: item.map_or_else(
                        || e.body.clone(),
                        |i| quote_text(i.content(), i.event_id(), polls),
                    ),
                    ts: e.ts,
                })
            }
            None => declared.and_then(|d| d.latest).filter(|l| {
                !muted.contains(&l.sender)
                    && l.event_id.as_ref().is_none_or(|id| !hidden.contains(id))
            }),
        };
        entries[at].thread = Some(ThreadSummary {
            count,
            people,
            latest,
        });
    }
    if folding.hide {
        without_replies(entries, events, &folding.read_to)
    } else {
        entries
    }
}

/// `entries` without the replies whose root is one of them. Who read a reply
/// has read what is above it too, and shows there. Its sender may have
/// opened the thread alone: they stay where they were before they replied.
fn without_replies(
    entries: Vec<TimelineEntry>,
    events: &[TimelineEvent],
    read_to: &HashMap<String, (String, Option<u64>)>,
) -> Vec<TimelineEntry> {
    let roots: HashSet<_> = entries
        .iter()
        .filter(|e| leads(e))
        .filter_map(|e| e.event_id.clone())
        .collect();
    let order: HashMap<_, _> = events
        .iter()
        .enumerate()
        .filter_map(|(at, e)| Some((e.event_id()?.as_str(), at)))
        .collect();
    let mut chat = Vec::<TimelineEntry>::with_capacity(entries.len());
    for mut e in entries {
        if e.thread_root.as_ref().is_none_or(|r| !roots.contains(r)) {
            chat.push(e);
            continue;
        }
        let replied = e.read_by.contains(&e.sender);
        e.read_by.retain(|who| *who != e.sender);
        e.read_receipts.retain(|r| r.user_id != e.sender);
        if let Some(above) = chat.last_mut() {
            above.read_by.extend(e.read_by);
            above.read_receipts.extend(e.read_receipts);
        }
        if !replied {
            continue;
        }
        let receipt = read_to.get(&e.sender);
        let read = receipt.and_then(|(id, ts)| Some((*order.get(id.as_str())?, *ts)));
        for row in chat.iter_mut().rev() {
            let at = row.event_id.as_ref().and_then(|id| order.get(id.as_str()));
            let ts = match (at, read) {
                (Some(at), Some((read, ts))) if *at <= read => ts,
                _ if row.sender == e.sender => Some(row.ts),
                _ => continue,
            };
            row.read_by.push(e.sender.clone());
            row.read_receipts.push(ReadReceipt {
                user_id: e.sender,
                ts,
            });
            break;
        }
    }
    chat
}

impl LoomClient {
    /// Leaves the replies in threads out of the chats they are in, or puts
    /// them back; open chats follow at once. Off until this is called, as an
    /// app that cannot open a thread could not show them at all. A chat whose
    /// network does not carry threads keeps them either way.
    pub fn set_thread_replies_hidden(&self, hidden: bool) {
        self.thread_replies_hidden.send_if_modified(|was| {
            let changed = *was != hidden;
            *was = hidden;
            changed
        });
    }

    /// The root of the view's thread, if it is one.
    pub(crate) async fn thread_root(&self, view: ChatView<'_>) -> Result<Option<OwnedEventId>> {
        let Some(thread) = view.thread else {
            return Ok(None);
        };
        let id = EventId::parse(thread).context("a thread starts at a sent message")?;
        let room = self.room(view.room)?;
        Ok(Some(root_of(&room, &id).await.unwrap_or(id)))
    }

    /// What the view shows, oldest first: of the chat, or of the thread of
    /// `root`.
    pub(crate) async fn items_in(
        &self,
        room_id: &str,
        root: Option<&OwnedEventId>,
    ) -> Result<Vector<Arc<TimelineItem>>> {
        let tl = self.timeline_at(room_id, root.cloned()).await?;
        let own = tl.items().await;
        let Some(root) = root else { return Ok(own) };
        let chat = self.timeline(room_id).await?.items().await;
        Ok(complete(own, &chat, root))
    }

    /// The item of this ID in a snapshot of the view, and the timeline that
    /// has it: for a reply its thread lacks, the room's.
    pub(crate) async fn item_in(
        &self,
        room_id: &str,
        root: Option<&OwnedEventId>,
        item_id: &str,
    ) -> Result<(Arc<Timeline>, EventTimelineItem)> {
        let find = |items: Vector<Arc<TimelineItem>>| {
            let item = items.iter().find(|i| i.unique_id().0 == item_id);
            item.and_then(|i| i.as_event()).cloned()
        };
        let tl = self.timeline_at(room_id, root.cloned()).await?;
        if let Some(item) = find(tl.items().await) {
            return Ok((tl, item));
        }
        if let Some(root) = root {
            let chat = self.timeline(room_id).await?;
            if let Some(item) = find(chat.items().await).filter(|e| belongs(e, root)) {
                return Ok((chat, item));
            }
        }
        anyhow::bail!("item no longer in this timeline")
    }

    /// Back-paginates; returns true when the start of the room, or of the
    /// thread, is reached.
    pub async fn paginate_back(&self, view: impl Into<ChatView<'_>>, count: u16) -> Result<bool> {
        let view = view.into();
        let root = self.thread_root(view).await?;
        // Holding it keeps what is loaded from being let go at once.
        let tl = self.timeline_at(view.room, root.clone()).await?;
        let Some(root) = root else {
            return tl.paginate_backwards(count).await.sdk();
        };
        let chat = self.timeline(view.room).await?;
        if has_root(&chat, &root).await {
            return Ok(true);
        }
        more(tl.room(), &root, count).await.sdk()
    }

    /// Marks a thread read up to `up_to`, or to its newest message, with a
    /// receipt for this thread alone: the chat's own receipt and its marker
    /// stay where they are. The chat counts a thread's replies as unread
    /// until [`mark_read`](Self::mark_read) covers them.
    ///
    /// The app calls this as it opens a thread, before any reply may be here,
    /// so it loads them if there are none. `Nothing` is a message nobody
    /// answered; without a connection it is `Unreachable`.
    pub async fn mark_thread_read(
        &self,
        room_id: &str,
        thread: &str,
        private: bool,
        up_to: Option<&str>,
    ) -> Result<ReadMark> {
        let view = ChatView {
            room: room_id,
            thread: Some(thread),
        };
        let root = self.thread_root(view).await?.context("no thread")?;
        let tl = self.timeline_at(room_id, Some(root.clone())).await?;
        let target = match up_to {
            Some(id) => Some(OwnedEventId::try_from(id)?),
            None => match newest_in(tl.room(), &root).await? {
                None => {
                    match more(tl.room(), &root, FIRST_PAGE).await {
                        Err(EventCacheError::PaginationError(e))
                            if crate::actions::is_unreachable(&e) =>
                        {
                            return Ok(ReadMark::Unreachable);
                        }
                        loaded => loaded.sdk()?,
                    };
                    newest_in(tl.room(), &root).await?
                }
                newest => newest,
            },
        };
        // The root is a message of the chat, read there.
        let Some(target) = target.filter(|id| *id != root) else {
            return Ok(ReadMark::Nothing);
        };
        let kind = if private {
            ReceiptType::ReadPrivate
        } else {
            ReceiptType::Read
        };
        // For a reply of ours the timeline would send the receipt on whatever
        // someone else did last before it, which can be a deletion.
        let event = tl.item_by_event_id(&target).await;
        let sent = if event.is_none_or(|e| e.is_own()) {
            let thread = ReceiptThread::Thread(root);
            tl.room().send_single_receipt(kind, thread, target).await
        } else {
            tl.send_single_receipt(kind, target).await.map(|_| ())
        };
        crate::actions::read_mark(sent)
    }

    /// The root of the thread a message is in, for an app about to open one the
    /// chat leaves out. None for a message in no thread, and on a network
    /// without threads, whose replies are all in the chat. A message this
    /// device lacks is asked for from the server.
    pub async fn thread_of(&self, room_id: &str, event_id: &str) -> Result<Option<String>> {
        let room = self.room(room_id)?;
        let id = EventId::parse(event_id)?;
        if !crate::features(&room).await.threads {
            return Ok(None);
        }
        let root = match root_of(&room, &id).await {
            Some(root) => Some(root),
            None => root_in(&room.load_or_fetch_event(&id, None).await.sdk()?),
        };
        Ok(root.filter(|root| *root != id).map(|root| root.to_string()))
    }

    /// The view's events that this device holds, oldest first.
    pub(crate) async fn held_events(&self, view: ChatView<'_>) -> Result<Vec<TimelineEvent>> {
        let root = self.thread_root(view).await?;
        let room = self.room(view.room)?;
        let caches = self.client.event_cache().context("event cache")?;
        let (cache, _keep) = caches.room(room.room_id()).await.sdk()?;
        let events = cache.events().await.sdk()?;
        Ok(with_thread(&self.client, room.room_id(), root.as_deref(), events).await)
    }

    /// The timeline a reply to a sent message goes out from: `tl`, or for a
    /// message in a thread its thread's, whichever view it is answered in.
    /// From the chat the SDK would send it as only the next message there,
    /// and not say what it answers.
    pub(crate) async fn replies_to(
        &self,
        room_id: &str,
        original: &EventId,
        tl: Arc<Timeline>,
    ) -> Result<Arc<Timeline>> {
        match root_of(&self.room(room_id)?, original).await {
            Some(root) if root != original => self.timeline_at(room_id, Some(root)).await,
            _ => Ok(tl),
        }
    }

    /// Fails for a message known to be in another thread, or in none: an
    /// answer to it would leave this one.
    pub(crate) async fn ensure_in_thread(
        &self,
        room_id: &str,
        root: &EventId,
        id: &EventId,
    ) -> Result<()> {
        let of = root_of(&self.room(room_id)?, id).await;
        ensure!(
            of.is_none_or(|of| of == root),
            "the message is not in this thread"
        );
        Ok(())
    }
}

/// The newest reply in the thread of `root` that this device has. The thread's
/// cache also has what was deleted there and the deletions themselves, and
/// reactions to the root and edits of it. A server counts none of those as in
/// the thread and refuses its receipt on them.
async fn newest_in(room: &Room, root: &EventId) -> Result<Option<OwnedEventId>> {
    let client = room.client();
    let caches = client.event_cache().context("event cache")?;
    let (cache, _keep) = caches.thread(room.room_id(), root).await.sdk()?;
    let (own, _updates) = cache.subscribe().await.sdk()?;
    let (cache, _keep) = caches.room(room.room_id()).await.sdk()?;
    let events = cache.events().await.sdk()?;
    let has = |id: &EventId| own.iter().any(|e| e.event_id() == Some(id));
    let newest = |events: &[TimelineEvent]| {
        let mut events = events.iter().rev();
        let reply = events.find(|e| root_in(e).as_deref() == Some(root))?;
        reply.event_id().map(ToOwned::to_owned)
    };
    // The room has no gap after a reply it has, so its newest is the newest.
    let reply = newest(&events).filter(|id| !has(id));
    Ok(reply.or_else(|| newest(&own)))
}

/// How the room's chat is folded. Its replies stay where the network has no
/// threads (#402).
pub(crate) async fn folding(
    room: &Room,
    hidden: &tokio::sync::watch::Sender<bool>,
    items: &Vector<Arc<TimelineItem>>,
) -> Folding {
    let hidden = *hidden.borrow();
    let hide = hidden && crate::features(room).await.threads;
    let mut read_to = HashMap::new();
    let replies = items.iter().filter_map(|i| i.as_event());
    let replies = replies.filter(|e| hide && root_of_item(e).is_some());
    let senders: HashSet<_> = replies.map(|e| e.sender()).collect();
    for who in senders {
        let threads = [ReceiptThread::Unthreaded, ReceiptThread::Main];
        if let Some(read) = crate::latest_receipt(room, who, threads).await {
            read_to.insert(who.to_string(), read);
        }
    }
    Folding { hide, read_to }
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use matrix_sdk::test_utils::mocks::{MatrixMockServer, RoomRelationsResponseTemplate};
    use serde_json::json;
    use wiremock::{
        Mock, Request, ResponseTemplate,
        matchers::{method, path_regex},
    };

    use super::*;
    use crate::{SubscriptionStop, actions::ItemAction};

    const ROOM: &str = "!threads:loom.test";
    const ME: &str = "@example:localhost";
    const BOB: &str = "@bob:loom.test";
    const CARA: &str = "@cara:loom.test";
    const THREAD: ChatView<'static> = ChatView {
        room: ROOM,
        thread: Some("$root"),
    };

    /// A message as the server sends it.
    fn message(id: &str, sender: &str, ts: u64, body: &str, relation: Value) -> Value {
        let mut content = json!({"msgtype": "m.text", "body": body});
        if !relation.is_null() {
            content["m.relates_to"] = relation;
        }
        json!({
            "type": "m.room.message", "event_id": id, "sender": sender,
            "origin_server_ts": ts, "content": content
        })
    }

    /// The relation of a plain reply in the thread of `$root`.
    fn in_thread() -> Value {
        json!({
            "rel_type": "m.thread", "event_id": "$root", "is_falling_back": true,
            "m.in_reply_to": {"event_id": "$root"}
        })
    }

    fn redaction(id: &str, of: &str) -> Value {
        json!({
            "type": "m.room.redaction", "event_id": id, "sender": BOB, "redacts": of,
            "origin_server_ts": 900, "content": {"redacts": of}
        })
    }

    struct Home {
        server: MatrixMockServer,
        client: Client,
        loom: LoomClient,
        /// The path and body of everything sent.
        sent: Arc<Mutex<Vec<(String, Value)>>>,
    }

    impl Home {
        async fn new() -> Self {
            let server = MatrixMockServer::new().await;
            server.mock_room_state_encryption().plain().mount().await;
            let sent = Arc::new(Mutex::new(Vec::<(String, Value)>::new()));
            let log = sent.clone();
            Mock::given(method("PUT"))
                .and(path_regex(r"/rooms/.*/(send|redact)/"))
                .respond_with(move |request: &Request| {
                    let mut log = log.lock().unwrap();
                    log.push((
                        request.url.path().to_owned(),
                        request.body_json().unwrap_or_default(),
                    ));
                    ResponseTemplate::new(200)
                        .set_body_json(json!({"event_id": format!("$sent{}", log.len())}))
                })
                .mount(server.server())
                .await;
            let log = sent.clone();
            Mock::given(method("POST"))
                .and(path_regex(r"/(receipt/|read_markers$)"))
                .respond_with(move |request: &Request| {
                    log.lock().unwrap().push((
                        request.url.path().to_owned(),
                        request.body_json().unwrap_or_default(),
                    ));
                    ResponseTemplate::new(200).set_body_json(json!({}))
                })
                .mount(server.server())
                .await;
            Mock::given(method("GET"))
                .and(path_regex(r"/media/config$"))
                .respond_with(
                    ResponseTemplate::new(200).set_body_json(json!({"m.upload.size": 1_000_000})),
                )
                .mount(server.server())
                .await;
            Mock::given(method("POST"))
                .and(path_regex(r"/media/v3/upload"))
                .respond_with(
                    ResponseTemplate::new(200)
                        .set_body_json(json!({"content_uri": "mxc://loom.test/file"})),
                )
                .mount(server.server())
                .await;
            let client = server.client_builder().build().await;
            let loom = LoomClient::new(client.clone(), std::env::temp_dir());
            Self {
                server,
                client,
                loom,
                sent,
            }
        }

        /// A chat with an ordinary message, `$root` and two replies in its
        /// thread.
        async fn with_thread() -> Self {
            let home = Self::new().await;
            home.receive(vec![
                message("$hello", BOB, 100, "hello", Value::Null),
                message("$root", BOB, 200, "lunch?", Value::Null),
                message("$one", CARA, 300, "yes", in_thread()),
                message("$two", BOB, 400, "noon then", in_thread()),
            ])
            .await;
            home
        }

        async fn sync(&self, room: Value) {
            let next = format!("s{}", BUILT.fetch_add(1, Ordering::Relaxed));
            let _sync = self
                .server
                .mock_sync()
                .respond_with_code_and_json(
                    200,
                    json!({"next_batch": next, "rooms": {"join": {ROOM: room}}}),
                )
                .mount_as_scoped()
                .await;
            self.client.sync_once(Default::default()).await.unwrap();
        }

        async fn receive(&self, events: Vec<Value>) {
            self.sync(json!({"timeline": {"events": events}})).await;
        }

        /// What the server has of the thread, oldest first, in one page.
        async fn serves(&self, replies: Vec<Value>, root: Value) {
            let mut chunk: Vec<_> = replies.into_iter().map(raw).collect();
            chunk.reverse();
            self.server
                .mock_room_relations()
                .match_target_event("$root".try_into().unwrap())
                .ok(RoomRelationsResponseTemplate::default().events(chunk))
                .mount()
                .await;
            Mock::given(method("GET"))
                .and(path_regex(r"/rooms/.*/event/"))
                .respond_with(ResponseTemplate::new(200).set_body_json(root))
                .mount(self.server.server())
                .await;
        }

        async fn view(&self, thread: Option<&str>) -> View {
            let (tx, rx) = tokio::sync::mpsc::unbounded_channel();
            let stop = SubscriptionStop::default();
            let view = ChatView { room: ROOM, thread };
            self.loom
                .subscribe_timeline_until(view, stop.clone(), move |e| tx.send(e).is_ok())
                .await
                .unwrap();
            View { rx, stop }
        }

        /// The contents sent, once there are `count`.
        async fn sent(&self, count: usize) -> Vec<Value> {
            for _ in 0..200 {
                if self.sent.lock().unwrap().len() >= count {
                    break;
                }
                tokio::time::sleep(Duration::from_millis(50)).await;
            }
            let sent = self.sent.lock().unwrap();
            assert_eq!(sent.len(), count, "{sent:#?}");
            sent.iter().map(|(_, body)| body.clone()).collect()
        }
    }

    fn raw<T>(event: Value) -> matrix_sdk::ruma::serde::Raw<T> {
        serde_json::from_value(event).unwrap()
    }

    struct View {
        rx: tokio::sync::mpsc::UnboundedReceiver<Vec<TimelineEntry>>,
        stop: SubscriptionStop,
    }

    impl View {
        /// The first snapshot that is `ready`.
        async fn until(&mut self, ready: impl Fn(&[TimelineEntry]) -> bool) -> Vec<TimelineEntry> {
            let mut last = Vec::new();
            let found = tokio::time::timeout(Duration::from_secs(10), async {
                while let Some(entries) = self.rx.recv().await {
                    last = entries;
                    if ready(&last) {
                        return true;
                    }
                }
                false
            });
            let found = found.await.unwrap_or(false);
            assert!(found, "never came: {last:#?}");
            last
        }

        async fn bodies(&mut self, expected: &[&str]) -> Vec<TimelineEntry> {
            self.until(|all| bodies(all) == expected).await
        }
    }

    /// The messages, without date lines and such.
    fn bodies(entries: &[TimelineEntry]) -> Vec<&str> {
        let messages = entries.iter().filter(|e| !e.sender.is_empty());
        messages.map(|e| e.body.as_str()).collect()
    }

    fn by<'a>(entries: &'a [TimelineEntry], body: &str) -> &'a TimelineEntry {
        entries.iter().find(|e| e.body == body).unwrap()
    }

    fn summary(entries: &[TimelineEntry]) -> Option<&ThreadSummary> {
        by(entries, "lunch?").thread.as_ref()
    }

    fn count(entries: &[TimelineEntry]) -> u32 {
        summary(entries).map_or(0, |t| t.count)
    }

    #[tokio::test]
    async fn a_root_sums_up_its_thread() {
        let home = Home::with_thread().await;
        home.receive(vec![message(
            "$quote",
            CARA,
            500,
            "hello to you",
            json!({"m.in_reply_to": {"event_id": "$hello"}}),
        )])
        .await;
        let mut chat = home.view(None).await;
        // Off in the released app: every reply is still in the chat.
        let all = chat
            .bodies(&["hello", "lunch?", "yes", "noon then", "hello to you"])
            .await;
        let check = |all: &[TimelineEntry]| {
            let thread = summary(all).unwrap();
            assert_eq!(thread.count, 2);
            let people: Vec<_> = thread.people.iter().map(|p| p.user_id.as_str()).collect();
            assert_eq!(people, [CARA, BOB]);
            let latest = thread.latest.as_ref().unwrap();
            assert_eq!(latest.event_id.as_deref(), Some("$two"));
            assert_eq!(latest.sender, BOB);
            assert_eq!(latest.body, "noon then");
            assert_eq!(latest.ts, 400);
            assert_eq!(all.iter().filter(|e| e.thread.is_some()).count(), 1);
        };
        check(&all);
        assert_eq!(by(&all, "yes").thread_root.as_deref(), Some("$root"));

        // The open chat follows the option, both ways. An ordinary reply is
        // no thread and stays.
        home.loom.set_thread_replies_hidden(true);
        let folded = chat.bodies(&["hello", "lunch?", "hello to you"]).await;
        check(&folded);
        let quote = by(&folded, "hello to you").reply.as_ref().unwrap();
        assert_eq!(quote.event_id, "$hello");
        // One opened later starts that way.
        home.view(None)
            .await
            .bodies(&["hello", "lunch?", "hello to you"])
            .await;
        home.loom.set_thread_replies_hidden(false);
        chat.bodies(&["hello", "lunch?", "yes", "noon then", "hello to you"])
            .await;
    }

    #[tokio::test]
    async fn a_summary_follows_replies_and_deletions() {
        for hide in [false, true] {
            let home = Home::with_thread().await;
            home.loom.set_thread_replies_hidden(hide);
            let mut chat = home.view(None).await;
            chat.until(|all| count(all) == 2).await;
            home.receive(vec![message("$three", CARA, 500, "see you", in_thread())])
                .await;
            let latest = |all: &[TimelineEntry]| {
                let latest = summary(all)?.latest.as_ref()?;
                Some(latest.body.clone())
            };
            chat.until(|all| count(all) == 3 && latest(all).as_deref() == Some("see you"))
                .await;
            home.receive(vec![redaction("$r3", "$three")]).await;
            chat.until(|all| count(all) == 2 && latest(all).as_deref() == Some("noon then"))
                .await;
            home.receive(vec![redaction("$r1", "$one")]).await;
            chat.until(|all| count(all) == 1).await;
            home.receive(vec![redaction("$r2", "$two")]).await;
            let all = chat.until(|all| summary(all).is_none()).await;
            // What is left of a deleted reply stays in its thread too.
            let left: Vec<_> = all.iter().filter(|e| e.kind == "redacted").collect();
            assert_eq!(left.len(), if hide { 0 } else { 3 });
            let in_thread = |e: &&TimelineEntry| e.thread_root.as_deref() == Some("$root");
            assert!(left.iter().all(in_thread));
        }
    }

    /// The server counts replies this device has not got.
    #[tokio::test]
    async fn a_thread_whose_replies_are_not_here_is_still_counted() {
        let home = Home::new().await;
        let latest = message("$four", CARA, 700, "running late", in_thread());
        let mut root = message("$root", BOB, 200, "lunch?", Value::Null);
        root["unsigned"] = json!({"m.relations": {"m.thread": {
            "latest_event": latest, "count": 4, "current_user_participated": false
        }}});
        let hello = message("$hello", BOB, 100, "hello", Value::Null);
        home.receive(vec![hello, root]).await;
        let mut chat = home.view(None).await;
        let known = |all: &[TimelineEntry]| summary(all).is_some_and(|t| t.latest.is_some());
        let all = chat.until(|all| count(all) == 4 && known(all)).await;
        let thread = summary(&all).unwrap();
        assert!(thread.people.is_empty());
        let latest = thread.latest.as_ref().unwrap();
        assert_eq!(latest.event_id.as_deref(), Some("$four"));
        assert_eq!((latest.sender.as_str(), latest.ts), (CARA, 700));
        assert_eq!(latest.body, "running late");
        // A newer one adds to them, and is the latest.
        home.receive(vec![message("$five", BOB, 800, "fine", in_thread())])
            .await;
        let filled = |all: &[TimelineEntry]| {
            let latest = summary(all).and_then(|t| t.latest.as_ref());
            latest.is_some_and(|l| l.body == "fine")
        };
        let all = chat.until(filled).await;
        assert_eq!(count(&all), 5);
        // So it stays, whatever else is deleted, but for one of them.
        let gone = [redaction("$r0", "$hello"), redaction("$r5", "$five")];
        home.receive(gone.into()).await;
        chat.until(|all| count(all) == 4).await;
        home.receive(vec![redaction("$r4", "$four")]).await;
        let all = chat.until(|all| count(all) == 3).await;
        assert_eq!(summary(&all).unwrap().latest, None);
    }

    /// The server names no latest reply this device can use, then it comes.
    #[tokio::test]
    async fn the_latest_reply_fills_in_when_it_comes() {
        let home = Home::new().await;
        let mut root = message("$root", BOB, 200, "lunch?", Value::Null);
        root["unsigned"] = json!({"m.relations": {"m.thread": {
            "latest_event": {"type": "m.room.message", "content": {}},
            "count": 4, "current_user_participated": false
        }}});
        home.receive(vec![root]).await;
        let mut chat = home.view(None).await;
        let all = chat.until(|all| count(all) == 4).await;
        assert_eq!(summary(&all).unwrap().latest, None);
        home.receive(vec![message("$four", CARA, 700, "late", in_thread())])
            .await;
        let known = |all: &[TimelineEntry]| summary(all).is_some_and(|t| t.latest.is_some());
        let all = chat.until(known).await;
        let thread = summary(&all).unwrap();
        assert_eq!(thread.count, 4);
        let latest = thread.latest.as_ref().unwrap();
        assert_eq!(latest.event_id.as_deref(), Some("$four"));
        assert_eq!(latest.body, "late");
    }

    /// Folds the chat with this from the server on `$root`.
    async fn folded(home: &Home, count: u32, latest: Option<(&str, u64)>) -> Vec<TimelineEntry> {
        let mut entries = home.view(None).await.rx.recv().await.unwrap();
        let root = entries.iter_mut().find(|e| e.body == "lunch?").unwrap();
        root.thread = Some(ThreadSummary {
            count,
            people: Vec::new(),
            latest: latest.map(|(id, ts)| ThreadReply {
                event_id: Some(id.into()),
                sender: BOB.into(),
                sender_name: None,
                body: "from the server".into(),
                ts,
            }),
        });
        let items = home.loom.items_in(ROOM, None).await.unwrap();
        let folding = Folding {
            hide: true,
            read_to: HashMap::new(),
        };
        fold(
            entries,
            &items,
            &home.loom.held_events(ROOM.into()).await.unwrap(),
            &Polls::default(),
            (&Hidden::default(), &Muted::default()),
            &Mutex::default(),
            Some(&folding),
        )
    }

    /// Servers' clocks differ: the reply that came last was not always sent
    /// last.
    #[tokio::test]
    async fn a_reply_with_an_earlier_time_is_counted_once() {
        let home = Home::new().await;
        home.receive(vec![
            message("$root", BOB, 200, "lunch?", Value::Null),
            message("$one", CARA, 401, "yes", in_thread()),
            message("$two", BOB, 400, "noon then", in_thread()),
        ])
        .await;
        for (all, latest, expected) in [
            (2, Some(("$two", 400)), 2),
            // One that is not here, and what came after the server counted.
            (3, Some(("$two", 400)), 3),
            (2, Some(("$one", 401)), 3),
            // Without the latest there is only its time to go by.
            (2, Some(("$gone", 400)), 3),
        ] {
            assert_eq!(count(&folded(&home, all, latest).await), expected);
        }
    }

    #[tokio::test]
    async fn no_count_is_too_large_for_a_summary() {
        let home = Home::with_thread().await;
        let chat = folded(&home, u32::MAX, Some(("$gone", 250))).await;
        assert_eq!(bodies(&chat), ["hello", "lunch?"]);
        assert_eq!(count(&chat), u32::MAX);
    }

    #[tokio::test]
    async fn the_servers_count_waits_for_its_latest_reply() {
        let polls = Polls::default();
        let home = Home::with_thread().await;
        let mut entries = home.view(None).await.until(|all| count(all) == 2).await;
        entries.retain(|e| e.body == "lunch?");
        entries[0].thread = Some(ThreadSummary {
            count: 4,
            people: Vec::new(),
            latest: None,
        });
        let fold = |entries: &[TimelineEntry], hidden: &Hidden, muted: &Muted| {
            let items = Vector::new();
            fold(
                entries.to_vec(),
                &items,
                &[],
                &polls,
                (hidden, muted),
                &Mutex::default(),
                Some(&Folding {
                    hide: true,
                    read_to: HashMap::new(),
                }),
            )
        };
        let (no_one, nothing) = (Muted::default(), Hidden::default());
        let thread = fold(&entries, &nothing, &no_one).remove(0).thread.unwrap();
        assert_eq!((thread.count, thread.latest), (4, None));
        let latest = ThreadReply {
            event_id: Some("$four".into()),
            sender: CARA.into(),
            sender_name: None,
            body: "running late".into(),
            ts: 700,
        };
        entries[0].thread.as_mut().unwrap().latest = Some(latest.clone());
        let thread = fold(&entries, &nothing, &no_one).remove(0).thread.unwrap();
        assert_eq!((thread.count, thread.latest), (4, Some(latest)));
        // Not by someone ignored, or deleted here.
        let muted = Muted::from_iter([CARA.to_owned()]);
        let hidden = Hidden::from_iter(["$four".to_owned()]);
        for (hidden, muted) in [(&nothing, &muted), (&hidden, &no_one)] {
            let thread = fold(&entries, hidden, muted).remove(0).thread.unwrap();
            assert_eq!(thread.latest, None);
        }
    }

    /// Nothing is hidden where the network has no threads to open (#402).
    #[tokio::test]
    async fn a_network_without_threads_keeps_replies_in_the_chat() {
        let state = |kind: &str, content: Value| {
            json!({
                "type": kind, "state_key": "", "sender": BOB, "event_id": format!("${kind}"),
                "origin_server_ts": 1, "content": content
            })
        };
        let bridge = || state("m.bridge", json!({"protocol": {"id": "signal"}}));
        let features = |thread| {
            let content = json!({"reply": 2, "thread": thread});
            state("com.beeper.room_features", content)
        };
        for (events, hidden) in [
            (vec![features(0)], false),
            (vec![features(2)], true),
            (vec![bridge(), features(2)], true),
            // A bridge that does not say.
            (vec![bridge()], false),
            (
                vec![bridge(), state("com.beeper.room_features", json!({}))],
                false,
            ),
            // One that is gone.
            (vec![state("m.bridge", json!({}))], true),
        ] {
            let home = Home::with_thread().await;
            home.sync(json!({"state": {"events": events}})).await;
            home.loom.set_thread_replies_hidden(true);
            let room = home.loom.room(ROOM).unwrap();
            let row = crate::summarize(&room, &Value::Null).await;
            assert_eq!(row.threads, hidden, "{events:?}");
            // Only threads depend on being told.
            assert!(row.replies);
            let mut chat = home.view(None).await;
            let expected: &[_] = if hidden {
                &["hello", "lunch?"]
            } else {
                &["hello", "lunch?", "yes", "noon then"]
            };
            chat.bodies(expected).await;
        }
    }

    #[tokio::test]
    async fn a_thread_shows_its_root_and_replies_as_they_come() {
        let home = Home::new().await;
        // This device got the newest reply alone.
        home.receive(vec![message("$two", BOB, 400, "noon then", in_thread())])
            .await;
        home.serves(
            vec![
                message("$one", CARA, 300, "yes", in_thread()),
                message("$two", BOB, 400, "noon then", in_thread()),
            ],
            message("$root", BOB, 200, "lunch?", Value::Null),
        )
        .await;
        let mut thread = home.view(Some("$root")).await;
        let all = thread.bodies(&["lunch?", "yes", "noon then"]).await;
        // It has no summary of itself, and its replies no made-up quotes.
        assert!(all.iter().all(|e| e.thread.is_none() && e.reply.is_none()));
        // A reply names the thread it is in.
        home.view(Some("$one"))
            .await
            .bodies(&["lunch?", "yes", "noon then"])
            .await;
        home.receive(vec![
            message("$chat", CARA, 500, "elsewhere", Value::Null),
            message("$three", CARA, 600, "see you", in_thread()),
        ])
        .await;
        thread
            .bodies(&["lunch?", "yes", "noon then", "see you"])
            .await;
        // The chat is a timeline of its own.
        let root = || Some("$root".try_into().unwrap());
        let chat = home.loom.timeline_at(ROOM, None).await.unwrap();
        let own = home.loom.timeline_at(ROOM, root()).await.unwrap();
        assert!(!Arc::ptr_eq(&chat, &own));
        let again = home.loom.timeline_at(ROOM, root()).await.unwrap();
        assert!(Arc::ptr_eq(&own, &again));
        assert!(home.loom.paginate_back(THREAD, 10).await.unwrap());

        // Closed, it ends: the channel does once its sender is dropped.
        thread.stop.cancel();
        let ended = async { while thread.rx.recv().await.is_some() {} };
        let ended = tokio::time::timeout(Duration::from_secs(10), ended).await;
        assert!(ended.is_ok(), "still subscribed");
    }

    /// Serves `chunk`, oldest first, as the page of history that starts at
    /// `from`: of the thread, or of the room.
    async fn page(home: &Home, of: &str, from: Option<&str>, chunk: Vec<Value>, to: Option<&str>) {
        let mut chunk = chunk;
        chunk.reverse();
        let mut body = json!({"chunk": chunk, "start": from.unwrap_or("now")});
        if let Some(to) = to {
            body[if of == "messages" {
                "end"
            } else {
                "next_batch"
            }] = to.into();
        }
        let from = from.map(ToOwned::to_owned);
        let asked = move |request: &Request| {
            let mut query = request.url.query_pairs();
            query
                .find(|(k, _)| k == "from")
                .map(|(_, v)| v.into_owned())
                == from
        };
        Mock::given(method("GET"))
            .and(path_regex(format!("/rooms/.*/{of}")))
            .and(asked)
            .respond_with(ResponseTemplate::new(200).set_body_json(body))
            .mount(home.server.server())
            .await;
    }

    /// The next request for a thread's replies gets no answer.
    async fn unanswered(home: &Home) {
        Mock::given(method("GET"))
            .and(path_regex("/relations/"))
            .respond_with(ResponseTemplate::new(502))
            .up_to_n_times(1)
            .expect(1)
            .mount(home.server.server())
            .await;
    }

    /// Serves an event by its ID.
    async fn event(home: &Home, event: Value) {
        Mock::given(method("GET"))
            .and(path_regex(r"/rooms/.*/event/"))
            .respond_with(ResponseTemplate::new(200).set_body_json(event))
            .mount(home.server.server())
            .await;
    }

    #[tokio::test]
    async fn a_long_thread_loads_page_by_page() {
        let home = Home::new().await;
        home.receive(vec![message("$last", BOB, 500, "last", in_thread())])
            .await;
        let replies: Vec<_> = (0..40)
            .map(|n| {
                let (id, body) = (format!("$r{n}"), format!("r{n}"));
                message(&id, CARA, 300 + n, &body, in_thread())
            })
            .collect();
        let mut newest = replies[10..].to_vec();
        newest.push(message("$last", BOB, 500, "last", in_thread()));
        page(&home, "relations/", None, newest, Some("older")).await;
        let oldest = replies[..10].to_vec();
        page(&home, "relations/", Some("older"), oldest, None).await;
        event(&home, message("$root", BOB, 200, "lunch?", Value::Null)).await;
        let mut thread = home.view(Some("$root")).await;
        let all = thread.until(|all| all.len() == 31).await;
        assert_eq!(bodies(&all)[0], "r10");
        while !home.loom.paginate_back(THREAD, 10).await.unwrap() {}
        let all = thread.until(|all| all.len() == 42).await;
        assert_eq!(bodies(&all)[..2], ["lunch?", "r0"]);
        assert_eq!(bodies(&all)[41], "last");
    }

    /// The SDK reads no thread of a poll of the `m.poll.*` types (#237).
    #[tokio::test]
    async fn a_poll_of_the_final_types_is_in_its_thread() {
        let home = Home::with_thread().await;
        let mut poll = json!({
            "type": "m.poll.start", "event_id": "$poll", "sender": BOB, "origin_server_ts": 500,
            "content": {
                "m.text": [{"body": "Where?"}], "m.relates_to": in_thread(),
                "m.poll": {"question": {"m.text": [{"body": "Where?"}]}, "answers": [
                    {"m.id": "n", "m.text": [{"body": "Noodles"}]}
                ]}
            }
        });
        home.receive(vec![poll.clone()]).await;
        let mut chat = home.view(None).await;
        let all = chat
            .bodies(&["hello", "lunch?", "yes", "noon then", "Where?"])
            .await;
        assert_eq!(by(&all, "Where?").thread_root.as_deref(), Some("$root"));
        assert_eq!(count(&all), 3);
        let latest = summary(&all).unwrap().latest.as_ref().unwrap();
        assert_eq!(latest.body, "Poll: Where?");
        home.loom.set_thread_replies_hidden(true);
        chat.bodies(&["hello", "lunch?"]).await;

        // It is voted in there, and no other thread has it.
        let mut thread = home.view(Some("$root")).await;
        let all = thread
            .bodies(&["lunch?", "yes", "noon then", "Where?"])
            .await;
        let vote = ItemAction::Vote(vec!["n".into()]);
        let id = &by(&all, "Where?").id;
        home.loom.item_action(THREAD, id, vote).await.unwrap();
        assert_eq!(home.sent(1).await[0]["m.selections"], json!(["n"]));
        poll["event_id"] = json!("$plain");
        poll["content"]
            .as_object_mut()
            .unwrap()
            .remove("m.relates_to");
        home.receive(vec![poll]).await;
        let all = chat.bodies(&["hello", "lunch?", "Where?"]).await;
        assert_eq!(by(&all, "Where?").thread_root, None);
    }

    /// What is said about a reply that only its thread's history has: the
    /// votes in a poll, and who saw a reaction.
    #[tokio::test]
    async fn an_older_reply_has_its_votes_and_its_readers() {
        let home = Home::new().await;
        home.receive(vec![message("$last", BOB, 500, "last", in_thread())])
            .await;
        let text = "org.matrix.msc1767.text";
        let answer = |id: &str| json!({"id": id, text: id});
        let poll = json!({
            "type": "org.matrix.msc3381.poll.start", "event_id": "$poll", "sender": BOB,
            "origin_server_ts": 300, "content": {
                "m.relates_to": in_thread(), text: "Where?",
                "org.matrix.msc3381.poll.start": {
                    "question": {text: "Where?"}, "kind": "org.matrix.msc3381.poll.disclosed",
                    "max_selections": 1, "answers": [answer("noodles"), answer("tacos")]
                }
            }
        });
        let vote = json!({
            "type": "org.matrix.msc3381.poll.response", "event_id": "$vote", "sender": CARA,
            "origin_server_ts": 310, "content": {
                "m.relates_to": {"rel_type": "m.reference", "event_id": "$poll"},
                "org.matrix.msc3381.poll.response": {"answers": ["tacos"]}
            }
        });
        let reaction = json!({
            "type": "m.reaction", "event_id": "$like", "sender": ME, "origin_server_ts": 330,
            "content": {
                "m.relates_to": {"rel_type": "m.annotation", "event_id": "$one", "key": "+1"}
            }
        });
        home.serves(
            vec![
                poll,
                vote,
                message("$one", CARA, 320, "yes", in_thread()),
                reaction,
                message("$last", BOB, 500, "last", in_thread()),
            ],
            message("$root", BOB, 200, "lunch?", Value::Null),
        )
        .await;
        let mut thread = home.view(Some("$root")).await;
        let voters = |all: &[TimelineEntry]| -> Option<Vec<String>> {
            let poll = all.iter().find(|e| e.kind == "poll")?.poll.as_ref()?;
            Some(
                poll.answers
                    .iter()
                    .find(|a| a.id == "tacos")?
                    .voters
                    .clone(),
            )
        };
        let step = |all: &[TimelineEntry]| -> Option<String> {
            let yes = all.iter().find(|e| e.body == "yes")?;
            Some(yes.tapbacks.get("+1")?.step.clone())
        };
        let all = thread
            .until(|all| voters(all).is_some_and(|v| v == [CARA]) && step(all).is_some())
            .await;
        assert_ne!(step(&all).as_deref(), Some("seen"));
        home.sync(json!({
            "timeline": {"events": [message("$new", CARA, 600, "new", in_thread())]},
            "ephemeral": {"events": [{"type": "m.receipt", "content": {
                "$last": {"m.read": {CARA: {"ts": 590, "thread_id": "$root"}}}
            }}]}
        }))
        .await;
        thread
            .until(|all| step(all).as_deref() == Some("seen"))
            .await;
        let poll = all.iter().find(|e| e.kind == "poll").unwrap();
        let vote = ItemAction::Vote(vec!["noodles".into()]);
        home.loom.item_action(THREAD, &poll.id, vote).await.unwrap();
        let sent = home.sent(1).await;
        assert_eq!(sent[0]["m.relates_to"]["event_id"], "$poll");
    }

    /// The room loads the replies a sync left out, and the SDK does not tell
    /// their thread.
    #[tokio::test]
    async fn a_reply_a_sync_left_out_is_in_its_thread() {
        let home = Home::with_thread().await;
        let one = message("$one", CARA, 300, "yes", in_thread());
        let two = message("$two", BOB, 400, "noon then", in_thread());
        let root = message("$root", BOB, 200, "lunch?", Value::Null);
        home.serves(vec![one.clone(), two.clone()], root.clone())
            .await;
        let mut chat = home.view(None).await;
        let mut thread = home.view(Some("$root")).await;
        thread.bodies(&["lunch?", "yes", "noon then"]).await;
        // The thread's own timeline goes back to its root as well.
        let room = home.loom.room(ROOM).unwrap();
        let id: OwnedEventId = "$root".try_into().unwrap();
        assert!(more(&room, &id, FIRST_PAGE).await.unwrap());

        home.sync(json!({"timeline": {
            "limited": true, "prev_batch": "gap",
            "events": [message("$later", BOB, 900, "later", Value::Null)]
        }}))
        .await;
        chat.bodies(&["later"]).await;
        let mut three = message("$three", CARA, 500, "see you", in_thread());
        three["content"]["m.relates_to"]["m.in_reply_to"]["event_id"] = "$two".into();
        let hello = message("$hello", BOB, 100, "hello", Value::Null);
        let missed = vec![hello, root, one, two, three];
        page(&home, "messages", Some("gap"), missed, None).await;
        home.receive(vec![message("$four", BOB, 950, "bye", in_thread())])
            .await;
        thread.until(|all| bodies(all).ends_with(&["bye"])).await;
        home.loom.set_thread_replies_hidden(true);
        home.loom.paginate_back(ROOM, 10).await.unwrap();
        let all = chat.bodies(&["hello", "lunch?", "later"]).await;
        assert_eq!(count(&all), 4);
        let all = thread
            .bodies(&["lunch?", "yes", "noon then", "see you", "bye"])
            .await;
        // Like the others there: no made-up quote, and it can be acted on.
        let missed = by(&all, "see you");
        assert!(missed.reply.is_none() && missed.reply_to.is_none());
        let react = ItemAction::React("+1".into());
        home.loom
            .item_action(THREAD, &missed.id, react)
            .await
            .unwrap();
        assert_eq!(home.sent(1).await[0]["m.relates_to"]["event_id"], "$three");
        // Not an item of the chat that is outside of the thread.
        let all = home.view(None).await.rx.recv().await.unwrap();
        let later = &by(&all, "later").id;
        let react = ItemAction::React("+1".into());
        assert!(home.loom.item_action(THREAD, later, react).await.is_err());
    }

    /// Reading a thread reads what only the room has of it.
    #[tokio::test]
    async fn a_reply_a_sync_left_out_can_be_read() {
        let home = Home::new().await;
        home.sync(json!({"timeline": {
            "limited": true, "prev_batch": "gap",
            "events": [message("$later", BOB, 900, "later", Value::Null)]
        }}))
        .await;
        let missed = vec![
            message("$root", BOB, 200, "lunch?", Value::Null),
            message("$one", CARA, 300, "yes", in_thread()),
        ];
        page(&home, "messages", Some("gap"), missed, None).await;
        home.loom.paginate_back(ROOM, 10).await.unwrap();
        let read = home.loom.mark_thread_read(ROOM, "$root", false, None);
        assert_eq!(read.await.unwrap(), ReadMark::Sent);
        home.sent(1).await;
        assert!(home.sent.lock().unwrap()[0].0.ends_with("one"));
    }

    /// A server gives a token for what came before with every sync, so the
    /// SDK keeps a gap before each new reply, and a page that brings nothing.
    #[tokio::test]
    async fn a_thread_opened_again_is_whole() {
        let home = Home::new().await;
        let replies: Vec<_> = (0..4)
            .map(|n| {
                let (id, body) = (format!("$r{n}"), format!("r{n}"));
                message(&id, CARA, 300 + n, &body, in_thread())
            })
            .collect();
        home.receive(vec![replies[0].clone()]).await;
        event(&home, message("$root", BOB, 200, "lunch?", Value::Null)).await;
        let first = replies[..1].to_vec();
        page(&home, "relations/", None, first, None).await;
        let room = home.loom.room(ROOM).unwrap();
        let id: OwnedEventId = "$root".try_into().unwrap();
        assert!(more(&room, &id, FIRST_PAGE).await.unwrap());
        for (n, reply) in replies.iter().enumerate().skip(1) {
            let token = format!("before{n}");
            let older = replies[..n].to_vec();
            page(&home, "relations/", Some(&token), older, None).await;
            home.sync(json!({"timeline": {"prev_batch": token, "events": [reply]}}))
                .await;
        }
        // The room lets go of them, and a new client has only the last.
        home.sync(json!({"timeline": {
            "limited": true, "prev_batch": "gap",
            "events": [message("$later", BOB, 900, "later", Value::Null)]
        }}))
        .await;
        let caches = home.client.event_cache().unwrap();
        let (cache, _keep) = caches.thread(room.room_id(), &id).await.unwrap();
        drop(cache.subscribe().await.unwrap());
        for _ in 0..200 {
            if cache.subscribe().await.unwrap().0.len() == 1 {
                break;
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        let (left, _updates) = cache.subscribe().await.unwrap();
        assert_eq!(left.len(), 1, "the SDK still has the whole thread");
        home.view(Some("$root"))
            .await
            .bodies(&["lunch?", "r0", "r1", "r2", "r3"])
            .await;
    }

    /// A sync leaves out `$three`, and with it the whole thread, which was
    /// loaded back to its root. `back` then brings `$four`: only the token
    /// that comes with it leads to what is missing.
    async fn away(home: &Home) {
        let missed = vec![
            message("$one", CARA, 300, "yes", in_thread()),
            message("$two", BOB, 400, "noon then", in_thread()),
            message("$three", CARA, 500, "see you", in_thread()),
        ];
        page(home, "relations/", None, missed[..2].to_vec(), None).await;
        page(home, "relations/", Some("before four"), missed, None).await;
        event(home, message("$root", BOB, 200, "lunch?", Value::Null)).await;
        let id: OwnedEventId = "$root".try_into().unwrap();
        let room = home.loom.room(ROOM).unwrap();
        assert!(more(&room, &id, FIRST_PAGE).await.unwrap());
        home.sync(json!({"timeline": {
            "limited": true, "prev_batch": "gap",
            "events": [message("$later", BOB, 900, "later", Value::Null)]
        }}))
        .await;
        home.view(None).await.bodies(&["later"]).await;
    }

    async fn back(home: &Home) {
        let four = message("$four", BOB, 950, "bye", in_thread());
        home.sync(json!({"timeline": {"prev_batch": "before four", "events": [four]}}))
            .await;
    }

    const WHOLE: [&str; 5] = ["lunch?", "yes", "noon then", "see you", "bye"];

    #[tokio::test]
    async fn a_thread_with_a_gap_is_not_whole() {
        let home = Home::with_thread().await;
        let id: OwnedEventId = "$root".try_into().unwrap();
        // Keeps what is loaded of it, as a view would.
        let own = home.loom.timeline_at(ROOM, Some(id.clone())).await.unwrap();
        away(&home).await;
        back(&home).await;
        let shown = async || {
            let items = home.loom.items_in(ROOM, Some(&id)).await.unwrap();
            let events = items.iter().filter_map(|i| i.as_event());
            let texts = events.filter_map(|e| Some(e.content().as_message()?.body().to_owned()));
            texts.collect::<Vec<_>>()
        };
        let until = async |expected: &[&str]| {
            for _ in 0..200 {
                if shown().await == expected {
                    return;
                }
                tokio::time::sleep(Duration::from_millis(20)).await;
            }
            assert_eq!(shown().await, expected);
        };
        until(&["lunch?", "yes", "noon then", "bye"]).await;
        while !home.loom.paginate_back(THREAD, 10).await.unwrap() {}
        until(&WHOLE).await;
        drop(own);
    }

    #[tokio::test]
    async fn a_thread_opened_after_a_gap_fills_it() {
        let home = Home::with_thread().await;
        let id: OwnedEventId = "$root".try_into().unwrap();
        let own = home.loom.timeline_at(ROOM, Some(id)).await.unwrap();
        away(&home).await;
        back(&home).await;
        home.view(Some("$root")).await.bodies(&WHOLE).await;
        drop(own);
    }

    /// Also when something was sent there first, which the SDK stores without
    /// saying that anything is missing before it.
    #[tokio::test]
    async fn an_open_thread_fills_a_gap() {
        let home = Home::with_thread().await;
        let mut thread = home.view(Some("$root")).await;
        thread.bodies(&WHOLE[..3]).await;
        away(&home).await;
        home.loom.send_text(THREAD, "on my way").await.unwrap();
        home.sent(1).await;
        thread
            .until(|all| all.iter().any(|e| e.body == "on my way"))
            .await;
        back(&home).await;
        thread
            .until(|all| WHOLE.iter().all(|body| bodies(all).contains(body)))
            .await;
    }

    /// Opened without a connection, a thread has what the chat has, and the
    /// rest once there is one.
    #[tokio::test]
    async fn a_thread_opened_offline_fills_in_later() {
        let home = Home::new().await;
        let two = message("$two", BOB, 400, "noon then", in_thread());
        home.receive(vec![two.clone()]).await;
        unanswered(&home).await;
        let one = message("$one", CARA, 300, "yes", in_thread());
        let root = message("$root", BOB, 200, "lunch?", Value::Null);
        home.serves(vec![one, two], root).await;
        let mut thread = home.view(Some("$root")).await;
        thread.bodies(&["noon then"]).await;
        let synced = async {
            loop {
                home.loom.note_synced();
                tokio::time::sleep(Duration::from_millis(50)).await;
            }
        };
        let whole = ["lunch?", "yes", "noon then"];
        tokio::select! {
            _ = thread.bodies(&whole) => {}
            () = synced => {}
        }
    }

    /// A reply is in the chat until its root is, so there is always something
    /// that leads to it.
    #[tokio::test]
    async fn a_reply_waits_in_the_chat_for_its_root() {
        let home = Home::new().await;
        home.loom.set_thread_replies_hidden(true);
        home.sync(json!({"timeline": {
            "limited": true, "prev_batch": "one",
            "events": [message("$b", CARA, 800, "b", in_thread())]
        }}))
        .await;
        let a = vec![message("$a", CARA, 700, "a", in_thread())];
        page(&home, "messages", Some("one"), a, Some("two")).await;
        let root = vec![message("$root", BOB, 200, "lunch?", Value::Null)];
        page(&home, "messages", Some("two"), root, Some("three")).await;
        let mut chat = home.view(None).await;
        chat.bodies(&["b"]).await;
        home.receive(vec![message("$new", BOB, 900, "new", in_thread())])
            .await;
        chat.bodies(&["b", "new"]).await;
        assert!(!home.loom.paginate_back(ROOM, 10).await.unwrap());
        chat.bodies(&["a", "b", "new"]).await;
        assert!(!home.loom.paginate_back(ROOM, 10).await.unwrap());
        let all = chat.bodies(&["lunch?"]).await;
        assert_eq!(count(&all), 3);
    }

    /// The sender alone says what the root is.
    #[tokio::test]
    async fn a_reply_with_no_root_to_open_stays_in_the_chat() {
        let home = Home::with_thread().await;
        home.loom.set_thread_replies_hidden(true);
        let of = |root: &str| json!({"rel_type": "m.thread", "event_id": root});
        let like = json!({
            "type": "m.reaction", "event_id": "$like", "sender": BOB, "origin_server_ts": 500,
            "content": {
                "m.relates_to": {"rel_type": "m.annotation", "event_id": "$hello", "key": "+1"}
            }
        });
        let topic = json!({
            "type": "m.room.topic", "event_id": "$topic", "sender": BOB, "state_key": "",
            "origin_server_ts": 510, "content": {"topic": "Food"}
        });
        home.receive(vec![
            like,
            topic,
            message("$a", BOB, 600, "no such event", of("$nowhere")),
            message("$b", BOB, 610, "on a reaction", of("$like")),
            message("$c", BOB, 620, "on a room change", of("$topic")),
            message("$d", BOB, 630, "on a reply", of("$one")),
        ])
        .await;
        let mut chat = home.view(None).await;
        let left = ["no such event", "on a reaction", "on a room change"];
        let all = chat
            .until(|all| bodies(all).ends_with(&["on a reply"]))
            .await;
        for body in left {
            assert!(bodies(&all).contains(&body), "{body}");
        }
        assert!(!bodies(&all).contains(&"yes"));
        // The one root there is counts its own replies alone.
        let threads: Vec<_> = all.iter().filter(|e| e.thread.is_some()).collect();
        assert_eq!(threads.len(), 1);
        assert_eq!(count(&all), 2);
        home.loom.set_thread_replies_hidden(false);
        let all = chat.until(|all| bodies(all).contains(&"yes")).await;
        assert!(by(&all, "yes").thread.is_none());
    }

    #[tokio::test]
    async fn a_reply_to_a_message_not_shown_here_stays_in_the_chat() {
        let home = Home::with_thread().await;
        home.loom.set_thread_replies_hidden(true);
        let mut chat = home.view(None).await;
        chat.bodies(&["hello", "lunch?"]).await;
        home.loom.hidden.send_modify(|h| {
            h.insert("$root".to_owned());
        });
        chat.bodies(&["hello", "yes", "noon then"]).await;
        home.loom.hidden.send_modify(|h| h.clear());
        chat.bodies(&["hello", "lunch?"]).await;
        home.loom.ignored.send_modify(|m| {
            m.insert(BOB.to_owned());
        });
        chat.bodies(&["yes"]).await;
    }

    /// Someone who answers in a thread may have read nothing but the thread.
    #[tokio::test]
    async fn a_reply_does_not_read_the_chat_for_its_sender() {
        let home = Home::with_thread().await;
        home.loom.set_thread_replies_hidden(true);
        home.receive(vec![
            message("$old", ME, 500, "my old news", Value::Null),
            message("$mine", ME, 600, "my news", Value::Null),
        ])
        .await;
        home.sync(json!({"ephemeral": {"events": [{
            "type": "m.receipt", "content": {"$old": {"m.read": {CARA: {"ts": 550}}}}
        }]}}))
        .await;
        let mut chat = home.view(None).await;
        let readers = |all: &[TimelineEntry], body: &str| -> Vec<String> {
            let all = all.iter().filter(|e| e.body == body);
            all.flat_map(|e| e.read_by.clone())
                .filter(|who| who != ME)
                .collect()
        };
        chat.until(|all| readers(all, "my old news") == [CARA])
            .await;
        home.receive(vec![message("$late", CARA, 700, "me too", in_thread())])
            .await;
        let all = chat.until(|all| count(all) == 3).await;
        assert!(readers(&all, "my news").is_empty());
        // What she had read before, she still has.
        assert_eq!(readers(&all, "my old news"), [CARA]);
        let row = by(&all, "my old news");
        let receipt = row.read_receipts.iter().find(|r| r.user_id == CARA);
        assert_eq!(receipt.unwrap().ts, Some(550));
    }

    /// Hiding a reply does not hide who read that far.
    #[tokio::test]
    async fn a_hidden_reply_leaves_its_readers_in_the_chat() {
        let home = Home::with_thread().await;
        home.loom.set_thread_replies_hidden(true);
        home.sync(json!({"ephemeral": {"events": [{
            "type": "m.receipt", "content": {"$one": {"m.read": {"@dana:loom.test": {"ts": 600}}}}
        }]}}))
        .await;
        let mut chat = home.view(None).await;
        let read = |e: &TimelineEntry| e.read_by.iter().any(|u| u == "@dana:loom.test");
        chat.until(|all| bodies(all) == ["hello", "lunch?"] && read(by(all, "lunch?")))
            .await;
    }

    /// A chat whose newest event is a reply in a thread can be read.
    #[tokio::test]
    async fn reading_a_chat_covers_a_newer_reply_in_a_thread() {
        for hide in [false, true] {
            let home = Home::with_thread().await;
            home.loom.set_thread_replies_hidden(hide);
            home.sync(json!({"unread_notifications": {
                "notification_count": 4, "highlight_count": 0
            }}))
            .await;
            let row = || async {
                let room = home.loom.room(ROOM).unwrap();
                crate::summarize(&room, &Value::Null).await
            };
            let before = row().await;
            assert_eq!(before.last_message.as_deref(), Some("noon then"));
            assert!(before.unread > 0);
            home.view(None).await.until(|all| count(all) == 2).await;
            assert_eq!(
                home.loom.newest_event(ROOM).await.unwrap().as_deref(),
                Some("$two")
            );
            let mark = home.loom.mark_read(ROOM, false, None).await.unwrap();
            assert_eq!(mark, ReadMark::Sent);
            // Without a thread, so that it covers the reply as well.
            assert_eq!(
                home.sent(1).await,
                [json!({"m.fully_read": "$two", "m.read": "$two"})]
            );
            home.sync(json!({
                "ephemeral": {"events": [{"type": "m.receipt", "content": {
                    "$two": {"m.read": {ME: {"ts": 500}}}
                }}]},
                "unread_notifications": {"notification_count": 0, "highlight_count": 0}
            }))
            .await;
            let row = row().await;
            assert_eq!(row.unread, 0);
            assert_eq!(row.last_message.as_deref(), Some("noon then"));
        }
    }

    #[tokio::test]
    async fn a_thread_has_receipts_of_its_own() {
        for (private, kind) in [(false, "m.read"), (true, "m.read.private")] {
            let home = Home::with_thread().await;
            let read = |up_to| home.loom.mark_thread_read(ROOM, "$root", private, up_to);
            assert_eq!(read(Some("$one")).await.unwrap(), ReadMark::Sent);
            assert_eq!(read(None).await.unwrap(), ReadMark::Sent);
            home.sent(2).await;
            let sent = home.sent.lock().unwrap().clone();
            for ((path, body), id) in sent.iter().zip(["one", "two"]) {
                assert!(path.contains(&format!("/receipt/{kind}/")), "{path}");
                assert!(path.ends_with(id), "{path}");
                assert_eq!(*body, json!({"thread_id": "$root"}));
            }
        }
        // A message nobody answered has no thread to read, once the server
        // says so.
        let home = Home::with_thread().await;
        let read = || home.loom.mark_thread_read(ROOM, "$hello", false, None);
        unanswered(&home).await;
        assert_eq!(read().await.unwrap(), ReadMark::Unreachable);
        page(&home, "relations/", None, Vec::new(), None).await;
        assert_eq!(read().await.unwrap(), ReadMark::Nothing);
        home.sent(0).await;
    }

    #[tokio::test]
    async fn a_message_says_which_thread_it_is_in() {
        let home = Home::with_thread().await;
        let of = |id| home.loom.thread_of(ROOM, id);
        assert_eq!(of("$one").await.unwrap().as_deref(), Some("$root"));
        assert_eq!(of("$root").await.unwrap(), None);
        assert_eq!(of("$hello").await.unwrap(), None);
        // One this device never had is the server's to say.
        assert!(of("$older").await.is_err());
        event(&home, message("$older", CARA, 1, "older", in_thread())).await;
        assert_eq!(of("$older").await.unwrap().as_deref(), Some("$root"));
    }

    /// A server refuses a thread's receipt on what it does not count as in
    /// the thread, such as a deletion.
    #[tokio::test]
    async fn a_thread_whose_newest_event_is_a_deletion_can_be_read() {
        let reply = |id, sender| message(id, sender, 500, "see you", in_thread());
        let all = ["lunch?", "yes", "noon then", "see you"];
        for (since, newest) in [
            (
                [
                    (reply("$three", CARA), all.to_vec()),
                    (redaction("$r", "$three"), all[..3].to_vec()),
                ],
                "two",
            ),
            (
                [
                    (reply("$three", CARA), all.to_vec()),
                    (
                        redaction("$r", "$one"),
                        vec!["lunch?", "noon then", "see you"],
                    ),
                ],
                "three",
            ),
            // The deletion comes right before a reply of ours.
            (
                [
                    (redaction("$r", "$one"), vec!["lunch?", "noon then"]),
                    (reply("$mine", ME), vec!["lunch?", "noon then", "see you"]),
                ],
                "mine",
            ),
        ] {
            let home = Home::with_thread().await;
            let mut thread = home.view(Some("$root")).await;
            thread.bodies(&all[..3]).await;
            for (event, left) in since {
                home.receive(vec![event]).await;
                thread.bodies(&left).await;
            }
            for up_to in [None, Some(format!("${newest}"))] {
                home.sent.lock().unwrap().clear();
                let up_to = up_to.as_deref();
                let read = home.loom.mark_thread_read(ROOM, "$root", false, up_to);
                assert_eq!(read.await.unwrap(), ReadMark::Sent);
                assert_eq!(home.sent(1).await, [json!({"thread_id": "$root"})]);
                let path = home.sent.lock().unwrap()[0].0.clone();
                assert!(path.ends_with(newest), "{path}, not {newest}");
            }
        }
    }

    /// A reaction or an edit does not make a thread of a message.
    #[tokio::test]
    async fn a_message_with_only_a_reaction_or_an_edit_has_no_thread_to_read() {
        let mut edit = message(
            "$edit",
            BOB,
            300,
            "* hello all",
            json!({"rel_type": "m.replace", "event_id": "$hello"}),
        );
        edit["content"]["m.new_content"] = json!({"msgtype": "m.text", "body": "hello all"});
        let reaction = json!({
            "type": "m.reaction", "event_id": "$reaction", "sender": CARA,
            "origin_server_ts": 300, "content": {"m.relates_to": {
                "rel_type": "m.annotation", "event_id": "$hello", "key": "+1"
            }}
        });
        for related in [edit, reaction] {
            let home = Home::with_thread().await;
            page(&home, "relations/", None, vec![related], None).await;
            event(&home, message("$hello", BOB, 100, "hello", Value::Null)).await;
            for _ in 0..2 {
                let read = home.loom.mark_thread_read(ROOM, "$hello", false, None);
                assert_eq!(read.await.unwrap(), ReadMark::Nothing);
            }
            home.sent(0).await;
        }
    }

    /// The app reads a thread as it opens it, when this device may know its
    /// replies only from the server's count.
    #[tokio::test]
    async fn opening_a_thread_reads_replies_that_were_not_here() {
        for (private, kind) in [(false, "m.read"), (true, "m.read.private")] {
            let home = Home::new().await;
            let two = message("$two", BOB, 400, "noon then", in_thread());
            let mut root = message("$root", BOB, 200, "lunch?", Value::Null);
            root["unsigned"] = json!({"m.relations": {"m.thread": {
                "latest_event": two, "count": 2, "current_user_participated": false
            }}});
            home.receive(vec![root.clone()]).await;
            let one = message("$one", CARA, 300, "yes", in_thread());
            home.serves(vec![one, two], root).await;
            let mut thread = home.view(Some("$root")).await;
            let read = home.loom.mark_thread_read(ROOM, "$root", private, None);
            assert_eq!(read.await.unwrap(), ReadMark::Sent);
            thread.bodies(&["lunch?", "yes", "noon then"]).await;
            let sent = home.sent(1).await;
            assert_eq!(sent, [json!({"thread_id": "$root"})]);
            let path = home.sent.lock().unwrap()[0].0.clone();
            assert!(path.contains(&format!("/receipt/{kind}/")), "{path}");
            assert!(path.ends_with("two"), "{path}");
        }
    }

    #[tokio::test]
    async fn who_read_a_reply_shows_on_it() {
        let home = Home::with_thread().await;
        home.receive(vec![message("$mine", ME, 500, "on my way", in_thread())])
            .await;
        let mut thread = home.view(Some("$root")).await;
        thread.until(|all| bodies(all).contains(&"on my way")).await;
        home.sync(json!({"ephemeral": {"events": [{
            "type": "m.receipt", "content": {
                "$mine": {"m.read": {CARA: {"ts": 600, "thread_id": "$root"}}}
            }
        }]}}))
        .await;
        let all = thread
            .until(|all| {
                all.iter()
                    .any(|e| e.body == "on my way" && !e.read_by.is_empty())
            })
            .await;
        assert_eq!(by(&all, "on my way").read_by, [CARA]);
        // The inbox knows its latest message was read as well.
        let room = home.loom.room(ROOM).unwrap();
        assert!(crate::summarize(&room, &Value::Null).await.last_read);
    }

    /// Sends a file from the view, as an answer to a message.
    async fn file(home: &Home, view: impl Into<ChatView<'_>>, to: Option<&str>) -> Result<()> {
        let (name, mime) = ("menu.pdf", "application/pdf");
        let to = to.map(Into::into);
        let bytes = vec![1; 100];
        let sent = home.loom.send_media(
            view, bytes, name, mime, None, None, None, None, None, None, to,
        );
        sent.await
    }

    #[tokio::test]
    async fn what_is_written_in_a_thread_stays_in_it() {
        let home = Home::with_thread().await;
        let loom = &home.loom;
        let on = |root| ChatView {
            room: ROOM,
            thread: Some(root),
        };
        // The first message of a new thread.
        loom.send_text(on("$hello"), "first").await.unwrap();
        home.sent(1).await;
        let mut thread = home.view(Some("$root")).await;
        let all = thread
            .until(|all| bodies(all).ends_with(&["yes", "noon then"]))
            .await;
        // One answers a certain message; what follows only follows.
        let id = &by(&all, "yes").id;
        let answer = ItemAction::Reply("same".into());
        loom.item_action(on("$root"), id, answer).await.unwrap();
        home.sent(2).await;
        loom.send_location(on("$root"), "Cafe", "geo:1.5,2.5")
            .await
            .unwrap();
        home.sent(3).await;
        file(&home, on("$root"), None).await.unwrap();
        home.sent(4).await;
        file(&home, on("$root"), Some("$two")).await.unwrap();
        // An answer to something outside would leave the thread.
        assert!(file(&home, on("$root"), Some("$hello")).await.is_err());
        let sent = home.sent(5).await;
        let relation = |root: &str, to: &str, falling_back: bool| {
            json!({
                "rel_type": "m.thread", "event_id": root, "is_falling_back": falling_back,
                "m.in_reply_to": {"event_id": to}
            })
        };
        let of = |at: usize| {
            let mut relation = sent[at]["m.relates_to"].clone();
            // The specification's default.
            if relation["is_falling_back"].is_null() {
                relation["is_falling_back"] = false.into();
            }
            relation
        };
        assert_eq!(sent[0]["body"], "first");
        assert_eq!(of(0), relation("$hello", "$hello", true));
        assert_eq!(sent[1]["body"], "same");
        assert_eq!(of(1), relation("$root", "$one", false));
        for (at, kind) in [(2, "m.location"), (3, "m.file")] {
            assert_eq!(sent[at]["msgtype"], kind);
            let relation = of(at);
            assert_eq!(relation["rel_type"], "m.thread", "{kind}");
            assert_eq!(relation["event_id"], "$root", "{kind}");
            assert_eq!(relation["is_falling_back"], true, "{kind}");
            assert!(relation["m.in_reply_to"]["event_id"].is_string(), "{kind}");
        }
        assert_eq!(sent[4]["msgtype"], "m.file");
        assert_eq!(of(4), relation("$root", "$two", false));
    }

    #[tokio::test]
    async fn an_action_in_a_thread_stays_in_it() {
        let home = Home::with_thread().await;
        let view = ChatView {
            room: ROOM,
            thread: Some("$root"),
        };
        let all = home.view(view.thread).await;
        let all = { all }.until(|all| bodies(all).contains(&"yes")).await;
        home.loom.send_text(view, "/me waves").await.unwrap();
        home.sent(1).await;
        let nods = ItemAction::Reply("/me nods".into());
        let id = &by(&all, "yes").id;
        home.loom.item_action(view, id, nods).await.unwrap();
        let sent = home.sent(2).await;
        for (content, body) in sent.iter().zip(["waves", "nods"]) {
            assert_eq!(content["msgtype"], "m.emote");
            assert_eq!(content["body"], body);
            let relation = &content["m.relates_to"];
            assert_eq!(relation["rel_type"], "m.thread", "{body}");
            assert_eq!(relation["event_id"], "$root", "{body}");
            assert_eq!(relation["is_falling_back"] == true, body == "waves");
        }
        assert_eq!(sent[1]["m.relates_to"]["m.in_reply_to"]["event_id"], "$one");
    }

    #[tokio::test]
    async fn a_reply_from_the_chat_keeps_the_thread_it_answers() {
        let home = Home::with_thread().await;
        let mut chat = home.view(None).await;
        let all = chat.until(|all| count(all) == 2).await;
        let reply = ItemAction::Reply("same".into());
        let id = &by(&all, "yes").id;
        home.loom.item_action(ROOM, id, reply).await.unwrap();
        home.sent(1).await;
        // The app names a message that was sent by its event ID.
        let reply = ItemAction::Reply("same".into());
        home.loom.item_action(ROOM, "$one", reply).await.unwrap();
        home.sent(2).await;
        for (at, id) in [(3, id.as_str()), (4, "$one")] {
            file(&home, ROOM, Some(id)).await.unwrap();
            home.sent(at).await;
        }
        for (at, content) in home.sent(4).await.iter().enumerate() {
            let relation = &content["m.relates_to"];
            assert_eq!(relation["rel_type"], "m.thread", "{at}");
            assert_eq!(relation["event_id"], "$root", "{at}");
            assert_eq!(relation["m.in_reply_to"]["event_id"], "$one", "{at}");
            assert_ne!(relation["is_falling_back"], true, "{at}");
        }
    }

    #[tokio::test]
    async fn a_message_can_be_changed_from_its_thread() {
        let home = Home::with_thread().await;
        home.receive(vec![message("$mine", ME, 500, "on my way", in_thread())])
            .await;
        let loom = &home.loom;
        let view = ChatView {
            room: ROOM,
            thread: Some("$root"),
        };
        let mut thread = home.view(Some("$root")).await;
        let all = thread.until(|all| bodies(all).contains(&"on my way")).await;
        let mine = by(&all, "on my way").id.clone();
        let theirs = by(&all, "yes").id.clone();
        let act = async |id: String, action| loom.item_action(view, &id, action).await;
        // An item of the thread is nothing in the chat.
        home.view(None).await.until(|all| count(all) == 3).await;
        let delete = || ItemAction::Redact { reason: None };
        assert!(loom.item_action(ROOM, &mine, delete()).await.is_err());
        act(mine.clone(), ItemAction::Edit("almost there".into()))
            .await
            .unwrap();
        let edit = &home.sent(1).await[0];
        assert_eq!(edit["m.relates_to"]["rel_type"], "m.replace");
        assert_eq!(edit["m.relates_to"]["event_id"], "$mine");
        assert_eq!(edit["m.new_content"]["body"], "almost there");
        act(theirs, ItemAction::React("+1".into())).await.unwrap();
        let reaction = &home.sent(2).await[1];
        assert_eq!(reaction["m.relates_to"]["event_id"], "$one");
        act(mine, delete()).await.unwrap();
        home.sent(3).await;
        let path = home.sent.lock().unwrap()[2].0.clone();
        assert!(path.contains("/redact/") && path.contains("mine"), "{path}");
        // An answer to something outside would leave the thread.
        let reply = act("$hello".into(), ItemAction::Reply("no".into())).await;
        assert!(reply.is_err());
    }
}
