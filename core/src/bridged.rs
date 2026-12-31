//! Bridge delivery status from Beeper's message send status (MSS) events.
//!
//! A mautrix bridge answers each Matrix event it handles (messages,
//! reactions, edits, redactions) with a `com.beeper.message_send_status`
//! event that references it: SUCCESS, PENDING, FAIL_RETRIABLE or
//! FAIL_PERMANENT, with a reason and message. Only the room's bridge bot (from
//! `m.bridge`) is trusted, so other members can't forge a status.

use std::borrow::Cow;
use std::collections::{HashMap, HashSet};
use std::marker::PhantomData;

use matrix_sdk::deserialized_responses::TimelineEvent;
use serde::Deserialize;
use serde::de::{IgnoredAny, MapAccess, SeqAccess, Visitor};

pub const MSS: &str = "com.beeper.message_send_status";
/// mautrix's marker on a re-sent copy: `{original_event_id, retry_count}`.
pub const RETRY: &str = "com.beeper.message_send_retry";

#[derive(Clone, Debug, PartialEq)]
pub struct BridgeStatus {
    /// SUCCESS, PENDING, FAIL_RETRIABLE or FAIL_PERMANENT.
    pub status: String,
    /// e.g. m.foreign_network_error, com.beeper.unsupported_event.
    pub reason: Option<String>,
    /// Human-readable text from the bridge, when it gave one.
    pub message: Option<String>,
}

/// What the bridge said about this account's events in one room, indexed by
/// the event they act on.
#[derive(Default)]
pub struct Bridged {
    /// Collected while indexing the event cache so backup recovery does
    /// not deserialize every event a second time on each timeline update.
    pub(crate) encrypted_sessions: std::collections::BTreeSet<String>,
    status: HashMap<String, BridgeStatus>,
    /// (target, key) → our newest reaction event.
    reaction: HashMap<(String, String), String>,
    /// target → our newest edit / redaction event.
    edit: HashMap<String, String>,
    redaction: HashMap<String, String>,
    /// Failed events this account already re-sent, from the
    /// `com.beeper.message_send_retry` marker on the copy.
    retried: HashSet<String>,
    /// Whether the room has a bridge bot at all.
    pub bridged: bool,
    /// Event ID → position in the room's event cache, and its timestamp.
    order: HashMap<String, (usize, u64)>,
    /// Read receipts of the authors we reacted to: user → (event, ts).
    receipts: HashMap<String, (String, Option<u64>)>,
}

#[derive(Default, Deserialize)]
struct RawBridgedEvent<'a> {
    #[serde(rename = "type", default, borrow, deserialize_with = "lossy_str")]
    kind: Option<Cow<'a, str>>,
    #[serde(default, borrow, deserialize_with = "lossy_str")]
    sender: Option<Cow<'a, str>>,
    #[serde(default, borrow, deserialize_with = "lossy_str")]
    event_id: Option<Cow<'a, str>>,
    #[serde(default, deserialize_with = "lossy_u64")]
    origin_server_ts: u64,
    #[serde(default, borrow, deserialize_with = "lossy_str")]
    redacts: Option<Cow<'a, str>>,
    #[serde(default, borrow, deserialize_with = "lossy_obj")]
    content: RawBridgedContent<'a>,
}

#[derive(Default, Deserialize)]
struct RawBridgedContent<'a> {
    #[serde(default, borrow, deserialize_with = "lossy_str")]
    session_id: Option<Cow<'a, str>>,
    #[serde(default, borrow, deserialize_with = "lossy_str")]
    status: Option<Cow<'a, str>>,
    #[serde(default, borrow, deserialize_with = "lossy_str")]
    reason: Option<Cow<'a, str>>,
    #[serde(default, borrow, deserialize_with = "lossy_str")]
    message: Option<Cow<'a, str>>,
    #[serde(default, borrow, deserialize_with = "lossy_str")]
    error: Option<Cow<'a, str>>,
    #[serde(default, borrow, deserialize_with = "lossy_str")]
    redacts: Option<Cow<'a, str>>,
    #[serde(
        rename = "m.relates_to",
        default,
        borrow,
        deserialize_with = "lossy_obj"
    )]
    relates_to: RawRelatesTo<'a>,
    #[serde(
        rename = "com.beeper.message_send_retry",
        default,
        borrow,
        deserialize_with = "lossy_obj"
    )]
    retry: RawRetry<'a>,
}

