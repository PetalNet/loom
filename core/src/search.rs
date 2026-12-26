//! Message search on the homeserver (`POST /search`, #256).
//!
//! A server can only search what it can read, so this only ever asks about
//! rooms known not to be encrypted: an encrypted room's events are
//! ciphertext to it, and a room whose encryption is not known is treated as
//! one. Those are searched on the device, by the UI, from what is loaded.
//!
//! What comes back is the server's word, and every room member can write
//! events the server indexes, so a result is only a hit once it is a live
//! message in a room that was asked about, from someone this account does
//! not ignore, that the timeline would show the same way. In a room that is
//! not encrypted the server could still make a message up: nothing here can
//! tell, any more than the timeline can.
use crate::{LoomClient, SdkResult, strip_reply_fallback};
use anyhow::Result;
use matrix_sdk::{
    EncryptionState, Room, RoomState,
    ruma::{
        EventId, OwnedRoomId, UInt, UserId,
        api::client::search::search_events::v3::{
            Categories, Criteria, EventContext, OrderBy, Request, SearchKeys,
        },
    },
};
use serde_json::Value;
use std::collections::{HashMap, HashSet};

/// How many hits a page asks the server for.
const PAGE: u32 = 20;
/// How many results of one answer are looked at, whatever the server sends.
const RESULTS: usize = 50;
/// The longest text a hit carries. An event is at most 65536 bytes, so only
/// a server making its results up sends more.
const BODY: usize = 65_536;
/// The longest token for the next page that is kept.
const TOKEN: usize = 4096;
/// The latest time a date can hold (ECMAScript's, which Dart shares).
const LATEST: u64 = 8_640_000_000_000_000;

/// A message the server found.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MessageHit {
    pub room_id: String,
    /// The message's event ID. A hit on an edit names the message edited.
    pub event_id: String,
    pub sender: String,
    /// The plain text, without a reply's quoted fallback.
    pub body: String,
    pub ts: u64,
}

/// One page of hits, newest first.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct MessagePage {
    pub hits: Vec<MessageHit>,
    /// Passed back for the next, older page; None on the last.
    pub next_batch: Option<String>,
    /// The rooms the server was asked about. Any other room is the device's
    /// to search: it is encrypted, not known not to be, or not one this
    /// account is in.
    pub rooms: Vec<String>,
}

/// The newest edit of a message, which the server sends along with the
/// message it replaced. Only the message's own author can edit it, so an
/// edit sent along under another name is not one.
fn newest_edit(event: &Value) -> Option<&Value> {
    let edit = &event["unsigned"]["m.relations"]["m.replace"];
    (edit.is_object() && edit["sender"].is_string() && edit["sender"] == event["sender"])
        .then_some(edit)
}

/// The message an edit replaces, or None for an event that is not an edit.
fn edited(event: &Value) -> Option<&str> {
    let relation = &event["content"]["m.relates_to"];
    (relation["rel_type"] == "m.replace")
        .then(|| relation["event_id"].as_str())
        .flatten()
}

/// Whether `body` holds every word of `term`, whatever the case.
fn holds(body: &str, term: &str) -> bool {
    let body = body.to_lowercase();
    term.to_lowercase()
        .split_whitespace()
        .all(|word| body.contains(word))
}

/// Whether `event` is a message a person sent that still stands: not room
/// state dressed as one, and not redacted.
fn live_message(event: &Value) -> bool {
    event["type"] == "m.room.message"
        && event["state_key"].is_null()
        && event["unsigned"]["redacted_because"].is_null()
        && event["content"]["body"].is_string()
}

/// Whether `original` is a message `sender` may edit: their own, still
/// standing, and not itself an edit.
fn editable_by(original: &Value, sender: &str) -> bool {
    live_message(original) && original["sender"] == sender && edited(original).is_none()
}

/// `body` cut to the longest text a hit carries.
fn capped(body: &str) -> &str {
    let mut end = body.len().min(BODY);
    while !body.is_char_boundary(end) {
        end -= 1;
    }
    &body[..end]
}

/// Whether the server may be asked to search `room`: this account is in it
/// and it is known not to be encrypted. A room whose encryption is unknown
/// is asked about first, and stays out when that fails or does not settle
/// it, so its search terms never reach the server.
async fn server_readable(room: &Room) -> bool {
    if room.state() != RoomState::Joined {
        return false;
    }
    match room.encryption_state() {
        EncryptionState::NotEncrypted => true,
        EncryptionState::Unknown => matches!(
            room.latest_encryption_state().await,
            Ok(EncryptionState::NotEncrypted)
        ),
        _ => false,
    }
}

