//! A room's pinned messages (#247): the messages `m.room.pinned_events`
//! names, for the banner at the top of the conversation, and pinning or
//! unpinning one.
//!
//! The list is room state, which anyone with the power to send it writes.
//! Nothing in it is followed out of the room: each ID is asked for in this
//! room only, no more than the newest [`MAX_PINS`] are given, and what the
//! banner is given is one cleaned line per message. Pinning and unpinning
//! read this account's power and the server's current list again when
//! asked, so neither rests on what a page showed.
use crate::{
    LoomClient, SdkResult, SubscriptionStop, is_state, preview_text,
    room_details::{drawable, shows},
    sender_name,
};
use anyhow::{Context, Result, ensure};
use futures_util::StreamExt;
use matrix_sdk::ruma::{
    EventId, OwnedEventId, UserId,
    api::client::state::get_state_event_for_key,
    events::{StateEventType, room::pinned_events::RoomPinnedEventsEventContent},
};
use matrix_sdk_common::{SendOutsideWasm, SyncOutsideWasm};
use matrix_sdk_ui::timeline::{
    MsgLikeKind, RoomExt, TimelineFocus, TimelineItem, TimelineItemContent,
};
use std::sync::Arc;

/// The longest line the banner is given for a message, in characters.
const LINE_LIMIT: usize = 160;

/// The longest text given for a message to be read in full, in characters.
const TEXT_LIMIT: usize = 4000;

/// The longest name of a person that is given out, in characters. The app's
/// `plainName` cuts at the same length.
const NAME_LIMIT: usize = 60;

/// The most pinned messages the banner is given, and the most Loom will
/// leave a room with: a list is room state anyone allowed may grow.
const MAX_PINS: usize = 100;

/// One pinned message, as the banner shows it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PinnedMessage {
    pub event_id: String,
    pub sender: String,
    /// The sender's name in the room, cleaned like `body`, or their ID's
    /// localpart without one. None while their profile is not known.
    pub sender_name: Option<String>,
    pub is_own: bool,
    /// What the message says, or "Photo" and the like, as one cleaned line.
    pub body: String,
    /// All of what a text message says, cleaned, with its line breaks: for
    /// reading one that is too far back to scroll to. None for anything
    /// that is not text or could not be decrypted.
    pub text: Option<String>,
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
/// them, white space and what is drawn like it closed up, and at most
/// `limit` characters. Empty when there would be nothing to see.
///
/// What shows nothing is taken out and leaves no gap: many real names carry
/// a direction mark or a soft hyphen, and a gap would show them broken in
/// two. Nobody gains by it, since the name without the mark could as well
/// have been typed. The app's `plainName` does the same, and
/// `shown_text.json` holds the two to it.
pub fn clean_line(raw: &str, limit: usize) -> String {
    let kept: String = drawable(raw)
        .filter(|c| c.is_whitespace() || !c.is_control())
        .collect();
    let mut out = kept
        .split_whitespace()
        .filter(|word| word.chars().any(shows))
        .collect::<Vec<_>>()
        .join(" ");
    if out.chars().count() > limit {
        out = out.chars().take(limit).collect();
        out.truncate(out.trim_end().len());
        out.push('\u{2026}');
    }
    out
}

/// The name someone gave themselves, or a network or community was given, as
/// one that is safe to draw beside this app's own words: [`clean_line`], at
/// most [`NAME_LIMIT`] characters. None when there is nothing to see in it,
/// which is no name. Every name from someone else leaves the core this way.
pub(crate) fn clean_name(raw: &str) -> Option<String> {
    Some(clean_line(raw, NAME_LIMIT)).filter(|n| !n.is_empty())
}

/// The name `user` goes by where it is shown beside their Matrix ID, or in
/// saying whose identity was verified: [`clean_name`], and None for one
/// that reads as an ID other than their own.
pub(crate) fn name_beside_id(raw: &str, user: &UserId) -> Option<String> {
    // All of it is read, not only what is left once it is cut.
    let whole = clean_line(raw, usize::MAX);
    clean_name(raw).filter(|_| !poses(&whole, user))
}

