//! The SDK's requests about rooms on this device, answered from the store.
//! None of these reach a homeserver: see `vendor/matrix-sdk`'s
//! `http_client/local.rs`, which sends them here.

use std::sync::Weak;

use anyhow::{Context, Result};
use bytes::Bytes;
use http::{Method, Request, Response, StatusCode};
use matrix_sdk::local_rooms::{LocalRoomHandler, SUFFIX};
use matrix_sdk_common::BoxFuture;
use serde_json::{Value, json};
use tracing::warn;

use super::{
    Held, Job, Known, MUTED, Network, Networks, Reaction, Room,
    connector::{Action, File, Target},
    redaction, remote_id,
    store::{Kept, Out, Store, short},
};

/// Where a page of a room's history begins.
pub(super) fn token(seq: i64) -> String {
    format!("local-{seq}")
}

fn seq_of(token: &str) -> Option<i64> {
    token.strip_prefix("local-")?.parse().ok()
}

/// A request that is refused, in Matrix's words.
#[derive(Debug)]
struct Refused(StatusCode, &'static str, String);

impl std::fmt::Display for Refused {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.2)
    }
}
impl std::error::Error for Refused {}

fn refuse(status: StatusCode, code: &'static str, why: impl Into<String>) -> anyhow::Error {
    Refused(status, code, why.into()).into()
}

fn missing(what: &str) -> anyhow::Error {
    refuse(
        StatusCode::NOT_FOUND,
        "M_NOT_FOUND",
        format!("no such {what}"),
    )
}

/// The network does not carry this.
fn cannot(why: impl Into<String>) -> anyhow::Error {
    refuse(StatusCode::FORBIDDEN, "M_FORBIDDEN", why)
}

enum Answer {
    Json(Value),
    File(String, Vec<u8>),
}

pub(super) struct Answers(pub Weak<Networks>);

impl LocalRoomHandler for Answers {
    fn handle(
        &self,
        request: Request<Bytes>,
        path: Vec<String>,
    ) -> BoxFuture<'static, Response<Bytes>> {
        // Whichever part it is that names the network.
        let network = path.iter().find_map(|part| {
            let server = part
                .rsplit_once(':')
                .map_or(part.as_str(), |(_, server)| server);
            if !server.ends_with(SUFFIX) {
                return None;
            }
            self.0.upgrade()?.at(server)
        });
        Box::pin(async move {
            let answer = match network {
                Some(network) => network.answer(&request, &path).await,
                // The rest of forgetting a chat of a network signed out of.
                None if path.last().is_some_and(|p| p == "forget") => Ok(Answer::Json(json!({}))),
                None => Err(cannot("this network is not connected")),
            };
            let (status, kind, body) = match answer {
                Ok(Answer::Json(body)) => (
                    StatusCode::OK,
                    "application/json".into(),
                    body.to_string().into_bytes(),
                ),
                Ok(Answer::File(kind, body)) => (StatusCode::OK, kind, body),
                Err(e) => {
                    let (status, code, why) = match e.downcast::<Refused>() {
                        Ok(Refused(status, code, why)) => (status, code, why),
                        Err(e) => {
                            warn!("a room on this device: {e:#}");
                            // Not a kind the SDK would try again for minutes.
                            (
                                StatusCode::BAD_REQUEST,
                                "M_UNKNOWN",
                                "something went wrong on this device".into(),
                            )
                        }
                    };
                    let body = json!({"errcode": code, "error": why}).to_string();
                    (status, "application/json".into(), body.into_bytes())
                }
            };
            Response::builder()
                .status(status)
                .header("content-type", kind)
                .body(body.clone().into())
                // Only a file's own kind can be no header.
                .unwrap_or_else(|_| Response::new(body.into()))
        })
    }
}

fn query(request: &Request<Bytes>, name: &str) -> Option<String> {
    let query = request.uri().query()?;
    matrix_sdk::reqwest::Url::parse(&format!("http://x/?{query}"))
        .ok()?
        .query_pairs()
        .find(|(k, _)| k == name)
        .map(|(_, v)| v.into_owned())
}

