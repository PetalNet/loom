//! Networks that run on this device, such as iMessage.
//!
//! Their chats are ordinary Matrix rooms to everything above this module:
//! what a network says becomes Matrix events, handed to the same client as
//! the homeserver's, and what the account does in such a room comes back
//! here instead of going to the homeserver. There is no server for them, and
//! the homeserver never learns of them. See `docs/local-networks.md`.
//!
//! - [`connector`]: what a network has to say for itself.
//! - [`store`]: Loom's own encrypted copy, which everything is read from.
//! - [`answer`]: the SDK's requests about these rooms, answered here.

mod answer;
pub mod connector;
pub mod imessage;
pub mod sharing;
mod store;
#[cfg(test)]
mod tests;

use std::{
    collections::{BTreeMap, HashMap, HashSet},
    path::Path,
    sync::{Arc, Mutex, MutexGuard, Weak},
    time::Duration,
};

use anyhow::{Context, Result};
use matrix_sdk::{
    Client,
    local_rooms::SUFFIX,
    ruma::{
        RoomId,
        api::{IncomingResponseExt as _, client::sync::sync_events::msc4186::Response},
    },
};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use tokio::sync::{Notify, watch};
use tracing::warn;

use crate::bridged::MSS;
use connector::{
    Action, Body, Change, Chat, Connector, Engine, File, Message, Person, Progress, Verdict,
};
use store::{Store, digest, short};

/// The login whose chats can be written in.
const LOGIN: &str = "login";

/// The room's own mute, which a homeserver's push rules cannot hold.
pub(crate) const MUTED: &str = "dev.petalnet.loom.muted";

/// In a room's `m.bridge`, the account's own address in it.
pub(crate) const OWN: &str = "dev.petalnet.loom.own";

/// The most events handed to the SDK at once. The rest of a long history is
/// there for it to page back to.
const PAGE: usize = 200;

/// How long the engine may take to answer before nobody knows what it did.
const PATIENCE: Duration = Duration::from_secs(5 * 60);

/// How long to wait after a failure: at first, and at most.
const RETRY: (Duration, Duration) = (Duration::from_secs(5), Duration::from_secs(600));
/// How long a change waits for an earlier one to the same message.
const BUSY: (Duration, u32) = (Duration::from_secs(1), 20);

/// What this module keeps of a room.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
struct Room {
    chat: Chat,
    /// Nothing can be sent to it: it is an archive, or of a login that is
    /// not the one signed in.
    closed: bool,
    /// Its history changed further back than the SDK can be told of, which
    /// has to load it again.
    rebuilt: u64,
    /// Which of those times the SDK has.
    shown: u64,
    /// Room account data by its type, and the content of each.
    account: BTreeMap<String, Value>,
    /// The kind of receipt and whose, and the event and time it is at.
    receipts: BTreeMap<String, BTreeMap<String, (String, u64)>>,
}

