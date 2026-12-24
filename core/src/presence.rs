//! Another person's presence (#251): whether they are online, or when they
//! were last active, for the header of a chat with them.
//!
//! Presence is what the other person's client and homeserver say about
//! them, so it is taken as a claim and nothing more:
//!
//! - Only "online" and a last-active time are kept. The status message, the
//!   name and the photo a presence event can carry are never read.
//! - A last-active time that would lie before 1970 is dropped.
//! - "Offline" with no last-active time is reported as nothing at all. A
//!   server with presence switched off answers exactly that for everyone,
//!   and a chat must not call someone offline because of it.
//! - Someone this account ignores has no presence.
use crate::{LoomClient, SubscriptionStop};
use anyhow::{Context, Result};
use matrix_sdk::ruma::{
    MilliSecondsSinceUnixEpoch, UserId, api::client::presence::get_presence,
    events::presence::PresenceEvent, presence::PresenceState,
};
use matrix_sdk_common::{SendOutsideWasm, SyncOutsideWasm};

/// What a chat's header says about the other person.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Presence {
    /// Their server says they are online now.
    pub online: bool,
    /// When they were last active, in milliseconds since 1970. None while
    /// they are online.
    pub last_active: Option<u64>,
}

/// What to show for a presence `state` whose owner was last active
/// `last_active_ago` milliseconds before `now`, or None when it says
/// nothing worth showing.
pub fn shown(state: &PresenceState, last_active_ago: Option<u64>, now: u64) -> Option<Presence> {
    if *state == PresenceState::Online {
        return Some(Presence {
            online: true,
            last_active: None,
        });
    }
    let last_active = now.checked_sub(last_active_ago?)?;
    Some(Presence {
        online: false,
        last_active: Some(last_active),
    })
}

fn now() -> u64 {
    MilliSecondsSinceUnixEpoch::now().0.into()
}

impl LoomClient {
    /// Calls `on_presence` with what `user_id`'s server says of them, once
    /// it has answered and on every change after, until it returns false or
    /// `stop` is cancelled. None is a person with nothing to show: their
    /// server keeps no presence or would not say, or this account ignores
    /// them.
    pub async fn subscribe_presence_until(
        &self,
        user_id: &str,
        stop: SubscriptionStop,
        on_presence: impl Fn(Option<Presence>) -> bool + SendOutsideWasm + SyncOutsideWasm + 'static,
    ) -> Result<()> {
        let user = UserId::parse(user_id)
            .ok()
            .context("Not a Matrix account")?;
        let client = self.client.clone();
        // Changes come with /sync. The handler is attached before the
        // server is asked, so none is missed in between.
        let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
        let handler = client.add_event_handler({
            let user = user.clone();
            move |ev: PresenceEvent| {
                if ev.sender == user {
                    let _ = tx.send(shown(
                        &ev.content.presence,
                        ev.content.last_active_ago.map(u64::from),
                        now(),
                    ));
                }
                async {}
            }
        });
        let guard = client.event_handler_drop_guard(handler);
        self.show_ignored().await;
        let mut ignored_changes = self.ignored.subscribe();
        let ignored = self.ignored.clone();
        self.spawn_subscription(stop, async move {
            let _guard = guard;
            let hides = || ignored.borrow().contains(user.as_str());
            // What /sync last gave may be hours old, and how old is not
            // kept, so the server is asked once. An ignored person is not
            // asked about.
            let mut latest = if hides() {
                None
            } else {
                match client
                    .send(get_presence::v3::Request::new(user.clone()))
                    .await
                {
                    Ok(r) => shown(
                        &r.presence,
                        r.last_active_ago
                            .map(|ago| u64::try_from(ago.as_millis()).unwrap_or(u64::MAX)),
                        now(),
                    ),
                    Err(_) => {
                        // Not the error: it can name whose presence was asked for.
                        tracing::debug!("presence was not given");
                        None
                    }
                }
            };
            let mut sent = None;
            loop {
                let presence = if hides() { None } else { latest.clone() };
                if sent.as_ref() != Some(&presence) {
                    if !on_presence(presence.clone()) {
                        return;
                    }
                    sent = Some(presence);
                }
                tokio::select! {
                    next = rx.recv() => match next {
                        Some(next) => latest = next,
                        None => return,
                    },
                    result = ignored_changes.changed() => if result.is_err() { return },
                }
            }
        });
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::{Presence, shown};
    use crate::LoomClient;
    use matrix_sdk::{ruma::presence::PresenceState, test_utils::mocks::MatrixMockServer};
    use serde_json::{Value, json};
    use wiremock::{
        Mock, ResponseTemplate,
        matchers::{method, path_regex},
    };

    const NOOR: &str = "@noor:loom.test";

    #[test]
    fn online_is_online_and_anything_else_is_when_they_were_last_active() {
        let online = Some(Presence {
            online: true,
            last_active: None,
        });
        assert_eq!(shown(&PresenceState::Online, Some(4_000), 10_000), online);
        assert_eq!(shown(&PresenceState::Online, None, 10_000), online);
        for state in [PresenceState::Unavailable, PresenceState::Offline] {
            assert_eq!(
                shown(&state, Some(4_000), 10_000),
                Some(Presence {
                    online: false,
                    last_active: Some(6_000),
                })
            );
        }
    }

    #[test]
    fn offline_with_no_time_and_a_time_before_1970_say_nothing() {
        // What a server with presence switched off answers for everyone.
        assert_eq!(shown(&PresenceState::Offline, None, 10_000), None);
        assert_eq!(shown(&PresenceState::Unavailable, None, 10_000), None);
        assert_eq!(shown(&PresenceState::Offline, Some(10_001), 10_000), None);
        assert_eq!(shown(&PresenceState::Offline, Some(u64::MAX), 10_000), None);
        // A state this client does not know is not "online".
        assert_eq!(shown(&PresenceState::from("busy"), None, 10_000), None);
    }

    async fn serve_status(server: &MatrixMockServer, status: ResponseTemplate) {
        Mock::given(method("GET"))
            .and(path_regex(r".*/presence/.*noor.*/status$"))
            .respond_with(status)
            .mount(server.server())
            .await;
    }

    async fn sync(server: &MatrixMockServer, client: &matrix_sdk::Client, body: Value) {
        static BATCH: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);
        let batch = BATCH.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let mut body = body;
        body["next_batch"] = json!(format!("p{batch}"));
        let _scope = server
            .mock_sync()
            .respond_with_code_and_json(200, body)
            .mount_as_scoped()
            .await;
        client.sync_once(Default::default()).await.unwrap();
    }

