//! Carry only the opaque MSC4564 extension to the account's contact book.
//! The book has the final say, including explicit opt-outs from wildcard rules.
use serde::Deserialize;
use serde_json::value::RawValue;

#[derive(Deserialize)]
struct Envelope<'a> {
    #[serde(borrow)]
    content: Fields<'a>,
}

#[derive(Deserialize)]
struct Fields<'a> {
    #[serde(borrow, rename = "m.agent")]
    stable: Option<&'a RawValue>,
    #[serde(borrow, rename = "org.fluxchat.agent")]
    unstable: Option<&'a RawValue>,
    #[serde(borrow, rename = "m.new_content")]
    replacement: Option<&'a RawValue>,
}

/// Only the SDK's accepted edit may replace the original. An edit without
/// the extension clears it, even if the fallback still contains an old claim.
pub(crate) fn envelope(json: &str, edited: bool) -> Option<String> {
    let mut fields = serde_json::from_str::<Envelope>(json).ok()?.content;
    if edited {
        fields = serde_json::from_str(fields.replacement?.get()).ok()?;
    }
    let raw = fields.stable.or(fields.unstable)?.get();
    (raw.len() <= 8192 && raw.starts_with('{')).then(|| raw.to_owned())
}

#[cfg(test)]
mod tests {
    use super::envelope;

    #[test]
    fn only_the_effective_content_crosses_the_bridge() {
        let event = r#"{"content":{"body":"fallback","org.fluxchat.agent":{"state":"working"},"m.new_content":{"m.agent":{"state":"done"},"org.fluxchat.agent":{"state":"failed"}}}}"#;
        assert_eq!(
            envelope(event, false).as_deref(),
            Some(r#"{"state":"working"}"#)
        );
        assert_eq!(
            envelope(event, true).as_deref(),
            Some(r#"{"state":"done"}"#)
        );
        assert_eq!(
            envelope(r#"{"content":{"m.agent":{},"m.new_content":{}}}"#, true),
            None
        );
        assert_eq!(envelope(r#"{"content":{"m.agent":[]}}"#, false), None);
        let large = serde_json::json!({"content":{"m.agent":{"step":"a".repeat(8192)}}});
        assert_eq!(envelope(&large.to_string(), false), None);
    }
}
