//! iMessage, by way of the engine the user imports into the app.

use std::collections::BTreeMap;

use anyhow::{Context, Result};
use serde_json::{Value, json};

use super::connector::{
    Action, Body, Change, Chat, Connector, File, Message, News, Person, Progress, Target, Verdict,
};

pub struct IMessage;

/// Apple's six tapbacks, as the engine and as Matrix name them.
const TAPBACKS: [(&str, &str); 6] = [
    ("heart", "\u{2764}\u{fe0f}"),
    ("like", "\u{1f44d}"),
    ("dislike", "\u{1f44e}"),
    ("laugh", "\u{1f602}"),
    ("emphasize", "\u{203c}\u{fe0f}"),
    ("question", "\u{2753}"),
];

const MOST_TEXT: usize = 16_384;
const MOST_FILE: u64 = 16 * 1024 * 1024;
const MOST_EDITS: u64 = 5;
/// In seconds.
const EDIT_FOR: u64 = 15 * 60;
const UNSEND_FOR: u64 = 2 * 60;

/// An emoji without the mark that asks for its colour form.
fn bare(emoji: &str) -> String {
    emoji.replace('\u{fe0f}', "")
}

fn tapback(emoji: &str) -> Option<&'static str> {
    let emoji = bare(emoji);
    TAPBACKS
        .iter()
        .find(|(_, e)| bare(e) == emoji)
        .map(|(name, _)| *name)
}

/// An address as a person writes it.
fn label(handle: &str) -> &str {
    handle
        .strip_prefix("tel:")
        .or_else(|| handle.strip_prefix("mailto:"))
        .unwrap_or(handle)
}

/// A place in a text, for which iMessage has nothing of its own. Only the
/// two lines Loom writes for one are taken for a place, never what somebody
/// may have typed around a link.
fn own_place(text: &str) -> Option<(String, String)> {
    let (says, geo) = text.split_once('\n')?;
    let at = geo.strip_prefix("geo:")?;
    let mut parts = at.split(',').map(str::parse::<f64>);
    let (Some(Ok(lat)), Some(Ok(lon)), None) = (parts.next(), parts.next(), parts.next()) else {
        return None;
    };
    (says.starts_with("Location: ") && lat.abs() <= 90.0 && lon.abs() <= 180.0)
        .then(|| (says.to_owned(), geo.to_owned()))
}

/// The key of a direct chat. The app and its alerts name a chat by the hash
/// of this same text.
fn direct_key(scope: &str, me: &str, peer: &str) -> String {
    json!([scope, me, peer]).to_string()
}

/// A chat from an imported backup.
fn archive(row: &Value) -> Option<(Chat, Vec<Message>)> {
    let id = row["id"].as_str()?;
    let mut senders = BTreeMap::new();
    let messages: Vec<Message> = row["messages"]
        .as_array()?
        .iter()
        .filter_map(|m| {
            let from = match m["mine"] == true {
                true => None,
                false => Some(m["sender"].as_str()?.to_owned()),
            };
            if let Some(from) = &from {
                senders.insert(from.clone(), ());
            }
            Some(Message {
                id: m["id"].as_str()?.to_owned(),
                from,
                time: m["time"].as_u64()?,
                body: Body::Text(m["text"].as_str()?.to_owned()),
                reply_to: m["replyTo"].as_str().map(ToOwned::to_owned),
                edits: 0,
                unsent: false,
                reactions: BTreeMap::new(),
                progress: None,
                change: Change::Settled,
                old: true,
            })
        })
        .collect();
    let chat = Chat {
        key: json!(["archive", id]).to_string(),
        login: None,
        me: String::new(),
        name: row["title"].as_str().map(ToOwned::to_owned),
        direct: false,
        people: senders
            .into_keys()
            .map(|handle| Person {
                name: label(&handle).to_owned(),
                handle,
                identifiers: Vec::new(),
            })
            .collect(),
    };
    Some((chat, messages))
}

fn clean_caption(caption: Option<String>) -> Option<String> {
    let caption = caption?;
    let cleaned = caption.replace("[Attachment]", "");
    let trimmed = cleaned.trim();
    (!trimmed.is_empty()).then(|| trimmed.to_owned())
}

