//! Sign-in on the homeserver's own web page, for servers that take no
//! password here (#255): OAuth 2.0 (MSC3861, matrix.org) when the server
//! offers it, else `m.login.sso` finished with `m.login.token`.
//!
//! The app opens the URL [`begin`] returns and hands whatever the browser
//! comes back with to [`finish`]. The rules that keep that safe live here:
//!
//! - One sign-in waits at a time. A callback is taken only when its `state`
//!   is the one that sign-in sent out, and only once.
//! - OAuth goes out with a PKCE challenge whose verifier never leaves this
//!   process, so a code another app intercepts cannot be exchanged.
//!   `m.login.sso` has no such proof; it is used only when the server has
//!   no OAuth.
//! - Every endpoint comes from the homeserver being signed in to: its own
//!   `auth_metadata`, or its own `/login/sso/redirect`.
//! - Codes and tokens are kept out of errors and logs.

use std::{
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
    time::Duration,
};

use anyhow::{Context, Result, anyhow, bail, ensure};
use matrix_sdk::{
    Client, SessionMeta, SessionTokens,
    authentication::oauth::{
        ClientId, CsrfToken, OAuthSession, UserSession,
        registration::{ApplicationType, ClientMetadata, Localized, OAuthGrantType},
    },
    ruma::serde::Raw,
    utils::UrlOrQuery,
};
use reqwest::Url;
use tracing::{info, warn};
use web_time::Instant;

use crate::{LoomClient, SdkResult, StoredSession, build_client, disk};

/// How long the browser may take. The page that was opened stays valid on
/// the server for about this long too.
const PATIENCE: Duration = Duration::from_secs(30 * 60);

/// What [`finish`] says about a callback that belongs to no sign-in waiting
/// here: one this app never started, a second copy, or one that ran out of
/// time. The sign-in that is waiting, if any, keeps waiting.
pub const NOT_OURS: &str = "browser sign-in: not a callback this app is waiting for";

enum Flow {
    OAuth {
        client: Client,
        crypto_store: Arc<matrix_sdk_base::crypto::store::DynCryptoStore>,
        store: String,
    },
    Sso {
        homeserver: String,
    },
}

struct Pending {
    state: String,
    flow: Flow,
    data_dir: PathBuf,
    started: Instant,
}

struct Slot(Mutex<Option<Pending>>);

// The web core is one thread (see the bridge's `Shared`).
#[cfg(target_family = "wasm")]
unsafe impl Sync for Slot {}

static PENDING: Slot = Slot(Mutex::new(None));

/// Whether the homeserver's own discovery advertises OAuth.
pub(crate) async fn offers_oauth(client: &Client) -> bool {
    match client.oauth().server_metadata().await {
        Ok(_) => true,
        Err(e) => {
            if !e.is_not_supported() {
                warn!("the server's OAuth metadata could not be read");
            }
            false
        }
    }
}

/// A client with no store, for the requests made before a device exists.
async fn probe(homeserver: &str) -> Result<Client> {
    let builder = Client::builder().homeserver_url(homeserver);
    #[cfg(not(target_family = "wasm"))]
    let builder = builder
        .disable_built_in_root_certificates()
        .add_root_certificates(crate::root_certs());
    builder.build().await.sdk().context("discovery")
}

/// A page to send the user to is `https`, unless the homeserver itself is
/// plain `http` (a development server).
fn check_page(page: &Url, homeserver: &Url) -> Result<()> {
    ensure!(
        page.scheme() == "https" || (page.scheme() == "http" && homeserver.scheme() == "http"),
        "browser sign-in: the server's sign-in page is not https"
    );
    Ok(())
}

fn metadata(redirect: &Url, client_uri: &Url, web: bool) -> Result<Raw<ClientMetadata>> {
    let mut metadata = ClientMetadata::new(
        if web {
            ApplicationType::Web
        } else {
            ApplicationType::Native
        },
        vec![OAuthGrantType::AuthorizationCode {
            redirect_uris: vec![redirect.clone()],
        }],
        Localized::new(client_uri.clone(), []),
    );
    metadata.client_name = Some(Localized::new("Loom".to_owned(), []));
    Ok(Raw::new(&metadata)?)
}