#[derive(Default, Deserialize)]
struct RawRelatesTo<'a> {
    #[serde(default, borrow, deserialize_with = "lossy_str")]
    rel_type: Option<Cow<'a, str>>,
    #[serde(default, borrow, deserialize_with = "lossy_str")]
    event_id: Option<Cow<'a, str>>,
    #[serde(default, borrow, deserialize_with = "lossy_str")]
    key: Option<Cow<'a, str>>,
}

#[derive(Default, Deserialize)]
struct RawRetry<'a> {
    #[serde(default, borrow, deserialize_with = "lossy_str")]
    original_event_id: Option<Cow<'a, str>>,
}

fn lossy_str<'de, D: serde::Deserializer<'de>>(d: D) -> Result<Option<Cow<'de, str>>, D::Error> {
    struct StrOrNone;
    impl<'de> Visitor<'de> for StrOrNone {
        type Value = Option<Cow<'de, str>>;
        fn expecting(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
            f.write_str("any JSON value")
        }
        fn visit_borrowed_str<E>(self, v: &'de str) -> Result<Self::Value, E> {
            Ok(Some(Cow::Borrowed(v)))
        }
        fn visit_str<E>(self, v: &str) -> Result<Self::Value, E> {
            Ok(Some(Cow::Owned(v.to_owned())))
        }
        fn visit_string<E>(self, v: String) -> Result<Self::Value, E> {
            Ok(Some(Cow::Owned(v)))
        }
        fn visit_bool<E>(self, _: bool) -> Result<Self::Value, E> {
            Ok(None)
        }
        fn visit_i64<E>(self, _: i64) -> Result<Self::Value, E> {
            Ok(None)
        }
        fn visit_u64<E>(self, _: u64) -> Result<Self::Value, E> {
            Ok(None)
        }
        fn visit_f64<E>(self, _: f64) -> Result<Self::Value, E> {
            Ok(None)
        }
        fn visit_unit<E>(self) -> Result<Self::Value, E> {
            Ok(None)
        }
        fn visit_seq<A: SeqAccess<'de>>(self, mut seq: A) -> Result<Self::Value, A::Error> {
            while seq.next_element::<IgnoredAny>()?.is_some() {}
            Ok(None)
        }
        fn visit_map<A: MapAccess<'de>>(self, mut map: A) -> Result<Self::Value, A::Error> {
            while map.next_entry::<IgnoredAny, IgnoredAny>()?.is_some() {}
            Ok(None)
        }
    }
    d.deserialize_any(StrOrNone)
}

fn lossy_u64<'de, D: serde::Deserializer<'de>>(d: D) -> Result<u64, D::Error> {
    struct U64OrZero;
    impl<'de> Visitor<'de> for U64OrZero {
        type Value = u64;
        fn expecting(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
            f.write_str("any JSON value")
        }
        fn visit_u64<E>(self, v: u64) -> Result<u64, E> {
            Ok(v)
        }
        fn visit_i64<E>(self, v: i64) -> Result<u64, E> {
            Ok(u64::try_from(v).unwrap_or_default())
        }
        fn visit_bool<E>(self, _: bool) -> Result<u64, E> {
            Ok(0)
        }
        fn visit_f64<E>(self, _: f64) -> Result<u64, E> {
            Ok(0)
        }
        fn visit_str<E>(self, _: &str) -> Result<u64, E> {
            Ok(0)
        }
        fn visit_unit<E>(self) -> Result<u64, E> {
            Ok(0)
        }
        fn visit_seq<A: SeqAccess<'de>>(self, mut seq: A) -> Result<u64, A::Error> {
            while seq.next_element::<IgnoredAny>()?.is_some() {}
            Ok(0)
        }
        fn visit_map<A: MapAccess<'de>>(self, mut map: A) -> Result<u64, A::Error> {
            while map.next_entry::<IgnoredAny, IgnoredAny>()?.is_some() {}
            Ok(0)
        }
    }
    d.deserialize_any(U64OrZero)
}

