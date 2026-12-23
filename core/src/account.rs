//! Matrix profile and session management. Provider logins remain separate.
use crate::{LoomClient, SdkResult};
use anyhow::{Result, ensure};
use matrix_sdk::ruma::{OwnedDeviceId, api::client::uiaa, presence::PresenceState};
use serde_json::json;

fn challenge(info: &uiaa::UiaaInfo) -> Result<String> {
    let stage = info.flows.iter().find_map(|flow| {
        let remaining = flow
            .stages
            .iter()
            .filter(|s| !info.completed.contains(s))
            .collect::<Vec<_>>();
        match remaining.as_slice() {
            [kind] if matches!(kind.as_str(), "m.login.password" | "m.login.dummy") => {
                Some(kind.as_str())
            }
            _ => None,
        }
    });
    Ok(json!({"stage":stage.unwrap_or("unsupported"),"session":info.session}).to_string())
}

impl LoomClient {
    pub async fn set_ghost_presence(&self, offline: bool) -> Result<()> {
        self.client
            .set_presence(
                if offline {
                    PresenceState::Offline
                } else {
                    PresenceState::Online
                },
                None,
                false,
            )
            .await
            .sdk()
    }

    pub async fn account_profile(&self) -> Result<String> {
        let account = self.client.account();
        Ok(json!({"name":account.get_display_name().await.sdk()?,
            "device": self.client.device_id(), "server":self.client.homeserver().host_str()})
        .to_string())
    }

    pub async fn update_display_name(&self, name: String) -> Result<()> {
        let name = name.trim();
        ensure!(!name.is_empty(), "Empty profile name");
        self.client
            .account()
            .set_display_name(Some(name))
            .await
            .sdk()
    }

