//! Room changes as timeline lines (#241): who joined, left or was invited,
//! who changed their name or photo, and what changed about the chat itself
//! (its name, topic, photo, encryption, who can join, who can read history).
//!
//! Each is one sentence for the quiet system row, with a kind that picks its
//! icon. A change with no sentence here (a bridge's own state, permissions
//! tables, server lists) gets no line at all rather than its event type.
//! Loom draws these only when the user turns them on, and never notifies
//! about them.

use crate::pins::clean_line;
use serde_json::Value;

/// A person in a sentence: the account itself reads as "You".
#[derive(Clone, Copy, Debug)]
pub struct Who<'a> {
    pub name: &'a str,
    pub me: bool,
}

impl Who<'_> {
    /// At the start of a sentence: "You" or the name.
    fn subject(&self) -> &str {
        if self.me { "You" } else { self.name }
    }

    /// Later in a sentence: "you" or the name.
    fn object(&self) -> &str {
        if self.me { "you" } else { self.name }
    }

    /// "your" or "their".
    fn own(&self) -> &'static str {
        if self.me { "your" } else { "their" }
    }

    /// "your" or "Noor's".
    fn possessive(&self) -> String {
        if self.me {
            "your".into()
        } else {
            format!("{}'s", self.name)
        }
    }
}

/// What a line is about; the timeline entry kind and so the row's icon.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Kind {
    /// Someone arrived or was invited.
    Join,
    /// Someone left, declined or was removed.
    Leave,
    /// Someone changed their own name or photo.
    Profile,
    /// The chat's name, topic or photo changed.
    Room,
    /// Encryption, or who can join or read.
    Lock,
}

impl Kind {
    /// "state_join", "state_leave", "state_profile", "state_room" or
    /// "state_lock".
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Join => "state_join",
            Self::Leave => "state_leave",
            Self::Profile => "state_profile",
            Self::Room => "state_room",
            Self::Lock => "state_lock",
        }
    }
}

/// A change of someone's membership.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Member {
    Joined,
    Left,
    Invited,
    Removed,
    Banned,
    Unbanned,
    /// Turned down their own invite.
    Declined,
    /// Someone else took the invite back.
    Uninvited,
    /// Asked to join.
    Knocked,
    KnockAccepted,
    KnockRetracted,
    KnockDenied,
}

/// The line for `target`'s membership changing, done by `actor` (the same
/// person when they joined or left by themselves).
pub fn member_line(change: Member, actor: &Who, target: &Who) -> (Kind, String) {
    let (a, t, to) = (actor.subject(), target.subject(), target.object());
    match change {
        Member::Joined => (Kind::Join, format!("{t} joined")),
        Member::Left => (Kind::Leave, format!("{t} left")),
        Member::Invited => (Kind::Join, format!("{a} invited {to}")),
        Member::Removed => (Kind::Leave, format!("{a} removed {to}")),
        Member::Banned => (Kind::Leave, format!("{a} banned {to}")),
        Member::Unbanned => (Kind::Join, format!("{a} unbanned {to}")),
        Member::Declined => (Kind::Leave, format!("{t} declined the invite")),
        Member::Uninvited => (
            Kind::Leave,
            format!("{a} withdrew {} invite", target.possessive()),
        ),
        Member::Knocked => (Kind::Join, format!("{t} asked to join")),
        Member::KnockAccepted => (
            Kind::Join,
            format!("{a} accepted {} request to join", target.possessive()),
        ),
        Member::KnockRetracted => (
            Kind::Leave,
            format!("{t} withdrew {} request to join", target.own()),
        ),
        Member::KnockDenied => (
            Kind::Leave,
            format!("{a} turned down {} request to join", target.possessive()),
        ),
    }
}

/// The line for someone changing their own profile. `name` is the old and
/// new display name when it changed; `photo` is whether there is a photo
/// now, when that changed. `who` goes by the name they had before.
pub fn profile_line(
    who: &Who,
    name: Option<(Option<&str>, Option<&str>)>,
    photo: Option<bool>,
) -> Option<(Kind, String)> {
    let (s, own) = (who.subject(), who.own());
    let line = match (name, photo) {
        (Some((_, new)), photo) => {
            let mut line = match new.map(str::trim).filter(|n| !n.is_empty()) {
                Some(new) => format!("{s} changed {own} name to {new}"),
                None => format!("{s} removed {own} name"),
            };
            if photo.is_some() {
                line.push_str(&format!(" and {own} photo"));
            }
            line
        }
        (None, Some(true)) => format!("{s} changed {own} photo"),
        (None, Some(false)) => format!("{s} removed {own} photo"),
        (None, None) => return None,
    };
    Some((Kind::Profile, line))
}