fn lossy_obj<'de, D, T>(d: D) -> Result<T, D::Error>
where
    D: serde::Deserializer<'de>,
    T: Deserialize<'de> + Default,
{
    struct ObjOrDefault<T>(PhantomData<T>);
    impl<'de, T: Deserialize<'de> + Default> Visitor<'de> for ObjOrDefault<T> {
        type Value = T;
        fn expecting(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
            f.write_str("any JSON value")
        }
        fn visit_map<A: MapAccess<'de>>(self, map: A) -> Result<T, A::Error> {
            T::deserialize(serde::de::value::MapAccessDeserializer::new(map))
        }
        fn visit_bool<E>(self, _: bool) -> Result<T, E> {
            Ok(T::default())
        }
        fn visit_i64<E>(self, _: i64) -> Result<T, E> {
            Ok(T::default())
        }
        fn visit_u64<E>(self, _: u64) -> Result<T, E> {
            Ok(T::default())
        }
        fn visit_f64<E>(self, _: f64) -> Result<T, E> {
            Ok(T::default())
        }
        fn visit_str<E>(self, _: &str) -> Result<T, E> {
            Ok(T::default())
        }
        fn visit_unit<E>(self) -> Result<T, E> {
            Ok(T::default())
        }
        fn visit_seq<A: SeqAccess<'de>>(self, mut seq: A) -> Result<T, A::Error> {
            while seq.next_element::<IgnoredAny>()?.is_some() {}
            Ok(T::default())
        }
    }
    d.deserialize_any(ObjOrDefault(PhantomData))
}