/// Starts a sign-in on `homeserver`'s web page and returns the URL to open.
///
/// `redirect` is where the browser comes back to: a page of the web app, or
/// the Android app's own URL scheme. `client_uri` is the app's home page,
/// which an OAuth server shows the user and checks `redirect` against.
/// `provider` picks one of `LoginServer::providers`.
///
/// Replaces any sign-in still waiting.
pub async fn begin(
    data_dir: &Path,
    homeserver: &str,
    redirect: &str,
    client_uri: &str,
    web: bool,
    provider: Option<&str>,
) -> Result<String> {
    cancel();
    let redirect = Url::parse(redirect).context("browser sign-in: redirect")?;
    ensure!(
        redirect.query().is_none() && redirect.fragment().is_none(),
        "browser sign-in: redirect"
    );
    let client_uri = Url::parse(client_uri).context("browser sign-in: client")?;
    let server = Url::parse(homeserver).context("discovery")?;
    let probe = probe(homeserver).await?;

    if provider.is_none() && offers_oauth(&probe).await {
        match begin_oauth(data_dir, homeserver, &server, &redirect, &client_uri, web).await {
            Ok(url) => return Ok(url),
            // A server may refuse to register this app (a development
            // origin, say) and still offer the older flow.
            Err(e) => {
                use matrix_sdk::ruma::api::client::session::get_login_types::v3::LoginType;
                let sso = probe
                    .matrix_auth()
                    .get_login_types()
                    .await
                    .is_ok_and(|r| r.flows.iter().any(|f| matches!(f, LoginType::Sso(_))));
                if !sso {
                    return Err(e);
                }
                warn!("OAuth sign-in could not start; using m.login.sso");
            }
        }
    }

    let state = CsrfToken::new_random().into_secret();
    let mut back = redirect;
    back.query_pairs_mut().append_pair("state", &state);
    let url = probe
        .matrix_auth()
        .get_sso_login_url(back.as_str(), provider)
        .await
        .sdk()
        .context("m.login.sso")?;
    let page = Url::parse(&url).context("m.login.sso")?;
    check_page(&page, &server)?;
    ensure!(
        page.origin() == server.origin(),
        "browser sign-in: the sign-in page is not on the homeserver"
    );
    wait(Pending {
        state,
        flow: Flow::Sso {
            homeserver: homeserver.to_owned(),
        },
        data_dir: data_dir.to_path_buf(),
        started: Instant::now(),
    });
    Ok(url)
}

async fn begin_oauth(
    data_dir: &Path,
    homeserver: &str,
    server: &Url,
    redirect: &Url,
    client_uri: &Url,
    web: bool,
) -> Result<String> {
    let store = disk::fresh_store(data_dir);
    let (client, crypto_store) = build_client(data_dir, &store, homeserver, true).await?;
    // The SDK reads the endpoints from this homeserver's `auth_metadata`,
    // adds the PKCE challenge and a random `state`, and keeps the verifier
    // in `client`, which is why the same client must finish.
    let data = client
        .oauth()
        .login(
            redirect.clone(),
            None,
            Some(metadata(redirect, client_uri, web)?.into()),
            None,
        )
        .build()
        .await
        .sdk()
        .context("oauth")?;
    check_page(&data.url, server)?;
    wait(Pending {
        state: data.state.into_secret(),
        flow: Flow::OAuth {
            client,
            crypto_store,
            store,
        },
        data_dir: data_dir.to_path_buf(),
        started: Instant::now(),
    });
    Ok(data.url.into())
}

fn wait(pending: Pending) {
    *PENDING.0.lock().unwrap() = Some(pending);
}

/// Forgets the sign-in that is waiting, if any: its callback is no longer
/// taken.
pub fn cancel() {
    PENDING.0.lock().unwrap().take();
}

/// The waiting sign-in, if `state` is its own and it is still in time.
fn claim(state: &str) -> Option<Pending> {
    let mut slot = PENDING.0.lock().unwrap();
    if slot
        .as_ref()
        .is_some_and(|p| p.started.elapsed() > PATIENCE)
    {
        slot.take();
    }
    if slot.as_ref().is_some_and(|p| p.state == state) {
        slot.take()
    } else {
        None
    }
}

