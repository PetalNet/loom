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
use super::{LoomClient, SdkResult, SubscriptionStop};
use crate::contacts::{BookKey, Sealed};
use anyhow::{Result, anyhow, ensure};
use matrix_sdk::ruma::{
    OwnedRoomId,
    api::{client::config::get_room_account_data, error::ErrorKind},
    events::AnyRoomAccountDataEvent,
    serde::Raw,
};
use matrix_sdk_common::{SendOutsideWasm, SyncOutsideWasm};
use tokio::sync::broadcast::{Sender, error::RecvError};

pub(crate) const DRAFT: &str = "dev.petalnet.loom.draft.v1";

// Text plus the message being replied to; far below the event size limit.
const MAX_BYTES: usize = 32 * 1024;

/// The rooms whose synced draft a sync changed, or None where any may have:
/// this device can read them only now, or a sync's own word was missed.
pub(crate) type Changes = Sender<Option<OwnedRoomId>>;

/// Whether a room's account data from a sync has its draft in it.
pub(crate) fn among(data: &[Raw<AnyRoomAccountDataEvent>]) -> bool {
    data.iter()
        .any(|event| matches!(event.get_field::<String>("type"), Ok(Some(kind)) if kind == DRAFT))
}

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

    /// The same, asked of the server: another device may have written one that
    /// no sync has brought here yet. Asked before a draft is replaced.
    pub async fn fetch_draft(&self, room_id: &str) -> Result<Option<String>> {
        let room = self.room(room_id)?;
        let key = self.draft_key().await?;
        let request = get_room_account_data::v3::Request::new(
            room.own_user_id().to_owned(),
            room.room_id().to_owned(),
            DRAFT.into(),
        );
        let content = match self.client.send(request).await {
            Ok(response) => serde_json::from_str(response.account_data.json().get())?,
            Err(e) if e.client_api_error_kind() == Some(&ErrorKind::NotFound) => return Ok(None),
            Err(e) => return Err(e).sdk(),
        };
        // One that can't be opened is lost to every device; the next replaces
        // it.
        Ok(open(&key, room_id, &content).unwrap_or(None))
    }

    /// Calls `on_change` with a room whenever a sync brought a new draft for
    /// it, in the sync loop or for a push, and with None when any room's may
    /// be new or readable only now.
    pub async fn subscribe_drafts_until(
        &self,
        stop: SubscriptionStop,
        on_change: impl Fn(Option<String>) -> bool + SendOutsideWasm + SyncOutsideWasm + 'static,
    ) -> Result<()> {
        let mut changes = self.drafts.subscribe();
        self.spawn_subscription(stop, async move {
            loop {
                let room = match changes.recv().await {
                    Ok(room) => room.map(|id| id.to_string()),
                    Err(RecvError::Lagged(_)) => None,
                    Err(RecvError::Closed) => break,
                };
                if !on_change(room) {
                    break;
                }
            }
        });
        Ok(())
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

    #[cfg(not(target_family = "wasm"))]
    mod syncing {
        use super::*;
        use matrix_sdk::test_utils::mocks::MatrixMockServer;
        use serde_json::{Value, json};
        use tokio::sync::mpsc::UnboundedReceiver;

        async fn sync(server: &MatrixMockServer, loom: &LoomClient, body: Value) {
            let _sync = server
                .mock_sync()
                .respond_with_code_and_json(200, body)
                .mount_as_scoped()
                .await;
            loom.catch_up().await.unwrap();
        }

        async fn listening(loom: &LoomClient) -> UnboundedReceiver<Option<String>> {
            let (tx, rx) = tokio::sync::mpsc::unbounded_channel();
            loom.subscribe_drafts_until(Default::default(), move |room| tx.send(room).is_ok())
                .await
                .unwrap();
            rx
        }

        async fn told(rx: &mut UnboundedReceiver<Option<String>>) -> Option<String> {
            let wait = std::time::Duration::from_secs(5);
            tokio::time::timeout(wait, rx.recv())
                .await
                .expect("told of a draft")
                .unwrap()
        }

        /// A push's short sync is the only one to see its response (#453).
        #[tokio::test]
        async fn a_sync_names_the_rooms_whose_draft_changed_and_no_others() {
            let server = crate::tests::own_server().await;
            let client = server.client_builder().build().await;
            let loom = LoomClient::new(client, std::env::temp_dir());
            let mut rx = listening(&loom).await;
            let data = |kind: &str| {
                json!({"account_data": {"events": [
                {"type": kind, "content": {"event_id": "$a"}}]}})
            };
            sync(
                &server,
                &loom,
                json!({"next_batch": "one", "rooms": {"join": {
                    "!read:loom.test": data("m.fully_read"),
                    "!drafted:loom.test": data(DRAFT),
                }}}),
            )
            .await;
            assert_eq!(told(&mut rx).await.as_deref(), Some("!drafted:loom.test"));
            sync(
                &server,
                &loom,
                json!({"next_batch": "two", "rooms": {"join": {
                    "!drafted:loom.test": data("m.fully_read"),
                }}}),
            )
            .await;
            assert!(rx.try_recv().is_err(), "no draft in that one");
            loom.stop().await;
        }

        #[tokio::test]
        async fn a_verified_device_looks_at_every_draft_again() {
            let server = crate::tests::own_server().await;
            let client = server.client_builder().build().await;
            let loom = LoomClient::new(client, std::env::temp_dir());
            let mut rx = listening(&loom).await;
            loom.notify_contacts_changed();
            assert_eq!(told(&mut rx).await, None);
            loom.stop().await;
        }
    }
}