impl Bridged {
    /// `events` oldest first; later statuses replace earlier ones.
    pub fn new(me: &str, bots: &HashSet<String>, events: &[TimelineEvent]) -> Self {
        let mut b = Self {
            bridged: !bots.is_empty(),
            order: HashMap::with_capacity(events.len()),
            ..Self::default()
        };
        for (i, ev) in events.iter().enumerate() {
            let Ok(v) = serde_json::from_str::<RawBridgedEvent<'_>>(ev.raw().json().get()) else {
                continue;
            };
            let sender = v.sender.as_deref().unwrap_or_default();
            let kind = v.kind.as_deref().unwrap_or_default();
            if kind == "m.room.encrypted"
                && let Some(session) = v.content.session_id
            {
                b.encrypted_sessions.insert(session.into_owned());
            }
            let Some(id) = v.event_id else {
                continue;
            };
            b.order
                .insert(id.as_ref().to_owned(), (i, v.origin_server_ts));
            if sender == me
                && let Some(o) = v.content.retry.original_event_id
            {
                b.retried.insert(o.into_owned());
            }
            match kind {
                MSS if bots.contains(sender) => {
                    if let (Some(target), Some(status)) =
                        (v.content.relates_to.event_id, v.content.status)
                    {
                        let non_empty = |s: Option<Cow<'_, str>>| {
                            s.filter(|s| !s.is_empty()).map(Cow::into_owned)
                        };
                        b.status.insert(
                            target.into_owned(),
                            BridgeStatus {
                                status: status.into_owned(),
                                reason: non_empty(v.content.reason),
                                message: non_empty(v.content.message)
                                    .or_else(|| non_empty(v.content.error)),
                            },
                        );
                    }
                }
                _ if sender != me => {}
                "m.reaction" => {
                    if let (Some(t), Some(k)) =
                        (v.content.relates_to.event_id, v.content.relates_to.key)
                    {
                        b.reaction
                            .insert((t.into_owned(), k.into_owned()), id.into_owned());
                    }
                }
                "m.room.redaction" => {
                    if let Some(t) = v.redacts.or(v.content.redacts) {
                        b.redaction.insert(t.into_owned(), id.into_owned());
                    }
                }
                _ if v.content.relates_to.rel_type.as_deref() == Some("m.replace") => {
                    if let Some(t) = v.content.relates_to.event_id {
                        b.edit.insert(t.into_owned(), id.into_owned());
                    }
                }
                _ => {}
            }
        }
        b
    }

    /// Our newest event of each kind acting on `target`, for retries.
    pub fn reaction_event(&self, target: &str, key: &str) -> Option<&str> {
        self.reaction
            .get(&(target.to_owned(), key.to_owned()))
            .map(String::as_str)
    }
    pub fn edit_event(&self, target: &str) -> Option<&str> {
        self.edit.get(target).map(String::as_str)
    }
    pub fn redaction_event(&self, target: &str) -> Option<&str> {
        self.redaction.get(target).map(String::as_str)
    }

    /// Adds the authors' read receipts `seen` compares against.
    pub fn with_receipts(mut self, receipts: HashMap<String, (String, Option<u64>)>) -> Self {
        self.receipts = receipts;
        self
    }

    /// Whether `author`'s read receipt is at or past event `id`: by position
    /// in the event cache, else by the receipt's time.
    pub fn seen(&self, author: &str, id: &str) -> bool {
        let Some((receipt, ts)) = self.receipts.get(author) else {
            return false;
        };
        let Some(&(at, sent)) = self.order.get(id) else {
            return false;
        };
        match self.order.get(receipt) {
            Some(&(r, _)) => r >= at,
            None => ts.is_some_and(|t| t >= sent),
        }
    }

    /// Whether a copy of `id` was already sent, from any device.
    pub fn retried(&self, id: &str) -> bool {
        self.retried.contains(id)
    }

    pub fn event(&self, id: &str) -> Option<&BridgeStatus> {
        self.status.get(id)
    }

    pub fn reaction(&self, target: &str, key: &str) -> Option<&BridgeStatus> {
        self.reaction
            .get(&(target.to_owned(), key.to_owned()))
            .and_then(|r| self.event(r))
    }

    pub fn edit(&self, target: &str) -> Option<&BridgeStatus> {
        self.edit.get(target).and_then(|e| self.event(e))
    }

    pub fn redaction(&self, target: &str) -> Option<&BridgeStatus> {
        self.redaction.get(target).and_then(|e| self.event(e))
    }
}

/// One tapback receipt step for this account's reaction (locked mock #5):
/// sending → sent → delivered → seen, or failed.
#[derive(Clone, Debug, PartialEq)]
pub struct Tapback {
    /// "sending", "sent", "delivered", "seen" or "failed".
    pub step: String,
    /// Why it failed, or why a retry is offered.
    pub reason: Option<String>,
    /// The bridge said FAIL_RETRIABLE: the step stays "sent" and the UI
    /// offers an explicit Retry (`RetryReaction`).
    pub retry: bool,
}

/// `local`: the SDK's send state while it is our local echo ("sending",
/// "failed", "sent"), with its error. `event`: the reaction's event ID once
/// the server has it. `author`: who wrote the reacted-to message.
pub fn tapback(
    b: &Bridged,
    local: Option<(&str, Option<String>)>,
    event: Option<&str>,
    author: &str,
    me: &str,
) -> Tapback {
    let t = |step: &str, reason: Option<String>, retry| Tapback {
        step: step.into(),
        reason,
        retry,
    };
    match local {
        Some(("sending", _)) => return t("sending", None, false),
        Some(("failed", e)) => return t("failed", e, false),
        _ => {}
    }
    let Some(event) = event else {
        return t("sending", None, false);
    };
    let status = b.event(event);
    let why = status.and_then(|s| s.message.clone().or_else(|| s.reason.clone()));
    let step = match status.map(|s| s.status.as_str()) {
        Some("FAIL_PERMANENT") => return t("failed", why, false),
        Some("FAIL_RETRIABLE") => return t("sent", why, true),
        Some("SUCCESS") => "delivered",
        // Without a bridge the remote echo is as far as delivery goes.
        _ if !b.bridged && local.is_none() => "delivered",
        _ => "sent",
    };
    if author != me && b.seen(author, event) {
        return t("seen", None, false);
    }
    t(step, None, false)
}