impl Network {
    async fn answer(&self, request: &Request<Bytes>, path: &[String]) -> Result<Answer> {
        let parts: Vec<&str> = path
            .iter()
            .map(String::as_str)
            .filter(|p| !p.is_empty())
            .collect();
        let body = || -> Result<Value> {
            if request.body().is_empty() {
                return Ok(json!({}));
            }
            Ok(serde_json::from_slice(request.body())?)
        };
        let method = request.method();
        // /_matrix/media/v3/… and /_matrix/client/v1/media/…
        if let Some(at) = parts
            .iter()
            .position(|p| *p == "media")
            .filter(|at| *at <= 3)
        {
            let rest: Vec<&str> = parts[at + 1..]
                .iter()
                .copied()
                .skip_while(|p| !matches!(*p, "upload" | "download" | "thumbnail"))
                .collect();
            return match (method, &rest[..]) {
                (&Method::PUT, ["upload", _, id]) => self.keep_file(request, id),
                (&Method::GET, [how @ ("download" | "thumbnail"), _, id, ..]) => {
                    self.file(id, *how == "thumbnail").await
                }
                _ => Err(missing("file")),
            };
        }
        if let Some(at) = parts
            .iter()
            .position(|p| *p == "user")
            .filter(|at| *at <= 3)
            && let ["user", user, "rooms", room, rest @ ..] = &parts[at..]
        {
            if *user != self.me {
                return Err(cannot("not this account"));
            }
            return self.account_data(method, room, rest, body);
        }
        let Some(at) = parts
            .iter()
            .position(|p| *p == "rooms")
            .filter(|at| *at <= 4)
        else {
            return Err(missing("resource"));
        };
        let ["rooms", room, rest @ ..] = &parts[at..] else {
            return Err(missing("resource"));
        };
        match (method, rest) {
            (&Method::PUT, ["send", kind, txn]) => self.send(room, kind, txn, body()?),
            (&Method::PUT, ["redact", event, txn]) => {
                self.unsend(room, event, txn, body()?["reason"].as_str())
            }
            (&Method::PUT, ["typing", _]) => self.type_in(room, body()?["typing"] == true),
            (&Method::POST, ["receipt", kind, event]) => self.read(room, &[(kind, event)]),
            (&Method::POST, ["read_markers"]) => {
                let body = body()?;
                let marks: Vec<_> = ["m.fully_read", "m.read", "m.read.private"]
                    .into_iter()
                    .filter_map(|kind| Some((kind, body[kind].as_str()?)))
                    .collect();
                self.read(room, &marks)
            }
            (&Method::GET, ["messages"]) => self.messages(request, room),
            (&Method::GET, ["context", event]) => self.context(request, room, event),
            (&Method::GET, ["event", event]) => {
                let kept = self
                    .store()
                    .event(room, event)?
                    .ok_or_else(|| missing("event"))?;
                Ok(Answer::Json(in_room(room, kept.event)))
            }
            (&Method::GET, ["relations", event, more @ ..]) => self.relations(room, event, more),
            (&Method::GET, ["threads"]) => Ok(Answer::Json(json!({"chunk": []}))),
            (&Method::GET, ["members" | "joined_members" | "state", ..]) => {
                self.read_state(room, rest)
            }
            // It is only ever asked for once the room is gone from here.
            (&Method::POST, ["forget"]) => Ok(Answer::Json(json!({}))),
            _ => Err(cannot(format!("{} can't do this", self.connector.name()))),
        }
    }

    fn room(&self, store: &Store, room: &str) -> Result<Room> {
        store.room(room)?.ok_or_else(|| missing("room"))
    }

    // ---- Reading ----