/// The line for a change to the chat itself, from the state event's type and
/// content, or None when Loom has no sentence for it.
pub fn room_line(event_type: &str, content: &Value, actor: &Who) -> Option<(Kind, String)> {
    let a = actor.subject();
    // A name or topic is cut to a line or so: a topic can run to
    // paragraphs, and this is one quiet line.
    let text = |key: &str| {
        content[key]
            .as_str()
            .map(|s| clean_line(s, 120))
            .filter(|s| !s.is_empty())
    };
    Some(match event_type {
        "m.room.create" => (Kind::Room, format!("{a} created this chat")),
        "m.room.name" => (
            Kind::Room,
            match text("name") {
                Some(name) => format!("{a} named the chat \u{201c}{name}\u{201d}"),
                None => format!("{a} removed the chat name"),
            },
        ),
        "m.room.topic" => (
            Kind::Room,
            match text("topic") {
                Some(topic) => format!("{a} set the topic to \u{201c}{topic}\u{201d}"),
                None => format!("{a} removed the topic"),
            },
        ),
        "m.room.avatar" => (
            Kind::Room,
            match text("url") {
                Some(_) => format!("{a} changed the chat photo"),
                None => format!("{a} removed the chat photo"),
            },
        ),
        "m.room.pinned_events" => (Kind::Room, format!("{a} changed the pinned messages")),
        "m.room.tombstone" => (Kind::Room, format!("{a} moved this chat to a new room")),
        "m.room.encryption" => (Kind::Lock, format!("{a} turned on encryption")),
        "m.room.join_rules" => (
            Kind::Lock,
            match content["join_rule"].as_str() {
                Some("public") => format!("{a} let anyone join"),
                Some("invite" | "private") => format!("{a} made this chat invite only"),
                Some("knock" | "knock_restricted") => {
                    format!("{a} let people ask to join")
                }
                Some("restricted") => format!("{a} let members of a space join"),
                _ => format!("{a} changed who can join"),
            },
        ),
        "m.room.history_visibility" => (
            Kind::Lock,
            match content["history_visibility"].as_str() {
                Some("world_readable") => format!("{a} let anyone read this chat"),
                Some("shared") => format!("{a} let new members read earlier messages"),
                Some("invited") => {
                    format!("{a} let members read messages from when they were invited")
                }
                Some("joined") => {
                    format!("{a} let members read messages from when they joined")
                }
                _ => format!("{a} changed who can read earlier messages"),
            },
        ),
        _ => return None,
    })
}