/// One delivery state for the UI: the local send queue decides while the
/// event is in flight; after the homeserver accepts it, the bridge does.
/// FAIL_* overrides "sent"; PENDING stays "sent"; SUCCESS is "delivered".
pub fn delivery(local: Option<&str>, bridge: Option<&BridgeStatus>) -> String {
    match local {
        Some("sending") => "sending",
        Some("failed") => "failed",
        _ => match bridge.map(|b| b.status.as_str()) {
            Some("SUCCESS") => "delivered",
            Some("FAIL_RETRIABLE") => "failed",
            Some("FAIL_PERMANENT") => "failed_permanent",
            _ => "sent",
        },
    }
    .to_owned()
}

#[cfg(test)]
mod tests {
    use super::*;
    use matrix_sdk::ruma::serde::Raw;
    use serde_json::Value;

    fn ev(v: Value) -> TimelineEvent {
        TimelineEvent::from_plaintext(Raw::from_json(serde_json::value::to_raw_value(&v).unwrap()))
    }

    const ME: &str = "@me:x";
    const BOT: &str = "@bot:x";

    fn mss(target: &str, status: &str, sender: &str) -> TimelineEvent {
        ev(serde_json::json!({
            "type": MSS, "sender": sender, "event_id": format!("$mss-{target}-{status}"), "origin_server_ts": 1,
            "content": {"status": status, "reason": "m.foreign_network_error", "error": "boom", "m.relates_to": {"rel_type": "m.reference", "event_id": target}}
        }))
    }

    #[test]
    fn statuses_follow_our_relations_and_ignore_forgeries() {
        let bots = HashSet::from([BOT.to_owned()]);
        let events = vec![
            ev(
                serde_json::json!({"type": "m.reaction", "sender": ME, "event_id": "$r1", "origin_server_ts": 1,
                "content": {"m.relates_to": {"rel_type": "m.annotation", "event_id": "$msg", "key": "👍"}}}),
            ),
            ev(
                serde_json::json!({"type": "m.room.message", "sender": ME, "event_id": "$e1", "origin_server_ts": 1,
                "content": {"body": "x", "msgtype": "m.text", "m.relates_to": {"rel_type": "m.replace", "event_id": "$msg"}}}),
            ),
            ev(
                serde_json::json!({"type": "m.room.redaction", "sender": ME, "event_id": "$d1", "redacts": "$old", "origin_server_ts": 1, "content": {}}),
            ),
            mss("$msg", "PENDING", BOT),
            mss("$msg", "SUCCESS", BOT),
            mss("$r1", "FAIL_RETRIABLE", BOT),
            mss("$e1", "FAIL_PERMANENT", BOT),
            mss("$d1", "SUCCESS", BOT),
            // A non-bot member claiming our edit succeeded is ignored.
            mss("$e1", "SUCCESS", "@mallory:x"),
        ];
        let b = Bridged::new(ME, &bots, &events);
        assert_eq!(b.event("$msg").unwrap().status, "SUCCESS");
        assert_eq!(b.reaction("$msg", "👍").unwrap().status, "FAIL_RETRIABLE");
        assert_eq!(b.reaction("$msg", "❤️"), None);
        let edit = b.edit("$msg").unwrap();
        assert_eq!(
            (edit.status.as_str(), edit.message.as_deref()),
            ("FAIL_PERMANENT", Some("boom"))
        );
        assert_eq!(b.redaction("$old").unwrap().status, "SUCCESS");
        assert!(
            Bridged::new(ME, &HashSet::new(), &events)
                .event("$msg")
                .is_none()
        );
    }

