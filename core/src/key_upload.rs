//! Whether every message key this device holds is in the account's key backup.
//!
//! The SDK's `BackupState::Enabled` only says that keys are being uploaded,
//! not that all of them have been. How many have not is in the crypto store,
//! which the SDK itself uploads from, and is known without a connection.
//! It doesn't say that the server still has the backup: with nothing left to
//! upload the SDK never finds out, so the server is asked.
use crate::{LoomClient, SubscriptionStop};
use anyhow::Result;
use futures_util::StreamExt;
use matrix_sdk::{
    Client,
    config::RequestConfig,
    encryption::backups::BackupState,
    ruma::api::{client::backup::get_latest_backup_info, error::ErrorKind},
};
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
use tokio::sync::watch;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum KeyUploadState {
    /// This device uploads to no backup.
    Off,
    /// The server no longer has the backup this device uploaded to, and no
    /// other.
    Gone,
    /// The account has another backup than the one this device uploads to.
    Replaced,
    /// Some keys are not backed up, or it is not known yet, and this is
    /// being worked on.
    Uploading,
    /// Every key this device has now is in the backup, which the server had
    /// when it was asked.
    Done,
    /// Every key was uploaded, but the server could not be asked whether it
    /// still has the backup.
    Unchecked,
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
/// How long until the store is looked at again while keys are uploaded: one
/// that arrives is not told of until its upload begins.
const LOOK: Duration = Duration::from_secs(1);
/// The same when nothing is being worked on. Each look reads every key, and
/// an upload that begins or ends is told of anyway.
const RARELY: Duration = Duration::from_secs(10);
/// How long the server has to say which backup it has.
const ANSWER: Duration = Duration::from_secs(10);

/// What the server says of the backup this device uploads to.
#[derive(Clone, Copy, PartialEq)]
enum OnServer {
    Same,
    Another,
    None,
    Unknown,
}

impl LoomClient {
    /// Has the keys uploaded that are not backed up yet, for a limited time,
    /// asks the server once whether it still has the backup, and calls `on_change` with how that stands, now and whenever it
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
    let look = async || match &store {
        Some(store) => keys_left(&**store).await.unwrap_or_else(|e| {
            tracing::debug!("not known how many keys are backed up: {e:#}");
            None
        }),
        None => None,
    };
    let ended = AtomicBool::new(false);
    let all_sent = AtomicBool::new(false);
    let push = async {
        let tries = async {
            loop {
                if backups.state() == BackupState::Enabled && !all_sent.load(Relaxed) {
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
    // The backup this device uploads to, or did until it was turned off.
    let (backup, mut asked) = watch::channel(None::<String>);
    let (answer, mut answered) = watch::channel(None);
    // Once for each backup, and beside the rest: nothing waits for it.
    let ask = async {
        loop {
            let version = asked.borrow_and_update().clone();
            if let Some(version) = version {
                let there = on_server(client, &version).await;
                answer.send_replace(Some((version, there)));
            }
            if asked.changed().await.is_err() {
                std::future::pending::<()>().await;
            }
        }
    };
    let follow = async {
        let mut progress = pin!(backups.wait_for_steady_state().subscribe_to_progress());
        let mut states = pin!(backups.state_stream());
        let mut told = None;
        loop {
            let found = match backups.state() {
                BackupState::Enabled => look().await,
                _ => None,
            };
            let on = backups.state() == BackupState::Enabled;
            let left = found.as_ref().map(|(_, left)| *left);
            all_sent.store(left == Some(0), Relaxed);
            if let Some((version, _)) = found {
                backup.send_if_modified(|now| {
                    let new = now.as_ref() != Some(&version);
                    if new {
                        *now = Some(version);
                    }
                    new
                });
            }
            let there = match &*answered.borrow_and_update() {
                Some((version, there)) if backup.borrow().as_ref() == Some(version) => Some(*there),
                _ => None,
            };
            let state = match there {
                // Also once the SDK has found out and turned it off.
                Some(OnServer::None) => KeyUploadState::Gone,
                Some(OnServer::Another) => KeyUploadState::Replaced,
                _ if !on => KeyUploadState::Off,
                Some(OnServer::Same) if left == Some(0) => KeyUploadState::Done,
                Some(OnServer::Unknown) if left == Some(0) => KeyUploadState::Unchecked,
                None if left == Some(0) => KeyUploadState::Uploading,
                _ if ended.load(Relaxed) => KeyUploadState::Unfinished,
                _ => KeyUploadState::Uploading,
            };
            let left = match state {
                KeyUploadState::Done => left,
                KeyUploadState::Uploading | KeyUploadState::Unfinished => left.filter(|n| *n > 0),
                _ => None,
            };
            let now = KeyUpload { state, left };
            if told != Some(now) {
                if !on_change(now) {
                    return;
                }
                told = Some(now);
            }
            let again = match state {
                KeyUploadState::Uploading => LOOK,
                _ => RARELY,
            };
            tokio::select! {
                _ = progress.next() => {},
                _ = states.next() => {},
                _ = answered.changed() => {},
                () = sleep(again) => {},
            }
        }
    };
    tokio::select! {
        () = push => {},
        () = ask => {},
        () = follow => {},
    }
}

/// The backup this device uploads to, and how many of the store's keys are
/// not in it. None when it uploads to none.
async fn keys_left(store: &DynCryptoStore) -> Result<Option<(String, u32)>> {
    let Some(version) = store.load_backup_keys().await?.backup_version else {
        return Ok(None);
    };
    let counts = store.inbound_group_session_counts(Some(&version)).await?;
    let left = counts.total.saturating_sub(counts.backed_up);
    Ok(Some((version, left.try_into().unwrap_or(u32::MAX))))
}

/// Asks the server which backup the account has now.
async fn on_server(client: &Client, version: &str) -> OnServer {
    let asked = client
        .send(get_latest_backup_info::v3::Request::new())
        .with_request_config(RequestConfig::new().disable_retry());
    match timeout(asked.into_future(), ANSWER).await {
        Ok(Ok(now)) if now.version == version => OnServer::Same,
        Ok(Ok(_)) => OnServer::Another,
        Ok(Err(e)) if e.client_api_error_kind() == Some(&ErrorKind::NotFound) => OnServer::None,
        Ok(Err(e)) => {
            tracing::debug!("the server did not say which key backup it has: {e:#}");
            OnServer::Unknown
        }
        Err(_) => OnServer::Unknown,
    }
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
    use std::sync::Mutex;
    use tokio::sync::mpsc;
    use wiremock::{
        Mock, ResponseTemplate,
        matchers::{method, path_regex},
    };

    const LONG: Duration = Duration::from_secs(60);

    struct Device {
        server: MatrixMockServer,
        client: Client,
        store: Arc<DynCryptoStore>,
        /// Whether the server takes keys.
        takes: Arc<AtomicBool>,
        /// What the server says when asked for its backup.
        backup: Arc<Mutex<ResponseTemplate>>,
    }

    fn json_answer(status: u16, body: serde_json::Value) -> ResponseTemplate {
        ResponseTemplate::new(status).set_body_json(body)
    }

    fn no_backup() -> ResponseTemplate {
        json_answer(404, json!({"errcode": "M_NOT_FOUND", "error": "none"}))
    }

    fn backup(version: &str) -> ResponseTemplate {
        let auth = json!({
            "public_key": "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQ",
            "signatures": {},
        });
        json_answer(
            200,
            json!({
                "algorithm": "m.megolm_backup.v1.curve25519-aes-sha2",
                "auth_data": auth, "count": 1, "etag": "a", "version": version,
            }),
        )
    }

    /// A device that uploads to backup 1.
    async fn device() -> Device {
        let server = MatrixMockServer::new().await;
        server.mock_crypto_endpoints_preset().await;
        let takes = Arc::new(AtomicBool::new(true));
        let backups = Arc::new(Mutex::new(no_backup()));
        let mock = |verb: &str, path: &str| Mock::given(method(verb)).and(path_regex(path));
        let now = backups.clone();
        mock("GET", "/room_keys/version$")
            .respond_with(move |_: &wiremock::Request| now.lock().unwrap().clone())
            .mount(server.server())
            .await;
        mock("POST", "/room_keys/version$")
            .respond_with(json_answer(200, json!({"version": "1"})))
            .mount(server.server())
            .await;
        mock("DELETE", "/room_keys/version/1$")
            .respond_with(json_answer(200, json!({})))
            .mount(server.server())
            .await;
        let open = takes.clone();
        mock("PUT", "/room_keys/keys$")
            .respond_with(move |_: &wiremock::Request| {
                if open.load(Relaxed) {
                    json_answer(200, json!({"count": 1, "etag": "a"}))
                } else {
                    json_answer(403, json!({"errcode": "M_FORBIDDEN", "error": "no"}))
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
        *backups.lock().unwrap() = backup("1");
        Device {
            server,
            client,
            store,
            takes,
            backup: backups,
        }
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

    /// What is told once nothing is being worked on.
    async fn settled(told: &mut mpsc::UnboundedReceiver<KeyUpload>) -> KeyUpload {
        loop {
            let now = next(told).await;
            if now.state != KeyUploadState::Uploading {
                return now;
            }
        }
    }

    /// Whether nothing is told for a while in which the store used to be
    /// looked at again and again.
    async fn quiet(told: &mut mpsc::UnboundedReceiver<KeyUpload>) -> bool {
        let wait = Duration::from_secs(4);
        tokio::time::timeout(wait, told.recv()).await.is_err()
    }

    #[tokio::test]
    async fn a_backup_that_is_on_is_not_done_until_every_key_is_in_it() {
        let d = device().await;
        d.takes.store(false, Relaxed);
        new_key(&d.client).await;
        let state = d.client.encryption().backups().state();
        assert_eq!(state, BackupState::Enabled);
        let mut told = followed(&d.client, Some(d.store), LONG);
        assert_eq!(
            next(&mut told).await,
            is(KeyUploadState::Uploading, Some(1))
        );
        // It is tried again by itself.
        d.takes.store(true, Relaxed);
        assert_eq!(settled(&mut told).await, is(KeyUploadState::Done, Some(0)));
    }

    #[tokio::test]
    async fn an_upload_that_had_its_chance_is_unfinished_and_later_done() {
        let d = device().await;
        d.takes.store(false, Relaxed);
        new_key(&d.client).await;
        let mut told = followed(&d.client, Some(d.store), Duration::from_millis(300));
        assert_eq!(next(&mut told).await.state, KeyUploadState::Uploading);
        assert_eq!(
            next(&mut told).await,
            is(KeyUploadState::Unfinished, Some(1))
        );
        // The SDK uploads after a sync too, which is seen just the same.
        d.takes.store(true, Relaxed);
        let backups = d.client.encryption().backups();
        backups.wait_for_steady_state().await.unwrap();
        assert_eq!(next(&mut told).await, is(KeyUploadState::Done, Some(0)));
        // Nor is a key that comes later passed over, but it isn't looked for
        // all the time: that reads every key.
        d.takes.store(false, Relaxed);
        d.client
            .olm_machine_for_testing()
            .await
            .as_ref()
            .unwrap()
            .discard_room_key(room_id!("!walks:loom.test"))
            .await
            .unwrap();
        new_key(&d.client).await;
        assert!(quiet(&mut told).await);
        assert_eq!(
            next(&mut told).await,
            is(KeyUploadState::Unfinished, Some(1))
        );
    }

    #[tokio::test]
    async fn what_is_not_known_is_never_called_done() {
        let d = device().await;
        let mut told = followed(&d.client, None, Duration::from_millis(300));
        assert_eq!(next(&mut told).await, is(KeyUploadState::Uploading, None));
        assert_eq!(next(&mut told).await, is(KeyUploadState::Unfinished, None));
        d.client.encryption().backups().disable().await.unwrap();
        assert_eq!(next(&mut told).await, is(KeyUploadState::Off, None));
    }

    /// Nothing is left to upload in any of these, so the SDK never finds out.
    #[tokio::test]
    async fn a_backup_the_server_no_longer_has_is_not_done() {
        for (answer, state) in [
            (backup("1"), KeyUploadState::Done),
            (no_backup(), KeyUploadState::Gone),
            (backup("2"), KeyUploadState::Replaced),
            (
                json_answer(502, json!({"error": "down"})),
                KeyUploadState::Unchecked,
            ),
            // Not the server's own word for there being none.
            (ResponseTemplate::new(404), KeyUploadState::Unchecked),
        ] {
            let d = device().await;
            *d.backup.lock().unwrap() = answer;
            let mut told = followed(&d.client, Some(d.store), LONG);
            // Not before the server has answered.
            assert_eq!(next(&mut told).await, is(KeyUploadState::Uploading, None));
            assert_eq!(settled(&mut told).await.state, state);
        }
    }

    /// The upload finds out as well, and the SDK turns the backup off then.
    #[tokio::test]
    async fn a_backup_found_gone_by_the_upload_is_said_to_be_gone() {
        let d = device().await;
        *d.backup.lock().unwrap() = no_backup();
        new_key(&d.client).await;
        Mock::given(method("PUT"))
            .and(path_regex("/room_keys/keys$"))
            .respond_with(no_backup())
            .with_priority(1)
            .mount(d.server.server())
            .await;
        let mut told = followed(&d.client, Some(d.store), LONG);
        while next(&mut told).await.state != KeyUploadState::Gone {}
        let backups = d.client.encryption().backups();
        while backups.state() == BackupState::Enabled {
            sleep(Duration::from_millis(50)).await;
        }
        assert!(quiet(&mut told).await);
    }

    /// A server that doesn't answer holds nothing back.
    #[tokio::test]
    async fn a_server_that_is_slow_to_answer_leaves_the_count_running() {
        let d = device().await;
        d.takes.store(false, Relaxed);
        new_key(&d.client).await;
        let slow = backup("1").set_delay(LONG);
        *d.backup.lock().unwrap() = slow;
        let mut told = followed(&d.client, Some(d.store), Duration::from_millis(300));
        assert_eq!(
            next(&mut told).await,
            is(KeyUploadState::Uploading, Some(1))
        );
        assert_eq!(
            next(&mut told).await,
            is(KeyUploadState::Unfinished, Some(1))
        );
        d.takes.store(true, Relaxed);
        let backups = d.client.encryption().backups();
        backups.wait_for_steady_state().await.unwrap();
        assert_eq!(next(&mut told).await, is(KeyUploadState::Uploading, None));
        assert_eq!(next(&mut told).await, is(KeyUploadState::Unchecked, None));
    }
}
