//! Message search on the homeserver (`POST /search`, #256).
//!
//! A server can only search what it can read, so this only ever asks about
//! rooms that are not encrypted: an encrypted room's events are ciphertext
//! to it. Those are searched on the device, by the UI, from what is loaded.
use crate::{LoomClient, SdkResult, strip_reply_fallback};
use anyhow::Result;
use matrix_sdk::ruma::{
    OwnedRoomId, UInt,
    api::client::search::search_events::v3::{
        Categories, Criteria, EventContext, OrderBy, Request, SearchKeys,
    },
};
use serde_json::Value;
use std::collections::HashMap;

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
}

/// The newest edit of a message, which the server sends along with the
/// message it replaced.
fn newest_edit(event: &Value) -> Option<&Value> {
    let edit = &event["unsigned"]["m.relations"]["m.replace"];
    edit.is_object().then_some(edit)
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

/// One search result as a hit for `term`, or None for what is not a
/// readable message or no longer says what was found.
fn hit(event: &Value, term: &str) -> Option<MessageHit> {
    if event["type"] != "m.room.message" {
        return None;
    }
    let content = &event["content"];
    let (event_id, body) = if let Some(original) = edited(event) {
        // An edit is its own event, but the timeline shows it as the
        // message it replaced, with the new text.
        (
            original,
            content["m.new_content"]["body"]
                .as_str()
                .or_else(|| content["body"].as_str())?,
        )
    } else if let Some(edit) = newest_edit(event) {
        // The server searches a message's first text even after an edit,
        // but the timeline shows the newest. The hit is only kept when that
        // still holds the term, and it quotes that. Where the server does
        // not send the edit's text along, the edit is a hit of its own if
        // it matches.
        let body = edit["content"]["m.new_content"]["body"].as_str()?;
        if !holds(body, term) {
            return None;
        }
        (event["event_id"].as_str()?, body)
    } else {
        (event["event_id"].as_str()?, content["body"].as_str()?)
    };
    Some(MessageHit {
        room_id: event["room_id"].as_str()?.to_owned(),
        event_id: event_id.to_owned(),
        sender: event["sender"].as_str()?.to_owned(),
        body: strip_reply_fallback(body).trim().to_owned(),
        ts: event["origin_server_ts"].as_u64().unwrap_or(0),
    })
}

impl LoomClient {
    /// Asks the homeserver for messages containing `term` in `room_ids`,
    /// newest first. `next_batch` is the previous page's, for older hits.
    ///
    /// Encrypted rooms, and rooms this account is not in, are left out of
    /// the request: nothing is sent at all when none remain.
    ///
    /// A hit says what the timeline shows: a message edited since is quoted
    /// as it reads now, and left out when it no longer holds the term.
    pub async fn search_messages(
        &self,
        room_ids: &[String],
        term: &str,
        next_batch: Option<String>,
    ) -> Result<MessagePage> {
        let term = term.trim();
        let rooms: Vec<OwnedRoomId> = room_ids
            .iter()
            .filter_map(|id| self.room(id).ok())
            .filter(|room| !room.encryption_state().is_encrypted())
            .map(|room| room.room_id().to_owned())
            .collect();
        if term.is_empty() || rooms.is_empty() {
            return Ok(MessagePage::default());
        }
        let mut criteria = Criteria::new(term.to_owned());
        criteria.keys = Some(vec![SearchKeys::ContentBody]);
        criteria.order_by = Some(OrderBy::Recent);
        criteria.filter.rooms = Some(rooms);
        // Only the hits are shown: the chat itself gives their surroundings.
        let mut context = EventContext::new();
        context.before_limit = UInt::MIN;
        context.after_limit = UInt::MIN;
        criteria.event_context = context;
        let mut categories = Categories::new();
        categories.room_events = Some(criteria);
        let mut request = Request::new(categories);
        request.next_batch = next_batch;
        let found = self
            .client
            .send(request)
            .await
            .sdk()?
            .search_categories
            .room_events;
        let events: Vec<Value> = found
            .results
            .into_iter()
            .filter_map(|result| result.result?.deserialize_as::<Value>().ok())
            .collect();
        // An edit that was itself edited again says nothing the timeline
        // shows. It can be told from the newest one where the message the
        // two replaced is on this page too.
        let newest: HashMap<&str, &str> = events
            .iter()
            .filter_map(|event| {
                Some((
                    event["event_id"].as_str()?,
                    newest_edit(event)?["event_id"].as_str()?,
                ))
            })
            .collect();
        let mut hits = Vec::<MessageHit>::new();
        for event in &events {
            if let Some(original) = edited(event)
                && let Some(newest) = newest.get(original)
                && event["event_id"] != *newest
            {
                continue;
            }
            let Some(hit) = hit(event, term) else {
                continue;
            };
            // A message and its edit can both match.
            if !hits.iter().any(|h| h.event_id == hit.event_id) {
                hits.push(hit);
            }
        }
        Ok(MessagePage {
            hits,
            next_batch: found.next_batch,
        })
    }
}

#[cfg(all(test, not(target_family = "wasm")))]
mod tests {
    use super::*;
    use matrix_sdk::{ruma::room_id, test_utils::mocks::MatrixMockServer};
    use serde_json::json;
    use wiremock::{
        Mock, ResponseTemplate,
        matchers::{body_partial_json, method, path_regex, query_param},
    };

    #[tokio::test]
    /// The server is asked only about rooms it can read, and its hits come
    /// back as the messages the timeline shows, edits included (#256).
    async fn server_search_asks_only_about_unencrypted_rooms() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        let open = room_id!("!open:loom.test");
        let sealed = room_id!("!sealed:loom.test");
        server.sync_joined_room(&client, open).await;
        let sealed_room = server.sync_joined_room(&client, sealed).await;
        server
            .mock_room_state_encryption()
            .encrypted()
            .mount()
            .await;
        // Asking marks the room encrypted in the store, as a sync would.
        let _ = sealed_room.latest_encryption_state().await;
        assert!(sealed_room.encryption_state().is_encrypted());
        let loom = LoomClient::new(client, std::env::temp_dir());

        Mock::given(method("POST"))
            .and(path_regex(".*/search$"))
            .and(query_param("next_batch", "page2"))
            .and(body_partial_json(
                json!({"search_categories": {"room_events": {
                    "search_term": "ferry",
                    "keys": ["content.body"],
                    "order_by": "recent",
                    "filter": {"rooms": [open]},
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
}
