//! Calls as timeline lines (#254): who started one, whether it was voice or
//! video, and how it went where the room's events say so.
//!
//! A legacy call is an `m.call.invite` followed by `m.call.answer`,
//! `m.call.reject` and `m.call.hangup` events with the same `call_id`. Only
//! the invite is a timeline item; the others are read from the room's event
//! cache. A MatrixRTC call is an `m.rtc.notification` whose intent, declines
//! and running state the SDK keeps on the item. Loom draws these lines only:
//! it does not place or answer calls (#448).

use std::borrow::Cow;
use std::collections::HashMap;

use matrix_sdk::deserialized_responses::TimelineEvent;
use serde::Deserialize;
use serde_json::Value;

/// What a call carries, as far as its events say.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Media {
    Voice,
    Video,
    /// The event names no media (a MatrixRTC ring without an intent).
    Unknown,
}

impl Media {
    /// A legacy invite is a video call when its SDP offer has a video
    /// section; an offer without one is voice.
    pub fn of_invite(content: &Value) -> Self {
        match content["offer"]["sdp"].as_str() {
            Some(sdp) if sdp.lines().any(|l| l.trim_start().starts_with("m=video")) => Self::Video,
            Some(_) => Self::Voice,
            None => Self::Unknown,
        }
    }

    /// The MatrixRTC intent: "audio" or "video".
    pub fn of_intent(intent: Option<&str>) -> Self {
        match intent {
            Some("audio") => Self::Voice,
            Some("video") => Self::Video,
            _ => Self::Unknown,
        }
    }

    /// The timeline entry kind: "call_voice", "call_video" or "call".
    pub fn kind(self) -> &'static str {
        match self {
            Self::Voice => "call_voice",
            Self::Video => "call_video",
            Self::Unknown => "call",
        }
    }

    /// "voice call", "video call" or "call".
    fn noun(self) -> &'static str {
        match self {
            Self::Voice => "voice call",
            Self::Video => "video call",
            Self::Unknown => "call",
        }
    }

    /// "Voice call", "Video call" or "Call": the room list preview.
    pub fn title(self) -> &'static str {
        match self {
            Self::Voice => "Voice call",
            Self::Video => "Video call",
            Self::Unknown => "Call",
        }
    }
}

/// How a call went.
#[derive(Clone, Debug, PartialEq)]
pub enum Outcome {
    /// Nothing after the ring is known.
    Started,
    /// People are in it now (MatrixRTC).
    Ongoing,
    /// Answered and hung up, that many seconds later.
    Ended(u64),
    /// The caller gave up, or the ring ran out, before anyone answered.
    Unanswered,
    /// Someone the call rang turned it down; true when it was this account.
    Declined { by_me: bool },
}

/// The timeline line for a call. `who` is the caller's name; `own` is true
/// when this account placed the call.
pub fn line(media: Media, outcome: &Outcome, own: bool, who: &str) -> String {
    let noun = media.noun();
    let title = media.title();
    match outcome {
        Outcome::Started if own => format!("You started a {noun}"),
        Outcome::Started => format!("{who} started a {noun}"),
        Outcome::Ongoing => format!("{title} in progress"),
        Outcome::Ended(seconds) => format!("{title} ended · {}", duration(*seconds)),
        Outcome::Unanswered if own => format!("Unanswered {noun}"),
        Outcome::Unanswered => format!("Missed {noun}"),
        Outcome::Declined { by_me: true } => format!("You declined a {noun}"),
        Outcome::Declined { by_me: false } => format!("{title} declined"),
    }
}

/// "42 sec", "4 min 12 sec" or "1 hr 5 min".
fn duration(seconds: u64) -> String {
    let (h, m, s) = (seconds / 3600, seconds % 3600 / 60, seconds % 60);
    match (h, m, s) {
        (0, 0, s) => format!("{s} sec"),
        (0, m, 0) => format!("{m} min"),
        (0, m, s) => format!("{m} min {s} sec"),
        (h, 0, _) => format!("{h} hr"),
        (h, m, _) => format!("{h} hr {m} min"),
    }
}

#[derive(Default)]
struct Legacy {
    /// When the call was answered.
    answered: Option<u64>,
    /// Who ended or rejected it, and when.
    ended: Option<(String, u64)>,
}

#[derive(Deserialize)]
struct CallEvent<'a> {
    #[serde(borrow)]
    sender: Cow<'a, str>,
    origin_server_ts: u64,
    #[serde(borrow)]
    content: CallContent<'a>,
}

#[derive(Deserialize)]
struct CallContent<'a> {
    #[serde(borrow)]
    call_id: Cow<'a, str>,
}

/// What followed each legacy call invite in one room, by `call_id`.
#[derive(Default)]
pub struct Calls(HashMap<String, Legacy>);