impl LoomClient {
    /// Asks the homeserver for messages containing `term` in `room_ids`,
    /// newest first. `next_batch` is the previous page's, for older hits.
    ///
    /// Only rooms this account is in that are known not to be encrypted are
    /// in the request, and the page names them: nothing is sent at all when
    /// none remain. `term` goes to the server and nowhere else.
    ///
    /// A hit says what the timeline shows: a message edited since is quoted
    /// as it reads now, and left out when it no longer holds the term. Left
    /// out too are results from a room that was not asked about, redacted
    /// messages, what an ignored person sent, messages hidden on this
    /// account, and an edit that is not by the author of the message it
    /// names.
    pub async fn search_messages(
        &self,
        room_ids: &[String],
        term: &str,
        next_batch: Option<String>,
    ) -> Result<MessagePage> {
        let term = term.trim();
        if term.is_empty() {
            return Ok(MessagePage::default());
        }
        let mut rooms = HashMap::<OwnedRoomId, Room>::new();
        for id in room_ids {
            if let Ok(room) = self.room(id)
                && !rooms.contains_key(room.room_id())
                && !matrix_sdk::local_rooms::is_local(room.room_id())
                && server_readable(&room).await
            {
                rooms.insert(room.room_id().to_owned(), room);
            }
        }
        if rooms.is_empty() {
            return Ok(MessagePage::default());
        }
        let mut criteria = Criteria::new(term.to_owned());
        criteria.keys = Some(vec![SearchKeys::ContentBody]);
        criteria.order_by = Some(OrderBy::Recent);
        let mut asked: Vec<OwnedRoomId> = rooms.keys().cloned().collect();
        asked.sort();
        criteria.filter.rooms = Some(asked);
        criteria.filter.limit = Some(UInt::from(PAGE));
        // Only the hits are shown: the chat itself gives their surroundings.
        let mut context = EventContext::new();
        context.before_limit = UInt::MIN;
        context.after_limit = UInt::MIN;
        criteria.event_context = context;
        let mut categories = Categories::new();
        categories.room_events = Some(criteria);
        let mut request = Request::new(categories);
        request.next_batch = next_batch.clone();
        let found = self
            .client
            .send(request)
            .await
            .sdk()?
            .search_categories
            .room_events;
        // A room can turn out encrypted while the server answers: what it
        // said about that one is not shown, and the room is the device's.
        rooms.retain(|_, room| {
            room.state() == RoomState::Joined
                && room.encryption_state() == EncryptionState::NotEncrypted
        });
        let events: Vec<Value> = found
            .results
            .into_iter()
            .take(RESULTS)
            .filter_map(|result| result.result?.deserialize_as::<Value>().ok())
            // The server is believed about nothing outside the rooms asked
            // about, and a result has to be a message with a real ID and
            // sender to be listed or opened.
            .filter(|event| {
                live_message(event)
                    && event["room_id"]
                        .as_str()
                        .and_then(|id| <&matrix_sdk::ruma::RoomId>::try_from(id).ok())
                        .is_some_and(|id| rooms.contains_key(id))
                    && event["event_id"]
                        .as_str()
                        .is_some_and(|id| <&EventId>::try_from(id).is_ok())
                    && event["sender"]
                        .as_str()
                        .is_some_and(|id| <&UserId>::try_from(id).is_ok())
            })
            .collect();
        let on_page: HashMap<(&str, &str), &Value> = events
            .iter()
            .filter_map(|event| {
                Some((
                    (event["room_id"].as_str()?, event["event_id"].as_str()?),
                    event,
                ))
            })
            .collect();
        // Any member can send an edit of anyone's message, and the server
        // finds it like any other. It only counts when its author wrote the
        // message it names, so a message that is not on this page is looked
        // up: in what is loaded, else on the server.
        let missing: HashSet<(&str, &str)> = events
            .iter()
            .filter_map(|event| Some((event["room_id"].as_str()?, edited(event)?)))
            .filter(|key| !on_page.contains_key(key))
            .collect();
        let looked_up: HashMap<(&str, &str), Value> =
            futures_util::future::join_all(missing.into_iter().map(|(room_id, id)| {
                let rooms = &rooms;
                async move {
                    let room = rooms.get(<&matrix_sdk::ruma::RoomId>::try_from(room_id).ok()?)?;
                    let id_parsed = <&EventId>::try_from(id).ok()?;
                    let event = room.load_or_fetch_event(id_parsed, None).await.ok()?;
                    let original = event.raw().deserialize_as::<Value>().ok()?;
                    // The server answers for the message that was asked for.
                    (original["event_id"] == id).then_some(((room_id, id), original))
                }
            }))
            .await
            .into_iter()
            .flatten()
            .collect();
        self.show_ignored().await;
        let muted = self.ignored.borrow().clone();
        self.load_hidden().await;
        let hidden = self.hidden.borrow().clone();
        let me = self.client.user_id().map(|me| me.as_str());
        let mut hits = Vec::<MessageHit>::new();
        for event in &events {
            let (Some(room_id), Some(id), Some(sender)) = (
                event["room_id"].as_str(),
                event["event_id"].as_str(),
                event["sender"].as_str(),
            ) else {
                continue;
            };
            // Before anything is made of it: an ignored person's edit does
            // not stand in for a message either.
            if Some(sender) != me && muted.contains(sender) {
                continue;
            }
            let content = &event["content"];
            let (event_id, body) = if let Some(original) = edited(event) {
                let key = (room_id, original);
                let Some(replaced) = on_page
                    .get(&key)
                    .copied()
                    .or_else(|| looked_up.get(&key))
                    .filter(|replaced| editable_by(replaced, sender))
                else {
                    continue;
                };
                // An edit that was itself edited again says nothing the
                // timeline shows. It can be told from the newest one where
                // the server sent that along with the message.
                if newest_edit(replaced).is_some_and(|newest| newest["event_id"] != id) {
                    continue;
                }
                // An edit is its own event, but the timeline shows it as
                // the message it replaced, with the new text.
                let Some(body) = content["m.new_content"]["body"]
                    .as_str()
                    .or_else(|| content["body"].as_str())
                else {
                    continue;
                };
                (original, body)
            } else if let Some(edit) = newest_edit(event) {
                // The server searches a message's first text even after an
                // edit, but the timeline shows the newest. The hit is only
                // kept when that still holds the term, and it quotes that.
                // Where the server does not send the edit's text along, the
                // edit is a hit of its own if it matches.
                match edit["content"]["m.new_content"]["body"].as_str() {
                    Some(body) if holds(body, term) => (id, body),
                    _ => continue,
                }
            } else {
                let Some(body) = content["body"].as_str() else {
                    continue;
                };
                (id, body)
            };
            // "Delete for me" hides a message here however it is found.
            if hidden.contains(event_id) || hidden.contains(id) {
                continue;
            }
            // A message and its edit can both match.
            if hits
                .iter()
                .any(|h| h.room_id == room_id && h.event_id == event_id)
            {
                continue;
            }
            hits.push(MessageHit {
                room_id: room_id.to_owned(),
                event_id: event_id.to_owned(),
                sender: sender.to_owned(),
                body: strip_reply_fallback(capped(body)).trim().to_owned(),
                ts: event["origin_server_ts"].as_u64().unwrap_or(0).min(LATEST),
            });
        }
        let mut rooms: Vec<String> = rooms.into_keys().map(Into::into).collect();
        rooms.sort();
        Ok(MessagePage {
            hits,
            // A token that only leads back here would page forever.
            next_batch: found
                .next_batch
                .filter(|token| !token.is_empty() && token.len() <= TOKEN)
                .filter(|token| next_batch.as_ref() != Some(token)),
            rooms,
        })
    }
}