    #[test]
    fn a_resent_copy_marks_its_original_for_every_device() {
        let bots = HashSet::from([BOT.to_owned()]);
        let copy = |sender: &str, id: &str| {
            ev(
                serde_json::json!({"type": "m.room.message", "sender": sender, "event_id": id, "origin_server_ts": 2,
            "content": {"body": "x", "msgtype": "m.text", RETRY: {"original_event_id": "$orig", "retry_count": 1}}}),
            )
        };
        let b = Bridged::new(
            ME,
            &bots,
            &[mss("$orig", "FAIL_RETRIABLE", BOT), copy(ME, "$copy")],
        );
        assert!(b.retried("$orig") && !b.retried("$copy"));
        // Someone else's marker doesn't block our retry.
        assert!(!Bridged::new(ME, &bots, &[copy("@other:x", "$c2")]).retried("$orig"));
    }

    #[test]
    fn tapback_steps() {
        let bots = HashSet::from([BOT.to_owned()]);
        let msg = ev(
            serde_json::json!({"type": "m.room.message", "sender": "@ann:x", "event_id": "$msg", "origin_server_ts": 1,
            "content": {"body": "hi", "msgtype": "m.text"}}),
        );
        let react = |id: &str, ts: u64| {
            ev(
                serde_json::json!({"type": "m.reaction", "sender": ME, "event_id": id, "origin_server_ts": ts,
            "content": {"m.relates_to": {"rel_type": "m.annotation", "event_id": "$msg", "key": "👍"}}}),
            )
        };
        let later = ev(
            serde_json::json!({"type": "m.room.message", "sender": "@ann:x", "event_id": "$later", "origin_server_ts": 9,
            "content": {"body": "later", "msgtype": "m.text"}}),
        );
        let step = |b: &Bridged, local| tapback(b, local, Some("$r"), "@ann:x", ME);
        let receipt = |id: &str| HashMap::from([("@ann:x".to_owned(), (id.to_owned(), Some(10)))]);

        // Local echo states come from the send queue.
        let b = Bridged::new(ME, &bots, &[msg.clone(), react("$r", 5)]);
        assert_eq!(
            tapback(&b, Some(("sending", None)), None, "@ann:x", ME).step,
            "sending"
        );
        let f = tapback(
            &b,
            Some(("failed", Some("offline".into()))),
            None,
            "@ann:x",
            ME,
        );
        assert_eq!(
            (f.step.as_str(), f.reason.as_deref()),
            ("failed", Some("offline"))
        );
        // Bridged room: sent until the bridge says SUCCESS.
        assert_eq!(step(&b, None).step, "sent");
        let ok = Bridged::new(
            ME,
            &bots,
            &[msg.clone(), react("$r", 5), mss("$r", "SUCCESS", BOT)],
        );
        assert_eq!(step(&ok, None).step, "delivered");
        // FAIL_RETRIABLE stays sent with Retry; FAIL_PERMANENT fails with why.
        let retry = step(
            &Bridged::new(
                ME,
                &bots,
                &[
                    msg.clone(),
                    react("$r", 5),
                    mss("$r", "FAIL_RETRIABLE", BOT),
                ],
            ),
            None,
        );
        assert_eq!(
            (retry.step.as_str(), retry.retry, retry.reason.as_deref()),
            ("sent", true, Some("boom"))
        );
        let perm = step(
            &Bridged::new(
                ME,
                &bots,
                &[
                    msg.clone(),
                    react("$r", 5),
                    mss("$r", "FAIL_PERMANENT", BOT),
                ],
            ),
            None,
        );
        assert_eq!((perm.step.as_str(), perm.retry), ("failed", false));
        // No bridge: the remote echo is delivered; a confirmed local echo is only sent.
        let plain = Bridged::new(
            ME,
            &HashSet::new(),
            &[msg.clone(), react("$r", 5), later.clone()],
        );
        assert_eq!(step(&plain, None).step, "delivered");
        assert_eq!(step(&plain, Some(("sent", None))).step, "sent");
        // Seen: the author's receipt at or past the reaction, not before it.
        assert_eq!(
            step(&plain.with_receipts(receipt("$later")), None).step,
            "seen"
        );
        let plain = Bridged::new(
            ME,
            &HashSet::new(),
            &[msg.clone(), react("$r", 5), later.clone()],
        );
        assert_eq!(
            step(&plain.with_receipts(receipt("$msg")), None).step,
            "delivered"
        );
        let plain = Bridged::new(ME, &HashSet::new(), &[msg.clone(), react("$r", 5)]);
        assert_eq!(step(&plain.with_receipts(receipt("$r")), None).step, "seen");
        // Receipt outside the cache: fall back to its time (10 ≥ 5).
        let plain = Bridged::new(ME, &HashSet::new(), &[msg, react("$r", 5)]);
        assert_eq!(
            step(&plain.with_receipts(receipt("$gone")), None).step,
            "seen"
        );
        // A reaction outside the cache has no place or time to compare.
        let empty = Bridged::new(ME, &HashSet::new(), &[]);
        assert_eq!(
            step(&empty.with_receipts(receipt("$later")), None).step,
            "delivered"
        );
    }