/// An error's text with the callback's secrets cut out of it.
fn scrubbed(e: anyhow::Error, secrets: &[&str]) -> anyhow::Error {
    let mut text = format!("{e:#}");
    for secret in secrets.iter().filter(|s| !s.is_empty()) {
        text = text.replace(secret, "[removed]");
    }
    anyhow!(text)
}

/// Finishes the waiting sign-in with what the browser came back with: the
/// URL it was sent to, or that URL's query. Returns the session and its
/// record, as the other logins do.
///
/// Fails with [`NOT_OURS`], leaving any waiting sign-in in place, unless the
/// callback carries that sign-in's `state`. A callback that is taken is
/// taken once, whether or not it then succeeds.
pub async fn finish(callback: &str, device_name: &str) -> Result<(LoomClient, String)> {
    let query = callback.split_once('?').map_or(callback, |(_, q)| q);
    let query = query.split_once('#').map_or(query, |(q, _)| q);
    let pairs: Vec<(String, String)> = Url::parse(&format!("http://callback.invalid/?{query}"))
        .map(|u| u.query_pairs().into_owned().collect())
        .unwrap_or_default();
    let get = |key: &str| {
        pairs
            .iter()
            .find(|(k, _)| k == key)
            .map(|(_, v)| v.as_str())
            .unwrap_or_default()
    };
    let Some(pending) = Some(get("state")).filter(|s| !s.is_empty()).and_then(claim) else {
        bail!(NOT_OURS);
    };
    let secrets = [get("code"), get("loginToken")];
    let Pending { flow, data_dir, .. } = pending;
    let done = match flow {
        Flow::OAuth {
            client,
            crypto_store,
            store,
        } => finish_oauth(client, crypto_store, store, data_dir, query).await,
        Flow::Sso { homeserver } => {
            let token = get("loginToken");
            if token.is_empty() {
                Err(anyhow!("m.login.sso: the server sent no login token"))
            } else {
                LoomClient::login(&data_dir, &homeserver, |c| async move {
                    Ok(c.matrix_auth()
                        .login_token(token)
                        .initial_device_display_name(device_name)
                        .send()
                        .await
                        .sdk()
                        .context("m.login.token")?)
                })
                .await
            }
        }
    };
    done.map_err(|e| scrubbed(e, &secrets))
}

async fn finish_oauth(
    client: Client,
    crypto_store: Arc<matrix_sdk_base::crypto::store::DynCryptoStore>,
    store: String,
    data_dir: PathBuf,
    query: &str,
) -> Result<(LoomClient, String)> {
    let keeper = TokenKeeper::watch(&client, &store).await?;
    client
        .oauth()
        .finish_login(UrlOrQuery::Query(query.to_owned()))
        .await
        .sdk()
        .context("oauth")?;
    let record = record_of(&client, &store).context("oauth: no session")?;
    info!(
        user = %client.user_id().map(|u| u.as_str()).unwrap_or_default(),
        "logged in"
    );
    let mut loom = LoomClient::with_crypto_store(client, data_dir, Some(crypto_store));
    loom.tokens = keeper;
    Ok((loom, record))
}

/// The record to keep for an OAuth session as it is now.
fn record_of(client: &Client, store: &str) -> Option<String> {
    let OAuthSession {
        client_id,
        user: UserSession { meta, tokens },
    } = client.oauth().full_session()?;
    serde_json::to_string(&StoredSession {
        homeserver: client.homeserver().to_string(),
        user_id: meta.user_id.to_string(),
        device_id: meta.device_id.to_string(),
        access_token: tokens.access_token,
        refresh_token: tokens.refresh_token,
        client_id: Some(client_id.to_string()),
        store: store.to_owned(),
    })
    .ok()
}

pub(crate) async fn restore_oauth(
    client: &Client,
    client_id: &str,
    meta: SessionMeta,
    tokens: SessionTokens,
) -> Result<()> {
    client
        .restore_session(OAuthSession {
            client_id: ClientId::new(client_id.to_owned()),
            user: UserSession { meta, tokens },
        })
        .await
        .sdk()
}

/// Keeps an OAuth session's record current. Its access token lasts minutes
/// and each renewal replaces the refresh token too, so a record that is not
/// rewritten signs the account out at the next start.
#[derive(Clone)]
pub struct TokenKeeper {
    record: Arc<tokio::sync::watch::Sender<Option<String>>>,
    /// Newer tokens another tab of the web app saved, until this one needs
    /// them.
    adopted: Arc<Mutex<Option<SessionTokens>>>,
}