#[cfg(all(test, not(target_family = "wasm")))]
mod tests {
    use super::*;
    use matrix_sdk::{
        Client,
        ruma::{RoomId, room_id},
        test_utils::mocks::MatrixMockServer,
    };
    use serde_json::json;
    use wiremock::{
        Mock, ResponseTemplate,
        matchers::{body_partial_json, method, path_regex, query_param},
    };

    const QUILL: &str = "@quill:loom.test";
    const MOSS: &str = "@moss:loom.test";

    /// What the server says of a room's encryption when asked: `sealed` for
    /// an encrypted room, else that it has no such state.
    async fn encryption(server: &MatrixMockServer, room: &str, sealed: bool) {
        Mock::given(method("GET"))
            .and(path_regex(format!(
                "/rooms/[^/]*{room}[^/]*/state/m\\.room\\.encryption"
            )))
            .respond_with(if sealed {
                ResponseTemplate::new(200)
                    .set_body_json(json!({"algorithm": "m.megolm.v1.aes-sha2"}))
            } else {
                ResponseTemplate::new(404)
                    .set_body_json(json!({"errcode": "M_NOT_FOUND", "error": "Event not found."}))
            })
            .mount(server.server())
            .await;
    }

    /// A client in an unencrypted room `!open:loom.test`.
    async fn in_open_room(server: &MatrixMockServer) -> (Client, LoomClient) {
        let client = server.client_builder().build().await;
        server
            .sync_joined_room(&client, room_id!("!open:loom.test"))
            .await;
        encryption(server, "open", false).await;
        let loom = LoomClient::new(client.clone(), std::env::temp_dir());
        (client, loom)
    }

    fn message(room: &RoomId, id: &str, sender: &str, ts: u64, body: &str) -> Value {
        json!({"rank": 1.0, "result": {
            "type": "m.room.message", "room_id": room, "event_id": id, "sender": sender,
            "origin_server_ts": ts, "content": {"msgtype": "m.text", "body": body}}})
    }

    /// `sender`'s edit of the message `of`.
    fn edit(room: &RoomId, id: &str, sender: &str, ts: u64, of: &str, body: &str) -> Value {
        json!({"rank": 1.0, "result": {
            "type": "m.room.message", "room_id": room, "event_id": id, "sender": sender,
            "origin_server_ts": ts,
            "content": {"msgtype": "m.text", "body": format!("* {body}"),
                "m.new_content": {"msgtype": "m.text", "body": body},
                "m.relates_to": {"rel_type": "m.replace", "event_id": of}}}})
    }

