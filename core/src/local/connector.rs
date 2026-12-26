//! What a network on this device has to be able to say. Everything about
//! Matrix is written once, in the rest of this module; a network says what
//! its messages are and how to ask its engine for something.

use std::collections::BTreeMap;

use anyhow::Result;
use matrix_sdk_common::BoxFuture;
use serde::{Deserialize, Serialize};
use serde_json::Value;

/// Someone in a chat.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Person {
    /// Their address on the network.
    pub handle: String,
    pub name: String,
    /// Ways to find them among the contacts, such as `tel:+15550100`.
    pub identifiers: Vec<String>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Chat {
    /// What tells it from every other chat of every login. The room's ID is
    /// the hash of this, so it must never change.
    pub key: String,
    /// The login it belongs to. None for an imported archive, which nothing
    /// can be sent to.
    pub login: Option<String>,
    /// This account's own address in it.
    pub me: String,
    pub name: Option<String>,
    pub direct: bool,
    /// Everyone but this account.
    pub people: Vec<Person>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct File {
    /// What the engine knows it by.
    pub source: String,
    pub name: String,
    pub mime: String,
    pub size: u64,
    pub voice: bool,
    pub caption: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub enum Body {
    Text(String),
    File(File),
    /// A place on the map, and what it says where there is none.
    Place {
        text: String,
        geo: String,
    },
    /// What Matrix has nothing for, such as a game. `text` is what it says
    /// where nothing draws a `kind`.
    Custom {
        kind: String,
        text: String,
        data: Value,
    },
}

/// How far a message of this account's own has got.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
pub enum Progress {
    Sending,
    /// The engine cannot say whether it was sent.
    Uncertain,
    Sent,
    Delivered,
    Read,
}

/// How a change to a message, such as an edit, is getting on.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Change {
    Settled,
    Pending,
    Failed,
}

/// A message as the network has it now, with all that has happened to it.
#[derive(Clone, Debug, PartialEq)]
pub struct Message {
    pub id: String,
    /// The address of who sent it; None for this account.
    pub from: Option<String>,
    pub time: u64,
    pub body: Body,
    pub reply_to: Option<String>,
    /// How often it was edited.
    pub edits: u64,
    pub unsent: bool,
    /// The reaction of each address, as the emoji it is.
    pub reactions: BTreeMap<String, String>,
    /// None for what others sent.
    pub progress: Option<Progress>,
    pub change: Change,
    /// It is from before this device was connected, so it is not new.
    pub old: bool,
}

/// All the engine says at one time.
#[derive(Debug, Default)]
pub struct News {
    pub connected: bool,
    /// The login that is signed in, where it says. The chats of another are
    /// kept, but nothing can be sent to them.
    pub login: Option<String>,
    /// `chats` has every archive there is, so any other was taken away.
    pub archives: bool,
    pub chats: Vec<(Chat, Vec<Message>)>,
    /// The key of a chat, and the address of who is typing in it.
    pub typing: Vec<(String, String)>,
    /// How far chats were read before Loom kept them here: the hash in a
    /// room's ID, and the time of the last message read.
    pub read: BTreeMap<String, u64>,
}

/// Something this account does in a chat.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub enum Action {
    Text {
        body: String,
        reply_to: Option<String>,
    },
    File {
        file: File,
        reply_to: Option<String>,
    },
    Place {
        text: String,
        geo: String,
    },
    Edit {
        target: String,
        body: String,
    },
    React {
        target: String,
        key: String,
        on: bool,
    },
    Unsend {
        target: String,
    },
    Read {
        target: String,
    },
    Typing {
        on: bool,
    },
}

/// The message something is done to.
#[derive(Clone, Copy, Debug)]
pub struct Target {
    /// How long ago it was sent, in milliseconds.
    pub age: u64,
    /// How often it was edited.
    pub edits: u64,
}

/// What came of asking the engine.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Verdict {
    Taken,
    /// It was not sent, and can be once there is a connection.
    Offline,
    /// It was not sent, as an earlier change is not through.
    Busy,
    /// It was not sent, and never will be.
    Refused(String),
    /// It may have been sent. It is never sent again by itself.
    Uncertain(String),
}

/// One network. It holds no state and speaks to nobody.
pub trait Connector: Send + Sync {
    /// Lowercase letters only: it is part of the rooms' IDs.
    fn id(&self) -> &'static str;
    fn name(&self) -> &'static str;
    /// A `com.beeper.room_features` event's content: what a chat can carry.
    fn features(&self, chat: &Chat, closed: bool) -> Value;
    /// `news` is what the engine says, in its own words.
    fn read(&self, news: &Value) -> Result<News>;
    /// Whether the network can carry `action`, before it shows as sent. An
    /// error says why not.
    fn check(&self, action: &Action, target: Option<Target>) -> Result<()>;
    /// What to ask the engine. `id` is new for each action, and is the ID of
    /// the message it sends, if any.
    fn ask(&self, chat: &Chat, id: &str, action: &Action) -> Value;
    fn verdict(&self, answer: &Value) -> Verdict;
}

/// A question to the engine or its answer, and a file with it if any.
pub type Parcel = (Value, Vec<u8>);

/// The network's own program, wherever that runs.
pub trait Engine: Send + Sync {
    /// Asks it for something a [`Connector`] made up, or for the file
    /// `{"type": "file", "source": …}`. An error means nobody knows whether
    /// it was done.
    fn ask(&self, question: Parcel) -> BoxFuture<'static, Result<Parcel>>;
}
