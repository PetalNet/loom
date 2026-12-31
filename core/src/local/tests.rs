use std::{collections::VecDeque, path::PathBuf};

use matrix_sdk::{ruma::room_id, test_utils::mocks::MatrixMockServer};
use matrix_sdk_test::JoinedRoomBuilder;

use super::{connector::Parcel, imessage::IMessage, *};
use crate::{LoomClient, RoomSummary, TimelineEntry, actions::ItemAction};

const SCOPE: &str = "0123456789abcdef0123456789abcdef";
const ME: &str = "mailto:me@example.org";
const ROBIN: &str = "tel:+15550100";
const KEY: [u8; 32] = [7; 32];
/// A minute ago, so that what is sent then can still be changed.
static START: std::sync::LazyLock<u64> = std::sync::LazyLock::new(|| crate::now_ms() - 60_000);

/// An engine that says what it is told to, and notes what it was asked.
#[derive(Default)]
struct Fake {
    asked: Mutex<Vec<Parcel>>,
    answers: Mutex<VecDeque<Result<Value, String>>>,
    /// It has no files to give.
    empty: Mutex<bool>,
    /// Answers wait while this is held.
    gate: Arc<tokio::sync::Mutex<()>>,
}

impl Engine for Fake {
    fn ask(&self, question: Parcel) -> matrix_sdk_common::BoxFuture<'static, Result<Parcel>> {
        let file = question.0["type"] == "file";
        self.asked.lock().unwrap().push(question);
        let answer = match file {
            true if *self.empty.lock().unwrap() => Err(anyhow::anyhow!("not now")),
            true => Ok((json!({}), b"a picture".to_vec())),
            false => match self.answers.lock().unwrap().pop_front() {
                None => Ok((json!({}), Vec::new())),
                Some(answer) => answer
                    .map(|a| (a, Vec::new()))
                    .map_err(|e| anyhow::anyhow!(e)),
            },
        };
        let gate = self.gate.clone();
        Box::pin(async move {
            drop(gate.lock().await);
            answer
        })
    }
}

impl Fake {
    fn asked(&self, kind: &str) -> Vec<Value> {
        let asked = self.asked.lock().unwrap();
        asked
            .iter()
            .map(|(ask, _)| ask.clone())
            .filter(|a| a["type"] == kind)
            .collect()
    }

    fn answer(&self, code: &str) {
        self.answers
            .lock()
            .unwrap()
            .push_back(Ok(json!({"errorCode": code})));
    }