    pub async fn update_avatar(&self, bytes: Vec<u8>) -> Result<()> {
        ensure!(
            bytes.len() <= 5 * 1024 * 1024,
            "Maximum avatar size is 5 MiB"
        );
        let image_type = if bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
            mime::IMAGE_PNG
        } else if bytes.starts_with(&[0xff, 0xd8, 0xff]) {
            mime::IMAGE_JPEG
        } else {
            anyhow::bail!("Expected a PNG or JPEG")
        };
        self.client
            .account()
            .upload_avatar(&image_type, bytes)
            .await
            .sdk()?;
        Ok(())
    }

    pub async fn account_devices(&self) -> Result<String> {
        let devices = self.client.devices().await.sdk()?.devices;
        Ok(serde_json::to_string(
            &devices
                .iter()
                .map(|d| {
                    json!({
                        "id":d.device_id, "name":d.display_name, "seen":d.last_seen_ts,
                        "current":self.client.device_id() == Some(d.device_id.as_ref())
                    })
                })
                .collect::<Vec<_>>(),
        )?)
    }

    pub async fn rename_session(&self, id: String, name: String) -> Result<()> {
        ensure!(
            !id.is_empty() && !name.trim().is_empty(),
            "Missing device or name"
        );
        self.client
            .rename_device(&OwnedDeviceId::from(id), name.trim())
            .await
            .sdk()?;
        Ok(())
    }

    /// Never serialize a password back to the UI or log a server error body.
    pub async fn revoke_session(
        &self,
        id: String,
        session: Option<String>,
        password: Option<String>,
        dummy: bool,
    ) -> Result<String> {
        let device = OwnedDeviceId::from(id);
        ensure!(
            self.client
                .device_id()
                .is_some_and(|current| current != &*device),
            "Use sign out on this device"
        );
        let auth = if let Some(password) = password {
            let mut data = uiaa::Password::new(
                uiaa::UserIdentifier::Matrix(uiaa::MatrixUserIdentifier::new(self.user_id())),
                password,
            );
            data.session = session;
            Some(uiaa::AuthData::Password(data))
        } else if dummy {
            let mut data = uiaa::Dummy::new();
            data.session = session;
            Some(uiaa::AuthData::Dummy(data))
        } else {
            None
        };
        match self.client.delete_devices(&[device], auth).await {
            Ok(_) => Ok(r#"{"stage":"done"}"#.into()),
            Err(e) => match e.as_uiaa_response() {
                Some(info) => challenge(info),
                None => anyhow::bail!("Device removal was not confirmed"),
            },
        }
    }

    pub(crate) const IGNORED: &'static str = "m.ignored_user_list";

    /// Reads the ignore list the store already has. Only the first call
    /// reads: after it /sync and [`Self::set_ignored`] keep the list, and
    /// the store lags a change this device has just made.
    pub(crate) async fn load_ignored(&self) {
        use matrix_sdk::ruma::events::GlobalAccountDataEventType as T;
        self.ignored_loaded
            .get_or_init(|| async {
                if let Ok(Some(raw)) = self
                    .client
                    .account()
                    .account_data_raw(T::from(Self::IGNORED))
                    .await
                    && let Ok(content) = raw.deserialize_as::<serde_json::Value>()
                {
                    Self::replace_ignored(&self.ignored, &content);
                }
            })
            .await;
    }

    /// Takes the server's `m.ignored_user_list` content as the whole list.
    pub(crate) fn replace_ignored(
        ignored: &tokio::sync::watch::Sender<std::collections::BTreeSet<String>>,
        content: &serde_json::Value,
    ) {
        let users: std::collections::BTreeSet<String> = content["ignored_users"]
            .as_object()
            .map(|users| users.keys().cloned().collect())
            .unwrap_or_default();
        ignored.send_if_modified(|current| {
            let changed = *current != users;
            if changed {
                *current = users;
            }
            changed
        });
    }

    /// The Matrix user IDs this account ignores, sorted.
    pub async fn ignored_users(&self) -> Vec<String> {
        self.load_ignored().await;
        self.ignored.borrow().iter().cloned().collect()
    }

    /// Adds a user to the account's ignore list or takes them off it. Their
    /// messages leave every open timeline at once and return when they are
    /// taken off.
    pub async fn set_ignored(&self, user_id: &str, on: bool) -> Result<()> {
        let user = matrix_sdk::ruma::UserId::parse(user_id.trim())
            .map_err(|_| anyhow::anyhow!("Not a Matrix user ID"))?;
        ensure!(
            self.client.user_id() != Some(&*user),
            "You cannot ignore yourself"
        );
        use matrix_sdk::ruma::events::GlobalAccountDataEventType as T;
        self.load_ignored().await;
        // The SDK's ignore_user builds the list from the store, which only
        // changes when /sync echoes the last change back: a second change
        // made before that would send the old list and undo the first. Build
        // it from this device's own copy, one change at a time.
        let _one = self.ignore_lock.lock().await;
        let id = user.to_string();
        let mut list = self.ignored.borrow().clone();
        let changed = if on {
            list.insert(id)
        } else {
            list.remove(&id)
        };
        if !changed {
            return Ok(());
        }
        // The raw content, so an ID the server holds that this SDK would
        // reject is sent back as it came.
        let users: serde_json::Map<String, serde_json::Value> = list
            .iter()
            .map(|u| (u.clone(), serde_json::json!({})))
            .collect();
        let content =
            matrix_sdk::ruma::serde::Raw::new(&serde_json::json!({"ignored_users": users}))?
                .cast_unchecked();
        self.client
            .account()
            .set_account_data_raw(T::from(Self::IGNORED), content)
            .await
            .sdk()?;
        self.ignored.send_if_modified(|current| {
            let changed = *current != list;
            *current = list;
            changed
        });
        Ok(())
    }

    /// Calls `on_change` with the ignore list now and whenever it changes,
    /// here or on another device, until it returns false.
    pub async fn subscribe_ignored_until(
        &self,
        stop: crate::SubscriptionStop,
        on_change: impl Fn(Vec<String>) -> bool
        + matrix_sdk_common::SendOutsideWasm
        + matrix_sdk_common::SyncOutsideWasm
        + 'static,
    ) -> Result<()> {
        self.load_ignored().await;
        let mut rx = self.ignored.subscribe();
        self.spawn_subscription(stop, async move {
            loop {
                let list = rx.borrow_and_update().iter().cloned().collect();
                if !on_change(list) || rx.changed().await.is_err() {
                    break;
                }
            }
        });
        Ok(())
    }

    pub async fn logout_here(&self) -> Result<()> {
        self.client.logout().await.sdk()?;
        self.stop().await;
        Ok(())
    }
}

#[cfg(all(test, not(target_family = "wasm")))]
mod tests {
    use super::*;
    #[test]
    fn challenges_only_offer_a_supported_remaining_stage() {
        for (steps, expected) in [
            (vec!["m.login.password"], "m.login.password"),
            (vec!["m.login.dummy"], "m.login.dummy"),
            (vec!["m.login.sso"], "unsupported"),
            (vec!["m.login.password", "m.login.sso"], "unsupported"),
        ] {
            let info: uiaa::UiaaInfo = serde_json::from_value(
                json!({"flows":[{"stages":steps}],"params":{},"session":"example"}),
            )
            .unwrap();
            let value: serde_json::Value =
                serde_json::from_str(&challenge(&info).unwrap()).unwrap();
            assert_eq!(value, json!({"stage":expected,"session":"example"}));
        }
    }