    fn presence(sender: &str, content: Value) -> Value {
        json!({"presence": {"events": [
            {"type": "m.presence", "sender": sender, "content": content},
        ]}})
    }

    async fn next(
        rx: &mut tokio::sync::mpsc::UnboundedReceiver<Option<Presence>>,
    ) -> Option<Presence> {
        tokio::time::timeout(std::time::Duration::from_secs(10), rx.recv())
            .await
            .expect("no presence reported")
            .expect("subscription ended")
    }

    async fn quiet(rx: &mut tokio::sync::mpsc::UnboundedReceiver<Option<Presence>>) {
        tokio::time::sleep(std::time::Duration::from_millis(200)).await;
        assert!(rx.try_recv().is_err());
    }

    #[tokio::test]
    async fn presence_is_asked_for_once_then_follows_sync_and_the_ignore_list() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        let loom = LoomClient::new(client.clone(), std::env::temp_dir());
        serve_status(
            &server,
            ResponseTemplate::new(200).set_body_json(json!({
                "presence": "online", "currently_active": true, "last_active_ago": 900,
                "status_msg": "\u{202e}at the shed",
            })),
        )
        .await;
        let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
        loom.subscribe_presence_until(NOOR, Default::default(), move |p| tx.send(p).is_ok())
            .await
            .unwrap();
        assert_eq!(
            next(&mut rx).await,
            Some(Presence {
                online: true,
                last_active: None,
            })
        );

        // Someone else going offline changes nothing here.
        sync(
            &server,
            &client,
            presence(
                "@theo:loom.test",
                json!({"presence": "offline", "last_active_ago": 5}),
            ),
        )
        .await;
        quiet(&mut rx).await;

        let before = super::now();
        sync(
            &server,
            &client,
            presence(
                NOOR,
                json!({"presence": "unavailable", "last_active_ago": 60_000}),
            ),
        )
        .await;
        let away = next(&mut rx).await.unwrap();
        assert!(!away.online);
        let at = away.last_active.unwrap();
        assert!(
            (before - 60_000..=super::now() - 60_000).contains(&at),
            "{at}"
        );

        // Ignoring them takes their presence away, and what their server
        // says next does not bring it back.
        LoomClient::replace_ignored(&loom.ignored, &json!({"ignored_users": {NOOR: {}}}));
        assert_eq!(next(&mut rx).await, None);
        sync(
            &server,
            &client,
            presence(NOOR, json!({"presence": "online"})),
        )
        .await;
        quiet(&mut rx).await;
    }

    #[tokio::test]
    async fn a_server_that_keeps_no_presence_or_will_not_say_shows_nothing() {
        for status in [
            ResponseTemplate::new(200).set_body_json(json!({"presence": "offline"})),
            ResponseTemplate::new(403).set_body_json(
                json!({"errcode": "M_FORBIDDEN", "error": "You are not allowed to see their presence"}),
            ),
        ] {
            let server = MatrixMockServer::new().await;
            let client = server.client_builder().build().await;
            let loom = LoomClient::new(client.clone(), std::env::temp_dir());
            serve_status(&server, status).await;
            let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
            loom.subscribe_presence_until(NOOR, Default::default(), move |p| tx.send(p).is_ok())
                .await
                .unwrap();
            assert_eq!(next(&mut rx).await, None);
        }
    }

    #[tokio::test]
    async fn what_is_not_a_matrix_account_has_no_presence() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        let loom = LoomClient::new(client, std::env::temp_dir());
        assert!(
            loom.subscribe_presence_until("tel:+15550100", Default::default(), |_| true)
                .await
                .is_err()
        );
    }
}
