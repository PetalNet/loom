//! The SDK owns all secret storage encryption and authentication. Keep the
//! unlocked handle inside the session; never persist a recovery key in UI prefs.
use super::{LoomClient, SdkResult};
use anyhow::{Result, ensure};
use matrix_sdk::{encryption::secret_storage::SecretStore, ruma::TransactionId};
use serde::{Deserialize, Serialize};
use std::sync::Arc;

const BOOK: &str = "dev.petalnet.loom.contacts.v1";

// Leave room for the SDK's base64, authentication data and JSON envelope.
// Keep old single-event books readable, including an intentionally empty book.
const CHUNK: usize = 32 * 1024;
const MAX_BYTES: usize = 32 * 1024 * 1024;
const MAX_PARTS: usize = MAX_BYTES / (CHUNK - 3) + 1;
const MANIFEST: &str = "loom-contacts-chunks-v2\n";
const WRITER: &[u8] = b"dev.petalnet.loom.contact-writer.v2";
// One main/background writer at a time inside a process. Other devices use
// independent opaque slots, so staging can never overwrite their active data.
static WRITE_LOCK: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

#[derive(Serialize, Deserialize)]
struct Manifest {
    writer: String,
    generation: String,
    bank: u8,
    bytes: usize,
    parts: usize,
}

fn opaque(id: &str) -> bool {
    (1..=64).contains(&id.len()) && id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-')
}

impl Manifest {
    fn parse(head: &str) -> Result<Option<Self>> {
        ensure!(head.len() <= MAX_BYTES, "Contact book too large");
        let Some(raw) = head.strip_prefix(MANIFEST) else {
            ensure!(head.trim_start().starts_with('{'), "Invalid contact book");
            return Ok(None);
        };
        ensure!(raw.len() <= 512, "Invalid contact manifest");
        let m: Self =
            serde_json::from_str(raw).map_err(|_| anyhow::anyhow!("Invalid contact manifest"))?;
        ensure!(
            opaque(&m.writer)
                && opaque(&m.generation)
                && m.bank < 2
                && (CHUNK + 1..=MAX_BYTES).contains(&m.bytes)
                && (2..=MAX_PARTS).contains(&m.parts)
                && m.parts * CHUNK >= m.bytes
                && (m.parts - 1) * (CHUNK - 3) < m.bytes,
            "Invalid contact manifest"
        );
        Ok(Some(m))
    }

    fn stage(data: &str, writer: String, previous: Option<&Self>) -> Result<Self> {
        ensure!(
            opaque(&writer) && data.len() <= MAX_BYTES,
            "Invalid contact upload"
        );
        let bank = previous
            .filter(|p| p.writer == writer)
            .map_or(0, |p| 1 - p.bank);
        Ok(Self {
            writer,
            generation: TransactionId::new().to_string(),
            bank,
            bytes: data.len(),
            parts: chunks(data).count(),
        })
    }

    fn head(&self) -> Result<String> {
        Ok(format!("{MANIFEST}{}", serde_json::to_string(self)?))
    }

    fn name(&self, index: usize) -> String {
        // These keys are visible to the homeserver. No handles, device IDs,
        // contact IDs, profile names or hashes of contact data belong here.
        format!("{BOOK}.chunk.{}.{}.{index}", self.writer, self.bank)
    }

    fn encode(&self, index: usize, part: &str) -> String {
        format!("{}:{index}\n{part}", self.generation)
    }

    fn append(&self, output: &mut String, index: usize, value: &str) -> Result<()> {
        let prefix = format!("{}:{index}\n", self.generation);
        let part = value
            .strip_prefix(&prefix)
            .ok_or_else(|| anyhow::anyhow!("Contact snapshot changed"))?;
        ensure!(
            (1..=CHUNK).contains(&part.len())
                && output.len() + part.len() <= self.bytes
                && (index + 1 == self.parts || part.len() >= CHUNK - 3),
            "Invalid contact chunk"
        );
        output.push_str(part);
        Ok(())
    }
}

// SecretStore accepts UTF-8. Split at character boundaries without base64
// encoding the already-encoded photos a second time.
fn chunks(mut data: &str) -> impl Iterator<Item = &str> {
    std::iter::from_fn(move || {
        if data.is_empty() {
            return None;
        }
        let (next, rest) = data.split_at(data.floor_char_boundary(CHUNK));
        data = rest;
        Some(next)
    })
}

impl LoomClient {
    pub async fn unlock_contacts(&self, key: &str) -> Result<()> {
        let store = self
            .client
            .encryption()
            .secret_storage()
            .open_secret_store(&key.trim().replace('-', " "))
            .await
            .sdk()?;
        *self.contact_store.lock().unwrap() = Some(Arc::new(store));
        Ok(())
    }

    async fn contacts_store(&self) -> Result<Arc<SecretStore>> {
        let store = self
            .contact_store
            .lock()
            .unwrap()
            .clone()
            .ok_or_else(|| anyhow::anyhow!("Unlock contact sync with recovery"))?;
        ensure!(
            self.e2ee_status().await?.device_verified,
            "Device verification required"
        );
        Ok(store)
    }

