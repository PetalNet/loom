//! A room's pinned messages (#247): the messages `m.room.pinned_events`
//! names, for the banner at the top of the conversation, and pinning or
//! unpinning one.
//!
//! The list is room state, which anyone with the power to send it writes.
//! Nothing in it is followed out of the room: each ID is asked for in this
//! room only, the SDK loads no more than its newest 128, and what the banner
//! is given is one cleaned line per message.
use crate::{LoomClient, SdkResult, SubscriptionStop, is_state, preview_text, profile_name};
use anyhow::{Context, Result, ensure};
use futures_util::StreamExt;
use matrix_sdk::ruma::{EventId, events::StateEventType};
use matrix_sdk_common::{SendOutsideWasm, SyncOutsideWasm};
use matrix_sdk_ui::timeline::{
    MsgLikeKind, RoomExt, TimelineFocus, TimelineItem, TimelineItemContent,
};
use std::sync::Arc;

/// The longest line the banner is given for a message, in characters.
const LINE_LIMIT: usize = 160;

/// The longest sender name the banner is given, in characters.
const NAME_LIMIT: usize = 60;

/// One pinned message, as the banner shows it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PinnedMessage {
    pub event_id: String,
    pub sender: String,
    /// The sender's name in the room, cleaned like `body`.
    pub sender_name: Option<String>,
    pub is_own: bool,
    /// What the message says, or "Photo" and the like, as one cleaned line.
    pub body: String,
    pub ts: u64,
}

/// A room's pinned messages, oldest message first, and whether this
/// account's power level lets it change them.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct RoomPins {
    pub messages: Vec<PinnedMessage>,
    pub can_pin: bool,
}

/// Text from someone else as one line that is safe to draw: no control
/// characters, none of the characters that reorder or hide the text around
/// them, white space closed up, and at most `limit` characters.
pub fn clean_line(raw: &str, limit: usize) -> String {
    let kept: String = raw
        .chars()
        .filter(|c| c.is_whitespace() || !(c.is_control() || crate::room_details::reorders(*c)))
        .collect();
    let mut out = kept.split_whitespace().collect::<Vec<_>>().join(" ");
    if out.chars().count() > limit {
        out = out.chars().take(limit).collect();
        out.truncate(out.trim_end().len());
        out.push('\u{2026}');
    }
    out
}

/// The banner's row for a pinned timeline item, or None for what is not a
/// message someone can read: a room change, a deleted message, or one this
/// account hid or whose sender it ignores.
fn pinned(
    item: &Arc<TimelineItem>,
    hidden: &std::collections::HashSet<String>,
    ignored: &std::collections::BTreeSet<String>,
) -> Option<PinnedMessage> {
    let ev = item.as_event()?;
    let event_id = ev.event_id()?.to_string();
    let content = ev.content();
    if is_state(content)
        || matches!(content, TimelineItemContent::MsgLike(m) if matches!(m.kind, MsgLikeKind::Redacted))
    {
        return None;
    }
    let sender = ev.sender().to_string();
    if hidden.contains(&event_id) || (!ev.is_own() && ignored.contains(&sender)) {
        return None;
    }
    Some(PinnedMessage {
        event_id,
        sender_name: profile_name(ev.sender_profile())
            .map(|n| clean_line(&n, NAME_LIMIT))
            .filter(|n| !n.is_empty()),
        sender,
        is_own: ev.is_own(),
        body: clean_line(&preview_text(content), LINE_LIMIT),
        ts: ev.timestamp().0.into(),
    })
}

/// Whether this account may send `m.room.pinned_events` here. A room it is
/// not in, or whose power levels could not be read, allows nothing.
async fn can_pin(room: &matrix_sdk::Room) -> bool {
    room.state() == matrix_sdk::RoomState::Joined
        && room.power_levels().await.is_ok_and(|levels| {
            levels.user_can_send_state(room.own_user_id(), StateEventType::RoomPinnedEvents)
        })
}