impl Calls {
    /// `events` oldest first, as the room's event cache holds them.
    pub fn new(events: &[TimelineEvent]) -> Self {
        let mut calls = Self::default();
        for ev in events {
            let Some(kind) = ev.raw().get_field::<&str>("type").ok().flatten() else {
                continue;
            };
            if !matches!(kind, "m.call.answer" | "m.call.reject" | "m.call.hangup") {
                continue;
            }
            let Ok(parsed) = serde_json::from_str::<CallEvent<'_>>(ev.raw().json().get()) else {
                continue;
            };
            let call = calls
                .0
                .entry(parsed.content.call_id.into_owned())
                .or_default();
            if kind == "m.call.answer" {
                call.answered.get_or_insert(parsed.origin_server_ts);
            } else if call.ended.is_none() {
                call.ended = Some((parsed.sender.into_owned(), parsed.origin_server_ts));
            }
        }
        calls
    }

    /// How the call of this `m.call.invite` (the whole event) went. `me` is
    /// this account.
    pub fn outcome(&self, invite: &Value, me: &str) -> Outcome {
        let caller = invite["sender"].as_str().unwrap_or_default();
        let Some(call) = invite["content"]["call_id"]
            .as_str()
            .and_then(|id| self.0.get(id))
        else {
            return Outcome::Started;
        };
        match (&call.answered, &call.ended) {
            (Some(from), Some((_, to))) => Outcome::Ended(to.saturating_sub(*from) / 1000),
            (Some(_), None) => Outcome::Started,
            (None, Some((by, _))) if by == caller => Outcome::Unanswered,
            (None, Some((by, _))) => Outcome::Declined { by_me: by == me },
            (None, None) => Outcome::Started,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use matrix_sdk::ruma::serde::Raw;
    use serde_json::json;

    const ME: &str = "@me:x";
    const NOOR: &str = "@noor:x";

    fn ev(v: Value) -> TimelineEvent {
        TimelineEvent::from_plaintext(Raw::from_json(serde_json::value::to_raw_value(&v).unwrap()))
    }

    fn invite(sender: &str, sdp: &str) -> Value {
        json!({"type": "m.call.invite", "sender": sender, "event_id": "$invite", "origin_server_ts": 1_000,
            "content": {"call_id": "c1", "version": "1", "lifetime": 60_000, "offer": {"type": "offer", "sdp": sdp}}})
    }

    fn step(kind: &str, sender: &str, ts: u64) -> TimelineEvent {
        ev(
            json!({"type": kind, "sender": sender, "event_id": format!("${kind}{ts}"), "origin_server_ts": ts,
            "content": {"call_id": "c1", "version": "1"}}),
        )
    }

    const VOICE: &str = "v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n";
    const VIDEO: &str =
        "v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\n";

    #[test]
    fn an_invite_is_video_only_when_its_offer_has_a_video_section() {
        assert_eq!(
            Media::of_invite(&invite(NOOR, VOICE)["content"]),
            Media::Voice
        );
        assert_eq!(
            Media::of_invite(&invite(NOOR, VIDEO)["content"]),
            Media::Video
        );
        // "a=...m=video" inside another line is not a media section.
        let tricky = "v=0\r\nm=audio 9 RTP 111\r\na=note:m=video\r\n";
        assert_eq!(
            Media::of_invite(&invite(NOOR, tricky)["content"]),
            Media::Voice
        );
        assert_eq!(Media::of_invite(&json!({})), Media::Unknown);
    }

    #[test]
    fn rtc_intent_names_the_media() {
        assert_eq!(Media::of_intent(Some("audio")), Media::Voice);
        assert_eq!(Media::of_intent(Some("video")), Media::Video);
        assert_eq!(Media::of_intent(None), Media::Unknown);
        assert_eq!(
            [
                Media::Voice.kind(),
                Media::Video.kind(),
                Media::Unknown.kind()
            ],
            ["call_voice", "call_video", "call"]
        );
    }

    #[test]
    fn a_call_with_nothing_after_it_only_started() {
        let calls = Calls::new(&[]);
        let theirs = invite(NOOR, VOICE);
        assert_eq!(calls.outcome(&theirs, ME), Outcome::Started);
        assert_eq!(
            line(Media::Voice, &Outcome::Started, false, "Noor"),
            "Noor started a voice call"
        );
        assert_eq!(
            line(Media::Video, &Outcome::Started, true, "Me"),
            "You started a video call"
        );
        assert_eq!(
            line(Media::Unknown, &Outcome::Started, false, "Noor"),
            "Noor started a call"
        );
    }

    #[test]
    fn an_answered_call_that_hung_up_ended_with_its_length() {
        let calls = Calls::new(&[
            step("m.call.answer", ME, 5_000),
            step("m.call.hangup", NOOR, 257_000),
        ]);
        let outcome = calls.outcome(&invite(NOOR, VIDEO), ME);
        assert_eq!(outcome, Outcome::Ended(252));
        assert_eq!(
            line(Media::Video, &outcome, false, "Noor"),
            "Video call ended · 4 min 12 sec"
        );
        // Answered and still going: no hangup has been seen.
        let calls = Calls::new(&[step("m.call.answer", ME, 5_000)]);
        assert_eq!(calls.outcome(&invite(NOOR, VIDEO), ME), Outcome::Started);
    }

    #[test]
    fn a_call_the_caller_gave_up_on_was_missed() {
        let calls = Calls::new(&[step("m.call.hangup", NOOR, 61_000)]);
        let outcome = calls.outcome(&invite(NOOR, VOICE), ME);
        assert_eq!(outcome, Outcome::Unanswered);
        assert_eq!(
            line(Media::Voice, &outcome, false, "Noor"),
            "Missed voice call"
        );
        assert_eq!(
            line(Media::Video, &outcome, false, "Noor"),
            "Missed video call"
        );
        // This account's own call that nobody picked up.
        let calls = Calls::new(&[step("m.call.hangup", ME, 61_000)]);
        let outcome = calls.outcome(&invite(ME, VOICE), ME);
        assert_eq!(
            line(Media::Voice, &outcome, true, "Me"),
            "Unanswered voice call"
        );
    }

    #[test]
    fn a_call_turned_down_says_who_declined() {
        // Old clients hang up to decline; new ones send m.call.reject.
        for kind in ["m.call.reject", "m.call.hangup"] {
            let calls = Calls::new(&[step(kind, ME, 4_000)]);
            let outcome = calls.outcome(&invite(NOOR, VOICE), ME);
            assert_eq!(outcome, Outcome::Declined { by_me: true });
            assert_eq!(
                line(Media::Voice, &outcome, false, "Noor"),
                "You declined a voice call"
            );
            let calls = Calls::new(&[step(kind, NOOR, 4_000)]);
            let outcome = calls.outcome(&invite(ME, VIDEO), ME);
            assert_eq!(outcome, Outcome::Declined { by_me: false });
            assert_eq!(
                line(Media::Video, &outcome, true, "Me"),
                "Video call declined"
            );
        }
    }

    #[test]
    fn another_calls_events_do_not_end_this_one() {
        let other = ev(
            json!({"type": "m.call.hangup", "sender": NOOR, "event_id": "$h", "origin_server_ts": 9_000,
            "content": {"call_id": "c2", "version": "1"}}),
        );
        let calls = Calls::new(&[other]);
        assert_eq!(calls.outcome(&invite(NOOR, VOICE), ME), Outcome::Started);
    }

    #[test]
    fn running_and_long_calls_read_plainly() {
        assert_eq!(
            line(Media::Voice, &Outcome::Ongoing, false, "Noor"),
            "Voice call in progress"
        );
        assert_eq!(
            line(Media::Unknown, &Outcome::Ongoing, true, "Me"),
            "Call in progress"
        );
        assert_eq!(duration(42), "42 sec");
        assert_eq!(duration(120), "2 min");
        assert_eq!(duration(3_600), "1 hr");
        assert_eq!(duration(3_900), "1 hr 5 min");
    }

    #[test]
    fn skips_non_call_and_malformed_events_and_handles_escaped_fields() {
        let events = vec![
            ev(json!({
                "type": "m.room.message",
                "sender": NOOR,
                "event_id": "$m1",
                "origin_server_ts": 1_000,
                "content": {"body": "hello", "msgtype": "m.text"}
            })),
            ev(invite(NOOR, VOICE)),
            ev(json!({
                "type": "m.call.candidates",
                "sender": NOOR,
                "event_id": "$cand",
                "origin_server_ts": 1_500,
                "content": {"call_id": "c1", "candidates": []}
            })),
            // Malformed call event (missing origin_server_ts) is ignored.
            ev(json!({
                "type": "m.call.answer",
                "sender": ME,
                "event_id": "$bad",
                "content": {"call_id": "c1"}
            })),
            ev(json!({
                "type": "m.call.answer",
                "sender": ME,
                "event_id": "$a1",
                "origin_server_ts": 10_000,
                "content": {"call_id": "call\"escaped"}
            })),
            ev(json!({
                "type": "m.call.hangup",
                "sender": NOOR,
                "event_id": "$h1",
                "origin_server_ts": 45_000,
                "content": {"call_id": "call\"escaped"}
            })),
        ];
        let calls = Calls::new(&events);
        let escaped_invite = json!({
            "type": "m.call.invite",
            "sender": NOOR,
            "event_id": "$inv2",
            "origin_server_ts": 1_000,
            "content": {"call_id": "call\"escaped"}
        });
        assert_eq!(calls.outcome(&escaped_invite, ME), Outcome::Ended(35));
        assert_eq!(calls.outcome(&invite(NOOR, VOICE), ME), Outcome::Started);
    }
}