    fn messages(&self, request: &Request<Bytes>, room: &str) -> Result<Answer> {
        let back = query(request, "dir").as_deref() != Some("f");
        let limit = query(request, "limit")
            .and_then(|l| l.parse().ok())
            .unwrap_or(10_usize)
            .clamp(1, 200);
        let from = match query(request, "from") {
            Some(token) => seq_of(&token).ok_or_else(|| missing("page"))?,
            None if back => i64::MAX,
            None => 0,
        };
        let store = self.store();
        self.room(&store, room)?;
        let page = store.page(room, from, back, limit)?;
        // No end means there is no more.
        let end = page
            .last()
            .filter(|_| page.len() == limit)
            .map(|e| token(e.seq));
        Ok(Answer::Json(json!({
            "start": token(from),
            "end": end,
            "chunk": page.into_iter().map(|e| in_room(room, e.event)).collect::<Vec<_>>(),
        })))
    }

    fn context(&self, request: &Request<Bytes>, room: &str, event: &str) -> Result<Answer> {
        let limit: usize = query(request, "limit")
            .and_then(|l| l.parse().ok())
            .unwrap_or(10);
        let store = self.store();
        let kept = self.room(&store, room)?;
        let at = store.event(room, event)?.ok_or_else(|| missing("event"))?;
        let half = (limit / 2).clamp(1, 100);
        let before = store.page(room, at.seq, true, half)?;
        let after = store.page(room, at.seq, false, half)?;
        let list = |page: Vec<Kept>| -> Vec<Value> {
            page.into_iter().map(|e| in_room(room, e.event)).collect()
        };
        Ok(Answer::Json(json!({
            "start": before.last().map(|e| token(e.seq)),
            "end": after.last().map(|e| token(e.seq)),
            "event": in_room(room, at.event),
            "events_before": list(before),
            "events_after": list(after),
            "state": self.state(room, &kept).into_iter().map(|e| in_room(room, e)).collect::<Vec<_>>(),
        })))
    }

    fn relations(&self, room: &str, event: &str, more: &[&str]) -> Result<Answer> {
        let store = self.store();
        let at = store.event(room, event)?.ok_or_else(|| missing("event"))?;
        // What relates to a message is near it.
        let chunk: Vec<Value> = store
            .page(room, at.seq, false, 500)?
            .into_iter()
            .map(|e| e.event)
            .filter(|e| {
                let relation = &e["content"]["m.relates_to"];
                relation["event_id"] == event
                    && more.first().is_none_or(|rel| relation["rel_type"] == *rel)
                    && more.get(1).is_none_or(|kind| e["type"] == *kind)
            })
            .map(|e| in_room(room, e))
            .collect();
        Ok(Answer::Json(json!({"chunk": chunk})))
    }

    fn read_state(&self, room: &str, rest: &[&str]) -> Result<Answer> {
        let kept = self.room(&self.store(), room)?;
        let state = self
            .state(room, &kept)
            .into_iter()
            .map(|e| in_room(room, e));
        Ok(Answer::Json(match rest {
            ["members"] => {
                json!({"chunk": state.filter(|e| e["type"] == "m.room.member").collect::<Vec<_>>()})
            }
            ["joined_members"] => {
                let joined: serde_json::Map<String, Value> = state
                    .filter(|e| e["type"] == "m.room.member")
                    .filter_map(|e| {
                        let name = json!({"display_name": e["content"]["displayname"]});
                        Some((e["state_key"].as_str()?.to_owned(), name))
                    })
                    .collect();
                json!({"joined": joined})
            }
            ["state"] => state.collect(),
            ["state", kind, key @ ..] => {
                let key = key.first().copied().unwrap_or_default();
                let mut state = state.filter(|e| e["type"] == *kind && e["state_key"] == key);
                let event = state.next().ok_or_else(|| missing("state"))?;
                event["content"].clone()
            }
            _ => return Err(missing("resource")),
        }))
    }

    async fn file(&self, id: &str, small: bool) -> Result<Answer> {
        let held = self
            .store()
            .file::<Held>(id)?
            .ok_or_else(|| missing("file"))?;
        // Only an image can stand for its own thumbnail.
        if small && !held.mime.starts_with("image/") {
            return Err(missing("thumbnail"));
        }
        let bytes = match held.source {
            Some(source) if held.bytes.is_empty() => {
                let ask = json!({"type": "file", "source": source});
                let (_, bytes) = self.engine.ask((ask, Vec::new())).await?;
                bytes
            }
            _ => held.bytes,
        };
        if bytes.is_empty() {
            return Err(missing("file"));
        }
        Ok(Answer::File(held.mime, bytes))
    }