impl LoomClient {
    /// Calls `on_pins` with the room's pinned messages now and whenever they
    /// change (one is pinned, unpinned, edited or deleted, or this
    /// account's power to pin changes), until it returns false or `stop` is
    /// cancelled.
    pub async fn subscribe_pins_until(
        &self,
        room_id: &str,
        stop: SubscriptionStop,
        on_pins: impl Fn(RoomPins) -> bool + SendOutsideWasm + SyncOutsideWasm + 'static,
    ) -> Result<()> {
        let room = self.room(room_id)?;
        let tl = room
            .timeline_builder()
            .with_focus(TimelineFocus::PinnedEvents)
            .build()
            .await
            .sdk()?;
        let (mut items, stream) = tl.subscribe().await;
        self.load_hidden().await;
        let mut hidden_changes = self.hidden.subscribe();
        let hidden = self.hidden.clone();
        self.show_ignored().await;
        let mut ignored_changes = self.ignored.subscribe();
        let ignored = self.ignored.clone();
        // Power levels are room state: a change to them is a change to the
        // room's info.
        let mut info = room.subscribe_info();
        self.spawn_subscription(stop, async move {
            let _tl = tl;
            futures_util::pin_mut!(stream);
            let mut sent = None;
            loop {
                let pins = RoomPins {
                    messages: items
                        .iter()
                        .filter_map(|i| pinned(i, &hidden.borrow(), &ignored.borrow()))
                        .collect(),
                    can_pin: can_pin(&room).await,
                };
                if sent.as_ref() != Some(&pins) {
                    if !on_pins(pins.clone()) {
                        return;
                    }
                    sent = Some(pins);
                }
                tokio::select! {
                    diffs = stream.next() => {
                        let Some(diffs) = diffs else { return };
                        for d in diffs {
                            d.apply(&mut items);
                        }
                    }
                    changed = info.next() => if changed.is_none() { return },
                    result = hidden_changes.changed() => if result.is_err() { return },
                    result = ignored_changes.changed() => if result.is_err() { return },
                }
            }
        });
        Ok(())
    }

    /// Pins a message of this room for everyone in it, or unpins it, by
    /// sending the room's list with it added or taken out.
    pub async fn set_pinned(&self, room_id: &str, event_id: &str, on: bool) -> Result<()> {
        let room = self.room(room_id)?;
        let event = EventId::parse(event_id).ok().context("Not a message")?;
        ensure!(
            room.state() == matrix_sdk::RoomState::Joined,
            "You are not in this chat"
        );
        if on {
            room.pin_event(&event).await.sdk()?;
        } else {
            room.unpin_event(&event).await.sdk()?;
        }
        Ok(())
    }
}

#[cfg(test)]
mod line_tests {
    use super::clean_line;

    #[test]
    fn a_pinned_line_is_one_line_that_cannot_reorder_or_hide_text() {
        assert_eq!(
            clean_line("  Trail map\n\n\tis in   the shed ", 160),
            "Trail map is in the shed"
        );
        // A right-to-left override would draw "txt.exe" as "exe.txt".
        assert_eq!(
            clean_line("notes\u{202e}txt.exe\u{202c}\u{0}\u{200b}", 160),
            "notestxt.exe"
        );
        assert_eq!(clean_line(" \n ", 160), "");
    }

    #[test]
    fn a_long_pinned_line_is_cut() {
        let cut = clean_line(&"word ".repeat(100), 20);
        assert_eq!(cut, "word word word word\u{2026}");
    }
}

#[cfg(all(test, not(target_family = "wasm")))]
mod tests {
    use super::{PinnedMessage, RoomPins};
    use crate::room_details::tests::{ROOM, joined, sync};
    use serde_json::{Value, json};
    use wiremock::{
        Mock, Request, ResponseTemplate,
        matchers::{body_json, method, path_regex},
    };

    fn levels(me: &str, mine: i64) -> Value {
        json!({"type": "m.room.power_levels", "state_key": "",
            "content": {"users": {"@noor:loom.test": 100, me: mine},
                "state_default": 50}})
    }

    fn pins(ids: &[&str]) -> Value {
        json!({"type": "m.room.pinned_events", "state_key": "",
            "content": {"pinned": ids}})
    }

    fn message(id: &str, sender: &str, ts: u64, content: Value) -> Value {
        json!({"type": "m.room.message", "event_id": id, "sender": sender,
            "room_id": ROOM, "origin_server_ts": ts, "content": content})
    }