impl Default for TokenKeeper {
    fn default() -> Self {
        Self {
            record: Arc::new(tokio::sync::watch::channel(None).0),
            adopted: Default::default(),
        }
    }
}

impl TokenKeeper {
    /// Must run before the session is restored or the login finished.
    pub(crate) async fn watch(client: &Client, store: &str) -> Result<Self> {
        let keeper = Self::default();
        let adopted = keeper.adopted.clone();
        let (record, store) = (keeper.record.clone(), store.to_owned());
        client
            .set_session_callbacks(
                // Asked when another tab renewed first. Without that tab's
                // tokens there is nothing to answer: the SDK asks again on
                // its next request, and must not treat ours as current.
                Box::new(move |c| {
                    let newer = adopted.lock().unwrap().take();
                    let ours = c.session_tokens().map(|t| t.access_token);
                    match newer {
                        Some(t) if Some(&t.access_token) != ours.as_ref() => Ok(t),
                        _ => Err("the newer session has not arrived yet".into()),
                    }
                }),
                Box::new(move |c| {
                    if let Some(now) = record_of(&c, &store) {
                        record.send_replace(Some(now));
                    }
                    Ok(())
                }),
            )
            .sdk()?;
        // Tabs share one refresh token, which the server replaces on every
        // use: only one of them may renew at a time.
        #[cfg(target_family = "wasm")]
        client
            .oauth()
            .enable_cross_process_refresh_lock(format!(
                "loom-{}",
                matrix_sdk::ruma::TransactionId::new()
            ))
            .await
            .sdk()?;
        Ok(keeper)
    }
}

impl LoomClient {
    /// Calls `on_record` with the session record to keep in place of the
    /// one a login returned, each time this session's tokens are renewed,
    /// and at once if they were renewed before anyone listened. Never
    /// called for a session whose token does not change.
    pub async fn subscribe_session_record_until(
        &self,
        stop: crate::SubscriptionStop,
        on_record: impl Fn(String) -> bool
        + matrix_sdk_common::SendOutsideWasm
        + matrix_sdk_common::SyncOutsideWasm
        + 'static,
    ) -> Result<()> {
        let mut rx = self.tokens.record.subscribe();
        self.spawn_subscription(stop, async move {
            loop {
                let now = rx.borrow_and_update().clone();
                if now.is_some_and(|record| !on_record(record)) || rx.changed().await.is_err() {
                    break;
                }
            }
        });
        Ok(())
    }

    /// Takes the tokens of a record another tab of the web app saved for
    /// this same session, for when this tab's own are refused.
    pub fn adopt_session_record(&self, record: &str) -> Result<()> {
        let s: StoredSession = serde_json::from_str(record)?;
        ensure!(
            s.client_id.is_some()
                && s.user_id == self.user_id()
                && self
                    .client
                    .device_id()
                    .is_some_and(|d| d == s.device_id.as_str()),
            "another session's record"
        );
        *self.tokens.adopted.lock().unwrap() = Some(SessionTokens {
            access_token: s.access_token,
            refresh_token: s.refresh_token,
        });
        Ok(())
    }
}

#[cfg(all(test, not(target_family = "wasm")))]
mod tests {
    use matrix_sdk::test_utils::mocks::MatrixMockServer;
    use serde_json::json;
    use wiremock::{
        Mock, ResponseTemplate,
        matchers::{body_partial_json, method, path},
    };

    use super::*;

    const REDIRECT: &str = "io.github.petalnet.loom:/signin";
    const HOME: &str = "https://petalnet.github.io/loom/";

    /// One sign-in waits per process, so these tests take turns.
    static TURN: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