    // ---- Doing ----

    fn keep_file(&self, request: &Request<Bytes>, id: &str) -> Result<Answer> {
        let kind = request
            .headers()
            .get("content-type")
            .and_then(|k| k.to_str().ok());
        let store = self.store();
        if store.file::<Held>(id)?.is_none() {
            store.set_file(
                id,
                "",
                &Held {
                    source: None,
                    name: query(request, "filename").unwrap_or_default(),
                    mime: kind.unwrap_or("application/octet-stream").to_owned(),
                    bytes: request.body().to_vec(),
                },
            )?;
        }
        Ok(Answer::Json(json!({})))
    }

    fn sent(&self, event: &str) -> Answer {
        self.news.notify_one();
        self.jobs.notify_one();
        Answer::Json(json!({"event_id": event}))
    }

    /// The network's ID of the message `event`, which something is to be
    /// done to.
    fn target(&self, store: &Store, room: &str, event: &str) -> Result<Known> {
        let known = store.message_of_event::<Known>(room, event)?;
        let (_, known) = known.ok_or_else(|| missing("message"))?;
        if known.unsent || known.recall.is_some() {
            return Err(cannot("this message was unsent"));
        }
        Ok(known)
    }

    /// What is waiting that sends the message `remote` or changes it, if the
    /// network was never given the message itself.
    fn waiting(&self, store: &Store, room: &str, remote: &str) -> Result<Vec<Out<Job>>> {
        let mut out = store.outbox::<Job>()?;
        out.retain(|out| {
            let about = match &out.job.action {
                Action::Edit { target, .. }
                | Action::React { target, .. }
                | Action::Unsend { target } => target,
                _ => &out.job.remote,
            };
            out.job.room == room && about == remote
        });
        let sends = |out: &Out<Job>| out.job.remote == remote && !out.handed;
        if !out.first().is_some_and(sends) {
            out.clear();
        }
        Ok(out)
    }

    fn check(&self, action: &Action, target: Option<&Known>) -> Result<()> {
        let target = target.map(|t| Target {
            age: crate::now_ms().saturating_sub(t.time),
            edits: t.edits,
        });
        let fine = self.connector.check(action, target);
        fine.map_err(|e| cannot(e.to_string()))
    }