    /// Serves `/event/{id}` for these events and no relations for any.
    async fn serve(server: &wiremock::MockServer, events: Vec<Value>) {
        Mock::given(method("GET"))
            .and(path_regex(r".*/rooms/.*/relations/.*"))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({"chunk": []})))
            .mount(server)
            .await;
        Mock::given(method("GET"))
            .and(path_regex(r".*/rooms/.*/event/.*"))
            .respond_with(move |req: &Request| {
                let path = req.url.path().replace("%24", "$");
                // Only this room's events are ever asked for.
                assert!(path.contains("walks"), "{path}");
                match events
                    .iter()
                    .find(|e| path.ends_with(e["event_id"].as_str().unwrap()))
                {
                    Some(e) => ResponseTemplate::new(200).set_body_json(e),
                    None => ResponseTemplate::new(404).set_body_json(
                        json!({"errcode": "M_NOT_FOUND", "error": "Event not found"}),
                    ),
                }
            })
            .mount(server)
            .await;
    }

    /// The next thing the subscription reports that `done` accepts.
    async fn next(
        rx: &mut tokio::sync::mpsc::UnboundedReceiver<RoomPins>,
        done: impl Fn(&RoomPins) -> bool,
    ) -> RoomPins {
        tokio::time::timeout(std::time::Duration::from_secs(10), async {
            loop {
                let pins = rx.recv().await.expect("subscription ended");
                if done(&pins) {
                    return pins;
                }
            }
        })
        .await
        .expect("no such pins reported")
    }

    #[tokio::test]
    async fn pins_are_the_rooms_pinned_messages_as_clean_lines_and_follow_changes() {
        let (server, client, loom) = joined(vec![]).await;
        let me = client.user_id().unwrap().to_string();
        serve(
            server.server(),
            vec![
                message(
                    "$map",
                    "@noor:loom.test",
                    2000,
                    json!({"msgtype": "m.text",
                        "body": "Trail map\u{202e}\n\nis in the shed"}),
                ),
                message(
                    "$photo",
                    "@theo:loom.test",
                    1000,
                    json!({"msgtype": "m.image", "body": "IMG_0042.jpg",
                        "url": "mxc://loom.test/gate"}),
                ),
            ],
        )
        .await;
        let state = |id: &str, ts: u64, event: Value| {
            let mut event = event;
            event["event_id"] = json!(id);
            event["origin_server_ts"] = json!(ts);
            event["sender"] = json!("@noor:loom.test");
            event
        };
        sync(
            &server,
            &client,
            json!({"join": {ROOM: {"timeline": {"events": [
                state("$levels", 300, levels(&me, 0)),
            ]}}}}),
        )
        .await;
        let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
        loom.subscribe_pins_until(ROOM, Default::default(), move |pins| tx.send(pins).is_ok())
            .await
            .unwrap();
        // Nothing pinned, and an ordinary member may not pin here.
        assert_eq!(next(&mut rx, |_| true).await, RoomPins::default());

        // "$gone" names nothing the server has: it is left out.
        sync(
            &server,
            &client,
            json!({"join": {ROOM: {"timeline": {"events": [
                state("$pins1", 3000, pins(&["$map", "$gone", "$photo"])),
                state("$levels2", 3001, levels(&me, 50)),
            ]}}}}),
        )
        .await;
        let got = next(&mut rx, |p| p.messages.len() == 2 && p.can_pin).await;
        assert_eq!(
            got.messages,
            vec![
                PinnedMessage {
                    event_id: "$photo".into(),
                    sender: "@theo:loom.test".into(),
                    sender_name: None,
                    is_own: false,
                    body: "Photo".into(),
                    ts: 1000,
                },
                PinnedMessage {
                    event_id: "$map".into(),
                    sender: "@noor:loom.test".into(),
                    sender_name: None,
                    is_own: false,
                    body: "Trail map is in the shed".into(),
                    ts: 2000,
                },
            ]
        );

        // Unpinned from another client: the banner's list follows.
        sync(
            &server,
            &client,
            json!({"join": {ROOM: {"timeline": {"events": [
                state("$pins2", 4000, pins(&["$photo"])),
            ]}}}}),
        )
        .await;
        let got = next(&mut rx, |p| p.messages.len() == 1).await;
        assert_eq!(got.messages[0].event_id, "$photo");

        // "Delete for me" takes a message out of the banner too.
        loom.hidden.send_modify(|h| {
            h.insert("$photo".into());
        });
        next(&mut rx, |p| p.messages.is_empty()).await;
    }

    #[tokio::test]
    async fn pinning_sends_the_list_with_the_message_added_and_unpinning_without_it() {
        let (server, _client, loom) = joined(vec![pins(&["$map"])]).await;
        let put = |body: Value, id: &str| {
            Mock::given(method("PUT"))
                .and(path_regex(r".*/rooms/.*/state/m\.room\.pinned_events/.*"))
                .and(body_json(body))
                .respond_with(ResponseTemplate::new(200).set_body_json(json!({"event_id": id})))
                .expect(1)
        };
        put(json!({"pinned": ["$map", "$photo"]}), "$p1")
            .mount(server.server())
            .await;
        put(json!({"pinned": []}), "$p2")
            .mount(server.server())
            .await;
        assert!(loom.set_pinned(ROOM, "not an event", true).await.is_err());
        assert!(
            loom.set_pinned("!nowhere:loom.test", "$map", true)
                .await
                .is_err()
        );
        loom.set_pinned(ROOM, "$photo", true).await.unwrap();
        loom.set_pinned(ROOM, "$map", false).await.unwrap();
        // Already pinned, or not pinned: nothing to send.
        loom.set_pinned(ROOM, "$map", true).await.unwrap();
        loom.set_pinned(ROOM, "$photo", false).await.unwrap();
    }
}
