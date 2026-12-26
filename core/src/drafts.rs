//! Unsent drafts, synced through Matrix room account data
//! (`dev.petalnet.loom.draft.v1`) so they follow the account to its other
//! devices and survive signing out (#413).
//!
//! Matrix has no draft event of its own; room account data is the standard
//! place for a user's private per-room state, and every client syncs it.
//! Account data is not encrypted by the server, so each draft is sealed with
//! the same key as the contact book (see `contacts`): only devices holding
//! this account's verified identity can read one. The homeserver sees that a
//! room has a draft entry, its length and when it changed, never its text.
//!
//! The payload is the app's own JSON. A cleared draft is written as a sealed
//! payload too, so another device can tell "sent or deleted since" from
//! "never written".
use super::{LoomClient, SdkResult};
use crate::contacts::{BookKey, Sealed};
use anyhow::{Result, anyhow, ensure};
use matrix_sdk::ruma::serde::Raw;

pub(crate) const DRAFT: &str = "dev.petalnet.loom.draft.v1";

// Text plus the message being replied to; far below the event size limit.
const MAX_BYTES: usize = 32 * 1024;

/// A draft is bound to its room, so the server cannot move one elsewhere.
fn name(room_id: &str) -> String {
    format!("{DRAFT}\n{room_id}")
}

fn seal(key: &BookKey, room_id: &str, data: &str) -> Result<Sealed> {
    ensure!(data.len() <= MAX_BYTES, "Draft too large to sync");
    key.seal(&name(room_id), data)
}

/// `None` for no entry, a deleted one (`{}`), or one sealed under an
/// identity this account has since replaced, which nobody can read again.
fn open(key: &BookKey, room_id: &str, content: &serde_json::Value) -> Result<Option<String>> {
    if content.get("ciphertext").is_none() {
        return Ok(None);
    }
    let sealed: Sealed =
        serde_json::from_value(content.clone()).map_err(|_| anyhow!("Invalid synced draft"))?;
    if sealed.key_id != key.key_id {
        return Ok(None);
    }
    key.open(&name(room_id), &sealed).map(Some)
}

impl LoomClient {
    async fn draft_key(&self) -> Result<BookKey> {
        Ok(self
            .derived_contact_key()
            .await?
            .ok_or_else(|| anyhow!("Device verification required"))?
            .book)
    }

    /// The room's synced draft as last received from the server, or `None`.
    /// Reads the local store only, so it is safe to call on opening a chat.
    pub async fn read_draft(&self, room_id: &str) -> Result<Option<String>> {
        let Some(raw) = self.room(room_id)?.account_data(DRAFT.into()).await.sdk()? else {
            return Ok(None);
        };
        let event: serde_json::Value = serde_json::from_str(raw.json().get())?;
        open(&self.draft_key().await?, room_id, &event["content"])
    }

    /// Replaces the room's synced draft. Fails on a device that has not been
    /// verified, which leaves the draft on that device only.
    pub async fn write_draft(&self, room_id: &str, data: &str) -> Result<()> {
        let room = self.room(room_id)?;
        let sealed = seal(&self.draft_key().await?, room_id, data)?;
        room.set_account_data_raw(DRAFT.into(), Raw::new(&sealed)?.cast_unchecked())
            .await
            .sdk()?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use base64::{Engine, engine::general_purpose::STANDARD_NO_PAD};

    fn key(seed: u8, public: &str) -> BookKey {
        BookKey::derive(public, &STANDARD_NO_PAD.encode([seed; 32])).unwrap()
    }

    #[test]
    fn another_verified_device_reads_the_draft_and_the_server_cannot() {
        let room = "!lobby:example.org";
        let data = r#"{"text":"Running ten minutes late","reply":null,"ts":7}"#;
        let sealed = serde_json::to_value(seal(&key(1, "pub"), room, data).unwrap()).unwrap();
        // With a space, which sealed text has nowhere by chance.
        assert!(!sealed.to_string().contains("minutes late"));
        // The same identity on a second device derives the same key.
        assert_eq!(
            open(&key(1, "pub"), room, &sealed).unwrap().as_deref(),
            Some(data)
        );
    }

    #[test]
    fn a_draft_cannot_be_moved_to_another_room() {
        let sealed =
            serde_json::to_value(seal(&key(1, "pub"), "!a:example.org", "{}").unwrap()).unwrap();
        assert!(open(&key(1, "pub"), "!b:example.org", &sealed).is_err());
    }

    #[test]
    fn missing_deleted_and_replaced_identity_drafts_read_as_none() {
        let k = key(1, "pub");
        assert_eq!(open(&k, "!a:x", &serde_json::Value::Null).unwrap(), None);
        assert_eq!(open(&k, "!a:x", &serde_json::json!({})).unwrap(), None);
        let old = serde_json::to_value(seal(&key(2, "old"), "!a:x", "{}").unwrap()).unwrap();
        assert_eq!(open(&k, "!a:x", &old).unwrap(), None);
    }

    #[test]
    fn an_oversized_draft_is_refused() {
        assert!(seal(&key(1, "pub"), "!a:x", &"x".repeat(MAX_BYTES + 1)).is_err());
    }
}