/// Whether `name` holds what reads as a Matrix ID that is not `user`'s own:
/// an at sign with a colon somewhere after it, in any of the forms either is
/// drawn in. Where they stand and what is between them does not matter, so
/// no unseen character can hide one. Their own is let through only when all
/// of it shows plainly: otherwise it is for [`shown_id`] to spell out.
fn poses(name: &str, user: &UserId) -> bool {
    if name == user.as_str() && shown_id(name) == name {
        return false;
    }
    name.find(['@', '\u{fe6b}', '\u{ff20}']).is_some_and(|at| {
        name[at..].contains([
            ':', '\u{2d0}', '\u{589}', '\u{5c3}', '\u{2236}', '\u{a789}', '\u{fe13}', '\u{fe55}',
            '\u{ff1a}',
        ])
    })
}

/// A Matrix ID, where it is shown for want of a name. An old one may hold
/// almost any character, so whatever is not visible ASCII is spelled out as
/// `\u{202e}`, and so is the backslash: two IDs that differ never look the
/// same. Never cut, for the same reason.
pub fn shown_id(id: &str) -> String {
    let mut out = String::with_capacity(id.len());
    for c in id.chars() {
        if c.is_ascii_graphic() && c != '\\' {
            out.push(c);
        } else {
            out.extend(c.escape_unicode());
        }
    }
    out
}