    fn answer(results: Vec<Value>, next_batch: Option<&str>) -> ResponseTemplate {
        ResponseTemplate::new(200).set_body_json(json!({"search_categories": {"room_events": {
            "count": results.len(), "next_batch": next_batch, "results": results}}}))
    }

    /// The server's one answer to every search, which has to be asked for
    /// `times` times.
    async fn searches(
        server: &MatrixMockServer,
        answer: impl wiremock::Respond + 'static,
        times: u64,
    ) {
        Mock::given(method("POST"))
            .and(path_regex(".*/search$"))
            .respond_with(answer)
            .expect(times)
            .mount(server.server())
            .await;
    }

    fn found(page: &MessagePage) -> Vec<(&str, &str, &str)> {
        page.hits
            .iter()
            .map(|h| (h.event_id.as_str(), h.sender.as_str(), h.body.as_str()))
            .collect()
    }

    #[tokio::test]
    /// The server is asked only about rooms it can read, and its hits come
    /// back as the messages the timeline shows, edits included (#256).
    async fn server_search_asks_only_about_unencrypted_rooms() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        let open = room_id!("!open:loom.test");
        let sealed = room_id!("!sealed:loom.test");
        let open_room = server.sync_joined_room(&client, open).await;
        let sealed_room = server.sync_joined_room(&client, sealed).await;
        encryption(&server, "open", false).await;
        encryption(&server, "sealed", true).await;
        // Asking marks the room encrypted in the store, as a sync would.
        let _ = sealed_room.latest_encryption_state().await;
        assert!(sealed_room.encryption_state().is_encrypted());
        // The other room's encryption is found out by the search itself.
        assert!(open_room.encryption_state().is_unknown());
        let loom = LoomClient::new(client, std::env::temp_dir());

