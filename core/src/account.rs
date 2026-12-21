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

    pub async fn logout_here(&self) -> Result<()> {
        self.client.logout().await.sdk()?;
        self.stop().await;
        #[cfg(not(target_family = "wasm"))]
        {
            let file = self.data_dir.join("session.json");
            if file.try_exists()? {
                let saved: crate::StoredSession = serde_json::from_slice(&std::fs::read(&file)?)?;
                ensure!(
                    saved.user_id == self.user_id()
                        && self
                            .client
                            .device_id()
                            .is_some_and(|d| d.as_str() == saved.device_id),
                    "Login changed during sign-out"
                );
                std::fs::remove_file(file)?;
            }
        }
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
}