    fn send(&self, room: &str, kind: &str, txn: &str, content: Value) -> Result<Answer> {
        let store = self.store();
        let event = format!("${}", short(&[room, "sent", kind, txn]));
        // The SDK asks again when it did not hear the answer.
        if store.event(room, &event)?.is_some() {
            return Ok(self.sent(&event));
        }
        let Room { chat, closed, .. } = self.room(&store, room)?;
        if closed {
            return Err(cannot("nothing can be sent to this chat now"));
        }
        let now = crate::now_ms();
        let relation = &content["m.relates_to"];
        let text = |v: &Value| v.as_str().map(ToOwned::to_owned);
        let mut changed = None;
        let mut undo = None;
        let action = match kind {
            "m.reaction" => {
                let target = relation["event_id"]
                    .as_str()
                    .context("a reaction to nothing")?;
                let key = text(&relation["key"]).context("a reaction without a key")?;
                let mut known = self.target(&store, room, target)?;
                let action = Action::React {
                    target: known.remote.clone(),
                    key: key.clone(),
                    on: true,
                };
                let mine = Reaction {
                    event: event.clone(),
                    key,
                    settled: false,
                };
                // The network has one from each person, so it takes the
                // place of the one there was.
                undo = known
                    .reactions
                    .insert(chat.me.clone(), mine)
                    .map(|was| was.event);
                changed = Some(known);
                action
            }
            "m.room.message" if relation["rel_type"] == "m.replace" => {
                let target = relation["event_id"]
                    .as_str()
                    .context("an edit of nothing")?;
                let mut known = self.target(&store, room, target)?;
                if !known.own || known.file.is_some() {
                    return Err(cannot("this message can't be edited"));
                }
                let body =
                    text(&content["m.new_content"]["body"]).context("an edit without text")?;
                known.words = body.clone();
                known.edited_by.push(event.clone());
                let action = Action::Edit {
                    target: known.remote.clone(),
                    body,
                };
                changed = Some(known);
                action
            }
            "m.room.message" => {
                let reply_to = relation["m.in_reply_to"]["event_id"]
                    .as_str()
                    .map(|answered| self.target(&store, room, answered))
                    .transpose()?
                    .map(|known| known.remote);
                let body = text(&content["body"]).unwrap_or_default();
                match content["msgtype"].as_str() {
                    Some("m.text" | "m.notice" | "m.emote") => Action::Text { body, reply_to },
                    Some("m.location") => Action::Place {
                        text: body,
                        geo: text(&content["geo_uri"]).context("a place that is nowhere")?,
                    },
                    Some("m.image" | "m.video" | "m.audio" | "m.file") => {
                        let url = content["url"]
                            .as_str()
                            .context("a file without an address")?;
                        let (_, id) = url.rsplit_once('/').context("a file's address")?;
                        let held = store.file::<Held>(id)?.ok_or_else(|| missing("file"))?;
                        let name = text(&content["filename"]);
                        Action::File {
                            reply_to,
                            file: File {
                                source: id.to_owned(),
                                mime: text(&content["info"]["mimetype"]).unwrap_or(held.mime),
                                size: held.bytes.len() as u64,
                                voice: content["org.matrix.msc3245.voice"].is_object(),
                                caption: name
                                    .is_some()
                                    .then(|| body.clone())
                                    .filter(|c| Some(c) != name.as_ref()),
                                name: name.unwrap_or(body),
                            },
                        }
                    }
                    _ => {
                        return Err(cannot(format!(
                            "{} can't carry this",
                            self.connector.name()
                        )));
                    }
                }
            }
            _ => {
                return Err(cannot(format!(
                    "{} can't carry this",
                    self.connector.name()
                )));
            }
        };
        self.check(&action, changed.as_ref())?;
        let remote = remote_id(&event);
        // The words of what has not gone out yet are changed before it does.
        let unsaid = match &action {
            Action::Edit { target, .. } => self.waiting(&store, room, target)?,
            _ => Vec::new(),
        };
        store.whole(|| {
            if let Some(was) = undo {
                let id = format!("${}", short(&[&was, "undone"]));
                store.add_event(room, &redaction(&id, &self.me, now, &was, None))?;
            }
            store.add_event(
                room,
                &json!({
                    "type": kind, "event_id": event, "sender": self.me, "origin_server_ts": now,
                    "content": content, "unsigned": {"transaction_id": txn},
                }),
            )?;
            match changed {
                Some(known) => self.keep(&store, room, &known)?,
                None => {
                    let file = match &action {
                        Action::File { file, .. } => Some(file.source.clone()),
                        _ => None,
                    };
                    let words = match &action {
                        Action::Text { body: text, .. } | Action::Place { text, .. } => {
                            text.clone()
                        }
                        Action::File { file, .. } => file.caption.clone().unwrap_or_default(),
                        _ => String::new(),
                    };
                    if let Some(file) = &file
                        && let Some(held) = store.file::<Held>(file)?
                    {
                        // It is this room's now, to go when that does.
                        store.set_file(file, room, &held)?;
                    }
                    self.keep(
                        &store,
                        room,
                        &Known {
                            remote: remote.clone(),
                            event: event.clone(),
                            own: true,
                            old: false,
                            time: now,
                            words,
                            edits: 0,
                            edited_by: Vec::new(),
                            unsent: false,
                            recall: None,
                            refused: false,
                            reactions: Default::default(),
                            progress: None,
                            change: None,
                            file,
                        },
                    )?;
                }
            }
            let mut unsaid = unsaid.into_iter();
            if let (Some(mut out), Action::Edit { body: new, .. }) = (unsaid.next(), &action)
                && let Action::Text { body, .. } = &mut out.job.action
            {
                body.clone_from(new);
                store.set_out(out.n, room, &out.job)?;
                // An earlier edit must not come after this one.
                for out in unsaid.filter(|o| matches!(o.job.action, Action::Edit { .. })) {
                    store.remove_out(out.n)?;
                    self.report(&store, room, &out.job.event, "SUCCESS", None)?;
                }
                return self.report(&store, room, &event, "SUCCESS", None);
            }
            store.add_out(
                room,
                &Job {
                    room: room.to_owned(),
                    event: event.clone(),
                    remote,
                    action,
                },
            )
        })?;
        Ok(self.sent(&event))
    }

