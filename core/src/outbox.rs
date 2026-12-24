//! Messages waiting in the SDK's send queue whose content depends on something
//! that has not happened yet.
//!
//! A reply to a message that is itself still queued (#459) has no event ID to
//! point at. It is queued at once with a stand-in for that ID and parked:
//! marked as wedged, so the queue, which only ever sends its first request,
//! neither sends it nor passes it. Once the original is sent the reply gets
//! the real ID and goes out; if the original is cancelled it goes out as an
//! ordinary message. The stand-in and the mark are stored with the request, so
//! this survives a restart.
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
            relation::{InReplyTo, Thread},
            room::message::{
                Relation, RoomMessageEventContent, RoomMessageEventContentWithoutRelation,
            },
        },
        serde::Raw,
    },
    send_queue::{LocalEchoContent, RoomSendQueueUpdate, SendQueueUpdate},
};
use matrix_sdk_base::store::{QueueWedgeError, SerializableEventContent};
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

/// The unsent original a queued event replies to.
fn original_of(content: &SerializableEventContent) -> Option<OwnedTransactionId> {
    let content: Value = serde_json::from_str(content.raw().0.json().get()).ok()?;
    original_in(&content)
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
            let result = change.await;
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

    /// Parks the room's replies that still carry a stand-in, and returns the
    /// originals that are no longer queued. The queue must be paused.
    async fn park(&self, room: &Room) -> Result<Vec<OwnedTransactionId>> {
        let client = room.client();
        let store = client.state_store();
        let requests = store.load_send_queue_requests(room.room_id()).await.sdk()?;
        let mut originals = HashSet::new();
        for request in &requests {
            let Some(original) = request.as_event().and_then(original_of) else {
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
        // A photo's own event waits as a dependent of its upload.
        let dependents = store
            .load_dependent_queued_requests(room.room_id())
            .await
            .sdk()?;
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
                _ => continue,
            };
            if let Some(room) = client.get_room(&room_id) {
                self.settle(&room, &original, id.as_ref()).await;
            }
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
            let mut events = requests.iter().flatten().filter_map(|r| r.as_event());
            if !events.any(|content| original_of(content).is_some()) {
                continue;
            }
            if let Err(e) = self.park_replies(&room, async { Ok(()) }).await {
                warn!("recover replies in {}: {e}", room.room_id());
            }
        }
    }
}

async fn release(room: &Room, original: &TransactionId, id: Option<&OwnedEventId>) -> Result<()> {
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
        settle_content(&mut content, id);
        // Replacing the content also takes the mark off and wakes the queue.
        send_handle
            .edit_raw(Raw::new(&content)?.cast_unchecked(), event_type.to_owned())
            .await
            .sdk()?;
    }
    Ok(())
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
    use crate::{LoomClient, TimelineEntry, actions::ItemAction};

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
                .on_builder(|b| b.sqlite_store(&self.store, None))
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
            LoomClient::new(client, self.store.clone())
        }

        async fn reopen(&self, loom: LoomClient) -> LoomClient {
            // A request still being retried would outlive the client.
            let queue = loom.room(ROOM).unwrap().send_queue();
            while queue.is_enabled() {
                sleep(Duration::from_millis(50)).await;
            }
            loom.stop().await;
            drop(loom);
            self.open().await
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

    async fn entries(loom: &LoomClient) -> Vec<TimelineEntry> {
        let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
        loom.subscribe_timeline(ROOM, move |entries| {
            let _ = tx.send(entries);
        })
        .await
        .unwrap();
        // The first snapshot can predate the last change.
        sleep(Duration::from_millis(200)).await;
        let mut last = Vec::new();
        while let Ok(entries) = rx.try_recv() {
            last = entries;
        }
        last
    }

    async fn entry(loom: &LoomClient, body: &str) -> TimelineEntry {
        let entries = entries(loom).await;
        let found = entries.iter().find(|e| e.body == body);
        found
            .unwrap_or_else(|| panic!("no {body}: {entries:#?}"))
            .clone()
    }

    /// The room's messages after the one it starts with.
    async fn listed(loom: &LoomClient) -> Vec<String> {
        let entries = entries(loom).await;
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
                        thumbnail,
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
        assert_eq!(listed(&loom).await, written);
        home.reconnect(&loom).await;
        let before = written.iter().position(|b| b == "refused").unwrap();
        home.accepted(before).await;
        assert_eq!(listed(&loom).await, written);
        home.refuse.store(false, Ordering::SeqCst);
        act(&loom, "refused", ItemAction::Retry).await;
        let sent = home.accepted(written.len()).await;
        assert_eq!(bodies(&sent), written);
        assert_eq!(listed(&loom).await, written);
        loom.stop().await;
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
        act(&loom, "refused", ItemAction::Cancel).await;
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
        let reply = reply_to_unsent(crate::text_message("two", false), &original_id, None).unwrap();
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

    #[test]
    fn a_reply_in_a_thread_stays_there_without_its_original() {
        let root = OwnedEventId::try_from("$root").unwrap();
        let reply = reply_to_unsent(
            crate::text_message("hi", false),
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