/// Cleans raw `[Attachment]` placeholders written by older workers when the
/// underlying media was dropped or could not be restored.
fn clean_placeholders(words: &str) -> Option<String> {
    if words.contains("[Attachment]") {
        let rest = words.replace("[Attachment]", "");
        let rest = rest.trim();
        return Some(if rest.is_empty() {
            "Attachment unavailable".into()
        } else {
            format!("Attachment unavailable\n{rest}")
        });
    }
    if words.contains("[Attachment unavailable]") {
        return Some(words.replace("[Attachment unavailable]", "Attachment unavailable"));
    }
    None
}

fn file_of(media: &serde_json::Map<String, Value>) -> Option<File> {
    let field = |key: &str| {
        media
            .get(key)
            .and_then(Value::as_str)
            .map(ToOwned::to_owned)
    };
    Some(File {
        source: field("source")?,
        name: field("filename")
            .filter(|f| !f.is_empty())
            .unwrap_or_else(|| "file".into()),
        mime: field("mimetype").unwrap_or_else(|| "application/octet-stream".into()),
        size: media
            .get("size")
            .and_then(Value::as_u64)
            .unwrap_or_default(),
        voice: media.get("voice") == Some(&Value::Bool(true)),
        caption: clean_caption(field("caption")),
    })
}

fn messages(row: &Value, me: &str) -> Vec<Message> {
    let text = |key: &str| row[key].as_str().map(ToOwned::to_owned);
    if me.is_empty() {
        return Vec::new();
    }
    let Some(base_id) = text("id") else {
        return Vec::new();
    };
    let Some(time) = row["time"].as_u64() else {
        return Vec::new();
    };
    let Some(words) = text("text") else {
        return Vec::new();
    };
    let own = row["mine"] == true;
    let from = if own { None } else { text("sender") };
    let reply_to = text("replyTo");
    // What Loom saved before it kept these chats has only that it was edited.
    let edits = row["editCount"]
        .as_u64()
        .unwrap_or_default()
        .max(u64::from(row["edited"] == true));
    let unsent = row["unsent"] == true;
    let reactions: BTreeMap<String, String> = row["reactions"]
        .as_object()
        .into_iter()
        .flatten()
        .filter_map(|(actor, name)| {
            let (_, emoji) = TAPBACKS.iter().find(|(n, _)| name == n)?;
            Some((actor.clone(), (*emoji).to_owned()))
        })
        .collect();
    let status = row["status"].as_str().unwrap_or_default();
    let progress = own.then(|| match (status, row["receipt"].as_str()) {
        ("sending", _) => Progress::Sending,
        ("uncertain", _) => Progress::Uncertain,
        (_, Some("read")) => Progress::Read,
        (_, Some("delivered")) => Progress::Delivered,
        _ => Progress::Sent,
    });
    let change = if row["pendingAction"].is_string() {
        Change::Pending
    } else if row["actionError"].is_string() {
        Change::Failed
    } else {
        Change::Settled
    };
    let old = status == "historical";

    let files: Vec<File> = if unsent {
        Vec::new()
    } else if let Some(list) = row["attachments"].as_array() {
        list.iter()
            .filter_map(|item| item.as_object().and_then(file_of))
            .collect()
    } else if let Some(media) = row["media"].as_object() {
        file_of(media).into_iter().collect()
    } else {
        Vec::new()
    };

    if !files.is_empty() {
        let mut out: Vec<Message> = files
            .into_iter()
            .enumerate()
            .map(|(idx, file)| Message {
                id: if idx == 0 {
                    base_id.clone()
                } else {
                    format!("{base_id}#{idx}")
                },
                from: from.clone(),
                time,
                body: Body::File(file),
                reply_to: if idx == 0 { reply_to.clone() } else { None },
                edits: if idx == 0 { edits } else { 0 },
                unsent: false,
                reactions: if idx == 0 {
                    reactions.clone()
                } else {
                    BTreeMap::new()
                },
                progress,
                change,
                old,
            })
            .collect();
        if let Some(dropped) = row["unavailableAttachments"].as_u64().filter(|&n| n > 0) {
            out.push(Message {
                id: format!("{base_id}#unavailable"),
                from,
                time,
                body: Body::Text(if dropped == 1 {
                    "Attachment unavailable".into()
                } else {
                    "Attachments unavailable".into()
                }),
                reply_to: None,
                edits: 0,
                unsent: false,
                reactions: BTreeMap::new(),
                progress,
                change,
                old,
            });
        }
        return out;
    }

    let place = own_place(&words);
    let body = if row["game"].is_object() {
        Body::Custom {
            kind: "game".into(),
            text: words,
            data: row["game"].clone(),
        }
    } else if let Some((text, geo)) = place {
        Body::Place { text, geo }
    } else if let Some(clean) = clean_placeholders(&words) {
        // The engine wrote raw [Attachment] markers for media it no longer has.
        Body::Text(clean)
    } else {
        Body::Text(words)
    };
    vec![Message {
        id: base_id,
        from,
        time,
        body,
        reply_to,
        edits,
        unsent,
        reactions,
        progress,
        change,
        old,
    }]
}