    #[test]
    fn local_state_wins_until_sent_then_the_bridge_decides() {
        let s = |status: &str| BridgeStatus {
            status: status.into(),
            reason: None,
            message: None,
        };
        assert_eq!(delivery(Some("sending"), Some(&s("SUCCESS"))), "sending");
        assert_eq!(delivery(Some("failed"), None), "failed");
        assert_eq!(delivery(Some("sent"), Some(&s("PENDING"))), "sent");
        assert_eq!(delivery(None, Some(&s("SUCCESS"))), "delivered");
        assert_eq!(delivery(None, Some(&s("FAIL_RETRIABLE"))), "failed");
        assert_eq!(
            delivery(Some("sent"), Some(&s("FAIL_PERMANENT"))),
            "failed_permanent"
        );
        assert_eq!(delivery(None, None), "sent");
    }

    #[test]
    fn collects_encrypted_sessions_and_tolerates_unexpected_json_types() {
        let bots = HashSet::from([BOT.to_owned()]);
        let events = vec![
            // Encrypted event without event_id still records its session_id.
            ev(serde_json::json!({
                "type": "m.room.encrypted",
                "sender": "@sam:x",
                "content": {"session_id": "sess-1", "ciphertext": "abc"}
            })),
            // Malformed origin_server_ts, content, and nested fields do not drop the event.
            ev(serde_json::json!({
                "type": "m.room.message",
                "sender": "@sam:x",
                "event_id": "$weird",
                "origin_server_ts": "not-a-number",
                "content": ["not", "an", "object"]
            })),
            // Content-level redacts fallback (room v11).
            ev(serde_json::json!({
                "type": "m.room.redaction",
                "sender": ME,
                "event_id": "$red1",
                "origin_server_ts": 5,
                "content": {"redacts": "$target"}
            })),
            // MSS with empty message falls back to error, with escaped string.
            ev(serde_json::json!({
                "type": MSS,
                "sender": BOT,
                "event_id": "$mss1",
                "origin_server_ts": 6,
                "content": {
                    "status": "FAIL_PERMANENT",
                    "reason": "",
                    "message": "",
                    "error": "line1\n\"line2\"",
                    "m.relates_to": {"event_id": "$red1"}
                }
            })),
        ];
        let b = Bridged::new(ME, &bots, &events);
        assert!(b.encrypted_sessions.contains("sess-1"));
        assert!(!b.seen("@sam:x", "$weird"));
        let b = b.with_receipts(HashMap::from([(
            "@sam:x".to_owned(),
            ("$weird".to_owned(), None),
        )]));
        assert!(b.seen("@sam:x", "$weird"));
        let red = b.redaction("$target").unwrap();
        assert_eq!(red.status, "FAIL_PERMANENT");
        assert_eq!(red.reason, None);
        assert_eq!(red.message.as_deref(), Some("line1\n\"line2\""));
    }
}