    /// Takes back a message, or a reaction to one.
    fn unsend(&self, room: &str, target: &str, txn: &str, reason: Option<&str>) -> Result<Answer> {
        let store = self.store();
        let event = format!("${}", short(&[room, "redacted", txn]));
        if store.event(room, &event)?.is_some() {
            return Ok(self.sent(&event));
        }
        let Room { chat, closed, .. } = self.room(&store, room)?;
        if closed {
            return Err(cannot("nothing can be changed in this chat now"));
        }
        let kept = store.event(room, target)?.ok_or_else(|| missing("event"))?;
        if kept.event["sender"] != self.me.as_str() {
            return Err(cannot("only your own messages can be unsent"));
        }
        let on = kept.event["content"]["m.relates_to"]["event_id"].as_str();
        let (known, action) = if kept.event["type"] == "m.reaction" {
            let mut known = self.target(&store, room, on.context("a reaction to nothing")?)?;
            let was = known
                .reactions
                .remove(&chat.me)
                .filter(|r| r.event == target);
            let was = was.ok_or_else(|| missing("reaction"))?;
            let action = Action::React {
                target: known.remote.clone(),
                key: was.key,
                on: false,
            };
            (known, action)
        } else {
            let known = self.target(&store, room, target)?;
            let action = Action::Unsend {
                target: known.remote.clone(),
            };
            (known, action)
        };
        // What never left is taken back here, and nobody hears of it.
        let unsaid = match &action {
            Action::Unsend { target } => self.waiting(&store, room, target)?,
            _ => Vec::new(),
        };
        let here = !unsaid.is_empty() || known.refused && matches!(action, Action::Unsend { .. });
        if !here {
            self.check(&action, Some(&known))?;
        }
        let now = crate::now_ms();
        store.whole(|| {
            let mut known = known;
            let mut undo = redaction(&event, &self.me, now, target, reason);
            undo["unsigned"] = json!({"transaction_id": txn});
            store.add_event(room, &undo)?;
            if here {
                for out in unsaid {
                    store.remove_out(out.n)?;
                }
                self.scrub(&store, room, &mut known, &event)?;
                self.keep(&store, room, &known)?;
                return self.report(&store, room, &event, "SUCCESS", None);
            }
            if matches!(action, Action::Unsend { .. }) {
                known.recall = Some(event.clone());
            }
            self.keep(&store, room, &known)?;
            let remote = remote_id(&event);
            store.add_out(
                room,
                &Job {
                    room: room.to_owned(),
                    event: event.clone(),
                    remote,
                    action,
                },
            )
        })?;
        Ok(self.sent(&event))
    }

    /// Asks for something nobody waits for and nobody asks for again.
    fn mention(&self, room: &Room, action: Action) {
        if !*self.connected.borrow() || room.closed {
            return;
        }
        let id = remote_id(matrix_sdk::ruma::TransactionId::new().as_str());
        let ask = self
            .engine
            .ask((self.connector.ask(&room.chat, &id, &action), Vec::new()));
        crate::runtime().spawn(async move {
            // It is worth nothing later.
            let _ = tokio::time::timeout(std::time::Duration::from_secs(10), ask).await;
        });
    }

    fn type_in(&self, room: &str, on: bool) -> Result<Answer> {
        let room = self.room(&self.store(), room)?;
        self.mention(&room, Action::Typing { on });
        Ok(Answer::Json(json!({})))
    }