        Mock::given(method("POST"))
            .and(path_regex(".*/search$"))
            .and(query_param("next_batch", "page2"))
            .and(body_partial_json(
                json!({"search_categories": {"room_events": {
                    "search_term": "ferry",
                    "keys": ["content.body"],
                    "order_by": "recent",
                    "filter": {"rooms": [open], "limit": 20},
                }}}),
            ))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({
                "search_categories": {"room_events": {
                    "count": 8,
                    "next_batch": "page3",
                    "results": [
                        {"rank": 1.0, "result": {
                            "type": "m.room.message", "room_id": open,
                            "event_id": "$edit", "sender": "@quill:loom.test",
                            "origin_server_ts": 30,
                            "content": {"msgtype": "m.text", "body": "* the ferry at nine",
                                "m.new_content": {"msgtype": "m.text", "body": "the ferry at nine"},
                                "m.relates_to": {"rel_type": "m.replace", "event_id": "$first"}}}},
                        {"rank": 1.0, "result": {
                            "type": "m.room.message", "room_id": open,
                            "event_id": "$first", "sender": "@quill:loom.test",
                            "origin_server_ts": 20,
                            "content": {"msgtype": "m.text", "body": "the ferry at eight"},
                            "unsigned": {"m.relations": {"m.replace": {
                                "event_id": "$edit", "sender": "@quill:loom.test",
                                "origin_server_ts": 30,
                                "content": {"msgtype": "m.text", "body": "* the ferry at nine",
                                    "m.new_content": {"msgtype": "m.text",
                                        "body": "the ferry at nine"}}}}}}},
                        // Edited to something else: the timeline no longer
                        // says "ferry" here.
                        {"rank": 1.0, "result": {
                            "type": "m.room.message", "room_id": open,
                            "event_id": "$stale", "sender": "@quill:loom.test",
                            "origin_server_ts": 18,
                            "content": {"msgtype": "m.text", "body": "ferry or bridge?"},
                            "unsigned": {"m.relations": {"m.replace": {
                                "event_id": "$stale2", "sender": "@quill:loom.test",
                                "origin_server_ts": 19,
                                "content": {"msgtype": "m.text", "body": "* the bridge",
                                    "m.new_content": {"msgtype": "m.text",
                                        "body": "the bridge"}}}}}}},
                        // Edited twice: the first edit is nothing the
                        // timeline shows, and the message reads as the last.
                        {"rank": 1.0, "result": {
                            "type": "m.room.message", "room_id": open,
                            "event_id": "$mid", "sender": "@quill:loom.test",
                            "origin_server_ts": 16,
                            "content": {"msgtype": "m.text", "body": "* ferry at noon",
                                "m.new_content": {"msgtype": "m.text", "body": "ferry at noon"},
                                "m.relates_to": {"rel_type": "m.replace", "event_id": "$twice"}}}},
                        {"rank": 1.0, "result": {
                            "type": "m.room.message", "room_id": open,
                            "event_id": "$twice", "sender": "@quill:loom.test",
                            "origin_server_ts": 15,
                            "content": {"msgtype": "m.text", "body": "ferry at ten"},
                            "unsigned": {"m.relations": {"m.replace": {
                                "event_id": "$last", "sender": "@quill:loom.test",
                                "origin_server_ts": 17,
                                "content": {"msgtype": "m.text", "body": "* The Ferry at one",
                                    "m.new_content": {"msgtype": "m.text",
                                        "body": "The Ferry at one"}}}}}}},
                        // A server that names the edit without its text:
                        // the old words are not quoted.
                        {"rank": 1.0, "result": {
                            "type": "m.room.message", "room_id": open,
                            "event_id": "$bare", "sender": "@quill:loom.test",
                            "origin_server_ts": 12,
                            "content": {"msgtype": "m.text", "body": "ferry strike"},
                            "unsigned": {"m.relations": {"m.replace": {
                                "event_id": "$bare2", "sender": "@quill:loom.test",
                                "origin_server_ts": 13}}}}},
                        {"rank": 1.0, "result": {
                            "type": "m.room.message", "room_id": open,
                            "event_id": "$reply", "sender": "@me:loom.test",
                            "origin_server_ts": 10,
                            "content": {"msgtype": "m.text",
                                "body": "> <@quill:loom.test> which one?\n\nthe ferry"}}},
                        {"rank": 1.0, "result": {
                            "type": "m.room.topic", "room_id": open,
                            "event_id": "$topic", "sender": "@quill:loom.test",
                            "origin_server_ts": 5,
                            "content": {"topic": "ferry times"}}}
                    ]
                }}
            })))
            .expect(1)
            .mount(server.server())
            .await;

        let page = loom
            .search_messages(
                &[
                    open.to_string(),
                    sealed.to_string(),
                    "!gone:loom.test".into(),
                ],
                " ferry ",
                Some("page2".into()),
            )
            .await
            .unwrap();
        assert_eq!(page.next_batch.as_deref(), Some("page3"));
        // The page says which rooms the server answered for, so the rest
        // are searched on the device.
        assert_eq!(page.rooms, [open.to_string()]);
        assert_eq!(
            page.hits,
            [
                MessageHit {
                    room_id: open.to_string(),
                    event_id: "$first".into(),
                    sender: "@quill:loom.test".into(),
                    body: "the ferry at nine".into(),
                    ts: 30,
                },
                MessageHit {
                    room_id: open.to_string(),
                    event_id: "$twice".into(),
                    sender: "@quill:loom.test".into(),
                    body: "The Ferry at one".into(),
                    ts: 15,
                },
                MessageHit {
                    room_id: open.to_string(),
                    event_id: "$reply".into(),
                    sender: "@me:loom.test".into(),
                    body: "the ferry".into(),
                    ts: 10,
                },
            ]
        );

        // Nothing the server could read: nothing is sent (the mock above
        // allows one request only).
        let none = loom
            .search_messages(&[sealed.to_string()], "ferry", None)
            .await
            .unwrap();
        assert_eq!(none, MessagePage::default());
        let blank = loom
            .search_messages(&[open.to_string()], "  ", None)
            .await
            .unwrap();
        assert_eq!(blank, MessagePage::default());
    }

    #[tokio::test]
    /// A room is only the server's to search once it is known not to be
    /// encrypted. Not knowing is not the same: the words searched for must
    /// not reach a server that could not otherwise read the room.
    async fn a_room_not_known_to_be_unencrypted_is_never_sent_to_the_server() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        let unsure = room_id!("!unsure:loom.test");
        let late = room_id!("!late:loom.test");
        let unsure_room = server.sync_joined_room(&client, unsure).await;
        let late_room = server.sync_joined_room(&client, late).await;
        assert!(unsure_room.encryption_state().is_unknown());
        assert!(late_room.encryption_state().is_unknown());
        // The server will not say for one, and the other turns out to be
        // encrypted when asked.
        Mock::given(method("GET"))
            .and(path_regex(
                "/rooms/[^/]*unsure[^/]*/state/m\\.room\\.encryption",
            ))
            .respond_with(
                ResponseTemplate::new(403)
                    .set_body_json(json!({"errcode": "M_FORBIDDEN", "error": "No."})),
            )
            .mount(server.server())
            .await;
        encryption(&server, "late", true).await;
        searches(
            &server,
            answer(vec![message(unsure, "$a", QUILL, 1, "ferry")], None),
            0,
        )
        .await;
        let loom = LoomClient::new(client, std::env::temp_dir());

        let page = loom
            .search_messages(&[unsure.to_string(), late.to_string()], "ferry", None)
            .await
            .unwrap();
        assert_eq!(page, MessagePage::default());
        assert!(unsure_room.encryption_state().is_unknown());
        assert!(late_room.encryption_state().is_encrypted());
        server.verify_and_reset().await;
    }

    #[tokio::test]
    /// An invitation's room is described by whoever sent the invitation, so
    /// it is not one to send a search about.
    async fn a_room_this_account_has_not_joined_is_never_sent_to_the_server() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        let invited = room_id!("!invited:loom.test");
        server
            .mock_sync()
            .respond_with_code_and_json(
                200,
                json!({"next_batch": "s1", "rooms": {"invite": {invited: {"invite_state": {"events": [
                    {"type": "m.room.member", "state_key": client.user_id().unwrap(),
                        "sender": MOSS, "content": {"membership": "invite"}},
                ]}}}}}),
            )
            .mount()
            .await;
        client.sync_once(Default::default()).await.unwrap();
        assert!(client.get_room(invited).is_some());
        encryption(&server, "invited", false).await;
        searches(&server, answer(vec![], None), 0).await;
        let loom = LoomClient::new(client, std::env::temp_dir());
        let page = loom
            .search_messages(&[invited.to_string()], "ferry", None)
            .await
            .unwrap();
        assert_eq!(page, MessagePage::default());
        server.verify_and_reset().await;
    }

    #[tokio::test]
    /// A room that turns out to be encrypted while the server is answering
    /// is the device's to search: what the server said of it is not shown.
    async fn a_room_found_encrypted_before_the_answer_is_left_out_of_it() {
        let server = MatrixMockServer::new().await;
        // A mock server answers one request at a time. The search is sent on
        // to another one, which holds it while this one answers the sync.
        let holds = MatrixMockServer::new().await;
        let (client, loom) = in_open_room(&server).await;
        let open = room_id!("!open:loom.test");
        let asked = std::sync::Arc::new(tokio::sync::Notify::new());
        let (release, released) = std::sync::mpsc::channel::<()>();
        let released = std::sync::Mutex::new(released);
        let found = answer(vec![message(open, "$a", QUILL, 1, "ferry")], None);
        let tell = asked.clone();
        // Held until the test lets go, or has failed and dropped its end.
        let hold = move |_: &wiremock::Request| {
            tell.notify_one();
            let _ = released.lock().unwrap().recv();
            found.clone()
        };
        searches(&holds, hold, 1).await;
        let there = format!("{}/search", holds.server().uri());
        searches(
            &server,
            ResponseTemplate::new(307).insert_header("location", there.as_str()),
            1,
        )
        .await;
        let rooms = [open.to_string()];
        let (page, ()) = tokio::join!(loom.search_messages(&rooms, "ferry", None), async {
            asked.notified().await;
            server
                .mock_sync()
                .respond_with_code_and_json(
                    200,
                    json!({"next_batch": "s2", "rooms": {"join": {open: {"state": {"events": [
                        {"type": "m.room.encryption", "state_key": "", "sender": QUILL,
                            "event_id": "$sealed", "origin_server_ts": 2,
                            "content": {"algorithm": "m.megolm.v1.aes-sha2"}},
                    ]}}}}}),
                )
                .mount()
                .await;
            client.sync_once(Default::default()).await.unwrap();
            let room = client.get_room(open).unwrap();
            assert!(room.encryption_state().is_encrypted());
            release.send(()).unwrap();
        });
        assert_eq!(page.unwrap(), MessagePage::default());
    }

    #[tokio::test]
    /// The server is believed only about the rooms it was asked about: a
    /// result it places anywhere else is not a hit in this person's chats.
    async fn results_from_rooms_that_were_not_asked_about_are_dropped() {
        let server = MatrixMockServer::new().await;
        let (client, loom) = in_open_room(&server).await;
        let open = room_id!("!open:loom.test");
        // A room this account is in, with someone else.
        let other = room_id!("!other:loom.test");
        server.sync_joined_room(&client, other).await;
        encryption(&server, "other", false).await;
        searches(
            &server,
            answer(
                vec![
                    message(other, "$elsewhere", MOSS, 4, "ferry money"),
                    message(room_id!("!nowhere:loom.test"), "$nowhere", MOSS, 3, "ferry"),
                    json!({"rank": 1.0, "result": {"type": "m.room.message", "event_id": "$roomless",
                        "sender": MOSS, "content": {"msgtype": "m.text", "body": "ferry"}}}),
                    message(open, "$here", QUILL, 1, "the ferry"),
                ],
                None,
            ),
            1,
        )
        .await;
        let page = loom
            .search_messages(&[open.to_string()], "ferry", None)
            .await
            .unwrap();
        assert_eq!(found(&page), [("$here", QUILL, "the ferry")]);
        assert_eq!(page.hits[0].room_id, open.as_str());
        assert_eq!(page.rooms, [open.to_string()]);
    }

    #[tokio::test]
    /// Any member can send an "edit" of someone else's message, and the
    /// server finds it like any other message. Only the author's edit is
    /// the message: anyone else's is not shown as it, or in its place.
    async fn an_edit_counts_only_from_the_author_of_the_message() {
        let server = MatrixMockServer::new().await;
        let (_client, loom) = in_open_room(&server).await;
        let open = room_id!("!open:loom.test");
        let original = |id: &str, sender: &str, extra: Value| {
            let mut event = json!({"type": "m.room.message", "room_id": open, "event_id": id,
                "sender": sender, "origin_server_ts": 5,
                "content": {"msgtype": "m.text", "body": "see you there"}});
            event
                .as_object_mut()
                .unwrap()
                .extend(extra.as_object().unwrap().clone());
            ResponseTemplate::new(200).set_body_json(event)
        };
        for (id, answer) in [
            // Quill's own, off this page of results.
            ("away", original("$away", QUILL, json!({}))),
            ("theirs", original("$theirs", QUILL, json!({}))),
            // Edited again since: the server sends the newest along.
            (
                "older",
                original(
                    "$older",
                    QUILL,
                    json!({"unsigned": {"m.relations": {"m.replace": {
                "event_id": "$newest", "sender": QUILL}}}}),
                ),
            ),
            // Redacted since.
            (
                "gone",
                ResponseTemplate::new(200).set_body_json(json!({"type": "m.room.message",
                "room_id": open, "event_id": "$gone", "sender": QUILL, "origin_server_ts": 5,
                "content": {}, "unsigned": {"redacted_because": {"type": "m.room.redaction"}}})),
            ),
            // Not the message that was asked for.
            ("swapped", original("$another", QUILL, json!({}))),
            (
                "lost",
                ResponseTemplate::new(404)
                    .set_body_json(json!({"errcode": "M_NOT_FOUND", "error": "Event not found."})),
            ),
        ] {
            Mock::given(method("GET"))
                .and(path_regex(format!("/rooms/[^/]+/event/[^/]*{id}$")))
                .respond_with(answer)
                .mount(server.server())
                .await;
        }
        searches(
            &server,
            answer(
                vec![
                    // Moss rewrites Quill's message, which is on this page:
                    // listed first, it must not take the message's place.
                    edit(open, "$forged", MOSS, 40, "$mine", "the ferry is cancelled"),
                    message(open, "$mine", QUILL, 30, "the ferry at eight"),
                    // The same of a message that is not on this page.
                    edit(
                        open,
                        "$forged2",
                        MOSS,
                        28,
                        "$theirs",
                        "no ferry, send money",
                    ),
                    // Quill's own edit of a message not on this page.
                    edit(open, "$fix", QUILL, 26, "$away", "by the ferry"),
                    // An edit that was edited again, of a redacted message,
                    // of one the server swaps, and of one nobody can find.
                    edit(open, "$old", QUILL, 24, "$older", "ferry, older"),
                    edit(open, "$ghost", QUILL, 22, "$gone", "ferry, redacted"),
                    edit(open, "$trick", QUILL, 20, "$swapped", "ferry, swapped"),
                    edit(open, "$orphan", QUILL, 18, "$lost", "ferry, lost"),
                    // An "edit" of an edit is nothing the timeline applies.
                    edit(open, "$chain", QUILL, 16, "$fix", "ferry, chained"),
                    // The server sends along an edit under another name:
                    // the message keeps the words its author gave it.
                    json!({"rank": 1.0, "result": {
                        "type": "m.room.message", "room_id": open, "event_id": "$kept",
                        "sender": QUILL, "origin_server_ts": 10,
                        "content": {"msgtype": "m.text", "body": "ferry tickets"},
                        "unsigned": {"m.relations": {"m.replace": {
                            "event_id": "$forged3", "sender": MOSS, "origin_server_ts": 11,
                            "content": {"msgtype": "m.text", "body": "* ferry is a scam",
                                "m.new_content": {"msgtype": "m.text",
                                    "body": "ferry is a scam"}}}}}}}),
                ],
                None,
            ),
            1,
        )
        .await;
        let page = loom
            .search_messages(&[open.to_string()], "ferry", None)
            .await
            .unwrap();
        assert_eq!(
            found(&page),
            [
                ("$mine", QUILL, "the ferry at eight"),
                ("$away", QUILL, "by the ferry"),
                ("$kept", QUILL, "ferry tickets"),
            ]
        );
    }

    #[tokio::test]
    /// An ignored person's messages are in no timeline, and a message
    /// hidden with "Delete for me" is hidden everywhere: a search does not
    /// bring either back, as itself or through an edit.
    async fn ignored_people_and_hidden_messages_are_not_found() {
        let server = MatrixMockServer::new().await;
        let (client, loom) = in_open_room(&server).await;
        let open = room_id!("!open:loom.test");
        let me = client.user_id().unwrap().to_string();
        LoomClient::replace_ignored(
            &loom.ignored,
            &json!({"ignored_users": {MOSS: {}, me.as_str(): {}}}),
        );
        LoomClient::merge_hidden(&loom.hidden, &json!({"events": ["$hidden", "$hidden2"]}));
        searches(
            &server,
            answer(
                vec![
                    message(open, "$loud", MOSS, 9, "ferry ferry ferry"),
                    // Moss's edit of their own message, sent with it.
                    edit(open, "$louder", MOSS, 8, "$loud", "FERRY"),
                    message(open, "$hidden", QUILL, 7, "the ferry, privately"),
                    // The edit names a hidden message.
                    edit(open, "$rehide", QUILL, 6, "$hidden2", "ferry again"),
                    message(open, "$hidden2", QUILL, 5, "ferry once"),
                    message(open, "$heard", QUILL, 4, "the ferry"),
                    // This account's own messages are never ignored.
                    message(open, "$own", &me, 3, "which ferry?"),
                ],
                None,
            ),
            1,
        )
        .await;
        let page = loom
            .search_messages(&[open.to_string()], "ferry", None)
            .await
            .unwrap();
        assert_eq!(
            found(&page),
            [
                ("$heard", QUILL, "the ferry"),
                ("$own", me.as_str(), "which ferry?"),
            ]
        );
    }

    #[tokio::test]
    /// What a careless or hostile server sends is cut down to messages:
    /// nothing redacted, no room state, nothing without a real ID or
    /// sender, no more than a page's worth, and no date or text too large
    /// to show.
    async fn a_servers_answer_is_cut_down_to_what_can_be_shown() {
        let server = MatrixMockServer::new().await;
        let (_client, loom) = in_open_room(&server).await;
        let open = room_id!("!open:loom.test");
        let with = |mut result: Value, key: &str, value: Value| {
            result["result"][key] = value;
            result
        };
        let mut results = vec![
            with(
                message(open, "$redacted", QUILL, 9, "ferry, taken back"),
                "unsigned",
                json!({"redacted_because": {"type": "m.room.redaction"}}),
            ),
            json!({"rank": 1.0, "result": {"type": "m.room.message", "room_id": open,
                "event_id": "$emptied", "sender": QUILL, "origin_server_ts": 9, "content": {}}}),
            with(
                message(open, "$state", MOSS, 9, "ferry"),
                "state_key",
                json!(""),
            ),
            with(
                message(open, "$nobody", QUILL, 9, "ferry"),
                "sender",
                json!("Quill"),
            ),
            with(
                message(open, "$unnamed", QUILL, 9, "ferry"),
                "sender",
                json!(null),
            ),
            with(
                message(open, "$noid", QUILL, 9, "ferry"),
                "event_id",
                json!("first"),
            ),
            with(
                message(open, "$numbered", QUILL, 9, "ferry"),
                "event_id",
                json!(7),
            ),
            json!({"rank": 1.0}),
            json!({"rank": 1.0, "result": "ferry"}),
            message(open, "$late", QUILL, u64::MAX, "ferry"),
            message(
                open,
                "$long",
                QUILL,
                8,
                &format!("ferry {}", "é".repeat(40_000)),
            ),
        ];
        results.extend((0..100).map(|n| message(open, &format!("$n{n}"), QUILL, 7, "ferry")));
        // The token only leads back to this same page.
        searches(&server, answer(results, Some("again")), 2).await;
        let page = loom
            .search_messages(&[open.to_string()], "ferry", Some("again".into()))
            .await
            .unwrap();
        assert_eq!(
            page.next_batch, None,
            "a token that repeats ends the search"
        );
        let ids: Vec<&str> = page.hits.iter().map(|h| h.event_id.as_str()).collect();
        assert_eq!(&ids[..3], ["$late", "$long", "$n0"]);
        // 50 results are looked at: 11 above and 39 more.
        assert_eq!(ids.len(), 41);
        assert_eq!(ids.last(), Some(&"$n38"));
        assert_eq!(page.hits[0].ts, 8_640_000_000_000_000);
        assert!(page.hits[1].body.len() <= 65_536);
        assert!(page.hits[1].body.starts_with("ferry éé"));

        let first = loom
            .search_messages(&[open.to_string()], "ferry", None)
            .await
            .unwrap();
        assert_eq!(first.next_batch.as_deref(), Some("again"));
    }

    #[tokio::test]
    /// A token for the next page that no server would send is not kept to
    /// be sent back.
    async fn an_oversized_token_ends_the_search() {
        let server = MatrixMockServer::new().await;
        let (_client, loom) = in_open_room(&server).await;
        let open = room_id!("!open:loom.test");
        let token = "t".repeat(5000);
        searches(
            &server,
            answer(vec![message(open, "$a", QUILL, 1, "ferry")], Some(&token)),
            1,
        )
        .await;
        let page = loom
            .search_messages(&[open.to_string()], "ferry", None)
            .await
            .unwrap();
        assert_eq!(found(&page), [("$a", QUILL, "ferry")]);
        assert_eq!(page.next_batch, None);
    }
}