/// A state change in a few words, for where there is no sender to name (a
/// quoted reply).
pub fn title(event_type: &str) -> &'static str {
    match event_type {
        "m.room.member" => "Membership changed",
        "m.room.name" => "Chat name changed",
        "m.room.topic" => "Topic changed",
        "m.room.avatar" => "Chat photo changed",
        "m.room.encryption" => "Encryption turned on",
        "m.room.pinned_events" => "Pinned messages changed",
        _ => "Chat settings changed",
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    const NOOR: Who = Who {
        name: "Noor",
        me: false,
    };
    const SAM: Who = Who {
        name: "Sam",
        me: false,
    };
    const ME: Who = Who {
        name: "Me",
        me: true,
    };

    #[test]
    fn membership_reads_as_a_sentence_about_who_did_what() {
        let line = |c, a: &Who, t: &Who| member_line(c, a, t);
        assert_eq!(
            line(Member::Joined, &NOOR, &NOOR),
            (Kind::Join, "Noor joined".into())
        );
        assert_eq!(line(Member::Joined, &ME, &ME).1, "You joined");
        assert_eq!(
            line(Member::Left, &SAM, &SAM),
            (Kind::Leave, "Sam left".into())
        );
        assert_eq!(
            line(Member::Invited, &NOOR, &SAM),
            (Kind::Join, "Noor invited Sam".into())
        );
        assert_eq!(line(Member::Invited, &NOOR, &ME).1, "Noor invited you");
        assert_eq!(line(Member::Invited, &ME, &SAM).1, "You invited Sam");
        assert_eq!(
            line(Member::Removed, &NOOR, &SAM),
            (Kind::Leave, "Noor removed Sam".into())
        );
        assert_eq!(line(Member::Banned, &NOOR, &ME).1, "Noor banned you");
        assert_eq!(line(Member::Unbanned, &NOOR, &SAM).1, "Noor unbanned Sam");
        assert_eq!(
            line(Member::Declined, &SAM, &SAM).1,
            "Sam declined the invite"
        );
        assert_eq!(
            line(Member::Uninvited, &NOOR, &SAM).1,
            "Noor withdrew Sam's invite"
        );
        assert_eq!(
            line(Member::Uninvited, &NOOR, &ME).1,
            "Noor withdrew your invite"
        );
        assert_eq!(line(Member::Knocked, &SAM, &SAM).1, "Sam asked to join");
        assert_eq!(
            line(Member::KnockAccepted, &NOOR, &SAM).1,
            "Noor accepted Sam's request to join"
        );
        assert_eq!(
            line(Member::KnockRetracted, &SAM, &SAM).1,
            "Sam withdrew their request to join"
        );
        assert_eq!(
            line(Member::KnockDenied, &ME, &SAM).1,
            "You turned down Sam's request to join"
        );
    }

    #[test]
    fn profile_changes_say_what_changed() {
        let text = |who: &Who, name, photo| profile_line(who, name, photo).map(|l| l.1);
        assert_eq!(
            profile_line(&NOOR, Some((Some("Noor"), Some("Nour"))), None),
            Some((Kind::Profile, "Noor changed their name to Nour".into()))
        );
        assert_eq!(
            text(&ME, Some((Some("Me"), Some("Mo"))), None).as_deref(),
            Some("You changed your name to Mo")
        );
        assert_eq!(
            text(&NOOR, Some((Some("Noor"), None)), None).as_deref(),
            Some("Noor removed their name")
        );
        assert_eq!(
            text(&NOOR, None, Some(true)).as_deref(),
            Some("Noor changed their photo")
        );
        assert_eq!(
            text(&NOOR, None, Some(false)).as_deref(),
            Some("Noor removed their photo")
        );
        assert_eq!(
            text(&NOOR, Some((Some("Noor"), Some("Nour"))), Some(true)).as_deref(),
            Some("Noor changed their name to Nour and their photo")
        );
        assert_eq!(text(&NOOR, None, None), None);
    }

    #[test]
    fn chat_changes_are_sentences_never_event_types() {
        let line = |kind: &str, content: Value| room_line(kind, &content, &NOOR);
        let text = |kind: &str, content: Value| line(kind, content).map(|l| l.1);
        assert_eq!(
            line("m.room.name", json!({"name": "Book club"})),
            Some((
                Kind::Room,
                "Noor named the chat \u{201c}Book club\u{201d}".into()
            ))
        );
        assert_eq!(
            text("m.room.name", json!({"name": "Bo\u{202e}ok\u{200b} club"})).as_deref(),
            Some("Noor named the chat \u{201c}Book club\u{201d}")
        );
        assert_eq!(
            text("m.room.name", json!({"name": "\u{3164}"})).as_deref(),
            Some("Noor removed the chat name")
        );
        assert_eq!(
            text("m.room.name", json!({"name": ""})).as_deref(),
            Some("Noor removed the chat name")
        );
        assert_eq!(
            text("m.room.topic", json!({"topic": "Chapter 4\nby Friday"})).as_deref(),
            Some("Noor set the topic to \u{201c}Chapter 4 by Friday\u{201d}")
        );
        assert_eq!(
            text("m.room.topic", json!({})).as_deref(),
            Some("Noor removed the topic")
        );
        assert_eq!(
            text("m.room.avatar", json!({"url": "mxc://loom.test/a"})).as_deref(),
            Some("Noor changed the chat photo")
        );
        assert_eq!(
            text("m.room.avatar", json!({})).as_deref(),
            Some("Noor removed the chat photo")
        );
        assert_eq!(
            line(
                "m.room.encryption",
                json!({"algorithm": "m.megolm.v1.aes-sha2"})
            ),
            Some((Kind::Lock, "Noor turned on encryption".into()))
        );
        assert_eq!(
            line("m.room.join_rules", json!({"join_rule": "invite"})),
            Some((Kind::Lock, "Noor made this chat invite only".into()))
        );
        assert_eq!(
            text("m.room.join_rules", json!({"join_rule": "public"})).as_deref(),
            Some("Noor let anyone join")
        );
        assert_eq!(
            text("m.room.join_rules", json!({"join_rule": "org.example.new"})).as_deref(),
            Some("Noor changed who can join")
        );
        assert_eq!(
            text(
                "m.room.history_visibility",
                json!({"history_visibility": "shared"})
            )
            .as_deref(),
            Some("Noor let new members read earlier messages")
        );
        assert_eq!(
            text(
                "m.room.history_visibility",
                json!({"history_visibility": "joined"})
            )
            .as_deref(),
            Some("Noor let members read messages from when they joined")
        );
        assert_eq!(
            room_line("m.room.name", &json!({"name": "Plans"}), &ME).map(|l| l.1),
            Some("You named the chat \u{201c}Plans\u{201d}".into())
        );
        // No sentence, so no line: never the event's type.
        assert_eq!(line("m.room.power_levels", json!({"users": {}})), None);
        assert_eq!(line("m.bridge", json!({"protocol": {"id": "x"}})), None);
        assert_eq!(line("m.space.child", json!({"via": ["loom.test"]})), None);
    }

    #[test]
    fn a_long_topic_is_cut_to_about_a_line() {
        let topic = "word ".repeat(80);
        let line = room_line("m.room.topic", &json!({"topic": topic}), &NOOR)
            .unwrap()
            .1;
        assert!(line.ends_with("\u{2026}\u{201d}"), "{line}");
        assert!(line.chars().count() < 150, "{line}");
    }
}