impl Room {
    fn new(chat: Chat, login: Option<&str>) -> Self {
        Self {
            closed: chat.login.is_none() || chat.login.as_deref() != login,
            chat,
            rebuilt: 0,
            shown: 0,
            account: BTreeMap::new(),
            receipts: BTreeMap::new(),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
struct Reaction {
    event: String,
    key: String,
    /// The network has it too. One of this account's own that it does not
    /// have yet is not taken away because of that.
    settled: bool,
}

/// What Loom knows of a message, to tell what is new in what the network
/// says of it next.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
struct Known {
    /// Its ID on the network.
    remote: String,
    event: String,
    own: bool,
    old: bool,
    time: u64,
    /// The words it has now.
    words: String,
    edits: u64,
    edited_by: Vec<String>,
    unsent: bool,
    /// The event that takes it back, while the network has yet to do so. Until
    /// then its words are kept: it may refuse.
    recall: Option<String>,
    /// The network never took it.
    refused: bool,
    reactions: BTreeMap<String, Reaction>,
    progress: Option<Progress>,
    /// The event of the change the network has yet to confirm.
    change: Option<String>,
    file: Option<String>,
}

/// A file in one of these rooms.
#[derive(Serialize, Deserialize)]
struct Held {
    /// What the engine knows it by, once it does.
    source: Option<String>,
    name: String,
    mime: String,
    /// The file itself while only Loom has it.
    #[serde(with = "base64_bytes")]
    bytes: Vec<u8>,
}

mod base64_bytes {
    use base64::{Engine as _, engine::general_purpose::STANDARD};
    use serde::{Deserialize as _, Deserializer, Serializer, de::Error as _};
    pub fn serialize<S: Serializer>(bytes: &[u8], s: S) -> Result<S::Ok, S::Error> {
        s.serialize_str(&STANDARD.encode(bytes))
    }
    pub fn deserialize<'de, D: Deserializer<'de>>(d: D) -> Result<Vec<u8>, D::Error> {
        STANDARD
            .decode(String::deserialize(d)?)
            .map_err(D::Error::custom)
    }
}

/// Something this account did that the network is to be asked for.
#[derive(Clone, Debug, Serialize, Deserialize)]
struct Job {
    room: String,
    /// The event it is, which the network's answer is about.
    event: String,
    /// Its ID on the network, new for each job.
    remote: String,
    action: Action,
}

/// One network that runs on this device.
pub(crate) struct Network {
    client: Client,
    me: String,
    connector: Arc<dyn Connector>,
    engine: Arc<dyn Engine>,
    store: Mutex<Store>,
    /// The rows of the engine's last news, by message, to skip what it only
    /// repeats.
    seen: Mutex<HashMap<(String, String), Message>>,
    typing: Mutex<HashSet<String>>,
    connected: watch::Sender<bool>,
    /// There is news for the SDK.
    news: Notify,
    /// There is something to send.
    jobs: Notify,
    /// Held while the SDK is told, so that it hears of things in order.
    telling: tokio::sync::Mutex<()>,
    closed: watch::Sender<bool>,
    /// The rows of the room list to summarize again.
    changes: tokio::sync::broadcast::Sender<crate::Stale>,
    /// Files of unsent messages, which the SDK may have a copy of.
    dropped: Mutex<Vec<String>>,
}

/// The networks that run on this device, by the server name of their rooms.
#[derive(Default)]
pub(crate) struct Networks(Mutex<HashMap<String, Arc<Network>>>);

fn network_name(connector: &dyn Connector) -> String {
    format!("{}{SUFFIX}", connector.id())
}

fn room_id(connector: &dyn Connector, chat: &Chat) -> String {
    use sha2::Digest as _;
    let hash = sha2::Sha256::digest(chat.key.as_bytes());
    let hex: String = hash.iter().map(|b| format!("{b:02x}")).collect();
    format!("!{hex}:{}", network_name(connector))
}

/// Opens the store at `path` for the account `me`. One that is another
/// account's, or whose key is gone, holds nothing of this account's that can
/// ever be read, and makes way for a new one: the engine says it all again.
/// Also the files of the old one, which the SDK may have copies of.
fn open_store(path: &Path, key: &[u8; 32], me: &str) -> Result<(Store, Vec<String>)> {
    const OWNER: &str = "owner";
    let mut left = Vec::new();
    let store = match Store::open(path, key) {
        Ok(store) if store.meta::<String>(OWNER)?.is_none_or(|owner| owner == me) => store,
        Err(e) if !e.is::<store::WrongKey>() => return Err(e),
        other => {
            drop(other);
            warn!("the chats on this device are of an earlier login; starting over");
            left = Store::file_ids(path)?;
            Store::delete(path)?;
            Store::open(path, key)?
        }
    };
    store.set_meta(OWNER, &me)?;
    Ok((store, left))
}

/// A new ID on the network for the event `event`, always the same one. Its
/// form is that of a random UUID.
fn remote_id(event: &str) -> String {
    let mut b = digest(&["remote", event]);
    b[6] = b[6] & 0x0f | 0x40;
    b[8] = b[8] & 0x3f | 0x80;
    let hex: String = b[..16].iter().map(|b| format!("{b:02x}")).collect();
    [
        &hex[..8],
        &hex[8..12],
        &hex[12..16],
        &hex[16..20],
        &hex[20..],
    ]
    .join("-")
}

/// Hands the client news of rooms on this device: `rooms` and `extensions`
/// are those of a simplified sliding sync response.
async fn receive(client: &Client, rooms: Value, extensions: Value) -> Result<()> {
    let body = json!({"pos": "local", "rooms": rooms, "extensions": extensions});
    let body = serde_json::to_vec(&body)?;
    let response = http::Response::builder().status(200).body(&body[..])?;
    let response = Response::try_from_http_response(response).context("local news")?;
    client
        .receive_local_rooms(&response)
        .await
        .map(drop)
        .map_err(|e| anyhow::anyhow!("receiving local news: {e}"))
}

impl Networks {
    pub fn get(&self, room: &RoomId) -> Option<Arc<Network>> {
        let (_, server) = room.as_str().split_once(':')?;
        self.at(server)
    }

    pub fn named(&self, id: &str) -> Option<Arc<Network>> {
        self.at(&format!("{id}{SUFFIX}"))
    }

    pub fn close_all(&self) {
        for (_, network) in self.0.lock().unwrap().drain() {
            network.closed.send_replace(true);
        }
    }

    fn at(&self, server: &str) -> Option<Arc<Network>> {
        self.0.lock().unwrap().get(server).cloned()
    }

    /// Opens the store of a network and starts serving its chats. `key` is
    /// for this store alone.
    pub async fn open(
        self: &Arc<Self>,
        client: &Client,
        connector: Arc<dyn Connector>,
        engine: Arc<dyn Engine>,
        dir: &Path,
        key: &[u8; 32],
        changes: tokio::sync::broadcast::Sender<crate::Stale>,
    ) -> Result<()> {
        // Set once for the client's life; what it answers with can change.
        client
            .http_client()
            .set_local_rooms(Arc::new(answer::Answers(Arc::downgrade(self))));
        let name = network_name(&*connector);
        self.close(connector.id());
        std::fs::create_dir_all(dir)?;
        let path = dir.join(format!("local-{}.sqlite3", connector.id()));
        let me = client.user_id().context("not signed in")?.to_string();
        let (store, left) = open_store(&path, key, &me)?;
        let network = Arc::new(Network {
            store: Mutex::new(store),
            me,
            client: client.clone(),
            connector,
            engine,
            seen: Mutex::default(),
            typing: Mutex::default(),
            connected: watch::channel(false).0,
            news: Notify::new(),
            jobs: Notify::new(),
            telling: tokio::sync::Mutex::new(()),
            closed: watch::channel(false).0,
            changes,
            dropped: Mutex::new(left),
        });
        network.recover()?;
        self.0.lock().unwrap().insert(name, network.clone());
        crate::runtime().spawn(Network::serve(Arc::downgrade(&network), Work::Tell));
        crate::runtime().spawn(Network::serve(Arc::downgrade(&network), Work::Send));
        network.news.notify_one();
        network.jobs.notify_one();
        Ok(())
    }

    /// Stops serving a network. What it has said stays.
    pub fn close(&self, id: &str) {
        let network = self.0.lock().unwrap().remove(&format!("{id}{SUFFIX}"));
        if let Some(network) = network {
            network.closed.send_replace(true);
        }
    }

    /// Signs a network out: its chats leave the inbox, and every trace of
    /// them this module and the SDK keep is erased.
    pub async fn erase(&self, client: &Client, id: &str, dir: &Path) -> Result<()> {
        let path = dir.join(format!("local-{id}.sqlite3"));
        let name = format!("{id}{SUFFIX}");
        let network = self.at(&name);
        self.close(id);
        // What it was just telling the SDK comes before this, not after.
        let _order = match &network {
            Some(network) => Some(network.telling.lock().await),
            None => None,
        };
        for file in Store::file_ids(&path)? {
            let uri = matrix_sdk::ruma::OwnedMxcUri::from(format!("mxc://{name}/{file}"));
            client.media().remove_media_content_for_uri(&uri).await?;
        }
        let server = format!(":{name}");
        let rooms = client.rooms().into_iter();
        for room in rooms.filter(|r| r.room_id().as_str().ends_with(&server)) {
            forget(client, room.room_id()).await?;
        }
        Store::delete(&path)
    }
}

/// Has the SDK drop a room on this device, with all it holds of it.
async fn forget(client: &Client, room: &RoomId) -> Result<()> {
    let me = client.user_id().context("not signed in")?;
    let (_, server) = room.as_str().split_once(':').context("room ID")?;
    let left = json!({
        "type": "m.room.member", "state_key": me, "sender": me,
        "event_id": format!("${}", short(&[room.as_str(), "left"])),
        "origin_server_ts": 0, "content": {"membership": "leave"},
    });
    debug_assert!(server.ends_with(SUFFIX));
    receive(
        client,
        json!({room.as_str(): {"required_state": [left]}}),
        json!({}),
    )
    .await?;
    if let Some(room) = client.get_room(room) {
        room.forget().await?;
    }
    Ok(())
}

#[derive(Clone, Copy)]
enum Work {
    Tell,
    Send,
}

impl Network {
    fn store(&self) -> MutexGuard<'_, Store> {
        self.store.lock().unwrap()
    }

    fn server(&self) -> String {
        network_name(&*self.connector)
    }

    fn bot(&self) -> String {
        format!("@{}bot:{}", self.connector.id(), self.server())
    }

    /// The Matrix ID of an address in a chat.
    fn user(&self, chat: &Chat, handle: &str) -> String {
        if handle == chat.me {
            return self.me.clone();
        }
        // A Matrix ID may not have the base64 letters' upper case.
        let hash: String = digest(&["user", handle])[..16]
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect();
        format!("@{}_{hash}:{}", self.connector.id(), self.server())
    }

    /// Runs one kind of work until the network is closed.
    async fn serve(network: Weak<Self>, work: Work) {
        let mut wait = RETRY.0;
        loop {
            let Some(this) = network.upgrade() else {
                return;
            };
            let mut closed = this.closed.subscribe();
            let step = async {
                match work {
                    Work::Tell => {
                        this.news.notified().await;
                        this.tell().await
                    }
                    Work::Send => {
                        this.jobs.notified().await;
                        this.send_all().await
                    }
                }
            };
            let done = tokio::select! {
                _ = closed.wait_for(|closed| *closed) => return,
                done = step => done,
            };
            let Err(e) = done else {
                wait = RETRY.0;
                continue;
            };
            {
                let after = wait;
                wait = (wait * 2).min(RETRY.1);
                warn!("{}: {e:#}", this.connector.id());
                // Tried again, as nothing else may come to ask for it.
                let wake = this.clone();
                crate::runtime().spawn(async move {
                    tokio::time::sleep(after).await;
                    match work {
                        Work::Tell => wake.news.notify_one(),
                        Work::Send => wake.jobs.notify_one(),
                    }
                });
            }
        }
    }

    /// Picks up where an earlier run of the app was cut off.
    fn recover(&self) -> Result<()> {
        let store = self.store();
        store.whole(|| {
            for id in store.room_ids()? {
                let known = RoomId::parse(&id)
                    .ok()
                    .and_then(|id| self.client.get_room(&id));
                if known.is_none() {
                    store.forget_told(&id)?;
                }
            }
            for out in store.outbox::<Job>()?.into_iter().filter(|o| o.handed) {
                store.remove_out(out.n)?;
                self.settle(
                    &store,
                    &out.job,
                    &Verdict::Uncertain(
                        "Not confirmed. Check the chat before you send it again.".into(),
                    ),
                )?;
            }
            Ok(())
        })
    }

    // ---- What the network says ----

    /// Takes in what the engine says, in its own words.
    pub fn hear(&self, news: &Value) -> Result<()> {
        let mut news = self.connector.read(news)?;
        news.chats.retain(|(chat, _)| !chat.key.is_empty());
        {
            let store = self.store();
            let mut seen = self.seen.lock().unwrap();
            let mut heard = Vec::new();
            store.whole(|| {
                let mut login: Option<String> = store.meta(LOGIN)?.flatten();
                if news.login.is_some() && news.login != login {
                    login = news.login.clone();
                    store.set_meta(LOGIN, &login)?;
                    for id in store.room_ids()? {
                        let Some(mut room) = store.room::<Room>(&id)? else {
                            continue;
                        };
                        room.closed = Room::new(room.chat.clone(), login.as_deref()).closed;
                        store.set_room(&id, &room)?;
                    }
                }
                let mut archives = HashSet::new();
                for (chat, mut messages) in news.chats {
                    let id = room_id(&*self.connector, &chat);
                    messages.retain(|m| seen.get(&(id.clone(), m.id.clone())) != Some(m));
                    messages.sort_by_key(|m| m.time);
                    answers_last(&mut messages);
                    if chat.login.is_none() {
                        archives.insert(id.clone());
                    }
                    let before = store.room::<Room>(&id)?;
                    let mut room = match &before {
                        Some(before) => before.clone(),
                        None => Room::new(chat.clone(), login.as_deref()),
                    };
                    room.chat = chat;
                    let newest = store.page(&id, i64::MAX, true, 1)?;
                    let newest = newest
                        .first()
                        .and_then(|e| e.event["origin_server_ts"].as_u64());
                    let mut late = false;
                    for message in messages {
                        let new = self.take(&store, &id, &mut room, &message)?;
                        // Anything else that comes late is new all the same,
                        // and is shown last.
                        late |= new && message.old && newest.is_some_and(|t| message.time < t);
                        heard.push(((id.clone(), message.id.clone()), message));
                    }
                    let hash = id.trim_start_matches('!').split(':').next();
                    if let Some(read) = hash.and_then(|hash| news.read.get(hash)) {
                        self.read_until(&store, &id, &mut room, *read)?;
                    }
                    if late {
                        store.reorder(&id)?;
                        room.rebuilt += 1;
                    }
                    if before.as_ref() != Some(&room) {
                        store.set_room(&id, &room)?;
                    }
                }
                if news.archives {
                    for id in store.room_ids()? {
                        let room = store.room::<Room>(&id)?;
                        if room.is_some_and(|r| r.chat.login.is_none()) && !archives.contains(&id) {
                            store.remove_room(&id)?;
                            seen.retain(|(room, _), _| *room != id);
                        }
                    }
                }
                Ok(())
            })?;
            seen.extend(heard);
            self.connected
                .send_if_modified(|was| std::mem::replace(was, news.connected) != news.connected);
        }
        self.news.notify_one();
        self.jobs.notify_one();
        self.heard_typing(news.typing);
        Ok(())
    }

    /// Waits until the SDK knows of what was heard, for a caller that goes on
    /// to ask for one of the rooms. What fails is tried again with the next
    /// news, as it would be anyway.
    pub async fn shown(&self) {
        if let Err(e) = self.tell().await {
            warn!("chats: {e:#}");
        }
    }

    /// Opens a chat with somebody who has not written, and returns its ID.
    pub async fn begin(&self, chat: Chat) -> Result<String> {
        let id = room_id(&*self.connector, &chat);
        {
            let store = self.store();
            if store.room::<Room>(&id)?.is_none() {
                let login: Option<String> = store.meta(LOGIN)?.flatten();
                store.set_room(&id, &Room::new(chat, login.as_deref()))?;
            }
        }
        // The caller goes on to open it, so the SDK has to know it by now.
        self.tell().await?;
        Ok(id)
    }

    /// The events in `room` that the network has these IDs for.
    pub fn events_of(&self, room: &str, remotes: &[String]) -> Result<Vec<String>> {
        let store = self.store();
        remotes
            .iter()
            .map(|remote| self.event_of(&store, room, remote))
            .collect()
    }

    /// Takes a chat away again that was opened and never used.
    pub fn drop_unused(&self, id: &str) -> Result<()> {
        {
            let store = self.store();
            let Some(room) = store.room::<Room>(id)? else {
                return Ok(());
            };
            if !room.account.is_empty() || !store.page(id, i64::MAX, true, 1)?.is_empty() {
                return Ok(());
            }
            store.remove_room(id)?;
        }
        self.news.notify_one();
        Ok(())
    }

    /// Shows who is typing, which is kept nowhere.
    fn heard_typing(&self, typing: Vec<(String, String)>) {
        let mut rooms: BTreeMap<String, Vec<String>> = BTreeMap::new();
        for (key, handle) in typing {
            let chat = Chat {
                key,
                login: None,
                me: String::new(),
                name: None,
                direct: true,
                people: Vec::new(),
            };
            let room = room_id(&*self.connector, &chat);
            rooms
                .entry(room)
                .or_default()
                .push(self.user(&chat, &handle));
        }
        let now: HashSet<String> = rooms.keys().cloned().collect();
        let was = std::mem::replace(&mut *self.typing.lock().unwrap(), now.clone());
        if now == was {
            return;
        }
        for stopped in was.difference(&now) {
            rooms.insert(stopped.clone(), Vec::new());
        }
        rooms.retain(|id, _| RoomId::parse(id).is_ok_and(|id| self.client.get_room(&id).is_some()));
        if rooms.is_empty() {
            return;
        }
        let rooms: serde_json::Map<String, Value> = rooms
            .into_iter()
            .map(|(id, users)| {
                (
                    id,
                    json!({"type": "m.typing", "content": {"user_ids": users}}),
                )
            })
            .collect();
        let client = self.client.clone();
        crate::runtime().spawn(async move {
            let news = json!({"typing": {"rooms": rooms}});
            if let Err(e) = receive(&client, json!({}), news).await {
                warn!("typing: {e:#}");
            }
        });
    }

    /// The event a message of the network's is, whether Loom has it or not.
    fn event_of(&self, store: &Store, room: &str, remote: &str) -> Result<String> {
        Ok(match store.message::<Known>(&short(&[room, remote]))? {
            Some(known) => known.event,
            None => format!("${}", short(&[room, "message", remote])),
        })
    }

    fn keep(&self, store: &Store, room: &str, known: &Known) -> Result<()> {
        store.set_message(&short(&[room, &known.remote]), room, &known.event, known)
    }

    /// Turns what is new about a message into events. True if it is new.
    fn take(&self, store: &Store, id: &str, room: &mut Room, message: &Message) -> Result<bool> {
        let sender = match &message.from {
            None => self.me.clone(),
            Some(handle) => self.user(&room.chat, handle),
        };
        let event = |kind: &str, event: &str, sender: &str, time: u64, content: Value| {
            json!({"type": kind, "event_id": event, "sender": sender,
                "origin_server_ts": time, "content": content})
        };
        let now = crate::now_ms();
        let known = store.message::<Known>(&short(&[id, &message.id]))?;
        let is_new = known.is_none();
        let before = known.clone();
        let mut known = match known {
            Some(known) => known,
            None => {
                let new = self.event_of(store, id, &message.id)?;
                let file = match &message.body {
                    Body::File(file) if !message.unsent => {
                        let at = short(&[id, "file", &message.id]);
                        store.set_file(
                            &at,
                            id,
                            &Held {
                                source: Some(file.source.clone()),
                                name: file.name.clone(),
                                mime: file.mime.clone(),
                                bytes: Vec::new(),
                            },
                        )?;
                        Some(at)
                    }
                    _ => None,
                };
                let content = if message.unsent {
                    json!({"msgtype": "m.text", "body": ""})
                } else {
                    let mut content = self.content(&message.body, file.as_deref());
                    if let Some(answered) = &message.reply_to {
                        let answered = self.event_of(store, id, answered)?;
                        content["m.relates_to"] = json!({"m.in_reply_to": {"event_id": answered}});
                    }
                    content
                };
                store.add_event(
                    id,
                    &event("m.room.message", &new, &sender, message.time, content),
                )?;
                if message.old {
                    // Nothing from before is unread.
                    self.read_up_to(room, "m.read.private", &new, message.time);
                }
                Known {
                    remote: message.id.clone(),
                    event: new,
                    own: message.from.is_none(),
                    old: message.old,
                    time: message.time,
                    words: words(&message.body).to_owned(),
                    edits: message.edits,
                    edited_by: Vec::new(),
                    unsent: false,
                    recall: None,
                    refused: false,
                    reactions: BTreeMap::new(),
                    progress: None,
                    change: None,
                    file,
                }
            }
        };

        // A file sent from here is with the engine now.
        if let (Body::File(file), Some(at)) = (&message.body, &known.file)
            && let Some(mut held) = store.file::<Held>(at)?
            && held.source.as_ref() != Some(&file.source)
        {
            held.source = Some(file.source.clone());
            held.bytes = Vec::new();
            store.set_file(at, id, &held)?;
        }

        // One that was edited before Loom knew it says so as well.
        let edited = is_new && matches!(message.body, Body::Text(_));
        if !message.unsent && (edited && message.edits > 0 || message.edits > known.edits) {
            let new = words(&message.body);
            if edited || new != known.words {
                let now = if is_new { message.time } else { now };
                let edit = format!(
                    "${}",
                    short(&[&known.event, "edit", &message.edits.to_string()])
                );
                let new_content = json!({"msgtype": "m.text", "body": new});
                store.add_event(
                    id,
                    &event("m.room.message", &edit, &sender, now, json!({
                        "msgtype": "m.text", "body": format!("* {new}"), "m.new_content": new_content,
                        "m.relates_to": {"rel_type": "m.replace", "event_id": known.event},
                    })),
                )?;
                known.words = new.to_owned();
                known.edited_by.push(edit);
            }
            known.edits = message.edits;
        }

        if message.unsent && !known.unsent {
            let undo = match known.recall.clone() {
                Some(asked) => asked,
                None => {
                    let undo = format!("${}", short(&[&known.event, "unsent"]));
                    store.add_event(id, &redaction(&undo, &sender, now, &known.event, None))?;
                    undo
                }
            };
            self.scrub(store, id, &mut known, &undo)?;
        }

        if !known.unsent {
            // One reaction to a message from each address.
            for (handle, key) in &message.reactions {
                match known.reactions.get_mut(handle) {
                    Some(has) if has.key == *key => has.settled = true,
                    // This account has just changed it, and the network has
                    // yet to say so.
                    Some(has) if *handle == room.chat.me && !has.settled => {}
                    has => {
                        let actor = self.user(&room.chat, handle);
                        if let Some(has) = has {
                            let undo = format!("${}", short(&[&has.event, "undone"]));
                            store
                                .add_event(id, &redaction(&undo, &actor, now, &has.event, None))?;
                        }
                        let new = format!(
                            "${}",
                            short(&[&known.event, "reaction", handle, key, &now.to_string()])
                        );
                        store.add_event(id, &event("m.reaction", &new, &actor, now, json!({
                            "m.relates_to": {"rel_type": "m.annotation", "event_id": known.event, "key": key},
                        })))?;
                        known.reactions.insert(
                            handle.clone(),
                            Reaction {
                                event: new,
                                key: key.clone(),
                                settled: true,
                            },
                        );
                    }
                }
            }
            let gone: Vec<String> = known
                .reactions
                .iter()
                .filter(|(handle, r)| r.settled && !message.reactions.contains_key(*handle))
                .map(|(handle, _)| handle.clone())
                .collect();
            for handle in gone {
                if let Some(was) = known.reactions.remove(&handle) {
                    let actor = self.user(&room.chat, &handle);
                    let undo = format!("${}", short(&[&was.event, "undone"]));
                    store.add_event(id, &redaction(&undo, &actor, now, &was.event, None))?;
                }
            }
        }

        if let Some(change) = known.change.clone() {
            match message.change {
                Change::Pending => {}
                // What was to be unsent is there all the same, and nothing is
                // on its way any more.
                Change::Settled if !message.unsent && known.recall.as_ref() == Some(&change) => {
                    let why = "Not confirmed. Check the chat on another device.";
                    self.report(store, id, &change, "FAIL_PERMANENT", Some(why))?;
                    known.change = None;
                    room.rebuilt += u64::from(self.bring_back(store, id, &mut known, &change)?);
                }
                Change::Settled => {
                    self.report(store, id, &change, "SUCCESS", None)?;
                    known.change = None;
                }
                Change::Failed => {
                    let why = "Not confirmed. Check the chat on another device.";
                    self.report(store, id, &change, "FAIL_PERMANENT", Some(why))?;
                    known.change = None;
                    room.rebuilt += u64::from(self.bring_back(store, id, &mut known, &change)?);
                }
            }
        }

        if let Some(progress) = message.progress.filter(|p| known.progress != Some(*p)) {
            match progress {
                Progress::Sending => {}
                Progress::Uncertain => {
                    let why = "Not confirmed. Check the chat before you send it again.";
                    self.report(store, id, &known.event, "FAIL_RETRIABLE", Some(why))?;
                }
                Progress::Sent => self.report(store, id, &known.event, "PENDING", None)?,
                Progress::Delivered | Progress::Read => {
                    self.report(store, id, &known.event, "SUCCESS", None)?;
                }
            }
            if progress == Progress::Read
                && let [other] = &room.chat.people[..]
            {
                let user = self.user(&room.chat, &other.handle);
                let read = room.receipts.entry("m.read".into()).or_default();
                if read.get(&user).is_none_or(|(_, at)| *at <= message.time) {
                    read.insert(user, (known.event.clone(), message.time));
                }
            }
            known.progress = Some(progress);
        }
        if before.as_ref() != Some(&known) {
            self.keep(store, id, &known)?;
        }
        Ok(is_new)
    }

    /// Has everything sent up to `time` count as read, without telling who
    /// sent it.
    fn read_until(&self, store: &Store, id: &str, room: &mut Room, time: u64) -> Result<()> {
        let mut before = i64::MAX;
        loop {
            let page = store.page(id, before, true, PAGE)?;
            for kept in &page {
                let sent = kept.event["origin_server_ts"].as_u64().unwrap_or(u64::MAX);
                if kept.event["type"] == "m.room.message"
                    && sent <= time
                    && let Some(event) = kept.event["event_id"].as_str()
                {
                    self.read_up_to(room, "m.read.private", event, sent);
                    return Ok(());
                }
            }
            match page.last() {
                Some(last) => before = last.seq,
                None => return Ok(()),
            }
        }
    }

    /// Moves this account's own receipt of the `kind` forward.
    fn read_up_to(&self, room: &mut Room, kind: &str, event: &str, time: u64) {
        let read = room.receipts.entry(kind.into()).or_default();
        if read.get(&self.me).is_none_or(|(_, at)| *at <= time) {
            read.insert(self.me.clone(), (event.to_owned(), time));
        }
    }

    /// Shows a message again that the network did not take back when `asked`.
    /// If true, the SDK has to be told of the whole room again.
    fn bring_back(
        &self,
        store: &Store,
        room: &str,
        known: &mut Known,
        asked: &str,
    ) -> Result<bool> {
        if known.unsent || known.recall.as_deref() != Some(asked) {
            return Ok(false);
        }
        known.recall = None;
        store.remove_event(room, asked)?;
        store.forget_told(room)?;
        Ok(true)
    }

    /// Takes the words of an unsent message out of Loom's own copy too.
    fn scrub(&self, store: &Store, room: &str, known: &mut Known, by: &str) -> Result<()> {
        known.unsent = true;
        known.recall = None;
        known.words.clear();
        known.reactions.clear();
        // A video's still picture is a file of its own.
        let still = store.event(room, &known.event)?.and_then(|kept| {
            let url = kept.event["content"]["info"]["thumbnail_url"].as_str()?;
            url.rsplit('/').next().map(ToOwned::to_owned)
        });
        for file in known.file.take().into_iter().chain(still) {
            // Its row stays, for an erase to find the SDK's copy by.
            store.set_file(
                &file,
                room,
                &Held {
                    source: None,
                    name: String::new(),
                    mime: String::new(),
                    bytes: Vec::new(),
                },
            )?;
            self.dropped.lock().unwrap().push(file);
        }
        for id in std::iter::once(&known.event).chain(&known.edited_by) {
            if let Some(mut kept) = store.event(room, id)? {
                kept.event["content"] = json!({});
                kept.event["unsigned"] = json!({"redacted_because": {
                    "type": "m.room.redaction", "event_id": by, "sender": kept.event["sender"],
                    "origin_server_ts": crate::now_ms(),
                    "content": {"redacts": id}, "redacts": id,
                }});
                store.replace_event(&kept.event)?;
            }
        }
        Ok(())
    }

    fn content(&self, body: &Body, file: Option<&str>) -> Value {
        match body {
            Body::Text(text) => json!({"msgtype": "m.text", "body": text}),
            Body::Place { text, geo } => {
                json!({"msgtype": "m.location", "body": text, "geo_uri": geo})
            }
            // Text to whatever does not know the kind.
            Body::Custom { kind, text, data } => {
                let key = format!("dev.petalnet.loom.{}.{kind}", self.connector.id());
                json!({"msgtype": "m.text", "body": text, key: data})
            }
            Body::File(file_) => {
                let kind = file_.mime.split('/').next().unwrap_or_default();
                let kind = match kind {
                    // Whatever type its sender gave it.
                    _ if file_.voice => "audio",
                    "image" | "video" | "audio" => kind,
                    _ => "file",
                };
                let mut content = json!({
                    "msgtype": format!("m.{kind}"),
                    "body": file_.caption.as_ref().unwrap_or(&file_.name),
                    "filename": file_.name,
                    "url": format!("mxc://{}/{}", self.server(), file.unwrap_or_default()),
                    "info": {"mimetype": file_.mime, "size": file_.size},
                });
                if file_.voice {
                    content["org.matrix.msc3245.voice"] = json!({});
                }
                content
            }
        }
    }

    /// Says how an event of this account's is getting on, as a bridge does.
    fn report(
        &self,
        store: &Store,
        room: &str,
        event: &str,
        status: &str,
        why: Option<&str>,
    ) -> Result<()> {
        let now = crate::now_ms();
        let mut content = json!({
            "network": self.connector.id(), "status": status,
            "m.relates_to": {"rel_type": "m.reference", "event_id": event},
        });
        if let Some(why) = why {
            content["reason"] = "m.foreign_network_error".into();
            content["message"] = why.into();
        }
        store.add_event(
            room,
            &json!({
                "type": MSS, "sender": self.bot(), "origin_server_ts": now, "content": content,
                "event_id": format!("${}", short(&[event, "status", status, &now.to_string()])),
            }),
        )?;
        Ok(())
    }

    // ---- What the SDK is told ----

    /// The room as it is now, in state events.
    fn state(&self, id: &str, room: &Room) -> Vec<Value> {
        let bot = self.bot();
        let Room { chat, closed, .. } = room;
        let event = |kind: &str, key: &str, sender: &str, content: Value| {
            let hash = short(&[id, kind, key, &content.to_string()]);
            json!({"type": kind, "state_key": key, "sender": sender, "content": content,
                "event_id": format!("${hash}"), "origin_server_ts": 0})
        };
        let member = |person: &Person| {
            json!({"membership": "join", "displayname": person.name,
                "com.beeper.bridge.identifiers": person.identifiers,
                "com.beeper.bridge.service": self.connector.id()})
        };
        let kind = if chat.direct { "dm" } else { "group_dm" };
        let mut state = vec![
            event("m.room.create", "", &bot, json!({"room_version": "11"})),
            event(
                "m.room.power_levels",
                "",
                &bot,
                json!({
                    "users": {bot.as_str(): 100}, "users_default": 0,
                    "events_default": if *closed { 50 } else { 0 },
                    "state_default": 50, "invite": 50, "kick": 50, "ban": 50, "redact": 50,
                    "events": {"m.reaction": if *closed { 50 } else { 0 }},
                    "notifications": {"room": 50},
                }),
            ),
            event(
                "m.room.join_rules",
                "",
                &bot,
                json!({"join_rule": "invite"}),
            ),
            event(
                "m.room.history_visibility",
                "",
                &bot,
                json!({"history_visibility": "joined"}),
            ),
            event(
                "m.room.member",
                &bot,
                &bot,
                json!({"membership": "join",
                "displayname": self.connector.name(), "com.beeper.bridge.is_bridge_bot": true}),
            ),
            event(
                "m.room.member",
                &self.me,
                &self.me,
                json!({"membership": "join"}),
            ),
            event(
                "m.bridge",
                &format!("dev.petalnet.loom://{}", self.connector.id()),
                &bot,
                json!({
                    "bridgebot": bot,
                    "protocol": {"id": self.connector.id(), "displayname": self.connector.name()},
                    "channel": {"id": short(&[&chat.key])},
                    OWN: (!chat.me.is_empty()).then_some(&chat.me),
                    "com.beeper.room_type": if chat.direct { "dm" } else { "default" },
                    "com.beeper.room_type.v2": kind,
                }),
            ),
            event(
                "com.beeper.room_features",
                "",
                &bot,
                self.connector.features(chat, *closed),
            ),
        ];
        if let Some(name) = &chat.name {
            state.push(event("m.room.name", "", &bot, json!({"name": name})));
        }
        state.extend(chat.people.iter().map(|p| {
            let user = self.user(chat, &p.handle);
            event("m.room.member", &user, &user, member(p))
        }));
        state
    }

    /// Has the room list look at a room again. Only once all is done: what it
    /// reads halfway through would stay.
    fn changed(&self, room: &RoomId) {
        let _ = self.changes.send(crate::Stale {
            all: false,
            rooms: [room.to_owned()].into(),
            ..Default::default()
        });
    }

    /// Tells the SDK all that it has not heard.
    async fn tell(&self) -> Result<()> {
        let _order = self.telling.lock().await;
        let (rooms, all) = {
            let store = self.store();
            (store.untold_rooms()?, store.room_ids()?)
        };
        let mut failed = Ok(());
        // What was taken away here goes from the SDK too.
        let server = format!(":{}", self.server());
        for room in self.client.rooms() {
            let id = room.room_id().as_str();
            if id.ends_with(&server) && all.binary_search_by(|r| r.as_str().cmp(id)).is_err() {
                match forget(&self.client, room.room_id()).await {
                    Ok(()) => self.changed(room.room_id()),
                    Err(e) => failed = Err(e),
                }
            }
        }
        // One chat that can't be told of keeps no other back.
        for id in rooms {
            if let Err(e) = self.tell_of(&id).await {
                failed = Err(e);
            }
        }
        let dropped = std::mem::take(&mut *self.dropped.lock().unwrap());
        for file in dropped {
            let uri =
                matrix_sdk::ruma::OwnedMxcUri::from(format!("mxc://{}/{file}", self.server()));
            let media = self.client.media();
            if let Err(e) = media.remove_media_content_for_uri(&uri).await {
                self.dropped.lock().unwrap().push(file);
                failed = Err(e.into());
            }
        }
        failed
    }

    async fn tell_of(&self, id: &str) -> Result<()> {
        let (room, events, more) = {
            let store = self.store();
            let Some(room) = store.room::<Room>(id)? else {
                return Ok(());
            };
            let (events, more) = store.untold(id, PAGE)?;
            (room, events, more)
        };
        let new = RoomId::parse(id)
            .ok()
            .and_then(|id| self.client.get_room(&id))
            .is_none();
        let last = events.last().map(|e| e.seq);
        if room.rebuilt != room.shown
            && !new
            && let Some(caches) = self.client.event_cache()
        {
            caches.clear_room(&RoomId::parse(id)?).await?;
        }
        let mut news = json!({
            "required_state": self.state(id, &room),
            "timeline": events.iter().map(|e| &e.event).collect::<Vec<_>>(),
            "joined_count": room.chat.people.len() + 2,
            "invited_count": 0,
            "limited": more,
        });
        if new {
            news["initial"] = true.into();
        }
        if let (true, Some(first)) = (more, events.first()) {
            news["prev_batch"] = answer::token(first.seq).into();
        }
        let mut receipts: BTreeMap<&str, BTreeMap<&str, BTreeMap<&str, Value>>> = BTreeMap::new();
        for (kind, by) in &room.receipts {
            for (user, (event, time)) in by {
                let of = receipts.entry(event).or_default().entry(kind).or_default();
                of.insert(user, json!({"ts": time}));
            }
        }
        let account: Vec<Value> = room
            .account
            .iter()
            .map(|(kind, content)| json!({"type": kind, "content": content}))
            .collect();
        let mut more = json!({"account_data": {"rooms": {id: account}}});
        if !receipts.is_empty() {
            more["receipts"] = json!({"rooms": {id: {"type": "m.receipt", "content": receipts}}});
        }
        receive(&self.client, json!({id: news}), more).await?;
        // Some of it the SDK tells nobody of, as whether a chat is archived.
        self.changed(&RoomId::parse(id)?);
        let store = self.store();
        store.whole(|| {
            let Some(mut now) = store.room::<Room>(id)? else {
                return Ok(());
            };
            // Put in another order meanwhile, all of it is still to be told.
            if now.rebuilt != room.rebuilt {
                return Ok(());
            }
            if let Some(last) = last {
                store.told(id, last)?;
            }
            // Changed meanwhile, it is news again.
            let same = now == room;
            if now.shown != room.rebuilt {
                now.shown = room.rebuilt;
                store.set_room(id, &now)?;
            }
            if same {
                store.room_told(id)?;
            }
            Ok(())
        })
    }

    // ---- What this account does ----

    /// Asks the engine for all that is waiting, one after the other.
    async fn send_all(&self) -> Result<()> {
        let mut busy = 0;
        loop {
            let (out, chat, bytes) = {
                let store = self.store();
                // With the store held, as the connection only changes so.
                if !*self.connected.borrow() {
                    // It is asked for again once there is a connection.
                    return Ok(());
                }
                let Some(out) = store.outbox::<Job>()?.into_iter().find(|o| !o.handed) else {
                    return Ok(());
                };
                let Some(room) = store.room::<Room>(&out.job.room)? else {
                    store.remove_out(out.n)?;
                    continue;
                };
                if room.closed {
                    // It must not hold up the chats of the login there is.
                    let why = "This chat’s login is no longer on this device.";
                    store.whole(|| {
                        store.remove_out(out.n)?;
                        self.settle(&store, &out.job, &Verdict::Refused(why.into()))
                    })?;
                    self.news.notify_one();
                    continue;
                }
                let bytes = match &out.job.action {
                    Action::File { file, .. } => store
                        .file::<Held>(&file.source)?
                        .map(|held| held.bytes)
                        .unwrap_or_default(),
                    _ => Vec::new(),
                };
                // Before it is asked, so that a crash can never have it asked
                // for twice.
                store.set_handed(out.n, true)?;
                (out, room.chat, bytes)
            };
            let ask = self.connector.ask(&chat, &out.job.remote, &out.job.action);
            let answer = tokio::time::timeout(PATIENCE, self.engine.ask((ask, bytes))).await;
            let verdict = match answer {
                Ok(Ok((answer, _))) => self.connector.verdict(&answer),
                Ok(Err(e)) => {
                    warn!("{}: no answer: {e:#}", self.connector.id());
                    self.connector.verdict(&Value::Null)
                }
                Err(_) => self.connector.verdict(&Value::Null),
            };
            // In one go: an unsend in between would think it had left.
            let withdrawn = {
                let store = self.store();
                let again = match verdict {
                    Verdict::Offline => true,
                    Verdict::Busy => busy < BUSY.1,
                    _ => false,
                };
                let left = !again && !matches!(verdict, Verdict::Busy | Verdict::Refused(_));
                let withdrawn = !left && self.withdraw(&store, &out)?;
                if again && !withdrawn {
                    store.set_handed(out.n, false)?;
                }
                withdrawn
            };
            if withdrawn {
                busy = 0;
                if matches!(verdict, Verdict::Offline) {
                    self.connected.send_replace(false);
                }
                self.news.notify_one();
                continue;
            }
            let verdict = match verdict {
                Verdict::Busy if busy < BUSY.1 => {
                    busy += 1;
                    tokio::time::sleep(BUSY.0).await;
                    continue;
                }
                Verdict::Busy => Verdict::Refused("An earlier change is still on its way.".into()),
                Verdict::Offline => {
                    self.connected.send_replace(false);
                    return Ok(());
                }
                other => other,
            };
            busy = 0;
            {
                let store = self.store();
                store.whole(|| {
                    store.remove_out(out.n)?;
                    self.settle(&store, &out.job, &verdict)
                })?;
            }
            self.news.notify_one();
        }
    }

    /// Drops a message that did not leave after all, with all that was to be
    /// done to it, if it was unsent while the engine was asked. If false, it
    /// was not.
    fn withdraw(&self, store: &Store, out: &store::Out<Job>) -> Result<bool> {
        let mine = |job: &Job| {
            job.room == out.job.room
                && match &job.action {
                    Action::Edit { target, .. }
                    | Action::React { target, .. }
                    | Action::Unsend { target } => *target == out.job.remote,
                    _ => job.remote == out.job.remote,
                }
        };
        // A change is not a message: its own ID is nobody's target.
        if !mine(&out.job) {
            return Ok(false);
        }
        let mut about = store.outbox::<Job>()?;
        about.retain(|o| mine(&o.job));
        let undo = about
            .iter()
            .find(|o| matches!(o.job.action, Action::Unsend { .. }));
        let Some(undo) = undo.map(|o| o.job.event.clone()) else {
            return Ok(false);
        };
        let room = &out.job.room;
        store.whole(|| {
            for out in &about {
                store.remove_out(out.n)?;
            }
            let id = short(&[room, &out.job.remote]);
            if let Some(mut known) = store.message::<Known>(&id)? {
                self.scrub(store, room, &mut known, &undo)?;
                self.keep(store, room, &known)?;
            }
            self.report(store, room, &undo, "SUCCESS", None)
        })?;
        Ok(true)
    }

    /// Notes what the engine said to a job.
    fn settle(&self, store: &Store, job: &Job, verdict: &Verdict) -> Result<()> {
        let target = match &job.action {
            Action::Edit { target, .. }
            | Action::React { target, .. }
            | Action::Unsend { target } => Some(target),
            _ => None,
        };
        let id = short(&[&job.room, target.unwrap_or(&job.remote)]);
        let known = store.message::<Known>(&id)?;
        let (status, why) = match (verdict, target) {
            // What the network says of the message itself comes with it.
            (Verdict::Taken, None) => return Ok(()),
            (Verdict::Taken, Some(_)) => {
                if let Some(mut known) = known {
                    let at = (job.room.clone(), known.remote.clone());
                    let said = self.seen.lock().unwrap().remove(&at);
                    let me = store.room::<Room>(&job.room)?.map(|room| room.chat.me);
                    if said.is_some_and(|said| has(&said, &job.action, me.as_deref())) {
                        if matches!(job.action, Action::Unsend { .. }) && !known.unsent {
                            self.scrub(store, &job.room, &mut known, &job.event)?;
                            self.keep(store, &job.room, &known)?;
                        }
                        return self.report(store, &job.room, &job.event, "SUCCESS", None);
                    }
                    known.change = Some(job.event.clone());
                    self.keep(store, &job.room, &known)?;
                }
                return Ok(());
            }
            // The network has said more already.
            (Verdict::Uncertain(_), None)
                if known
                    .as_ref()
                    .is_some_and(|k| k.progress >= Some(Progress::Sent)) =>
            {
                return Ok(());
            }
            // A message can be sent again by hand. A change can not: what it
            // changed may be changed already.
            (Verdict::Uncertain(why), None) => ("FAIL_RETRIABLE", why.as_str()),
            (Verdict::Refused(why) | Verdict::Uncertain(why), _) => {
                ("FAIL_PERMANENT", why.as_str())
            }
            (Verdict::Offline | Verdict::Busy, _) => return Ok(()),
        };
        if let Some(mut known) = known {
            if target.is_none() {
                known.refused = matches!(verdict, Verdict::Refused(_));
                self.keep(store, &job.room, &known)?;
            } else if self.bring_back(store, &job.room, &mut known, &job.event)? {
                self.keep(store, &job.room, &known)?;
                if let Some(room) = store.room::<Room>(&job.room)? {
                    let room = Room {
                        rebuilt: room.rebuilt + 1,
                        ..room
                    };
                    store.set_room(&job.room, &room)?;
                }
            }
        }
        self.report(store, &job.room, &job.event, status, Some(why))
    }
}

/// Whether the network's own copy of a message has a change to it already.
/// Its news of that can come before its answer.
fn has(said: &Message, action: &Action, me: Option<&str>) -> bool {
    said.change == Change::Settled
        && match action {
            Action::Edit { body, .. } => words(&said.body) == body,
            Action::Unsend { .. } => said.unsent,
            Action::React { key, on, .. } => {
                (me.and_then(|me| said.reactions.get(me)) == Some(key)) == *on
            }
            _ => false,
        }
}

fn words(body: &Body) -> &str {
    match body {
        Body::Text(text) | Body::Place { text, .. } | Body::Custom { text, .. } => text,
        Body::File(File { caption, .. }) => caption.as_deref().unwrap_or_default(),
    }
}

fn redaction(id: &str, sender: &str, time: u64, target: &str, reason: Option<&str>) -> Value {
    let mut content = json!({"redacts": target});
    if let Some(reason) = reason {
        content["reason"] = reason.into();
    }
    json!({"type": "m.room.redaction", "event_id": id, "sender": sender,
        "origin_server_ts": time, "redacts": target, "content": content})
}

/// How far apart messages somebody sent in one go can be.
const RUN: u64 = 5 * 60 * 1000;

/// Puts what was answered before its answer, in `messages` by time. Earlier
/// versions gave a message that was delivered twice the time of the second,
/// and another device's clock can be ahead. What the same person sent right
/// before it was as early, and goes along.
fn answers_last(messages: &mut [Message]) {
    let places = |messages: &[Message]| -> HashMap<String, usize> {
        let ids = messages.iter().enumerate();
        ids.map(|(i, m)| (m.id.clone(), i)).collect()
    };
    if messages.iter().all(|m| m.reply_to.is_none()) {
        return;
    }
    let mut place = places(messages);
    // Two that answer each other would go on for ever.
    let mut left = messages.len();
    let mut at = 0;
    while at < messages.len() {
        let answered = messages[at].reply_to.as_ref().and_then(|id| place.get(id));
        let Some(&last) = answered.filter(|&&i| i > at && left > 0) else {
            at += 1;
            continue;
        };
        let mut first = last;
        while first - 1 > at
            && messages[first - 1].from == messages[last].from
            && messages[first].time - messages[first - 1].time <= RUN
        {
            first -= 1;
        }
        let time = messages[at].time;
        for message in &mut messages[first..=last] {
            message.time = time;
        }
        messages[at..=last].rotate_right(last - first + 1);
        place = places(messages);
        left -= 1;
    }
}