    /// Notes what this account has read. Only `m.read` tells the sender.
    fn read(&self, id: &str, marks: &[(&str, &str)]) -> Result<Answer> {
        let store = self.store();
        let mut room = self.room(&store, id)?;
        let before = room.clone();
        let mut tell = None;
        for (kind, event) in marks {
            let at = store.event(id, event)?.ok_or_else(|| missing("event"))?;
            if *kind == "m.fully_read" {
                room.account
                    .insert((*kind).to_owned(), json!({"event_id": event}));
                continue;
            }
            if !matches!(*kind, "m.read" | "m.read.private") {
                return Err(cannot("not a receipt"));
            }
            // In the order of the chat, not of when it was read.
            let already = room.receipts.get(*kind).and_then(|by| by.get(&self.me));
            let already = already
                .map(|(event, _)| store.event(id, event))
                .transpose()?
                .flatten();
            if already.is_some_and(|was| was.seq >= at.seq) {
                continue;
            }
            room.receipts
                .entry((*kind).to_owned())
                .or_default()
                .insert(self.me.clone(), ((*event).to_owned(), crate::now_ms()));
            if *kind == "m.read" {
                tell = self.newest_heard(&store, id, at.seq)?;
            }
        }
        if room != before {
            // Reading a chat ends what was marked unread by hand.
            store.set_room(id, &room)?;
        }
        drop(store);
        if let Some(target) = tell {
            self.mention(&room, Action::Read { target });
        }
        self.news.notify_one();
        Ok(Answer::Json(json!({})))
    }

    /// The newest message of someone else's up to `seq`, unless it is from
    /// before this device was connected.
    fn newest_heard(&self, store: &Store, room: &str, seq: i64) -> Result<Option<String>> {
        for kept in store.page(room, seq.saturating_add(1), true, 50)? {
            let id = kept.event["event_id"].as_str().unwrap_or_default();
            if let Some((_, known)) = store.message_of_event::<Known>(room, id)?
                && !known.own
                && !known.unsent
            {
                return Ok((!known.old).then_some(known.remote));
            }
        }
        Ok(None)
    }

    fn account_data(
        &self,
        method: &Method,
        id: &str,
        rest: &[&str],
        body: impl Fn() -> Result<Value>,
    ) -> Result<Answer> {
        let store = self.store();
        let mut room = self.room(&store, id)?;
        let before = room.clone();
        let empty = || json!({"tags": {}});
        let answer = match (method, rest) {
            (&Method::GET, ["tags"]) => room.account.get("m.tag").cloned().unwrap_or_else(empty),
            (&Method::PUT, ["tags", tag]) => {
                let tags = room.account.entry("m.tag".into()).or_insert_with(empty);
                tags["tags"][*tag] = body()?;
                json!({})
            }
            (&Method::DELETE, ["tags", tag]) => {
                if let Some(tags) = room
                    .account
                    .get_mut("m.tag")
                    .and_then(|t| t["tags"].as_object_mut())
                {
                    tags.remove(*tag);
                }
                json!({})
            }
            (&Method::GET, ["account_data", kind]) => room
                .account
                .get(*kind)
                .cloned()
                .ok_or_else(|| missing("account data"))?,
            (&Method::PUT, ["account_data", kind]) => {
                room.account.insert((*kind).to_owned(), body()?);
                json!({})
            }
            _ => return Err(missing("resource")),
        };
        if room != before {
            store.set_room(id, &room)?;
            self.news.notify_one();
        }
        Ok(Answer::Json(answer))
    }

    /// Mutes the chat or not. A homeserver's push rules are not told of it.
    pub fn set_muted(&self, id: &str, on: bool) -> Result<()> {
        {
            let store = self.store();
            let mut room = self.room(&store, id)?;
            room.account.insert(MUTED.into(), json!({"muted": on}));
            store.set_room(id, &room)?;
        }
        self.news.notify_one();
        Ok(())
    }
}

/// An event as it is outside a sync, where it says which room it is in.
fn in_room(room: &str, mut event: Value) -> Value {
    event["room_id"] = room.into();
    event
}
