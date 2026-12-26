//! Whether every message key this device holds is in the account's key backup.
//!
//! The SDK's `BackupState::Enabled` only says that keys are being uploaded,
//! not that all of them have been. How many have not is in the crypto store,
//! which the SDK itself uploads from, and is known without a connection.
use crate::{LoomClient, SubscriptionStop};
use anyhow::Result;
use futures_util::StreamExt;
use matrix_sdk::{Client, encryption::backups::BackupState};
use matrix_sdk_base::crypto::store::DynCryptoStore;
use matrix_sdk_common::{SendOutsideWasm, SyncOutsideWasm, sleep::sleep, timeout::timeout};
use std::{
    pin::pin,
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering::Relaxed},
    },
    time::Duration,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum KeyUploadState {
    /// This device uploads to no backup.
    Off,
    /// Some keys are not backed up, or it is not known yet, and this is
    /// being worked on.
    Uploading,
    /// Every key this device has now is backed up.
    Done,
    /// Some keys are still not backed up, or it could not be found out. The
    /// SDK goes on trying with each sync.
    Unfinished,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct KeyUpload {
    pub state: KeyUploadState,
    /// How many keys are not backed up, when that is known.
    pub left: Option<u32>,
}

/// How long the upload is pushed along for.
const CHANCE: Duration = Duration::from_secs(20);
/// How long after one try the next begins.
const AGAIN: Duration = Duration::from_secs(3);
/// How long until the store is looked at again: a key that arrives is not
/// told of until its upload begins.
const LOOK: Duration = Duration::from_secs(1);

impl LoomClient {
    /// Has the keys uploaded that are not backed up yet, for a limited time,
    /// and calls `on_change` with how that stands, now and whenever it
    /// changes, until it returns false or `stop` is cancelled.
    pub fn subscribe_key_upload_until(
        &self,
        stop: SubscriptionStop,
        on_change: impl Fn(KeyUpload) -> bool + SendOutsideWasm + SyncOutsideWasm + 'static,
    ) {
        let (client, store) = (self.client.clone(), self.crypto_store.clone());
        self.spawn_subscription(stop, async move {
            follow(&client, store, CHANCE, on_change).await;
        });
    }
}

async fn follow(
    client: &Client,
    store: Option<Arc<DynCryptoStore>>,
    chance: Duration,
    on_change: impl Fn(KeyUpload) -> bool,
) {
    let backups = client.encryption().backups();
    let left = async || match &store {
        Some(store) => keys_left(&**store).await.unwrap_or_else(|e| {
            tracing::debug!("not known how many keys are backed up: {e:#}");
            None
        }),
        None => None,
    };
    let ended = AtomicBool::new(false);
    let push = async {
        let tries = async {
            loop {
                if backups.state() == BackupState::Enabled && left().await != Some(0) {
                    // Wakes the SDK's upload task. How it went is in the store.
                    let _ = backups.wait_for_steady_state().await;
                }
                sleep(AGAIN).await;
            }
        };
        let _: Result<(), _> = timeout(tries, chance).await;
        ended.store(true, Relaxed);
        std::future::pending::<()>().await;
    };
    let watch = async {
        let mut progress = pin!(backups.wait_for_steady_state().subscribe_to_progress());
        let mut states = pin!(backups.state_stream());
        let mut told = None;
        loop {
            let left = left().await;
            // Read after the store, whose answer is of no use without one.
            let state = if backups.state() != BackupState::Enabled {
                KeyUploadState::Off
            } else if left == Some(0) {
                KeyUploadState::Done
            } else if ended.load(Relaxed) {
                KeyUploadState::Unfinished
            } else {
                KeyUploadState::Uploading
            };
            let left = left.filter(|_| state != KeyUploadState::Off);
            let now = KeyUpload { state, left };
            if told != Some(now) {
                if !on_change(now) {
                    return;
                }
                told = Some(now);
            }
            tokio::select! {
                _ = progress.next() => {},
                _ = states.next() => {},
                () = sleep(LOOK) => {},
            }
        }
    };
    tokio::select! {
        () = push => {},
        () = watch => {},
    }
}

/// How many of the store's keys are not in the backup this device uploads to.
/// None when it uploads to none.
async fn keys_left(store: &DynCryptoStore) -> Result<Option<u32>> {
    let Some(version) = store.load_backup_keys().await?.backup_version else {
        return Ok(None);
    };
    let counts = store.inbound_group_session_counts(Some(&version)).await?;
    let left = counts.total.saturating_sub(counts.backed_up);
    Ok(Some(left.try_into().unwrap_or(u32::MAX)))
}

#[cfg(all(test, not(target_family = "wasm")))]
mod tests {
    use super::*;
    use matrix_sdk::{ruma::room_id, test_utils::mocks::MatrixMockServer};
    use matrix_sdk_base::crypto::{
        EncryptionSettings,
        store::{IntoCryptoStore, MemoryStore},
    };
    use matrix_sdk_common::cross_process_lock::CrossProcessLockConfig::SingleProcess;
    use serde_json::json;
    use tokio::sync::mpsc;
    use wiremock::{
        Mock, ResponseTemplate,
        matchers::{method, path_regex},
    };

    const LONG: Duration = Duration::from_secs(60);

    /// A device whose backup the server takes keys for while `takes`.
    async fn device() -> (
        MatrixMockServer,
        Client,
        Arc<DynCryptoStore>,
        Arc<AtomicBool>,
    ) {
        let server = MatrixMockServer::new().await;
        server.mock_crypto_endpoints_preset().await;
        let takes = Arc::new(AtomicBool::new(true));
        let ok = |body| ResponseTemplate::new(200).set_body_json(body);
        let mock = |verb: &str, path: &str| Mock::given(method(verb)).and(path_regex(path));
        mock("GET", "/room_keys/version$")
            .respond_with(
                ResponseTemplate::new(404)
                    .set_body_json(json!({"errcode": "M_NOT_FOUND", "error": "none"})),
            )
            .mount(server.server())
            .await;
        mock("POST", "/room_keys/version$")
            .respond_with(ok(json!({"version": "1"})))
            .mount(server.server())
            .await;
        mock("DELETE", "/room_keys/version/1$")
            .respond_with(ok(json!({})))
            .mount(server.server())
            .await;
        let open = takes.clone();
        mock("PUT", "/room_keys/keys$")
            .respond_with(move |_: &wiremock::Request| {
                if open.load(Relaxed) {
                    ResponseTemplate::new(200).set_body_json(json!({"count": 1, "etag": "a"}))
                } else {
                    ResponseTemplate::new(403)
                        .set_body_json(json!({"errcode": "M_FORBIDDEN", "error": "no"}))
                }
            })
            .mount(server.server())
            .await;
        let store = MemoryStore::new().into_crypto_store();
        let stores =
            matrix_sdk::config::StoreConfig::new(SingleProcess).crypto_store(store.clone());
        let client = server
            .client_builder_for_crypto_end_to_end(
                matrix_sdk::ruma::user_id!("@mira:loom.test"),
                matrix_sdk::ruma::device_id!("FRESHDEVICE"),
            )
            .on_builder(|b| b.store_config(stores))
            .build()
            .await;
        client.encryption().backups().create().await.unwrap();
        (server, client, store, takes)
    }

    /// The key of the first message in a room.
    async fn new_key(client: &Client) {
        let machine = client.olm_machine_for_testing().await;
        let room = room_id!("!walks:loom.test");
        let nobody = std::iter::empty::<&matrix_sdk::ruma::UserId>();
        machine
            .as_ref()
            .unwrap()
            .share_room_key(room, nobody, EncryptionSettings::default())
            .await
            .unwrap();
    }

    /// Follows the upload, giving it a `chance`.
    fn followed(
        client: &Client,
        store: Option<Arc<DynCryptoStore>>,
        chance: Duration,
    ) -> mpsc::UnboundedReceiver<KeyUpload> {
        let (tell, told) = mpsc::unbounded_channel();
        let client = client.clone();
        tokio::spawn(async move {
            follow(&client, store, chance, |now| tell.send(now).is_ok()).await;
        });
        told
    }

    async fn next(told: &mut mpsc::UnboundedReceiver<KeyUpload>) -> KeyUpload {
        let next = tokio::time::timeout(Duration::from_secs(15), told.recv());
        next.await.expect("nothing was told").unwrap()
    }

    fn is(state: KeyUploadState, left: Option<u32>) -> KeyUpload {
        KeyUpload { state, left }
    }

    #[tokio::test]
    async fn a_backup_that_is_on_is_not_done_until_every_key_is_in_it() {
        let (_server, client, store, takes) = device().await;
        takes.store(false, Relaxed);
        new_key(&client).await;
        assert_eq!(client.encryption().backups().state(), BackupState::Enabled);
        let mut told = followed(&client, Some(store), LONG);
        assert_eq!(
            next(&mut told).await,
            is(KeyUploadState::Uploading, Some(1))
        );
        // It is tried again by itself.
        takes.store(true, Relaxed);
        assert_eq!(next(&mut told).await, is(KeyUploadState::Done, Some(0)));
    }

    #[tokio::test]
    async fn an_upload_that_had_its_chance_is_unfinished_and_later_done() {
        let (_server, client, store, takes) = device().await;
        takes.store(false, Relaxed);
        new_key(&client).await;
        let mut told = followed(&client, Some(store), Duration::from_millis(300));
        assert_eq!(next(&mut told).await.state, KeyUploadState::Uploading);
        assert_eq!(
            next(&mut told).await,
            is(KeyUploadState::Unfinished, Some(1))
        );
        // The SDK uploads after a sync too, which is seen just the same.
        takes.store(true, Relaxed);
        let backups = client.encryption().backups();
        backups.wait_for_steady_state().await.unwrap();
        assert_eq!(next(&mut told).await, is(KeyUploadState::Done, Some(0)));
        // Nor is a key that comes later passed over.
        takes.store(false, Relaxed);
        client
            .olm_machine_for_testing()
            .await
            .as_ref()
            .unwrap()
            .discard_room_key(room_id!("!walks:loom.test"))
            .await
            .unwrap();
        new_key(&client).await;
        assert_eq!(
            next(&mut told).await,
            is(KeyUploadState::Unfinished, Some(1))
        );
    }

    #[tokio::test]
    async fn what_is_not_known_is_never_called_done() {
        let (_server, client, _store, _takes) = device().await;
        let mut told = followed(&client, None, Duration::from_millis(300));
        assert_eq!(next(&mut told).await, is(KeyUploadState::Uploading, None));
        assert_eq!(next(&mut told).await, is(KeyUploadState::Unfinished, None));
        client.encryption().backups().disable().await.unwrap();
        assert_eq!(next(&mut told).await, is(KeyUploadState::Off, None));
    }
}
