//! What Loom's logs leave out, wherever they are written: the terminal,
//! Android's log and the browser's console.

use std::fmt;

use tracing_subscriber::{
    field::RecordFields,
    fmt::{
        FormatFields,
        format::{DefaultFields, Writer},
    },
};

/// Whether an SDK log line is left out.
///
/// matrix-sdk 0.20 registers each room in a sync response with its latest
/// events before storing the room, then computes at once, so every room new
/// to this client logs "Room is unknown" at ERROR. The value is computed
/// correctly once the room is stored, so this one log is noise. It is the
/// only event in that module with a `room` field; its other errors stay.
///
/// The SDK's push rule errors name the rule that failed, and an alert
/// keyword is the name of its rule (#253).
pub fn left_out(meta: &tracing::Metadata<'_>) -> bool {
    let rules = "matrix_sdk::notification_settings";
    let in_rules = meta
        .target()
        .strip_prefix(rules)
        .is_some_and(|rest| rest.is_empty() || rest.starts_with("::"));
    in_rules
        || *meta.level() == tracing::Level::ERROR
            && meta.target() == "matrix_sdk::latest_events::room_latest_events"
            && meta.fields().field("room").is_some()
}

/// `text` without the alert keywords in it. A keyword is part of its rule's
/// address, so a request that fails carries it into the HTTP client's logs
/// and errors.
pub fn without_keywords(text: &str) -> String {
    const RULES: &str = "/pushrules/global/content/";
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(at) = rest.find(RULES) {
        let (before, word) = rest.split_at(at + RULES.len());
        out.push_str(before);
        out.push('…');
        // What an address never holds unescaped ends the word.
        let end = word
            .find(|c: char| c.is_whitespace() || c.is_control() || "/?#\"`<>{}\\".contains(c))
            .unwrap_or(word.len());
        rest = &word[end..];
    }
    out.push_str(rest);
    out
}

/// Formats a log line's message, fields and spans [`without_keywords`].
pub struct Fields;

impl<'w> FormatFields<'w> for Fields {
    fn format_fields<R: RecordFields>(&self, mut writer: Writer<'w>, fields: R) -> fmt::Result {
        let mut text = String::new();
        DefaultFields::new().format_fields(Writer::new(&mut text), fields)?;
        writer.write_str(&without_keywords(&text))
    }
}

#[cfg(test)]
mod tests {
    use super::without_keywords;

    #[test]
    fn keywords_leave_an_address_and_the_rest_stays() {
        for (text, want) in [
            (
                "PUT https://loom.test/_matrix/client/v3/pushrules/global/content/kiln/enabled: 502",
                "PUT https://loom.test/_matrix/client/v3/pushrules/global/content/…/enabled: 502",
            ),
            (
                "url (http://loom.test/pushrules/global/content/a%20kiln) and \"/pushrules/global/content/k'n,x\" too",
                "url (http://loom.test/pushrules/global/content/… and \"/pushrules/global/content/…\" too",
            ),
            (
                "/pushrules/global/room/!a:loom.test stays",
                "/pushrules/global/room/!a:loom.test stays",
            ),
        ] {
            assert_eq!(without_keywords(text), want);
        }
    }
}