    async fn wait(&self, kind: &str, count: usize) -> Vec<Value> {
        for _ in 0..250 {
            let asked = self.asked(kind);
            if asked.len() >= count {
                return asked;
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        panic!("the engine was asked only {:?}", self.asked.lock().unwrap())
    }
}

struct Dir(PathBuf);
impl Dir {
    fn new() -> Self {
        let id = matrix_sdk::ruma::TransactionId::new();
        let dir = std::env::temp_dir().join(format!("loom-local-{id}"));
        std::fs::create_dir_all(&dir).unwrap();
        Self(dir)
    }
}
impl Drop for Dir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

struct Phone {
    server: MatrixMockServer,
    loom: LoomClient,
    engine: Arc<Fake>,
    dir: Dir,
}

impl Phone {
    async fn new() -> Self {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        client.event_cache().unwrap();
        let dir = Dir::new();
        let loom = LoomClient::new(client, dir.0.clone());
        let engine = Arc::new(Fake::default());
        let phone = Self {
            server,
            loom,
            engine,
            dir,
        };
        phone.open(KEY).await.unwrap();
        phone
    }

    async fn open(&self, key: [u8; 32]) -> Result<()> {
        self.loom
            .open_local(Arc::new(IMessage), self.engine.clone(), &key)
            .await
    }

    fn hear(&self, rows: Value) {
        self.loom.hear_local("imessage", &news(rows)).unwrap();
    }

    async fn rows(&self, done: impl Fn(&[RoomSummary]) -> bool) -> Vec<RoomSummary> {
        let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
        let stop = crate::SubscriptionStop::default();
        self.loom
            .subscribe_rooms_until(stop, move |rows| tx.send(rows).is_ok())
            .await
            .unwrap();
        settle(&mut rx, |rows: &Vec<RoomSummary>| done(rows)).await
    }

    async fn timeline(&self, done: impl Fn(&[TimelineEntry]) -> bool) -> Vec<TimelineEntry> {
        // As the app does, which opens what the list shows.
        self.rows(|rows| rows.iter().any(|r| r.id == room())).await;
        let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
        let stop = crate::SubscriptionStop::default();
        self.loom
            .subscribe_timeline_until(room().as_str(), stop, move |items| tx.send(items).is_ok())
            .await
            .unwrap();
        settle(&mut rx, |items: &Vec<TimelineEntry>| done(items)).await
    }

    async fn message(&self, body: &str, done: impl Fn(&TimelineEntry) -> bool) -> TimelineEntry {
        let items = self
            .timeline(|items| items.iter().any(|i| i.body == body && done(i)))
            .await;
        items.into_iter().find(|i| i.body == body).unwrap()
    }

    /// Nothing of these chats has left for the homeserver.
    async fn kept_to_itself(&self) {
        for request in self.server.server().received_requests().await.unwrap() {
            let said = format!("{} {}", request.url, String::from_utf8_lossy(&request.body));
            for word in [
                "loom.localhost",
                "/send/",
                "/media/",
                "/receipt",
                "/typing",
                "5550100",
            ] {
                assert!(!said.contains(word), "the homeserver was told: {said}");
            }
        }
    }
}

/// The first value `done` is happy with.
async fn settle<T: std::fmt::Debug>(
    rx: &mut tokio::sync::mpsc::UnboundedReceiver<T>,
    done: impl Fn(&T) -> bool,
) -> T {
    let mut last = None;
    while let Ok(Some(value)) = tokio::time::timeout(Duration::from_secs(5), rx.recv()).await {
        if done(&value) {
            return value;
        }
        last = Some(value);
    }
    panic!("it never came to that: {last:#?}")
}

fn room() -> String {
    room_id(&IMessage, &IMessage.direct(SCOPE, ME, ROBIN))
}

fn news(rows: Value) -> Value {
    json!({"connected": true, "historyScope": SCOPE, "messages": rows})
}

fn id(n: u32) -> String {
    format!("00000000-0000-4000-8000-{n:012}")
}

/// A row as the engine has it, with `more` laid over it.
fn row(n: u32, mine: bool, text: &str, more: Value) -> Value {
    let (sender, recipient) = if mine { (ME, ROBIN) } else { (ROBIN, ME) };
    let mut row = json!({
        "id": id(n), "sender": sender, "recipient": recipient, "mine": mine,
        "time": *START + u64::from(n) * 100, "text": text,
        "status": if mine { "submitted" } else { "received" }, "actionable": true,
    });
    row.as_object_mut()
        .unwrap()
        .extend(more.as_object().unwrap().clone());
    row
}

#[tokio::test(flavor = "multi_thread")]
async fn a_chat_no_server_has_is_an_ordinary_chat() {
    let phone = Phone::new().await;
    let server = &phone.server;
    // A server that claims a room of ours, beside a real one.
    server
        .mock_sync()
        .ok(|b| {
            b.add_joined_room(JoinedRoomBuilder::new(room_id!("!real:loom.test")));
            b.add_joined_room(JoinedRoomBuilder::new(room_id!(
                "!forged:imessage.loom.localhost"
            )));
        })
        .mount()
        .await;
    phone.loom.sync_now().await;
    let token = crate::sync_token(phone.loom.client()).await;
    assert!(token.is_some());

    phone.hear(json!([
        row(1, false, "tea?", json!({})),
        row(2, true, "yse", json!({"receipt": "read"})),
        row(3, false, "oops", json!({})),
        row(4, false, "at four", json!({"replyTo": id(2)})),
    ]));
    let rows = phone
        .rows(|r| {
            r.iter()
                .any(|r| r.last_message.as_deref() == Some("at four"))
        })
        .await;
    let ids: HashSet<&str> = rows.iter().map(|r| r.id.as_str()).collect();
    assert_eq!(ids, HashSet::from(["!real:loom.test", room().as_str()]));
    let chat = rows.iter().find(|r| r.id == room()).unwrap();
    assert_eq!(chat.name, "+15550100");
    assert_eq!(chat.network, "imessage");
    assert_eq!(chat.bridge_host.as_deref(), Some("local"));
    assert_eq!(chat.dm_identifiers, [ROBIN]);
    assert!(chat.is_direct && !chat.is_bridge_bot && !chat.invite && !chat.archived);
    assert!(chat.reactions && chat.replies && chat.edits && chat.deletes);
    assert!(!chat.polls && !chat.threads && !chat.formatting);

    // Everything that can happen to a message later.
    phone.hear(json!([
        row(
            2,
            true,
            "yes",
            json!({"receipt": "read", "edited": true, "editCount": 1,
            "reactions": {ROBIN: "heart"}})
        ),
        row(3, false, "Message unsent", json!({"unsent": true})),
    ]));
    let items = phone
        .timeline(|i| i.iter().any(|i| i.edited) && i.iter().any(|i| i.kind == "redacted"))
        .await;
    let yes = items.iter().find(|i| i.body == "yes").unwrap();
    assert!(yes.is_own);
    assert_eq!(yes.delivery.as_deref(), Some("delivered"));
    assert_eq!(
        yes.reactions.keys().collect::<Vec<_>>(),
        ["\u{2764}\u{fe0f}"]
    );
    let four = items.iter().find(|i| i.body == "at four").unwrap();
    assert_eq!(four.reply_to, yes.event_id);
    assert_eq!(four.sender_name.as_deref(), Some("+15550100"));
    assert!(!items.iter().any(|i| i.body == "oops" || i.body == "yse"));

    // The account's place in the homeserver's sync is not ours to move.
    assert_eq!(crate::sync_token(phone.loom.client()).await, token);
    phone.kept_to_itself().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn what_is_sent_reaches_the_engine_once_and_no_server() {
    let phone = Phone::new().await;
    phone.hear(json!([row(1, false, "tea?", json!({}))]));
    phone.rows(|r| r.len() == 1).await;
    phone
        .loom
        .send_text(room().as_str(), "yes please")
        .await
        .unwrap();
    let sent = phone.engine.wait("send", 1).await.remove(0);
    assert_eq!(
        (&sent["text"], &sent["sender"]),
        (&json!("yes please"), &json!(ME))
    );
    assert_eq!(sent["recipient"], ROBIN);
    let remote = sent["id"].as_str().unwrap().to_owned();

    // The engine's own row is the same message, not another.
    let mut own = row(9, true, "yes please", json!({}));
    own["id"] = remote.clone().into();
    phone.hear(json!([own]));
    phone
        .message("yes please", |i| i.delivery.as_deref() == Some("sent"))
        .await;
    own["receipt"] = "delivered".into();
    phone.hear(json!([own]));
    let items = phone
        .timeline(|i| i.iter().any(|i| i.delivery.as_deref() == Some("delivered")))
        .await;
    assert_eq!(items.iter().filter(|i| i.body == "yes please").count(), 1);

    // Nothing asks twice, also not after the app was closed.
    phone.open(KEY).await.unwrap();
    phone.hear(json!([own]));
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert_eq!(phone.engine.asked("send").len(), 1);
    phone.kept_to_itself().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_message_nobody_can_vouch_for_is_not_sent_again() {
    let phone = Phone::new().await;
    phone.hear(json!([row(1, false, "tea?", json!({}))]));
    phone.rows(|r| r.len() == 1).await;
    phone
        .engine
        .answers
        .lock()
        .unwrap()
        .push_back(Err("the engine went away".into()));
    phone
        .loom
        .send_text(room().as_str(), "maybe")
        .await
        .unwrap();
    let failed = phone
        .message("maybe", |i| i.delivery.as_deref() == Some("failed"))
        .await;
    let why = failed.bridge_status.unwrap().message.unwrap();
    assert!(why.contains("Check the chat"), "{why}");
    phone.open(KEY).await.unwrap();
    phone.hear(json!([]));
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert_eq!(phone.engine.asked("send").len(), 1);

    // One that surely was not sent waits for the connection.
    phone.engine.answer("offline");
    phone
        .loom
        .send_text(room().as_str(), "later")
        .await
        .unwrap();
    phone.engine.wait("send", 2).await;
    tokio::time::sleep(Duration::from_millis(200)).await;
    phone.hear(json!([]));
    let sent = phone.engine.wait("send", 3).await;
    assert_eq!(sent[1]["id"], sent[2]["id"]);
    assert_eq!(sent[2]["text"], "later");
}

#[tokio::test(flavor = "multi_thread")]
async fn changes_reach_the_engine_and_its_answer_the_chat() {
    let phone = Phone::new().await;
    phone.hear(json!([
        row(1, false, "tea?", json!({})),
        row(2, true, "yse", json!({}))
    ]));
    phone.message("yse", |_| true).await;
    let (theirs, mine) = {
        let items = phone.timeline(|i| i.iter().any(|i| i.body == "yse")).await;
        let of = |body: &str| items.iter().find(|i| i.body == body).unwrap().id.clone();
        (of("tea?"), of("yse"))
    };
    let phone = &phone;
    let act = |item: String, action: ItemAction| async move {
        phone
            .loom
            .item_action(room().as_str(), &item, action)
            .await
            .unwrap()
    };
    act(theirs.clone(), ItemAction::React("\u{1f44d}".into())).await;
    let asked = phone.engine.wait("reaction", 1).await;
    assert_eq!(
        (&asked[0]["targetId"], &asked[0]["reaction"]),
        (&json!(id(1)), &json!("like"))
    );
    assert_eq!(asked[0]["enable"], true);
    // Not there yet is not the same as taken away.
    phone.hear(json!([row(
        1,
        false,
        "tea?",
        json!({"pendingAction": "reaction"})
    )]));
    phone.hear(json!([row(
        1,
        false,
        "tea?",
        json!({"reactions": {ME: "like"}})
    )]));
    let tea = phone.message("tea?", |i| !i.my_reactions.is_empty()).await;
    assert_eq!(tea.my_reactions, ["\u{1f44d}"]);

    act(mine.clone(), ItemAction::Edit("yes".into())).await;
    let asked = phone.engine.wait("edit", 1).await;
    assert_eq!(
        (&asked[0]["targetId"], &asked[0]["text"]),
        (&json!(id(2)), &json!("yes"))
    );
    phone.hear(json!([row(2, true, "yes", json!({"editCount": 1}))]));
    let items = phone.timeline(|i| i.iter().any(|i| i.edited)).await;
    assert_eq!(items.iter().filter(|i| i.is_own).count(), 1);

    act(mine.clone(), ItemAction::Redact { reason: None }).await;
    let asked = phone.engine.wait("unsend", 1).await;
    assert_eq!(asked[0]["targetId"], id(2));
    phone.kept_to_itself().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn files_stay_on_the_device_both_ways() {
    let phone = Phone::new().await;
    phone.hear(json!([row(1, false, "cat.jpg", json!({"media": {
        "source": "loom-imessage:x", "filename": "cat.jpg", "mimetype": "image/jpeg", "size": 9, "voice": false,
    }}))]));
    let cat = phone.message("cat.jpg", |i| i.kind == "image").await;
    let bytes = phone
        .loom
        .media_bytes(&cat.media.unwrap().source, None)
        .await
        .unwrap();
    assert_eq!(bytes, b"a picture");
    phone
        .loom
        .send_media(
            room().as_str(),
            b"a dog".to_vec(),
            "dog.png",
            "image/png",
            Some("look".into()),
            Some(1),
            Some(1),
            None,
            None,
            None,
            None,
        )
        .await
        .unwrap();
    let sent = phone.engine.wait("sendMedia", 1).await.remove(0);
    assert_eq!(
        (&sent["name"], &sent["caption"]),
        (&json!("dog.png"), &json!("look"))
    );
    let given = |(a, bytes): &Parcel| a["type"] == "sendMedia" && bytes == b"a dog";
    assert!(phone.engine.asked.lock().unwrap().iter().any(given));
    phone.kept_to_itself().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_long_history_is_there_to_page_back_to() {
    let phone = Phone::new().await;
    let rows: Vec<Value> = (1..=450)
        .map(|n| {
            row(
                n,
                false,
                &format!("message {n}"),
                json!({"status": "historical"}),
            )
        })
        .collect();
    phone.hear(rows.into());
    phone.message("message 450", |_| true).await;
    let rows = phone
        .rows(|r| r.first().is_some_and(|r| r.last_message.is_some()))
        .await;
    assert_eq!(rows[0].unread, 0, "history is not news");
    for _ in 0..30 {
        if phone
            .loom
            .paginate_back(room().as_str(), 100)
            .await
            .unwrap()
        {
            break;
        }
    }
    let items = phone
        .timeline(|i| i.iter().any(|i| i.body == "message 1"))
        .await;
    let bodies: Vec<&str> = items
        .iter()
        .filter(|i| i.kind == "text")
        .map(|i| i.body.as_str())
        .collect();
    let all: Vec<String> = (1..=450).map(|n| format!("message {n}")).collect();
    assert_eq!(bodies, all);
}

#[tokio::test(flavor = "multi_thread")]
async fn older_messages_that_come_later_take_their_place() {
    let phone = Phone::new().await;
    let old = |n: u32| {
        row(
            n,
            false,
            &format!("message {n}"),
            json!({"status": "historical"}),
        )
    };
    phone.hear(json!([old(5), old(6)]));
    phone.message("message 6", |_| true).await;
    phone.hear(json!([old(1), old(2)]));
    let items = phone
        .timeline(|i| i.iter().any(|i| i.body == "message 1"))
        .await;
    let bodies: Vec<&str> = items
        .iter()
        .filter(|i| i.kind == "text")
        .map(|i| i.body.as_str())
        .collect();
    assert_eq!(bodies, ["message 1", "message 2", "message 5", "message 6"]);
    phone
        .rows(|r| r[0].last_message.as_deref() == Some("message 6"))
        .await;
}

#[tokio::test(flavor = "multi_thread")]
async fn archives_come_and_go_and_take_no_messages() {
    let phone = Phone::new().await;
    let archive = json!({"id": "old", "title": "The hike", "messages": [
        {"id": id(1), "sender": "Robin", "text": "boots?", "mine": false, "time": 1_600_000_000_000_u64},
        {"id": id(2), "sender": "me", "text": "packed", "mine": true, "time": 1_600_000_001_000_u64, "replyTo": id(1)},
    ]});
    let hear = |rows: Value, archives: Value| {
        let mut news = news(rows);
        news["archives"] = archives;
        phone.loom.hear_local("imessage", &news).unwrap();
    };
    // One of them is in a chat of the login too.
    hear(
        json!([row(1, false, "boots?", json!({}))]),
        json!([archive]),
    );
    let rows = phone
        .rows(|r| r.len() == 2 && r.iter().all(|r| r.last_message.is_some()))
        .await;
    let hike = rows.iter().find(|r| r.name == "The hike").unwrap();
    assert_eq!(
        (hike.unread, hike.last_message.as_deref()),
        (0, Some("packed"))
    );
    assert!(hike.read_only && rows.iter().any(|r| !r.read_only));
    assert!(
        phone
            .loom
            .send_text(hike.id.as_str(), "hello?")
            .await
            .is_err()
            || {
                tokio::time::sleep(Duration::from_millis(300)).await;
                phone.engine.asked("send").is_empty()
            }
    );
    hear(json!([]), json!([]));
    phone
        .rows(|r| r.len() == 1 && r[0].name != "The hike")
        .await;
}

#[tokio::test(flavor = "multi_thread")]
async fn another_login_cannot_write_in_the_chats_of_the_first() {
    let phone = Phone::new().await;
    phone.hear(json!([row(1, false, "tea?", json!({}))]));
    phone.message("tea?", |_| true).await;
    let mut other = news(json!([]));
    other["historyScope"] = "another".into();
    phone.loom.hear_local("imessage", &other).unwrap();
    let _ = phone.loom.send_text(room().as_str(), "hello?").await;
    tokio::time::sleep(Duration::from_millis(400)).await;
    assert!(phone.engine.asked("send").is_empty());
    phone.message("tea?", |_| true).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn news_during_a_long_poll_is_not_its_answer() {
    let phone = Arc::new(Phone::new().await);
    phone
        .server
        .mock_sync()
        .ok_and_run(phone.loom.client(), |_| {})
        .await;
    phone.server.server().reset().await;
    let wait = Duration::from_secs(2);
    let answer = wiremock::ResponseTemplate::new(200)
        .set_delay(wait)
        .set_body_json(json!({"next_batch": "after"}));
    wiremock::Mock::given(wiremock::matchers::path("/_matrix/client/v3/sync"))
        .respond_with(answer)
        .mount(phone.server.server())
        .await;
    let polling = phone.clone();
    let poll = tokio::spawn(async move { polling.loom.sync_now().await });
    tokio::time::sleep(Duration::from_millis(500)).await;
    phone.hear(json!([row(1, false, "tea?", json!({}))]));
    phone.message("tea?", |_| true).await;
    assert!(!poll.is_finished());
    assert!(
        phone.loom.sync_from.borrow().is_some(),
        "taken for the server's answer"
    );
    poll.await.unwrap();
    assert_eq!(
        crate::sync_token(phone.loom.client()).await.as_deref(),
        Some("after")
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn reading_tells_the_sender_only_when_asked_to() {
    let phone = Phone::new().await;
    phone.hear(json!([row(1, false, "tea?", json!({}))]));
    let rows = phone
        .rows(|r| r.first().is_some_and(|r| r.unread == 1))
        .await;
    assert_eq!(rows[0].unread, 1);
    phone.message("tea?", |_| true).await;
    phone.loom.mark_read(&room(), true, None).await.unwrap();
    phone
        .rows(|r| r.first().is_some_and(|r| r.unread == 0))
        .await;
    assert!(phone.engine.asked("read").is_empty());
    phone.hear(json!([row(2, false, "or coffee", json!({}))]));
    phone.message("or coffee", |_| true).await;
    phone.loom.mark_read(&room(), false, None).await.unwrap();
    let read = phone.engine.wait("read", 1).await;
    assert_eq!(read[0]["targetId"], id(2));
    phone.kept_to_itself().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_chat_is_muted_and_archived_on_the_device() {
    let phone = Phone::new().await;
    phone.hear(json!([row(1, false, "tea?", json!({}))]));
    phone.rows(|r| r.len() == 1).await;
    phone.loom.set_muted(&room(), true).await.unwrap();
    phone.loom.mark_unread(&room()).await.unwrap();
    phone.rows(|r| r[0].muted && r[0].marked_unread).await;
    phone.loom.set_archived(&room(), true).await.unwrap();
    phone.rows(|r| r[0].archived).await;
    phone.kept_to_itself().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn signing_out_leaves_nothing() {
    let phone = Phone::new().await;
    phone.hear(json!([row(1, false, "tea?", json!({}))]));
    phone.message("tea?", |_| true).await;
    phone.loom.erase_local("imessage").await.unwrap();
    assert!(phone.loom.client().rooms().is_empty());
    assert_eq!(std::fs::read_dir(&phone.dir.0).unwrap().count(), 0);
    // Without the login, its room is refused and not the homeserver's to
    // answer.
    assert!(phone.loom.hear_local("imessage", &news(json!([]))).is_err());
    phone.kept_to_itself().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn the_copy_on_disk_can_only_be_read_with_its_key() {
    let phone = Phone::new().await;
    phone.hear(json!([row(1, false, "a quiet word", json!({}))]));
    phone.message("a quiet word", |_| true).await;
    phone.loom.locals.close_all();
    for file in std::fs::read_dir(&phone.dir.0).unwrap() {
        // SQLite takes its working files away as it closes.
        let Ok(bytes) = std::fs::read(file.unwrap().path()) else {
            continue;
        };
        let text = String::from_utf8_lossy(&bytes);
        for word in ["quiet", "5550100", "me@example.org", SCOPE] {
            assert!(!text.contains(word), "{word} is on disk");
        }
    }
    // A key made since can read none of it, so it starts over.
    phone.open([8; 32]).await.unwrap();
    phone.rows(|r| r.is_empty()).await;
    phone.hear(json!([row(2, false, "and another", json!({}))]));
    phone.message("and another", |_| true).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_chat_that_moved_here_is_as_read_and_as_hidden_as_it_was() {
    let phone = Phone::new().await;
    let hash = room()[1..65].to_owned();
    let mut moved = news(json!([
        row(1, false, "tea?", json!({})),
        row(2, false, "or coffee", json!({})),
        row(3, false, "anyone?", json!({})),
    ]));
    moved["readThrough"] = json!({hash: *START + 200});
    phone.loom.hear_local("imessage", &moved).unwrap();
    let rows = phone
        .rows(|r| r.first().is_some_and(|r| r.unread == 1))
        .await;
    let own: Value = serde_json::from_str(rows[0].bridge_account.as_deref().unwrap()).unwrap();
    assert_eq!(own, json!(["imessage", ME]));
    assert!(!rows[0].read_only);
    // It is told once; a later reading is not undone by it.
    phone.loom.mark_read(&room(), true, None).await.unwrap();
    phone.rows(|r| r[0].unread == 0).await;
    phone.loom.hear_local("imessage", &moved).unwrap();
    tokio::time::sleep(Duration::from_millis(300)).await;
    phone.rows(|r| r[0].unread == 0).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_chat_nothing_was_written_in_goes_again() {
    let phone = Phone::new().await;
    phone.hear(json!([]));
    let chat = || IMessage.direct(SCOPE, ME, ROBIN);
    let id = phone.loom.begin_local("imessage", chat()).await.unwrap();
    assert_eq!(id, room());
    phone.rows(|r| r.len() == 1).await;
    phone.loom.drop_unused_local(&id).await.unwrap();
    phone.rows(|r| r.is_empty()).await;
    phone.loom.begin_local("imessage", chat()).await.unwrap();
    phone.rows(|r| r.len() == 1).await;
    phone.loom.send_text(&id, "hello").await.unwrap();
    phone.engine.wait("send", 1).await;
    phone.loom.drop_unused_local(&id).await.unwrap();
    phone.message("hello", |_| true).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_place_goes_as_text_and_comes_back_as_a_place() {
    let phone = Phone::new().await;
    phone.hear(json!([
        row(
            1,
            false,
            "Location: 37.95, -91.77\ngeo:37.95,-91.77",
            json!({})
        ),
        row(2, false, "see geo:1,2\ngeo:1,2", json!({})),
    ]));
    let place = phone
        .timeline(|i| i.iter().any(|i| i.kind == "location"))
        .await;
    assert_eq!(place.iter().filter(|i| i.kind == "location").count(), 1);
    phone
        .loom
        .send_location(&room(), "Location: 1.5, 2.5", "geo:1.5,2.5")
        .await
        .unwrap();
    let sent = phone.engine.wait("send", 1).await;
    assert_eq!(sent[0]["text"], "Location: 1.5, 2.5\ngeo:1.5,2.5");
    phone.kept_to_itself().await;
}

/// News without a connection, so that what is sent waits.
fn cut_off() -> Value {
    json!({"connected": false, "historyScope": SCOPE, "messages": []})
}

#[tokio::test(flavor = "multi_thread")]
async fn what_waits_to_be_sent_can_be_changed_or_taken_back_first() {
    let phone = Phone::new().await;
    phone.hear(json!([row(1, false, "tea?", json!({}))]));
    phone.message("tea?", |_| true).await;
    phone.loom.hear_local("imessage", &cut_off()).unwrap();
    let chat = room();
    for text in ["a mistake", "yse", "see you"] {
        phone.loom.send_text(chat.as_str(), text).await.unwrap();
    }
    let items = phone
        .timeline(|i| {
            i.iter()
                .filter(|i| i.is_own && i.event_id.is_some())
                .count()
                == 3
        })
        .await;
    let of = |body: &str| items.iter().find(|i| i.body == body).unwrap().id.clone();
    let (mistake, typo) = (of("a mistake"), of("yse"));
    let act = |item, action| phone.loom.item_action(chat.as_str(), item, action);
    act(&mistake, ItemAction::Redact { reason: None })
        .await
        .unwrap();
    act(&typo, ItemAction::Edit("yes".into())).await.unwrap();
    phone
        .timeline(|i| i.iter().any(|i| i.body == "yes") && !i.iter().any(|i| i.body == "a mistake"))
        .await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    phone.hear(json!([]));
    let sent = phone.engine.wait("send", 2).await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    let texts: Vec<&Value> = sent.iter().map(|s| &s["text"]).collect();
    assert_eq!(texts, ["yes", "see you"]);
    assert_eq!(phone.engine.asked("send").len(), 2);
    assert!(phone.engine.asked("unsend").is_empty() && phone.engine.asked("edit").is_empty());
    phone.kept_to_itself().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_message_that_was_not_taken_back_is_shown_again() {
    let phone = Phone::new().await;
    phone.hear(json!([row(1, true, "keep this", json!({}))]));
    let item = phone.message("keep this", |_| true).await;
    phone.engine.answer("invalid_target");
    let undo = || ItemAction::Redact { reason: None };
    phone
        .loom
        .item_action(room().as_str(), &item.id, undo())
        .await
        .unwrap();
    phone.engine.wait("unsend", 1).await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    let item = phone.message("keep this", |_| true).await;
    // The next time it is taken, and its words go for good.
    phone
        .loom
        .item_action(room().as_str(), &item.id, undo())
        .await
        .unwrap();
    phone.engine.wait("unsend", 2).await;
    phone.hear(json!([row(
        1,
        true,
        "Message unsent",
        json!({"unsent": true})
    )]));
    phone
        .timeline(|i| i.iter().all(|i| i.body != "keep this"))
        .await;
}

#[tokio::test(flavor = "multi_thread")]
async fn one_that_cannot_be_sent_does_not_hold_up_the_rest() {
    let phone = Phone::new().await;
    phone.hear(json!([row(1, false, "tea?", json!({}))]));
    phone.rows(|r| r.len() == 1).await;
    phone.engine.answer("not_this_login");
    phone
        .loom
        .send_text(room().as_str(), "from nowhere")
        .await
        .unwrap();
    phone
        .loom
        .send_text(room().as_str(), "from here")
        .await
        .unwrap();
    let sent = phone.engine.wait("send", 2).await;
    assert_eq!(sent[1]["text"], "from here");
    let failed = |i: &TimelineEntry| i.delivery.as_deref() == Some("failed_permanent");
    let item = phone.message("from nowhere", failed).await;
    // It never left, so nobody is asked to take it back.
    let undo = ItemAction::Redact { reason: None };
    phone
        .loom
        .item_action(room().as_str(), &item.id, undo)
        .await
        .unwrap();
    phone
        .timeline(|i| i.iter().all(|i| i.body != "from nowhere"))
        .await;
    assert!(phone.engine.asked("unsend").is_empty());

    // Nor does what waits for a login that is gone.
    phone.loom.hear_local("imessage", &cut_off()).unwrap();
    phone
        .loom
        .send_text(room().as_str(), "too late")
        .await
        .unwrap();
    phone.message("too late", |i| i.event_id.is_some()).await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    let mut other = news(json!([]));
    other["historyScope"] = "another".into();
    phone.loom.hear_local("imessage", &other).unwrap();
    phone.message("too late", failed).await;
    assert_eq!(phone.engine.asked("send").len(), 2);
}

#[tokio::test(flavor = "multi_thread")]
async fn no_server_is_asked_for_a_picture_that_does_not_load() {
    let phone = Phone::new().await;
    phone.hear(json!([row(1, false, "cat.jpg", json!({"media": {
        "source": "loom-imessage:x", "filename": "cat.jpg", "mimetype": "image/jpeg", "size": 9, "voice": false,
    }}))]));
    let cat = phone.message("cat.jpg", |i| i.kind == "image").await;
    let source = cat.media.unwrap().source;
    *phone.engine.empty.lock().unwrap() = true;
    assert!(
        phone
            .loom
            .media_bytes(&source, Some((1200, 900)))
            .await
            .is_err()
    );
    assert!(phone.loom.media_bytes(&source, None).await.is_err());
    phone.kept_to_itself().await;
    *phone.engine.empty.lock().unwrap() = false;
    let bytes = phone
        .loom
        .media_bytes(&source, Some((1200, 900)))
        .await
        .unwrap();
    assert_eq!(bytes, b"a picture");

    // Signing out takes the copy that made, also with the network closed.
    phone.loom.locals.close_all();
    phone.loom.erase_local("imessage").await.unwrap();
    assert!(phone.loom.media_bytes(&source, None).await.is_err());
    phone.kept_to_itself().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn leaving_a_new_chat_at_once_keeps_what_was_sent() {
    let phone = Phone::new().await;
    phone.hear(json!([]));
    let chat = IMessage.direct(SCOPE, ME, ROBIN);
    let id = phone.loom.begin_local("imessage", chat).await.unwrap();
    phone.loom.send_text(&id, "hello").await.unwrap();
    phone.loom.drop_unused_local(&id).await.unwrap();
    let sent = phone.engine.wait("send", 1).await;
    assert_eq!(sent[0]["text"], "hello");
    phone.message("hello", |_| true).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_change_waits_for_the_one_before_it() {
    let phone = Phone::new().await;
    phone.hear(json!([row(1, true, "yse", json!({}))]));
    let item = phone.message("yse", |_| true).await;
    phone.engine.answer("action_pending");
    let edit = ItemAction::Edit("yes".into());
    phone
        .loom
        .item_action(room().as_str(), &item.id, edit)
        .await
        .unwrap();
    phone
        .loom
        .send_text(room().as_str(), "see you")
        .await
        .unwrap();
    let asked = phone.engine.wait("edit", 2).await;
    assert_eq!(asked[0], asked[1]);
    phone.engine.wait("send", 1).await;
    // Once it went through, it is not asked for again.
    tokio::time::sleep(Duration::from_millis(1200)).await;
    assert_eq!(phone.engine.asked("edit").len(), 2);
}

#[tokio::test(flavor = "multi_thread")]
async fn a_voice_note_is_one_whatever_its_type() {
    let phone = Phone::new().await;
    phone.hear(json!([
        row(1, false, "", json!({"media": {"source": "loom-imessage:x",
            "filename": "note.bin", "mimetype": "application/octet-stream", "size": 9, "voice": true}})),
        row(2, false, "[Attachment]", json!({})),
    ]));
    phone.message("note.bin", |i| i.kind == "audio").await;
    phone
        .message("Attachment unavailable", |i| i.kind == "text")
        .await;
}

#[test]
fn imessage_has_limits_of_its_own() {
    let allows = |action: &Action, age, edits| {
        IMessage
            .check(action, Some(connector::Target { age, edits }))
            .is_ok()
    };
    let edit = |body: &str| Action::Edit {
        target: id(1),
        body: body.into(),
    };
    let minutes = |n: u64| n * 60_000;
    assert!(allows(&edit("yes"), minutes(14), 4));
    assert!(!allows(&edit("yes"), minutes(15), 0));
    assert!(!allows(&edit("yes"), 0, 5));
    assert!(!allows(&edit(""), 0, 0));
    let unsend = Action::Unsend { target: id(1) };
    assert!(allows(&unsend, minutes(1), 0));
    assert!(!allows(&unsend, minutes(2), 0));
}

#[tokio::test(flavor = "multi_thread")]
async fn an_unsend_that_was_lost_on_its_way_shows_the_message_again() {
    let phone = Phone::new().await;
    phone.hear(json!([row(1, true, "keep this", json!({}))]));
    let item = phone.message("keep this", |_| true).await;
    let undo = ItemAction::Redact { reason: None };
    phone
        .loom
        .item_action(room().as_str(), &item.id, undo)
        .await
        .unwrap();
    phone.engine.wait("unsend", 1).await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    // The engine was started again, and knows of no change under way.
    phone.hear(json!([row(1, true, "keep this", json!({}))]));
    phone.message("keep this", |_| true).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn what_is_deleted_while_it_goes_out_does_not_go_later() {
    let phone = Phone::new().await;
    phone.hear(json!([row(1, false, "tea?", json!({}))]));
    phone.rows(|r| r.len() == 1).await;
    let gate = phone.engine.gate.clone().lock_owned().await;
    phone.engine.answer("offline");
    let chat = room();
    phone
        .loom
        .send_text(chat.as_str(), "a mistake")
        .await
        .unwrap();
    phone.engine.wait("send", 1).await;
    let item = phone.message("a mistake", |i| i.event_id.is_some()).await;
    let undo = ItemAction::Redact { reason: None };
    phone
        .loom
        .item_action(chat.as_str(), &item.id, undo)
        .await
        .unwrap();
    phone
        .timeline(|i| i.iter().all(|i| i.body != "a mistake"))
        .await;
    tokio::time::sleep(Duration::from_millis(300)).await;
    drop(gate);
    tokio::time::sleep(Duration::from_millis(300)).await;
    phone.hear(json!([]));
    phone
        .loom
        .send_text(chat.as_str(), "see you")
        .await
        .unwrap();
    let sent = phone.engine.wait("send", 2).await;
    assert_eq!(sent[1]["text"], "see you");
    assert!(phone.engine.asked("unsend").is_empty());
    phone
        .timeline(|i| i.iter().all(|i| i.body != "a mistake"))
        .await;
}

/// All of a phone's chats from before they were rooms, in one go and in the
/// form Loom saved them in then.
#[tokio::test(flavor = "multi_thread")]
async fn everything_a_phone_had_moves_here_once() {
    const CHATS: u32 = 40;
    const EACH: u32 = 60;
    let phone = Phone::new().await;
    let own = [ME, "tel:+15550199"];
    let peer = |chat: u32| format!("tel:+1555020{chat:04}");
    let of = |chat: u32| (own[(chat % 2) as usize], peer(chat));
    let mut rows = Vec::new();
    for n in 0..CHATS * EACH {
        let (chat, k) = (n % CHATS, n / CHATS);
        let (me, peer) = of(chat);
        let mine = k % 3 == 0;
        let mut row = json!({
            "id": id(n), "mine": mine, "actionable": false,
            "sender": if mine { me } else { &peer },
            "recipient": if mine { &peer } else { me },
            "time": 1_700_000_000_000_u64 + u64::from(n) * 1000,
            "text": format!("text {n}"),
            "status": if mine { "submitted" } else { "received" },
        });
        let more = match k % 12 {
            1 => json!({"edited": true}),
            2 => json!({"unsent": true, "text": "Message unsent"}),
            3 => json!({"status": "uncertain"}),
            4 => json!({"replyTo": id(n - CHATS), "reactions": {me: "heart"}}),
            5 => json!({"text": "[Attachment]"}),
            6 => json!({"receipt": "read"}),
            7 => json!({"media": {"source": format!("loom-imessage:{n:032}"),
                "filename": "a.jpg", "mimetype": "image/jpeg", "size": 9, "voice": false}}),
            8 => json!({"status": "historical", "restored": true}),
            _ => json!({}),
        };
        row.as_object_mut()
            .unwrap()
            .extend(more.as_object().unwrap().clone());
        rows.push(row);
    }
    let rooms: Vec<String> = (0..CHATS)
        .map(|chat| {
            let (me, peer) = of(chat);
            room_id(&IMessage, &IMessage.direct(SCOPE, me, &peer))
        })
        .collect();
    // All but the newest message of every chat was read.
    let read = 1_700_000_000_000_u64 + u64::from(CHATS * (EACH - 1)) * 1000 - 1;
    let mut all = news(rows.into());
    all["readThrough"] = rooms
        .iter()
        .map(|room| (room[1..65].to_owned(), json!(read)))
        .collect::<serde_json::Map<_, _>>()
        .into();
    all["archives"] = json!([{"id": "old", "title": "The hike", "messages":
        (0..500).map(|n| json!({"id": id(900_000 + n), "sender": "Robin", "mine": n % 2 == 0,
            "text": format!("step {n}"), "time": 1_600_000_000_000_u64 + u64::from(n)}))
        .collect::<Vec<_>>()}]);

    // Again after the app was closed, however far it had got.
    phone.loom.hear_local("imessage", &all).unwrap();
    phone.open(KEY).await.unwrap();
    phone.loom.hear_local("imessage", &all).unwrap();
    let list = phone
        .rows(|r| r.len() as u32 == CHATS + 1 && r.iter().all(|r| r.last_message.is_some()))
        .await;
    for (chat, room) in rooms.iter().enumerate() {
        let row = list.iter().find(|r| r.id == *room).unwrap();
        assert_eq!(row.dm_identifiers, [peer(chat as u32)]);
        assert_eq!(row.unread, 1, "only what was unread is");
        let newest = CHATS * (EACH - 1) + chat as u32;
        assert_eq!(row.last_message, Some(format!("text {newest}")));
        let events = every(&phone, room).await;
        let mut said: Vec<&Value> = events
            .iter()
            .filter(|e| {
                e["type"] == "m.room.message"
                    && e["content"]["m.relates_to"]["rel_type"] != "m.replace"
            })
            .collect();
        said.reverse();
        assert_eq!(said.len() as u32, EACH, "every message, and once");
        for (k, event) in said.iter().enumerate() {
            let n = k as u32 * CHATS + chat as u32;
            assert_eq!(
                event["origin_server_ts"],
                1_700_000_000_000_u64 + u64::from(n) * 1000
            );
            let body = event["content"]["body"].as_str().unwrap_or_default();
            match k % 12 {
                2 => assert_eq!(body, ""),
                5 => assert_eq!(body, "Attachment unavailable"),
                7 => assert_eq!(event["content"]["msgtype"], "m.image"),
                _ => assert_eq!(body, format!("text {n}")),
            }
            let answers = &event["content"]["m.relates_to"]["m.in_reply_to"]["event_id"];
            assert_eq!(answers.is_string(), k % 12 == 4);
            if k % 12 == 4 {
                assert_eq!(*answers, said[k - 1]["event_id"]);
            }
        }
        let marks = |kind: &str| events.iter().filter(|e| e["type"] == kind).count() as u32;
        assert_eq!(marks("m.reaction"), EACH / 12);
        let edits = events
            .iter()
            .filter(|e| e["content"]["m.relates_to"]["rel_type"] == "m.replace");
        assert_eq!(edits.count() as u32, EACH / 12);
    }
    let hike = list.iter().find(|r| r.name == "The hike").unwrap();
    assert!(hike.read_only && hike.unread == 0);
    assert_eq!(every(&phone, &hike.id).await.len(), 500);
    assert!(phone.engine.asked("send").is_empty());
    phone.kept_to_itself().await;
}

/// All events of a room, the newest first.
async fn every(phone: &Phone, room: &str) -> Vec<Value> {
    use matrix_sdk::room::MessagesOptions;
    let room = RoomId::parse(room).unwrap();
    let room = phone.loom.client().get_room(&room).unwrap();
    let (mut all, mut from) = (Vec::new(), None);
    loop {
        let mut options = MessagesOptions::backward().from(from.as_deref());
        options.limit = 100_u32.into();
        let page = room.messages(options).await.unwrap();
        all.extend(
            page.chunk
                .iter()
                .map(|e| serde_json::from_str::<Value>(e.raw().json().get()).unwrap()),
        );
        from = page.end;
        if from.is_none() {
            return all;
        }
    }
}

/// An edit made while Loom was closed can come back from what it saved, with
/// nothing but that there was one.
#[tokio::test(flavor = "multi_thread")]
async fn an_edit_without_its_count_is_taken() {
    let phone = Phone::new().await;
    phone.hear(json!([row(1, false, "at fuor", json!({}))]));
    phone.message("at fuor", |i| !i.edited).await;
    phone.hear(json!([row(1, false, "at four", json!({"edited": true}))]));
    phone.message("at four", |i| i.edited).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn the_last_edit_is_what_goes_out() {
    let phone = Phone::new().await;
    phone.hear(json!([row(1, false, "tea?", json!({}))]));
    phone.rows(|r| r.len() == 1).await;
    let held = phone.engine.gate.clone().lock_owned().await;
    phone.engine.answer("offline");
    phone.loom.send_text(room().as_str(), "a").await.unwrap();
    phone.engine.wait("send", 1).await;
    // While it is out, and again when it turns out not to have left.
    let edit = async |from: &str, to: &str| {
        let item = phone.message(from, |i| i.event_id.is_some()).await;
        let edit = ItemAction::Edit(to.into());
        phone
            .loom
            .item_action(room().as_str(), &item.id, edit)
            .await
            .unwrap();
        phone.message(to, |_| true).await;
    };
    edit("a", "b").await;
    drop(held);
    tokio::time::sleep(Duration::from_millis(300)).await;
    edit("b", "c").await;
    phone.hear(json!([]));
    let sent = phone.engine.wait("send", 2).await;
    assert_eq!(sent[1]["text"], "c");
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert!(phone.engine.asked("edit").is_empty());
}

#[tokio::test(flavor = "multi_thread")]
async fn a_chat_can_be_set_up_as_soon_as_it_was_heard_of() {
    let phone = Phone::new().await;
    let one = |n: u32| {
        let peer = format!("tel:+1415555{n:04}");
        row(n, false, "tea?", json!({"sender": peer}))
    };
    phone.hear((0..40).map(one).collect());
    phone.loom.local_shown("imessage").await;
    let ids: Vec<String> = phone
        .loom
        .client
        .rooms()
        .iter()
        .map(|r| r.room_id().to_string())
        .collect();
    assert_eq!(ids.len(), 40);
    for id in &ids {
        phone.loom.set_muted(id, true).await.unwrap();
        phone.loom.set_low_priority(id, true).await.unwrap();
        phone.loom.set_archived(id, true).await.unwrap();
        phone.loom.mark_unread(id).await.unwrap();
    }
    phone
        .rows(|r| r.len() == 40 && r.iter().all(|r| r.muted && r.archived && r.marked_unread))
        .await;
    phone.kept_to_itself().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn an_answer_is_after_what_it_answers() {
    let phone = Phone::new().await;
    // What came in was delivered again after both answers to it, and saved
    // with that time.
    phone.hear(json!([
        row(1, false, "tea?", json!({})),
        row(2, true, "answer to four", json!({"replyTo": id(7)})),
        row(3, true, "answer to three", json!({"replyTo": id(6)})),
        row(4, false, "one", json!({})),
        row(5, false, "two", json!({})),
        row(6, false, "three", json!({})),
        row(7, false, "four", json!({})),
        row(8, false, "five", json!({})),
        // Two that say they answer each other end somewhere.
        row(9, false, "a", json!({"replyTo": id(10)})),
        row(10, false, "b", json!({"replyTo": id(9)})),
    ]));
    phone.message("b", |_| true).await;
    let mut said = every(&phone, &room()).await;
    said.reverse();
    let said: Vec<(&str, u64)> = said
        .iter()
        .filter(|e| e["type"] == "m.room.message")
        .map(|e| {
            let body = e["content"]["body"].as_str().unwrap();
            (body, e["origin_server_ts"].as_u64().unwrap())
        })
        .collect();
    let order: Vec<&str> = said.iter().map(|(body, _)| *body).collect();
    assert_eq!(
        order[..8],
        [
            "tea?",
            "one",
            "two",
            "three",
            "four",
            "answer to four",
            "answer to three",
            "five"
        ]
    );
    assert_eq!(order.len(), 10);
    assert!(said.is_sorted_by_key(|(_, time)| *time));
}

#[tokio::test(flavor = "multi_thread")]
async fn only_what_was_sent_in_one_go_moves_with_what_was_answered() {
    let phone = Phone::new().await;
    let later = |n: u32, by: u64| json!({"time": *START + u64::from(n) * 100 + by});
    phone.hear(json!([
        row(1, true, "sure", json!({"replyTo": id(3)})),
        row(2, false, "home yet?", later(2, 0)),
        row(3, false, "dinner?", later(3, 3_600_000)),
    ]));
    phone.message("dinner?", |_| true).await;
    let mut said = every(&phone, &room()).await;
    said.reverse();
    let order: Vec<&str> = said
        .iter()
        .filter(|e| e["type"] == "m.room.message")
        .map(|e| e["content"]["body"].as_str().unwrap())
        .collect();
    assert_eq!(order, ["dinner?", "sure", "home yet?"]);
}

#[tokio::test(flavor = "multi_thread")]
async fn multi_attachment_imessage_renders_each_file_with_caption_on_first() {
    let phone = Phone::new().await;
    let first = format!("loom-imessage:{}", "a".repeat(32));
    let second = format!("loom-imessage:{}", "b".repeat(32));
    phone.hear(json!([row(
        1,
        false,
        "Two trail photos",
        json!({
            "attachments": [
                {"source": first, "filename": "cedar.jpg", "mimetype": "image/jpeg",
                 "size": 100, "voice": false, "caption": "Two trail photos"},
                {"source": second, "filename": "fern.jpg", "mimetype": "image/jpeg",
                 "size": 200, "voice": false},
            ],
            "unavailableAttachments": 1,
        }),
    )]));
    let items = phone
        .timeline(|list| {
            list.iter().filter(|i| i.kind == "image").count() == 2
                && list.iter().any(|i| i.body == "Attachment unavailable")
        })
        .await;
    let images: Vec<_> = items.iter().filter(|i| i.kind == "image").collect();
    assert_eq!(images.len(), 2);
    let m0 = images[0].media.as_ref().unwrap();
    let m1 = images[1].media.as_ref().unwrap();
    assert_eq!(m0.filename, "cedar.jpg");
    assert_eq!(m0.caption.as_deref(), Some("Two trail photos"));
    assert_eq!(m1.filename, "fern.jpg");
    assert_eq!(m1.caption, None);
    assert_ne!(m0.source, m1.source);
    assert_eq!(images[0].ts, images[1].ts);
    // Both attachments download independently through the local engine.
    assert_eq!(
        phone.loom.media_bytes(&m0.source, None).await.unwrap(),
        b"a picture"
    );
    assert_eq!(
        phone.loom.media_bytes(&m1.source, None).await.unwrap(),
        b"a picture"
    );
    let asked: Vec<_> = phone
        .engine
        .asked("file")
        .into_iter()
        .map(|q| q["source"].as_str().unwrap().to_owned())
        .collect();
    assert_eq!(asked, vec![first, second]);
    for item in &items {
        assert!(!item.body.contains("[Attachment]"));
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn raw_attachment_placeholders_are_cleaned_without_leaking() {
    let phone = Phone::new().await;
    phone.hear(json!([
        row(
            1,
            false,
            "[Attachment][Attachment]Photos from lunch",
            json!({})
        ),
        row(2, false, "[Attachment][Attachment]", json!({})),
        row(3, false, "Notes\n[Attachment unavailable]", json!({})),
        row(
            4,
            false,
            "cedar.jpg",
            json!({"media": {
                "source": format!("loom-imessage:{}", "c".repeat(32)),
                "filename": "cedar.jpg", "mimetype": "image/jpeg",
                "size": 12, "voice": false, "caption": "[Attachment]Sunny patio",
            }})
        ),
    ]));
    phone
        .message("Attachment unavailable\nPhotos from lunch", |i| {
            i.kind == "text"
        })
        .await;
    phone
        .message("Attachment unavailable", |i| i.kind == "text")
        .await;
    phone
        .message("Notes\nAttachment unavailable", |i| i.kind == "text")
        .await;
    let photo = phone.message("Sunny patio", |i| i.kind == "image").await;
    assert_eq!(
        photo.media.as_ref().unwrap().caption.as_deref(),
        Some("Sunny patio")
    );
    let all = phone.timeline(|list| list.len() >= 4).await;
    for item in &all {
        assert!(!item.body.contains("[Attachment]"));
        assert!(!item.body.contains("[Attachment unavailable]"));
    }
}