    async fn contact_head(&self, store: &SecretStore) -> Result<Option<String>> {
        let data = store.get_secret(BOOK).await.sdk()?;
        if data.is_none() {
            // An event under a different secret-storage key is not an empty book.
            ensure!(
                self.client
                    .account()
                    .fetch_account_data(BOOK.into())
                    .await
                    .sdk()?
                    .is_none(),
                "Contact store key changed"
            );
        }
        Ok(data)
    }

    pub async fn read_contacts(&self) -> Result<Option<String>> {
        let store = self.contacts_store().await?;
        let Some(head) = self.contact_head(&store).await? else {
            return Ok(None);
        };
        let Some(m) = Manifest::parse(&head)? else {
            return Ok(Some(head));
        };
        let mut data = String::with_capacity(m.bytes);
        for index in 0..m.parts {
            let value = store
                .get_secret(m.name(index))
                .await
                .sdk()?
                .ok_or_else(|| anyhow::anyhow!("Missing contact chunk"))?;
            m.append(&mut data, index, &value)?;
        }
        ensure!(data.len() == m.bytes, "Incomplete contact snapshot");
        Ok(Some(data))
    }

    pub async fn write_contacts(&self, data: &str) -> Result<()> {
        ensure!(
            data.len() <= MAX_BYTES && data.trim_start().starts_with('{'),
            "Invalid or oversized contact book"
        );
        let _guard = WRITE_LOCK.lock().await;
        let store = self.contacts_store().await?;
        let previous = self.contact_head(&store).await?;
        let old = previous
            .as_deref()
            .map(Manifest::parse)
            .transpose()?
            .flatten();
        if data.len() <= CHUNK {
            store.put_secret(BOOK, data).await.sdk()?;
            return Ok(());
        }
        let state = self.client.state_store();
        let writer = match state.get_custom_value(WRITER).await.sdk()? {
            Some(bytes) => {
                String::from_utf8(bytes).map_err(|_| anyhow::anyhow!("Invalid contact writer"))?
            }
            None => {
                let id = TransactionId::new().to_string();
                state
                    .set_custom_value_no_read(WRITER, id.as_bytes().to_vec())
                    .await
                    .sdk()?;
                id
            }
        };
        let m = Manifest::stage(data, writer, old.as_ref())?;
        for (index, part) in chunks(data).enumerate() {
            store
                .put_secret(m.name(index), &m.encode(index, part))
                .await
                .sdk()?;
        }
        // Publish the encrypted pointer last. Matrix account data has no CAS,
        // so recheck after a long upload and retry through the normal merge
        // loop if another device has advanced the book in the meantime.
        let current = self.contacts_store().await?;
        ensure!(
            Arc::ptr_eq(&current, &store) && self.contact_head(&store).await? == previous,
            "Contact snapshot changed during upload"
        );
        store.put_secret(BOOK, &m.head()?).await.sdk()?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn utf8_and_large_photo_round_trip_without_identity_in_names() {
        let data = format!("{}🌍{}", "x".repeat(CHUNK - 1), "a".repeat(CHUNK * 3));
        let m = Manifest::stage(&data, "opaque".into(), None).unwrap();
        let parsed = Manifest::parse(&m.head().unwrap()).unwrap().unwrap();
        let mut out = String::new();
        for (i, part) in chunks(&data).enumerate() {
            assert_eq!(m.name(i), format!("{BOOK}.chunk.opaque.0.{i}"));
            parsed.append(&mut out, i, &m.encode(i, part)).unwrap();
        }
        assert_eq!(out, data);
        assert_eq!(parsed.parts, 5);
        assert!(
            Manifest::parse(r#"{"version":1,"fields":{}}"#)
                .unwrap()
                .is_none()
        );
    }

    #[test]
    fn failed_staging_preserves_published_chunks_and_retries_reject_stale_parts() {
        let data = "x".repeat(CHUNK + 17);
        let old = Manifest::stage(&data, "one".into(), None).unwrap();
        let attempt = Manifest::stage(&data, "one".into(), Some(&old)).unwrap();
        let retry = Manifest::stage(&data, "one".into(), Some(&old)).unwrap();
        let peer = Manifest::stage(&data, "two".into(), Some(&old)).unwrap();
        for (i, part) in chunks(&data).enumerate() {
            assert_ne!(attempt.name(i), old.name(i));
            assert_ne!(peer.name(i), attempt.name(i));
            assert_eq!(retry.name(i), attempt.name(i));
            assert!(
                retry
                    .append(&mut String::new(), i, &attempt.encode(i, part))
                    .is_err()
            );
            assert!(
                retry
                    .append(&mut String::new(), i, &retry.encode(i + 1, part))
                    .is_err()
            );
        }
    }

    #[test]
    fn refuses_unbounded_or_malformed_manifest_before_allocation() {
        let mut m = Manifest::stage(&"x".repeat(CHUNK + 1), "one".into(), None).unwrap();
        m.parts = usize::MAX;
        assert!(Manifest::parse(&m.head().unwrap()).is_err());
        m.parts = 2;
        m.bytes = MAX_BYTES + 1;
        assert!(Manifest::parse(&m.head().unwrap()).is_err());
        m.bytes = CHUNK + 1;
        m.writer = "bad/name".into();
        assert!(Manifest::parse(&m.head().unwrap()).is_err());
    }
}
