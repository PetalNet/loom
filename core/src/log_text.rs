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
    cut_after(text, "/pushrules/global/content/", "/")
}

/// `text` without the pictures and files it names. One that failed to load
/// is named by its address in the HTTP client's logs, server and all (#118).
fn without_media(text: &str) -> String {
    // The version comes before `media` where signing in is asked for, and
    // after it elsewhere; r0 is for old servers.
    [
        "/media/thumbnail/",
        "/media/download/",
        "/media/v3/thumbnail/",
        "/media/v3/download/",
        "/media/r0/thumbnail/",
        "/media/r0/download/",
    ]
    .iter()
    .fold(text.to_owned(), |text, place| cut_after(&text, place, ""))
}

/// `text` with "…" for what follows each `place` in an address, up to one of
/// `ends` or anything an address never holds unescaped.
fn cut_after(text: &str, place: &str, ends: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(at) = rest.find(place) {
        let (before, word) = rest.split_at(at + place.len());
        out.push_str(before);
        out.push('…');
        let end = word
            .find(|c: char| {
                c.is_whitespace() || c.is_control() || "?#\"`<>{}\\".contains(c) || ends.contains(c)
            })
            .unwrap_or(word.len());
        rest = &word[end..];
    }
    out.push_str(rest);
    out
}

/// Formats a log line's message, fields and spans [`without_keywords`] and
/// [`without_media`].
pub struct Fields;

impl<'w> FormatFields<'w> for Fields {
    fn format_fields<R: RecordFields>(&self, mut writer: Writer<'w>, fields: R) -> fmt::Result {
        let mut text = String::new();
        DefaultFields::new().format_fields(Writer::new(&mut text), fields)?;
        writer.write_str(&without_media(&without_keywords(&text)))
    }
}

/// The log as the app writes it: what is left out is left out here too.
#[cfg(all(test, not(target_family = "wasm")))]
#[derive(Clone, Default)]
pub(crate) struct Written(std::sync::Arc<std::sync::Mutex<Vec<u8>>>);

#[cfg(all(test, not(target_family = "wasm")))]
impl Written {
    /// Keeps what this thread logs that passes `filter`, until the guard is
    /// dropped.
    pub(crate) fn here(filter: &str) -> (Self, tracing::subscriber::DefaultGuard) {
        use tracing_subscriber::{EnvFilter, filter::filter_fn, prelude::*};
        let log = Self::default();
        let writer = log.clone();
        let guard = tracing::subscriber::set_default(
            tracing_subscriber::registry()
                .with(
                    tracing_subscriber::fmt::layer()
                        .with_ansi(false)
                        .fmt_fields(Fields)
                        .with_writer(move || writer.clone())
                        .with_filter(filter_fn(|m| !left_out(m))),
                )
                .with(EnvFilter::new(filter)),
        );
        // Another test may have asked first, when nobody wanted the line.
        tracing::callsite::rebuild_interest_cache();
        (log, guard)
    }

    pub(crate) fn text(&self) -> String {
        String::from_utf8(self.0.lock().unwrap().clone()).unwrap()
    }
}

#[cfg(all(test, not(target_family = "wasm")))]
impl std::io::Write for Written {
    fn write(&mut self, bytes: &[u8]) -> std::io::Result<usize> {
        self.0.lock().unwrap().extend_from_slice(bytes);
        Ok(bytes.len())
    }
    fn flush(&mut self) -> std::io::Result<()> {
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::{without_keywords, without_media};

    #[test]
    fn an_address_does_not_tell_which_picture_it_is() {
        for (text, want) in [
            (
                "url: \"https://loom.test/_matrix/client/v1/media/thumbnail/far.test/face?width=96\" }",
                "url: \"https://loom.test/_matrix/client/v1/media/thumbnail/…?width=96\" }",
            ),
            (
                "GET https://loom.test/_matrix/media/v3/download/far.test/face failed",
                "GET https://loom.test/_matrix/media/v3/download/… failed",
            ),
            (
                "GET https://loom.test/_matrix/media/r0/thumbnail/far.test/face?width=96 failed",
                "GET https://loom.test/_matrix/media/r0/thumbnail/…?width=96 failed",
            ),
            (
                "GET https://loom.test/_matrix/media/r0/download/far.test/face failed",
                "GET https://loom.test/_matrix/media/r0/download/… failed",
            ),
            (
                "https://loom.test/_matrix/client/v1/media/config stays",
                "https://loom.test/_matrix/client/v1/media/config stays",
            ),
        ] {
            assert_eq!(without_media(text), want);
        }
    }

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