    fn dir(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "loom-signin-{name}-{}",
            matrix_sdk::ruma::TransactionId::new()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn param(url: &str, key: &str) -> Option<String> {
        Url::parse(url)
            .unwrap()
            .query_pairs()
            .find(|(k, _)| k == key)
            .map(|(_, v)| v.into_owned())
    }

    async fn flows(server: &MatrixMockServer, flows: serde_json::Value) {
        Mock::given(method("GET"))
            .and(path("/_matrix/client/v3/login"))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({ "flows": flows })))
            .mount(server.server())
            .await;
    }

    #[tokio::test]
    async fn discovery_reports_what_the_server_signs_in_with() {
        let server = MatrixMockServer::new().await;
        server.mock_versions().ok().mount().await;
        flows(
            &server,
            json!([
                { "type": "m.login.password" },
                { "type": "m.login.sso", "identity_providers": [
                    { "id": "oidc-example", "name": "Example ID" },
                ]},
                { "type": "m.login.token" },
            ]),
        )
        .await;
        let found = crate::discover_login("", &server.uri()).await.unwrap();
        assert!(found.password && found.browser);
        assert_eq!(
            found.providers,
            [("oidc-example".to_owned(), "Example ID".to_owned())]
        );

        // matrix.org's shape: no password, OAuth, and the old flow kept for
        // older apps. OAuth has its own chooser, so no provider buttons.
        let server = MatrixMockServer::new().await;
        server.mock_versions().ok().mount().await;
        server.oauth().mock_server_metadata().ok().mount().await;
        flows(
            &server,
            json!([{ "type": "m.login.sso", "identity_providers": [
                { "id": "oidc-example", "name": "Example ID" },
            ]}]),
        )
        .await;
        let found = crate::discover_login("", &server.uri()).await.unwrap();
        assert!(!found.password && found.browser);
        assert!(found.providers.is_empty());

        let server = MatrixMockServer::new().await;
        server.mock_versions().ok().mount().await;
        flows(&server, json!([{ "type": "m.login.password" }])).await;
        let found = crate::discover_login("", &server.uri()).await.unwrap();
        assert!(found.password && !found.browser);
    }

    #[tokio::test]
    async fn oauth_sign_in_takes_its_own_callback_once_and_keeps_renewed_tokens() {
        let _turn = TURN.lock().await;
        let server = MatrixMockServer::new().await;
        server.mock_versions().ok().mount().await;
        Mock::given(method("GET"))
            .and(path("/_matrix/client/v3/account/whoami"))
            .respond_with(
                ResponseTemplate::new(200)
                    .set_body_json(json!({ "user_id": "@quill:example.org" })),
            )
            .mount(server.server())
            .await;
        let oauth = server.oauth();
        oauth.mock_server_metadata().ok().mount().await;
        oauth
            .mock_registration()
            .ok()
            .expect(1)
            .named("registration")
            .mount()
            .await;
        oauth
            .mock_token()
            .ok_with_tokens("first-access", "first-refresh")
            .mock_once()
            .named("code exchange")
            .mount()
            .await;
        let data = dir("oauth");

        let url = begin(&data, &server.uri(), REDIRECT, HOME, false, None)
            .await
            .unwrap();
        // The page is the one this homeserver's own metadata names, and the
        // request proves itself with PKCE.
        assert!(url.starts_with(&format!("{}/oauth2/authorize?", server.uri())));
        assert_eq!(
            param(&url, "code_challenge_method").as_deref(),
            Some("S256")
        );
        assert!(param(&url, "code_challenge").is_some_and(|c| c.len() >= 43));
        assert_eq!(param(&url, "redirect_uri").as_deref(), Some(REDIRECT));
        let state = param(&url, "state").unwrap();

        // A callback nobody asked for, and one with no state at all, are
        // refused and leave the real one waiting.
        for stray in ["code=stolen-code&state=someone-elses", "code=stolen-code"] {
            let e = finish(stray, "Loom").await.err().unwrap().to_string();
            assert_eq!(e, NOT_OURS);
        }

        let callback = format!("{REDIRECT}?code=real-code&state={state}");
        let (loom, record) = finish(&callback, "Loom").await.unwrap();
        let saved: serde_json::Value = serde_json::from_str(&record).unwrap();
        assert_eq!(saved["access_token"], "first-access");
        assert_eq!(saved["refresh_token"], "first-refresh");
        assert!(saved["client_id"].is_string());
        assert_eq!(saved["user_id"], loom.user_id());

        // The same callback a second time is nobody's.
        let again = finish(&callback, "Loom").await.err().unwrap().to_string();
        assert_eq!(again, NOT_OURS);

        // A renewal reaches whoever keeps the record, with both new tokens.
        oauth
            .mock_token()
            .ok_with_tokens("second-access", "second-refresh")
            .mock_once()
            .named("refresh")
            .mount()
            .await;
        let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
        loom.subscribe_session_record_until(Default::default(), move |r| tx.send(r).is_ok())
            .await
            .unwrap();
        loom.client().oauth().refresh_access_token().await.unwrap();
        let renewed = tokio::time::timeout(Duration::from_secs(5), rx.recv())
            .await
            .unwrap()
            .unwrap();
        let renewed: serde_json::Value = serde_json::from_str(&renewed).unwrap();
        assert_eq!(renewed["access_token"], "second-access");
        assert_eq!(renewed["refresh_token"], "second-refresh");
        assert_eq!(renewed["client_id"], saved["client_id"]);
        assert_eq!(renewed["store"], saved["store"]);

        // That record restores as an OAuth session.
        let record = renewed.to_string();
        loom.stop().await;
        drop(loom);
        let back = LoomClient::restore(&data, &record).await.unwrap();
        assert!(back.client().oauth().client_id().is_some());
        assert_eq!(
            back.client()
                .session_tokens()
                .unwrap()
                .refresh_token
                .as_deref(),
            Some("second-refresh")
        );
        back.stop().await;
        let _ = std::fs::remove_dir_all(data);
    }

    #[tokio::test]
    async fn a_failed_exchange_never_repeats_the_code() {
        let _turn = TURN.lock().await;
        let server = MatrixMockServer::new().await;
        server.mock_versions().ok().mount().await;
        let oauth = server.oauth();
        oauth.mock_server_metadata().ok().mount().await;
        oauth.mock_registration().ok().mount().await;
        // The server echoes what it was sent, as some do.
        Mock::given(method("POST"))
            .and(path("/oauth2/token"))
            .respond_with(ResponseTemplate::new(400).set_body_json(json!({
                "error": "invalid_grant",
                "error_description": "code secret-code-123 is not valid",
            })))
            .mount(server.server())
            .await;
        let data = dir("scrub");
        let url = begin(&data, &server.uri(), REDIRECT, HOME, false, None)
            .await
            .unwrap();
        let state = param(&url, "state").unwrap();
        let e = finish(&format!("code=secret-code-123&state={state}"), "Loom")
            .await
            .err()
            .unwrap();
        let text = format!("{e:#} {e:?}");
        assert!(!text.contains("secret-code-123"), "{text}");
        assert!(text.contains("invalid_grant"), "{text}");
        let _ = std::fs::remove_dir_all(data);
    }

    #[tokio::test]
    async fn sso_sign_in_goes_through_the_homeserver_and_a_login_token() {
        let _turn = TURN.lock().await;
        let server = MatrixMockServer::new().await;
        server.mock_versions().ok().mount().await;
        Mock::given(method("POST"))
            .and(path("/_matrix/client/v3/login"))
            .and(body_partial_json(json!({
                "type": "m.login.token",
                "token": "one-time-token",
                "initial_device_display_name": "Loom",
            })))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({
                "user_id": "@quill:example.org",
                "device_id": "QUILLDEVICE",
                "access_token": "sso-access",
            })))
            .expect(1)
            .mount(server.server())
            .await;
        let data = dir("sso");

        let url = begin(
            &data,
            &server.uri(),
            REDIRECT,
            HOME,
            false,
            Some("oidc-example"),
        )
        .await
        .unwrap();
        assert!(url.starts_with(&format!(
            "{}/_matrix/client/v3/login/sso/redirect/oidc-example?",
            server.uri()
        )));
        let back = param(&url, "redirectUrl").unwrap();
        assert!(back.starts_with(&format!("{REDIRECT}?state=")));
        let state = param(&back, "state").unwrap();
        assert!(state.len() >= 16);

        // A token another app pushes at this one, without the state this
        // sign-in sent out, is not used.
        let e = finish(&format!("{REDIRECT}?loginToken=planted-token"), "Loom")
            .await
            .err()
            .unwrap()
            .to_string();
        assert_eq!(e, NOT_OURS);

        let (loom, record) = finish(&format!("{back}&loginToken=one-time-token"), "Loom")
            .await
            .unwrap();
        assert_eq!(loom.user_id(), "@quill:example.org");
        let saved: serde_json::Value = serde_json::from_str(&record).unwrap();
        assert_eq!(saved["access_token"], "sso-access");
        // No refresh token and no client: restored as before.
        assert!(saved.get("refresh_token").is_none() && saved.get("client_id").is_none());
        loom.stop().await;
        let _ = std::fs::remove_dir_all(data);
    }

    #[tokio::test]
    async fn a_new_or_cancelled_sign_in_retires_the_old_callback() {
        let _turn = TURN.lock().await;
        let server = MatrixMockServer::new().await;
        server.mock_versions().ok().mount().await;
        let data = dir("cancel");
        let state_of = |url: String| {
            let back = param(&url, "redirectUrl").unwrap();
            param(&back, "state").unwrap()
        };
        let first = state_of(
            begin(&data, &server.uri(), REDIRECT, HOME, false, Some("a"))
                .await
                .unwrap(),
        );
        let second = state_of(
            begin(&data, &server.uri(), REDIRECT, HOME, false, Some("a"))
                .await
                .unwrap(),
        );
        assert_ne!(first, second);
        let late = finish(&format!("loginToken=t&state={first}"), "Loom").await;
        assert_eq!(late.err().unwrap().to_string(), NOT_OURS);
        cancel();
        let gone = finish(&format!("loginToken=t&state={second}"), "Loom").await;
        assert_eq!(gone.err().unwrap().to_string(), NOT_OURS);
        let _ = std::fs::remove_dir_all(data);
    }

    #[tokio::test]
    async fn the_sign_in_page_must_be_https_and_the_redirect_plain() {
        let _turn = TURN.lock().await;
        let https = Url::parse("https://matrix.example.org/").unwrap();
        let http = Url::parse("http://127.0.0.1:8008/").unwrap();
        let page = |s: &str| Url::parse(s).unwrap();
        assert!(check_page(&page("https://account.example.org/authorize"), &https).is_ok());
        assert!(check_page(&page("http://account.example.org/authorize"), &https).is_err());
        assert!(check_page(&page("intent://account.example.org/"), &https).is_err());
        assert!(check_page(&page("javascript:alert(1)"), &http).is_err());
        assert!(check_page(&page("http://127.0.0.1:8008/authorize"), &http).is_ok());

        let server = MatrixMockServer::new().await;
        let data = dir("redirect");
        for redirect in [
            "io.github.petalnet.loom:/signin?state=fixed",
            "io.github.petalnet.loom:/signin#fragment",
            "not a url",
        ] {
            let e = begin(&data, &server.uri(), redirect, HOME, false, Some("a")).await;
            assert!(e.is_err(), "{redirect}");
        }
        let _ = std::fs::remove_dir_all(data);
    }

    #[tokio::test]
    async fn another_tabs_tokens_are_taken_only_for_this_session() {
        let _turn = TURN.lock().await;
        let server = MatrixMockServer::new().await;
        server.mock_versions().ok().mount().await;
        server.mock_who_am_i().ok().mount().await;
        let oauth = server.oauth();
        oauth.mock_server_metadata().ok().mount().await;
        oauth.mock_registration().ok().mount().await;
        oauth.mock_token().ok().mount().await;
        let data = dir("adopt");
        let url = begin(&data, &server.uri(), REDIRECT, HOME, false, None)
            .await
            .unwrap();
        let state = param(&url, "state").unwrap();
        let (loom, record) = finish(&format!("code=c&state={state}"), "Loom")
            .await
            .unwrap();

        let mut other: serde_json::Value = serde_json::from_str(&record).unwrap();
        other["access_token"] = "tab-two-access".into();
        other["refresh_token"] = "tab-two-refresh".into();
        loom.adopt_session_record(&other.to_string()).unwrap();
        assert_eq!(
            loom.tokens
                .adopted
                .lock()
                .unwrap()
                .as_ref()
                .unwrap()
                .access_token,
            "tab-two-access"
        );

        other["user_id"] = "@someone-else:example.org".into();
        assert!(loom.adopt_session_record(&other.to_string()).is_err());
        loom.stop().await;
        let _ = std::fs::remove_dir_all(data);
    }
}