/// The part of a user's ID before its server, shown as [`shown_id`] does.
pub(crate) fn shown_localpart(user: &str) -> String {
    let user = user.strip_prefix('@').unwrap_or(user);
    shown_id(user.split(':').next().unwrap_or(user))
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
        sender_name: sender_name(ev.sender_profile(), ev.sender()),
        sender,
        is_own: ev.is_own(),
        body: match content {
            // Never the ciphertext or why it could not be read.
            TimelineItemContent::MsgLike(m)
                if matches!(m.kind, MsgLikeKind::UnableToDecrypt(_)) =>
            {
                "Encrypted message".into()
            }
            _ => clean_line(&preview_text(content), LINE_LIMIT),
        },
        text: matches!(
            crate::content_text(content).0.as_str(),
            "text" | "notice" | "emote"
        )
        .then(|| crate::room_details::clean_text(&preview_text(content), TEXT_LIMIT))
        .flatten(),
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
            .event_filter(crate::timeline_event_filter)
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
                let mut messages: Vec<_> = items
                    .iter()
                    .filter_map(|i| pinned(i, &hidden.borrow(), &ignored.borrow()))
                    .collect();
                if messages.len() > MAX_PINS {
                    messages.drain(..messages.len() - MAX_PINS);
                }
                // A poll is named by what it asks now, as in the chat.
                for ev in items.iter().filter_map(|i| i.as_event()) {
                    if crate::is_poll(ev.content())
                        && let Some(id) = ev.event_id()
                        && let Some(m) = messages.iter_mut().find(|m| m.event_id == id.as_str())
                        && let Some(now) = crate::poll_preview_now(&room, id).await
                    {
                        m.body = clean_line(&now, LINE_LIMIT);
                    }
                }
                let pins = RoomPins {
                    messages,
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
    ///
    /// Asked again here, whatever the menu showed: that this account may
    /// send the list, that a message to pin is one of this room's, and what
    /// the list is on the server now, so a pin someone else just added is
    /// kept. Matrix has no "only if unchanged" for state, so a change that
    /// lands between that read and this write can still be overwritten.
    pub async fn set_pinned(&self, room_id: &str, event_id: &str, on: bool) -> Result<()> {
        let room = self.room(room_id)?;
        let event = EventId::parse(event_id).ok().context("Not a message")?;
        ensure!(
            room.state() == matrix_sdk::RoomState::Joined,
            "You are not in this chat"
        );
        ensure!(
            can_pin(&room).await,
            "You can't change this chat's pinned messages"
        );
        let mut list = self.server_pins(&room).await?;
        let at = list.iter().position(|id| *id == event);
        match (on, at) {
            // Already as asked: nothing to send.
            (true, Some(_)) | (false, None) => return Ok(()),
            (false, Some(at)) => {
                list.remove(at);
            }
            (true, None) => {
                ensure!(
                    list.len() < MAX_PINS,
                    "This chat has too many pinned messages"
                );
                // Asked for in this room: an ID from anywhere else is not
                // found, and is not pinned.
                room.event(&event, None)
                    .await
                    .ok()
                    .context("That message is not in this chat")?;
                list.push(event);
            }
        }
        room.send_state_event(RoomPinnedEventsEventContent::new(list))
            .await
            .sdk()?;
        Ok(())
    }

    /// The room's pinned list as its server has it now; empty when it has
    /// none. Entries that are not event IDs are dropped.
    async fn server_pins(&self, room: &matrix_sdk::Room) -> Result<Vec<OwnedEventId>> {
        let request = get_state_event_for_key::v3::Request::new(
            room.room_id().to_owned(),
            StateEventType::RoomPinnedEvents,
            String::new(),
        );
        let content = match self.client.send(request).await {
            Ok(response) => response
                .into_content()
                .deserialize_as_unchecked::<serde_json::Value>()
                .unwrap_or_default(),
            Err(e)
                if e.as_client_api_error()
                    .is_some_and(|e| e.status_code.as_u16() == 404) =>
            {
                serde_json::Value::Null
            }
            Err(e) => return Err::<Vec<OwnedEventId>, _>(e).sdk(),
        };
        let mut list = Vec::new();
        for id in content["pinned"].as_array().into_iter().flatten() {
            if let Some(id) = id.as_str().and_then(|id| EventId::parse(id).ok())
                && !list.contains(&id)
            {
                list.push(id);
            }
        }
        Ok(list)
    }
}

#[cfg(test)]
mod line_tests {
    use super::{clean_line, clean_name, name_beside_id, shown_id, shown_localpart};

    /// The app's `untrusted_text_test.dart` reads the same table.
    #[test]
    fn names_and_ids_are_shown_as_the_table_shared_with_the_app_says() {
        let table: serde_json::Value =
            serde_json::from_str(include_str!("shown_text.json")).unwrap();
        let pairs = |key: &str| {
            let rows = table[key].as_array().unwrap().iter();
            rows.map(|r| (r[0].as_str().unwrap(), r[1].as_str().unwrap()))
                .collect::<Vec<_>>()
        };
        for (raw, shown) in pairs("names") {
            assert_eq!(clean_name(raw).unwrap_or_default(), shown, "{raw:?}");
            // The app cleans what the core already has.
            assert_eq!(clean_name(shown).unwrap_or_default(), shown, "{raw:?}");
        }
        for (raw, shown) in pairs("ids") {
            assert_eq!(shown_id(raw), shown, "{raw:?}");
        }
        // Every character there is, by what becomes of it. The planes left
        // out have none, or private ones.
        let mut found = [("gone", vec![]), ("gap", vec![]), ("unseen", vec![])];
        for c in ('\0'..='\u{3ffff}').chain('\u{e0000}'..='\u{e0fff}') {
            let between = clean_line(&format!("a{c}b"), 9);
            let kind = match between.as_str() {
                "ab" => 0,
                "a b" => 1,
                _ if clean_line(&c.to_string(), 9).is_empty() => 2,
                _ => continue,
            };
            let ranges: &mut Vec<[u32; 2]> = &mut found[kind].1;
            match ranges.last_mut() {
                Some(last) if last[1] + 1 == c as u32 => last[1] = c as u32,
                _ => ranges.push([c as u32; 2]),
            }
        }
        for (key, ranges) in found {
            let ranges: Vec<_> = ranges
                .iter()
                .map(|[a, b]| serde_json::json!([format!("{a:X}"), format!("{b:X}")]))
                .collect();
            assert_eq!(
                serde_json::json!(ranges),
                table["characters"][key],
                "{key}: {}",
                serde_json::json!(ranges)
            );
        }
    }

    #[test]
    fn a_name_beside_an_id_never_reads_as_another_id() {
        let tomas = matrix_sdk::ruma::user_id!("@tomas:loom.test");
        for name in [
            "@ines:loom.test",
            "\u{200d}@ines:loom.test",
            "@\u{34f}ines\u{fe0f}:loom.test",
            "\u{ff20}ines\u{ff1a}loom.test",
            "\u{fe6b}ines\u{2236}loom.test",
            "Ines (@ines:loom.test)",
            "@tomas:loom.test @ines:loom.test",
            "@tomas:loom.test.evil",
            // Its colon is past where a name is cut.
            &format!("@ines{}:loom.test", "s".repeat(80)),
        ] {
            assert_eq!(name_beside_id(name, tomas), None, "{name:?}");
        }
        for name in [
            "Tomas",
            "@tomas",
            "Re: Tomas",
            "tomas@work",
            "@tomas:loom.test",
        ] {
            assert_eq!(name_beside_id(name, tomas).as_deref(), Some(name));
        }
    }

    #[test]
    fn an_own_id_that_does_not_show_plainly_is_no_name() {
        // A Cyrillic letter, and a joiner, which shows nothing.
        for id in ["@tom\u{430}s:loom.test", "@tom\u{200d}as:loom.test"] {
            let user = <&matrix_sdk::ruma::UserId>::try_from(id).unwrap();
            assert_eq!(name_beside_id(id, user), None, "{id:?}");
        }
    }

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
    fn a_line_that_draws_nothing_is_empty() {
        for blank in [
            // Letters and symbols with nothing to see in them.
            "\u{3164}",
            "\u{ffa0}\u{115f}\u{1160}",
            "\u{2800} \u{2800}",
            // Marks that only act on what is beside them.
            "\u{200d}",
            "\u{200c}\u{fe0f}",
            "\u{ad}\u{34f}\u{180e}",
            "\u{2060}\u{206f}\u{feff}",
            // Not marks at all, but Unicode says to draw nothing for them:
            // a shorthand control, and code points set aside for more.
            "\u{1bca0}",
            "\u{fff0}",
            "\u{e0002}",
            "\u{e01f0}",
            "\u{2065}",
            // Tags with no flag to spell.
            "\u{e0068}\u{e0069}",
        ] {
            assert_eq!(clean_line(blank, 160), "", "{blank:?}");
        }
        // Drawn as a gap, so it is one, and gaps close up.
        assert_eq!(
            clean_line("\u{3164}Ava\u{3164} \u{200d} Quill", 160),
            "Ava Quill"
        );
        assert_eq!(clean_line("No\u{ad}or\u{e0041}", 160), "Noor");
    }

    #[test]
    fn a_line_keeps_the_marks_its_words_and_emoji_are_written_with() {
        for kept in [
            "\u{645}\u{6cc}\u{200c}\u{62e}\u{648}\u{627}\u{647}\u{645}",
            "\u{1f468}\u{200d}\u{1f467}",
            "\u{2764}\u{fe0f}",
            // The flag of Scotland, spelled in tags.
            "\u{1f3f4}\u{e0067}\u{e0062}\u{e0073}\u{e0063}\u{e0074}\u{e007f}",
            // Family, with a skin tone; a rainbow flag; a country's flag; a
            // keycap.
            "\u{1f469}\u{1f3fd}\u{200d}\u{1f467}\u{1f3fd}",
            "\u{1f3f3}\u{fe0f}\u{200d}\u{1f308}",
            "\u{1f1ee}\u{1f1f8}",
            "1\u{fe0f}\u{20e3}",
            // Devanagari with a joiner, Bengali and Malayalam with their
            // own, Sinhala with the joiner its conjuncts need.
            "\u{915}\u{94d}\u{200d}\u{937}",
            "\u{9b0}\u{200d}\u{9cd}\u{9af}",
            "\u{d28}\u{d4d}\u{200c}\u{d28}",
            "\u{0dc1}\u{0dca}\u{200d}\u{0dbb}\u{0dd3}",
            // Arabic's end of verse sign: a format character that shows.
            "\u{6dd}\u{661}",
            // Mongolian with a variation selector.
            "\u{1820}\u{180b}\u{1821}",
            "\u{845b}\u{e0100}",
            "\u{d55c}\u{ae00}",
        ] {
            assert_eq!(clean_line(kept, 160), kept, "{kept:?}");
        }
    }

    #[test]
    fn an_id_is_shown_with_nothing_hidden_and_never_as_another() {
        assert_eq!(shown_id("@noor_1:loom.test"), "@noor_1:loom.test");
        assert_eq!(shown_localpart("@noor_1:loom.test"), "noor_1");
        let ids = [
            "@noor:loom.test",
            "@noor\u{200b}:loom.test",
            "@no\u{202e}or:loom.test",
            r"@no\u{202e}or:loom.test",
            r"@no\u{5c}u{202e}or:loom.test",
            "@no\u{43e}r:loom.test",
            "@noor\u{3164}:loom.test",
            "@noor :loom.test",
            "@noor\n:loom.test",
            "@noor\u{1bca0}:loom.test",
        ];
        let shown: std::collections::HashSet<_> = ids.iter().map(|id| shown_id(id)).collect();
        assert_eq!(shown.len(), ids.len(), "{shown:?}");
        assert!(
            shown
                .iter()
                .all(|id| id.chars().all(|c| c.is_ascii_graphic()))
        );
        let long = format!("@{}:loom.test", "a".repeat(240));
        assert_eq!(shown_id(&long), long);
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
        matchers::{method, path_regex},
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
        // Someone here without a name, under an ID that hides something;
        // Theo is not known here.
        let wren = "@wr\u{200b}en:loom.test";
        let (server, client, loom) = joined(vec![json!({"type": "m.room.member",
            "state_key": wren, "sender": wren, "content": {"membership": "join"}})])
        .await;
        let me = client.user_id().unwrap().to_string();
        serve(
            server.server(),
            vec![
                message(
                    "$map",
                    wren,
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
                    text: None,
                    ts: 1000,
                },
                PinnedMessage {
                    event_id: "$map".into(),
                    sender: wren.into(),
                    sender_name: Some(r"wr\u{200b}en".into()),
                    is_own: false,
                    body: "Trail map is in the shed".into(),
                    text: Some("Trail map\n\nis in the shed".into()),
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

    /// #237: a member's end makes the SDK pass over the creator's later
    /// edits. A pinned poll reads as the poll does in the chat all the same.
    #[tokio::test]
    async fn a_pinned_poll_is_named_by_what_it_asks_now() {
        pinned_poll(|event| event).await;
        pinned_poll(crate::polls::as_stable).await;
    }

    /// With the poll's events as `types` has them.
    async fn pinned_poll(types: fn(Value) -> Value) {
        let (server, client, loom) = joined(vec![]).await;
        let poll = |kind: &str, id: &str, sender: &str, ts: u64, content: Value| {
            types(
                json!({"type": format!("org.matrix.msc3381.poll.{kind}"), "event_id": id,
                "sender": sender, "room_id": ROOM, "origin_server_ts": ts, "content": content}),
            )
        };
        let asks = |question: &str| {
            json!({"org.matrix.msc1767.text": question, "org.matrix.msc3381.poll.start": {
                "question": {"org.matrix.msc1767.text": question}, "max_selections": 1,
                "answers": [{"id": "a", "org.matrix.msc1767.text": "Soup"}]}})
        };
        let start = poll("start", "$poll", "@noor:loom.test", 1000, asks("Lunch?"));
        serve(server.server(), vec![start.clone()]).await;
        let mut edit = asks("Supper?");
        edit["m.new_content"] = asks("Supper?");
        edit["m.relates_to"] = json!({"rel_type": "m.replace", "event_id": "$poll"});
        let end = json!({"org.matrix.msc1767.text": "over", "org.matrix.msc3381.poll.end": {},
            "m.relates_to": {"rel_type": "m.reference", "event_id": "$poll"}});
        let mut list = pins(&["$poll"]);
        list["event_id"] = json!("$pins");
        list["origin_server_ts"] = json!(4000);
        list["sender"] = json!("@noor:loom.test");
        // The room's events are kept from the first look at them.
        loom.newest_event(ROOM).await.unwrap();
        sync(
            &server,
            &client,
            json!({"join": {ROOM: {"timeline": {"events": [
                start,
                poll("end", "$end", "@theo:loom.test", 2000, end),
                poll("start", "$edit", "@noor:loom.test", 3000, edit),
                list,
            ]}}}}),
        )
        .await;
        let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
        loom.subscribe_pins_until(ROOM, Default::default(), move |pins| tx.send(pins).is_ok())
            .await
            .unwrap();
        let got = next(&mut rx, |p| !p.messages.is_empty()).await;
        assert_eq!(got.messages[0].body, "Poll: Supper?");
    }

    /// Serves the room's pinned list as `list` holds it, as the server's
    /// own copy, which may be ahead of what this device has synced.
    async fn serve_list(
        server: &wiremock::MockServer,
        list: std::sync::Arc<std::sync::Mutex<Value>>,
    ) {
        Mock::given(method("GET"))
            .and(path_regex(r".*/rooms/.*/state/m\.room\.pinned_events/?$"))
            .respond_with(move |_: &Request| match &*list.lock().unwrap() {
                Value::Null => ResponseTemplate::new(404)
                    .set_body_json(json!({"errcode": "M_NOT_FOUND", "error": "Not set"})),
                content => ResponseTemplate::new(200).set_body_json(content),
            })
            .mount(server)
            .await;
    }

    /// Every list this client sends for the room.
    async fn sent_lists(
        server: &wiremock::MockServer,
    ) -> std::sync::Arc<std::sync::Mutex<Vec<Value>>> {
        let sent = std::sync::Arc::new(std::sync::Mutex::new(Vec::<Value>::new()));
        let seen = sent.clone();
        Mock::given(method("PUT"))
            .and(path_regex(r".*/rooms/.*/state/m\.room\.pinned_events/.*"))
            .respond_with(move |req: &Request| {
                seen.lock().unwrap().push(req.body_json().unwrap());
                ResponseTemplate::new(200).set_body_json(json!({"event_id": "$sent"}))
            })
            .mount(server)
            .await;
        sent
    }

    async fn my_id() -> String {
        let server = matrix_sdk::test_utils::mocks::MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        client.user_id().unwrap().to_string()
    }

    #[tokio::test]
    async fn pinning_sends_the_list_with_the_message_added_and_unpinning_without_it() {
        let me = my_id().await;
        let (server, _client, loom) = joined(vec![levels(&me, 50), pins(&["$map"])]).await;
        let text = |id: &str| {
            message(
                id,
                "@noor:loom.test",
                1,
                json!({"msgtype": "m.text", "body": "hi"}),
            )
        };
        serve(server.server(), vec![text("$photo"), text("$map")]).await;
        let list = std::sync::Arc::new(std::sync::Mutex::new(json!({"pinned": ["$map"]})));
        serve_list(server.server(), list.clone()).await;
        let sent = sent_lists(server.server()).await;
        assert!(loom.set_pinned(ROOM, "not an event", true).await.is_err());
        assert!(
            loom.set_pinned("!nowhere:loom.test", "$map", true)
                .await
                .is_err()
        );
        loom.set_pinned(ROOM, "$photo", true).await.unwrap();
        *list.lock().unwrap() = json!({"pinned": ["$map", "$photo"]});
        loom.set_pinned(ROOM, "$map", false).await.unwrap();
        *list.lock().unwrap() = json!({"pinned": ["$photo"]});
        // Already pinned, or not pinned: nothing to send.
        loom.set_pinned(ROOM, "$photo", true).await.unwrap();
        loom.set_pinned(ROOM, "$map", false).await.unwrap();
        // A message that is not this room's is not pinned.
        assert!(loom.set_pinned(ROOM, "$elsewhere", true).await.is_err());
        assert_eq!(
            *sent.lock().unwrap(),
            [
                json!({"pinned": ["$map", "$photo"]}),
                json!({"pinned": ["$photo"]})
            ]
        );
    }

    /// This device still has the list as it last synced it. Someone pinned
    /// another message since; pinning here must not take theirs down.
    #[tokio::test]
    async fn a_pin_someone_else_just_added_is_kept() {
        let me = my_id().await;
        let (server, _client, loom) = joined(vec![levels(&me, 50), pins(&["$map"])]).await;
        serve(
            server.server(),
            vec![message(
                "$photo",
                "@noor:loom.test",
                1,
                json!({"msgtype": "m.text", "body": "hi"}),
            )],
        )
        .await;
        // Entries that are not event IDs are not sent on.
        let list = std::sync::Arc::new(std::sync::Mutex::new(
            json!({"pinned": ["$map", "$rules", 7, "not an id", "$rules"]}),
        ));
        serve_list(server.server(), list.clone()).await;
        let sent = sent_lists(server.server()).await;
        loom.set_pinned(ROOM, "$photo", true).await.unwrap();
        *list.lock().unwrap() = json!({"pinned": ["$rules", "$photo"]});
        // Unpinned by someone else meanwhile: unpinning it again sends
        // nothing, and takes nothing else down.
        loom.set_pinned(ROOM, "$map", false).await.unwrap();
        // The server has no list at all.
        *list.lock().unwrap() = Value::Null;
        loom.set_pinned(ROOM, "$photo", true).await.unwrap();
        assert_eq!(
            *sent.lock().unwrap(),
            [
                json!({"pinned": ["$map", "$rules", "$photo"]}),
                json!({"pinned": ["$photo"]})
            ]
        );
    }

    /// The menu lists Pin only with the power to; the core reads the power
    /// levels again, and a full list takes no more.
    #[tokio::test]
    async fn pinning_is_refused_without_the_power_and_past_the_most_a_room_holds() {
        let me = my_id().await;
        let (server, _client, loom) = joined(vec![levels(&me, 0), pins(&["$map"])]).await;
        serve_list(
            server.server(),
            std::sync::Arc::new(std::sync::Mutex::new(json!({"pinned": ["$map"]}))),
        )
        .await;
        let sent = sent_lists(server.server()).await;
        assert!(loom.set_pinned(ROOM, "$photo", true).await.is_err());
        assert!(loom.set_pinned(ROOM, "$map", false).await.is_err());

        let (server2, _client, loom) = joined(vec![levels(&me, 50)]).await;
        let full: Vec<String> = (0..super::MAX_PINS).map(|i| format!("$pin{i}")).collect();
        serve_list(
            server2.server(),
            std::sync::Arc::new(std::sync::Mutex::new(json!({"pinned": full}))),
        )
        .await;
        let sent2 = sent_lists(server2.server()).await;
        assert!(loom.set_pinned(ROOM, "$photo", true).await.is_err());
        // Taking one down still works.
        loom.set_pinned(ROOM, "$pin0", false).await.unwrap();
        assert!(sent.lock().unwrap().is_empty());
        assert_eq!(sent2.lock().unwrap().len(), 1);
    }

    /// What the banner must not show: a deleted message, one from someone
    /// this account ignores, and the inside of one it cannot decrypt.
    #[tokio::test]
    async fn deleted_ignored_and_undecryptable_pins_say_nothing_they_should_not() {
        let (server, client, loom) = joined(vec![]).await;
        serve(
            server.server(),
            vec![
                json!({"type": "m.room.message", "event_id": "$deleted",
                    "sender": "@noor:loom.test", "room_id": ROOM, "origin_server_ts": 1000,
                    "content": {},
                    "unsigned": {"redacted_because": {"type": "m.room.redaction",
                        "event_id": "$why", "sender": "@noor:loom.test",
                        "origin_server_ts": 1001, "redacts": "$deleted", "content": {}}}}),
                message(
                    "$rude",
                    "@mallory:loom.test",
                    2000,
                    json!({"msgtype": "m.text", "body": "made-up insult"}),
                ),
                json!({"type": "m.room.encrypted", "event_id": "$sealed",
                    "sender": "@theo:loom.test", "room_id": ROOM, "origin_server_ts": 3000,
                    "content": {"algorithm": "m.megolm.v1.aes-sha2",
                        "ciphertext": "AwgAEnACgAkLmt6qF84IK++J7UDH2Za1YVchHyprqTqsg",
                        "device_id": "MADEUPDEV", "sender_key": "made-up-sender-key",
                        "session_id": "made-up-session"}}),
                message(
                    "$fine",
                    "@theo:loom.test",
                    4000,
                    json!({"msgtype": "m.text", "body": "Gate code is on the board"}),
                ),
            ],
        )
        .await;
        let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
        loom.subscribe_pins_until(ROOM, Default::default(), move |pins| tx.send(pins).is_ok())
            .await
            .unwrap();
        crate::LoomClient::replace_ignored(
            &loom.ignored,
            &json!({"ignored_users": {"@mallory:loom.test": {}}}),
        );
        let mut list = pins(&["$deleted", "$rude", "$sealed", "$fine"]);
        list["event_id"] = json!("$pins");
        list["origin_server_ts"] = json!(5000);
        list["sender"] = json!("@noor:loom.test");
        sync(
            &server,
            &client,
            json!({"join": {ROOM: {"timeline": {"events": [list]}}}}),
        )
        .await;
        let got = next(&mut rx, |p| {
            p.messages.iter().any(|m| m.event_id == "$fine")
        })
        .await;
        // Let any straggler arrive before judging what is absent.
        tokio::time::sleep(std::time::Duration::from_millis(300)).await;
        let got = rx.try_recv().unwrap_or(got);
        let shown: Vec<_> = got
            .messages
            .iter()
            .map(|m| (m.event_id.as_str(), m.body.as_str(), m.text.as_deref()))
            .collect();
        assert_eq!(
            shown,
            [
                ("$sealed", "Encrypted message", None),
                (
                    "$fine",
                    "Gate code is on the board",
                    Some("Gate code is on the board")
                ),
            ]
        );
    }
}