    #[tokio::test]
    async fn session_controls_preserve_local_identity_and_wait_for_server_confirmation() {
        use matrix_sdk::test_utils::mocks::MatrixMockServer;
        use wiremock::{
            Mock, ResponseTemplate,
            matchers::{body_json, method, path_regex},
        };
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        let local = client.device_id().unwrap().to_string();
        let loom = LoomClient::new(client, std::env::temp_dir());
        Mock::given(method("GET"))
            .and(path_regex(".*/devices$"))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({"devices":[
                {"device_id":local, "display_name":"Same name"},
                {"device_id":"OTHER", "display_name":"Same name", "last_seen_ts":123}
            ]})))
            .expect(1)
            .mount(server.server())
            .await;
        let rows: serde_json::Value =
            serde_json::from_str(&loom.account_devices().await.unwrap()).unwrap();
        assert_eq!(rows[0]["current"], true);
        assert_eq!(rows[1]["current"], false);
        assert_eq!(rows[1]["seen"], 123);
        assert!(loom.revoke_session(local, None, None, false).await.is_err());
        Mock::given(method("POST"))
            .and(path_regex(".*/delete_devices$"))
            .and(body_json(json!({"devices":["OTHER"]})))
            .respond_with(ResponseTemplate::new(401).set_body_json(
                json!({"flows":[{"stages":["m.login.dummy"]}],"params":{},"session":"proof"}),
            ))
            .expect(1)
            .mount(server.server())
            .await;
        let challenge: serde_json::Value = serde_json::from_str(
            &loom
                .revoke_session("OTHER".into(), None, None, false)
                .await
                .unwrap(),
        )
        .unwrap();
        assert_eq!(challenge["stage"], "m.login.dummy");
        assert_eq!(challenge["session"], "proof");
        Mock::given(method("POST"))
            .and(path_regex(".*/delete_devices$"))
            .and(body_json(
                json!({"devices":["OTHER"],"auth":{"type":"m.login.dummy","session":"proof"}}),
            ))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({})))
            .expect(1)
            .mount(server.server())
            .await;
        assert_eq!(
            loom.revoke_session("OTHER".into(), Some("proof".into()), None, true)
                .await
                .unwrap(),
            r#"{"stage":"done"}"#
        );
    }

    #[tokio::test]
    async fn ignoring_someone_updates_the_account_list_and_empties_their_messages() {
        use matrix_sdk::{ruma::room_id, test_utils::mocks::MatrixMockServer};
        use std::time::Duration;
        use wiremock::{
            Mock, ResponseTemplate,
            matchers::{body_json, method, path_regex},
        };
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        let me = client.user_id().unwrap().to_string();
        let loom = LoomClient::new(client.clone(), std::env::temp_dir());
        let room = room_id!("!lounge:loom.test");
        let message = |id: &str, sender: &str, body: &str| {
            json!({"type":"m.room.message","sender":sender,"event_id":id,
                "origin_server_ts":1_700_000_000_000u64,
                "content":{"msgtype":"m.text","body":body}})
        };
        server
            .mock_sync()
            .respond_with_code_and_json(
                200,
                json!({"next_batch":"one","rooms":{"join":{room.as_str():{"timeline":{"events":[
                    message("$a", "@pest:loom.test", "buy my coins"),
                    message("$b", "@friend:loom.test", "lunch?"),
                ]}}}}}),
            )
            .mount()
            .await;
        client.sync_once(Default::default()).await.unwrap();

        let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
        loom.subscribe_timeline(room.as_str(), move |items| {
            let _ = tx.send(
                items
                    .into_iter()
                    .filter(|i| i.kind == "text")
                    .map(|i| i.body)
                    .collect::<Vec<_>>(),
            );
        })
        .await
        .unwrap();
        let mut until = async |want: &[&str]| {
            tokio::time::timeout(Duration::from_secs(5), async {
                while let Some(bodies) = rx.recv().await {
                    if bodies == want {
                        return;
                    }
                }
                panic!("timeline stopped");
            })
            .await
            .unwrap_or_else(|_| panic!("never showed {want:?}"));
        };
        until(&["buy my coins", "lunch?"]).await;

        assert!(loom.ignored_users().await.is_empty());
        assert!(loom.set_ignored("pest", true).await.is_err());
        assert!(loom.set_ignored(&me, true).await.is_err());
        let put = |body: serde_json::Value| {
            Mock::given(method("PUT"))
                .and(path_regex(".*/account_data/m\\.ignored_user_list$"))
                .and(body_json(body))
                .respond_with(ResponseTemplate::new(200).set_body_json(json!({})))
                .expect(1)
        };
        let _ignore = put(json!({"ignored_users":{"@pest:loom.test":{}}}))
            .mount_as_scoped(server.server())
            .await;
        loom.set_ignored("@pest:loom.test", true).await.unwrap();
        assert_eq!(loom.ignored_users().await, ["@pest:loom.test"]);
        until(&["lunch?"]).await;

        // Another device's change arrives over /sync and replaces the list.
        LoomClient::replace_ignored(
            &loom.ignored,
            &json!({"ignored_users":{"@friend:loom.test":{}}}),
        );
        assert_eq!(loom.ignored_users().await, ["@friend:loom.test"]);
        until(&["buy my coins"]).await;
        LoomClient::replace_ignored(&loom.ignored, &json!({}));
        until(&["buy my coins", "lunch?"]).await;
        loom.stop().await;
    }

    #[tokio::test]
    /// The store only learns of a change when /sync echoes it, so a second
    /// change made before that must still carry the first (#252).
    async fn ignore_changes_made_before_a_sync_all_stick() {
        use matrix_sdk::test_utils::mocks::MatrixMockServer;
        use wiremock::{
            Mock, ResponseTemplate,
            matchers::{body_json, method, path_regex},
        };
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        let loom = LoomClient::new(client, std::env::temp_dir());
        let put = |body: serde_json::Value| {
            Mock::given(method("PUT"))
                .and(path_regex(".*/account_data/m\\.ignored_user_list$"))
                .and(body_json(body))
                .respond_with(ResponseTemplate::new(200).set_body_json(json!({})))
                .expect(1)
        };
        let (pest, bore) = ("@pest:loom.test", "@bore:loom.test");
        // No sync runs in this test: the store never hears of any change.
        let _first = put(json!({"ignored_users": {pest: {}}}))
            .mount_as_scoped(server.server())
            .await;
        let _both = put(json!({"ignored_users": {pest: {}, bore: {}}}))
            .mount_as_scoped(server.server())
            .await;
        loom.set_ignored(pest, true).await.unwrap();
        loom.set_ignored(bore, true).await.unwrap();
        assert_eq!(loom.ignored_users().await, [bore, pest]);
        // Ignoring someone already on the list sends nothing.
        loom.set_ignored(pest, true).await.unwrap();
        drop((_first, _both));

        // Two taps on "Stop ignoring" at once: one goes first, whichever it
        // is, and the other sends what is left.
        let _one_left = Mock::given(method("PUT"))
            .and(path_regex(".*/account_data/m\\.ignored_user_list$"))
            .and(wiremock::matchers::body_string_contains(":loom.test"))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({})))
            .expect(1)
            .mount_as_scoped(server.server())
            .await;
        let _none = put(json!({"ignored_users": {}}))
            .mount_as_scoped(server.server())
            .await;
        let (a, b) = tokio::join!(loom.set_ignored(pest, false), loom.set_ignored(bore, false));
        a.unwrap();
        b.unwrap();
        assert!(loom.ignored_users().await.is_empty());
    }

    #[tokio::test]
    /// The inbox row of a room whose newest message is an ignored person's
    /// shows the newest message by anyone else (#252).
    async fn an_ignored_persons_message_is_not_the_rooms_preview() {
        use matrix_sdk::{ruma::room_id, test_utils::mocks::MatrixMockServer};
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        let loom = LoomClient::new(client.clone(), std::env::temp_dir());
        let room = room_id!("!lounge:loom.test");
        let message = |id: &str, sender: &str, ts: u64, body: &str| {
            json!({"type":"m.room.message","sender":sender,"event_id":id,
                "origin_server_ts":ts,"content":{"msgtype":"m.text","body":body}})
        };
        server
            .mock_sync()
            .respond_with_code_and_json(
                200,
                json!({"next_batch":"one","rooms":{"join":{room.as_str():{"timeline":{"events":[
                    message("$a", "@friend:loom.test", 10, "lunch?"),
                    message("$b", "@pest:loom.test", 20, "buy my coins"),
                ]}}}}}),
            )
            .mount()
            .await;
        client.sync_once(Default::default()).await.unwrap();
        let (cache, _keep) = client.event_cache().unwrap().room(room).await.unwrap();
        tokio::time::timeout(std::time::Duration::from_secs(5), async {
            while cache.events().await.unwrap().len() < 2 {
                tokio::task::yield_now().await;
            }
        })
        .await
        .unwrap();
        let row = async |muted: &[&str]| {
            let muted = muted.iter().map(|u| (*u).to_owned()).collect();
            let r =
                crate::summarize_without(&loom.room(room.as_str()).unwrap(), &json!({}), &muted)
                    .await;
            (r.last_sender, r.last_message, r.last_ts)
        };
        assert_eq!(
            row(&[]).await,
            (
                Some("@pest:loom.test".into()),
                Some("buy my coins".into()),
                Some(20)
            )
        );
        assert_eq!(
            row(&["@pest:loom.test"]).await,
            (
                Some("@friend:loom.test".into()),
                Some("lunch?".into()),
                Some(10)
            )
        );
        // Everyone who spoke is ignored: no preview at all.
        assert_eq!(
            row(&["@pest:loom.test", "@friend:loom.test"]).await,
            (None, None, None)
        );
    }
}