impl Connector for IMessage {
    fn id(&self) -> &'static str {
        "imessage"
    }

    fn name(&self) -> &'static str {
        "iMessage"
    }

    fn features(&self, _: &Chat, closed: bool) -> Value {
        if closed {
            // Says something, so it is not taken for what says nothing.
            return json!({"id": "dev.petalnet.loom.imessage.archive"});
        }
        let file = json!({"max_size": MOST_FILE, "caption": 2, "max_caption_length": MOST_TEXT});
        json!({
            "id": "dev.petalnet.loom.imessage.1",
            "max_text_length": MOST_TEXT,
            "reply": 2,
            "edit": 2, "edit_max_count": MOST_EDITS, "edit_max_age": EDIT_FOR,
            "delete": 2, "delete_max_age": UNSEND_FOR,
            "reaction": 2, "reaction_count": 1,
            "allowed_reactions": TAPBACKS.map(|(_, emoji)| emoji),
            "location_message": 2,
            "read_receipts": true, "typing_notifications": true,
            "file": {
                "m.image": file, "m.video": file, "m.audio": file, "m.file": file,
                "org.matrix.msc3245.voice": file,
            },
        })
    }

    fn read(&self, news: &Value) -> Result<News> {
        let mut read = News {
            connected: news["connected"] == true,
            ..Default::default()
        };
        if let Some(archives) = news["archives"].as_array() {
            read.archives = true;
            read.chats = archives.iter().filter_map(archive).collect();
        }
        read.read = news["readThrough"]
            .as_object()
            .into_iter()
            .flatten()
            .filter_map(|(hash, time)| Some((hash.clone(), time.as_u64()?)))
            .collect();
        // Without the login's own mark there is no telling whose chats
        // these are.
        let Some(scope) = news["historyScope"].as_str().filter(|s| !s.is_empty()) else {
            read.connected = false;
            return Ok(read);
        };
        read.login = Some(scope.to_owned());
        let mut chats: BTreeMap<(String, String), Vec<Message>> = BTreeMap::new();
        for row in news["messages"].as_array().into_iter().flatten() {
            let (Some(from), Some(to)) = (row["sender"].as_str(), row["recipient"].as_str()) else {
                continue;
            };
            let (me, peer) = if row["mine"] == true {
                (from, to)
            } else {
                (to, from)
            };
            let list = messages(row, me);
            if !list.is_empty() {
                chats
                    .entry((me.to_owned(), peer.to_owned()))
                    .or_default()
                    .extend(list);
            }
        }
        read.chats.extend(
            chats
                .into_iter()
                .map(|((me, peer), messages)| (self.direct(scope, &me, &peer), messages)),
        );
        read.typing = news["typing"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|t| {
                let (me, peer) = (t["sender"].as_str()?, t["peer"].as_str()?);
                Some((direct_key(scope, me, peer), peer.to_owned()))
            })
            .collect();
        Ok(read)
    }

    fn check(&self, action: &Action, target: Option<Target>) -> Result<()> {
        let fits = |text: &str| -> Result<()> {
            anyhow::ensure!(!text.trim().is_empty(), "the message is empty");
            anyhow::ensure!(
                text.encode_utf16().count() <= MOST_TEXT,
                "the message is too long"
            );
            Ok(())
        };
        let age = target.map_or(0, |t| t.age);
        match action {
            Action::Text { body, .. } => fits(body),
            Action::Place { text, geo } => fits(&format!("{text}\n{geo}")),
            Action::Edit { body, .. } => {
                anyhow::ensure!(
                    age < EDIT_FOR * 1000,
                    "iMessage allows edits for 15 minutes"
                );
                anyhow::ensure!(
                    target.is_none_or(|t| t.edits < MOST_EDITS),
                    "iMessage allows five edits"
                );
                fits(body)
            }
            Action::File { file, reply_to } => {
                anyhow::ensure!(
                    reply_to.is_none(),
                    "send the reply by itself, then the file"
                );
                anyhow::ensure!(
                    (1..=MOST_FILE).contains(&file.size),
                    "iMessage takes files up to 16 MB"
                );
                file.caption.as_deref().map_or(Ok(()), fits)
            }
            Action::React { key, .. } => tapback(key)
                .map(drop)
                .context("iMessage does not have this reaction"),
            Action::Unsend { .. } => {
                anyhow::ensure!(
                    age < UNSEND_FOR * 1000,
                    "iMessage allows unsending for 2 minutes"
                );
                Ok(())
            }
            Action::Read { .. } | Action::Typing { .. } => Ok(()),
        }
    }

    fn ask(&self, chat: &Chat, id: &str, action: &Action) -> Value {
        let peer = chat.people.first().map(|p| p.handle.as_str());
        // The app sends nothing for a login that is no longer the one.
        let mut ask = json!({
            "id": id, "login": chat.login, "sender": chat.me, "recipient": peer,
        });
        let more = match action {
            Action::Text { body, reply_to } => {
                json!({"type": "send", "text": body, "replyTo": reply_to})
            }
            Action::Place { text, geo } => {
                json!({"type": "send", "text": format!("{text}\n{geo}")})
            }
            Action::File { file, .. } => json!({
                "type": "sendMedia", "name": file.name, "mime": file.mime,
                "voice": file.voice, "caption": file.caption.as_deref().unwrap_or_default(),
            }),
            Action::Edit { target, body } => {
                json!({"type": "edit", "targetId": target, "text": body})
            }
            Action::React { target, key, on } => json!({
                "type": "reaction", "targetId": target, "reaction": tapback(key), "enable": on,
            }),
            Action::Unsend { target } => json!({"type": "unsend", "targetId": target}),
            Action::Read { target } => json!({"type": "read", "targetId": target, "share": true}),
            Action::Typing { on } => json!({"type": "typing", "active": on, "share": true}),
        };
        if let (Some(ask), Value::Object(more)) = (ask.as_object_mut(), more) {
            ask.extend(more.into_iter().filter(|(_, v)| !v.is_null()));
        }
        ask
    }

    fn verdict(&self, answer: &Value) -> Verdict {
        let unconfirmed = "Not confirmed. Check the chat before you send it again.";
        match answer["errorCode"].as_str() {
            None if answer.is_object() => Verdict::Taken,
            Some("offline") => Verdict::Offline,
            Some("action_pending") => Verdict::Busy,
            Some("invalid_target") => {
                Verdict::Refused("This message can no longer be changed.".into())
            }
            Some("not_this_login") => {
                Verdict::Refused("This chat’s own address is not on iMessage now.".into())
            }
            Some("invalid_send") => {
                Verdict::Refused("iMessage could not take this message.".into())
            }
            _ => Verdict::Uncertain(unconfirmed.into()),
        }
    }
}

impl IMessage {
    /// The chat between two addresses under the login `scope` names.
    pub fn direct(&self, scope: &str, me: &str, peer: &str) -> Chat {
        Chat {
            key: direct_key(scope, me, peer),
            login: Some(scope.to_owned()),
            me: me.to_owned(),
            name: None,
            direct: true,
            people: vec![Person {
                handle: peer.to_owned(),
                name: label(peer).to_owned(),
                identifiers: vec![peer.to_owned()],
            }],
        }
    }
}
