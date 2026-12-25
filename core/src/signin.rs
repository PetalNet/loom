//! Sign-in on the homeserver's own web page, for servers that take no
//! password here (#255): OAuth 2.0 (MSC3861, matrix.org) when the server
//! offers it, else `m.login.sso` finished with `m.login.token`.
//!
//! The app opens the URL [`begin`] returns and hands whatever the browser
//! comes back with to [`finish`]. The rules that keep that safe live here:
//!
//! - One sign-in waits at a time. A callback is taken only when its `state`
//!   is the one that sign-in sent out, only once, and only for
//!   [`PATIENCE`]. The state is 128 random bits and is compared in constant
//!   time.
//! - OAuth goes out with an S256 PKCE challenge whose verifier never leaves
//!   this process, so a code another app intercepts cannot be exchanged,
//!   and a code of its own that it sends back in its place is refused by
//!   the server.
//! - A server that advertises OAuth is signed in to with OAuth or not at
//!   all. Nothing falls back to `m.login.sso`: not a refused registration,
//!   not metadata that could not be read, not a provider the caller names.
//!   Whoever could cause such a failure could otherwise choose the flow
//!   with no PKCE.
//! - `m.login.sso` ends in a login token that anyone who sees the redirect
//!   can use. It is begun only when the browser comes back to an `https`
//!   page (the web app), never to an app URL scheme, which any other app
//!   on the phone can claim.
//! - Every endpoint comes from the homeserver being signed in to: its own
//!   `auth_metadata`, or its own `/login/sso/redirect`. The homeserver and
//!   every endpoint are `https`, or plain `http` on this machine itself (a
//!   development server).
//! - Neither discovery, nor off the web a redirect, leads to a plain `http`
//!   or private address the person did not type: [`may_lead_to`]. In a
//!   browser, redirects follow the browser's own rules. The addresses in an
//!   OAuth server's metadata are held to the same before the browser opens,
//!   in the copy the sign-in then uses. They are not each time tokens are
//!   renewed or revoked: the SDK reads the metadata again for that and
//!   gives no say in it. It takes only `https` ones from an `https`
//!   homeserver, so what is not kept then is only "no private address". The
//!   same holds for the registration endpoint, should the metadata change
//!   between the check and its use: it is sent the app's name and redirect.
//! - The page opened is on the server the person was shown.
//! - An answer that names its issuer (RFC 9207) must name this sign-in's.
//!   One that names none is taken: a server that never names itself has no
//!   protection from another server's answer being passed off as its own
//!   beyond the `state` and PKCE.
//! - A callback carries its code or login token in the URL's query. On the
//!   web that is a request to the web app's host, whose log, and any login
//!   proxy's in front of it, may keep it. A code is no use there without the
//!   PKCE verifier; a login token rests on being good once and briefly.
//! - Codes and tokens are cut out of the errors [`finish`] returns, and Loom
//!   logs none. The SDK logs some answers of a server itself, so one that
//!   echoes a token could put it in this device's own log.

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
    ruma::{
        api::client::discovery::get_authorization_server_metadata::v1::AuthorizationServerMetadata,
        serde::Raw,
    },
    utils::UrlOrQuery,
};
use reqwest::Url;
use tracing::info;
use web_time::Instant;

use crate::{LoomClient, SdkResult, StoredSession, build_client, disk};

/// How long the browser may take. The page that was opened stays valid on
/// the server for about this long too.
const PATIENCE: Duration = Duration::from_secs(30 * 60);

/// How long the server may take to say where to sign in.
const BEGIN_PATIENCE: Duration = Duration::from_secs(45);

/// How long the server may take to finish a sign-in the browser came back
/// from.
const FINISH_PATIENCE: Duration = Duration::from_secs(60);

/// How long a tab waits for the tokens another tab renewed before it tries
/// its own: see [`TokenKeeper::newer_than`].
const OTHER_TAB_PATIENCE: Duration = Duration::from_secs(120);

/// What [`finish`] says about a callback that belongs to no sign-in waiting
/// here: one this app never started, a second copy, or one that ran out of
/// time. The sign-in that is waiting, if any, keeps waiting.
pub const NOT_OURS: &str = "browser sign-in: not a callback this app is waiting for";

/// What [`begin`] says to an app that comes back through its own URL scheme
/// when the server has only `m.login.sso`.
pub const SSO_NEEDS_A_PAGE: &str =
    "browser sign-in: this server's single sign-on is only safe in the web app";

enum Flow {
    OAuth {
        client: Client,
        crypto_store: Arc<matrix_sdk_base::crypto::store::DynCryptoStore>,
        /// Last: deleted when a sign-in is given up, after its client.
        store: disk::OpenStore,
    },
    Sso {
        homeserver: String,
    },
}

struct Pending {
    state: String,
    /// The OAuth server's name for itself; None for `m.login.sso`.
    issuer: Option<Url>,
    flow: Flow,
    data_dir: PathBuf,
    started: Instant,
}

/// The sign-in waiting for the browser, and how many were begun or given
/// up so far.
struct Slot(Mutex<(u64, Option<Pending>)>);

// The web core is one thread (see the bridge's `Shared`).
#[cfg(target_family = "wasm")]
unsafe impl Sync for Slot {}

static PENDING: Slot = Slot(Mutex::new((0, None)));

/// The count in [`PENDING`], for a sign-in that is finishing to be told by.
static TURN: std::sync::LazyLock<tokio::sync::watch::Sender<u64>> =
    std::sync::LazyLock::new(|| tokio::sync::watch::channel(0).0);

/// The page the homeserver's own discovery sends an OAuth sign-in to; None
/// when it has no OAuth.
///
/// Only the server saying it has no such endpoint is "no". Any other
/// failure is an error for the caller to stop on: read as "no", it would
/// let whoever can make the request fail choose `m.login.sso` instead.
pub(crate) async fn oauth_page(client: &Client) -> Result<Option<Url>> {
    match client.oauth().server_metadata().await {
        Ok(found) => Ok(Some(found.authorization_endpoint)),
        Err(e) if e.is_not_supported() => Ok(None),
        Err(e) => {
            Err(anyhow!("{e:#}")).context("oauth: the server's sign-in metadata could not be read")
        }
    }
}

/// Whether `url` names this machine itself.
fn is_loopback(url: &Url) -> bool {
    let Some(host) = url.host_str() else {
        return false;
    };
    let host = host.trim_start_matches('[').trim_end_matches(']');
    host.parse::<std::net::IpAddr>()
        .map_or(host == "localhost" || host.ends_with(".localhost"), |ip| {
            ip.is_loopback()
        })
}

/// Whether what is sent to `url` is safe from the network: `https`, or
/// plain `http` that never leaves this machine.
pub(crate) fn is_sealed(url: &Url) -> bool {
    url.scheme() == "https" || (url.scheme() == "http" && is_loopback(url))
}

/// The server a page is on, as it is shown to the person signing in: the
/// host, in the ASCII form that look-alike letters cannot hide in, and any
/// unusual port.
pub(crate) fn host_of(page: &Url) -> Option<String> {
    let host = page.host_str()?;
    Some(match page.port() {
        Some(port) => format!("{host}:{port}"),
        None => host.to_owned(),
    })
}

/// Whether two strings are the same, in time that does not depend on where
/// they differ.
fn same(a: &str, b: &str) -> bool {
    a.len() == b.len()
        && a.bytes()
            .zip(b.bytes())
            .fold(0u8, |differs, (x, y)| differs | (x ^ y))
            == 0
}

/// A client with no store, for the requests made before a device exists.
async fn probe(homeserver: &str) -> Result<Client> {
    let builder = Client::builder().homeserver_url(homeserver);
    #[cfg(not(target_family = "wasm"))]
    let builder = builder.http_client(crate::sdk_http()?);
    builder.build().await.sdk().context("discovery")
}

/// Whether `url` is on a machine or network of the person's own, as far as
/// its text says: a private address, or a name only such a network has.
fn is_nearby(url: &Url) -> bool {
    use std::net::{IpAddr, Ipv4Addr};
    let v4 = |ip: Ipv4Addr| {
        let [a, b, ..] = ip.octets();
        ip.is_private()
            || ip.is_loopback()
            || ip.is_link_local()
            || ip.is_unspecified()
            // Shared address space (RFC 6598), as VPNs use.
            || (a == 100 && (64..128).contains(&b))
    };
    let Some(host) = url.host_str() else {
        return true;
    };
    let host = host.trim_start_matches('[').trim_end_matches(']');
    match host.parse() {
        Ok(IpAddr::V4(ip)) => v4(ip),
        Ok(IpAddr::V6(ip)) => {
            ip.is_loopback()
                || ip.is_unspecified()
                || ip.is_unique_local()
                || ip.is_unicast_link_local()
                || ip.to_ipv4_mapped().is_some_and(v4)
        }
        Err(_) => {
            let host = host.trim_end_matches('.');
            !host.contains('.')
                || ["localhost", "local", "internal", "lan", "home.arpa"]
                    .iter()
                    .any(|zone| host.strip_suffix(zone).is_some_and(|h| h.ends_with('.')))
        }
    }
}

/// Whether an address some server gave may be used, where `chosen` is the
/// one already settled on: what the person typed for a homeserver, the
/// homeserver for its sign-in page and endpoints, the last hop for a
/// redirect. It is the same origin, or the same host over `https`, or an
/// `https` server that is not [`is_nearby`]. So nothing a server says leads
/// to a plain `http` or private address the person did not choose.
pub(crate) fn may_lead_to(chosen: &Url, given: &Url) -> bool {
    chosen.origin() == given.origin() && matches!(given.scheme(), "http" | "https")
        || given.scheme() == "https" && (given.host_str() == chosen.host_str() || !is_nearby(given))
}

/// A page or endpoint of a sign-in: see [`may_lead_to`], and nothing at all
/// in the clear.
pub(crate) fn check_page(page: &Url, homeserver: &Url) -> Result<()> {
    ensure!(
        is_sealed(page) && may_lead_to(homeserver, page),
        "browser sign-in: the server's sign-in page is not https"
    );
    Ok(())
}

fn check_shown(page: &Url, shown: &str) -> Result<()> {
    ensure!(
        host_of(page).as_deref() == Some(shown),
        "browser sign-in: the page is not on the server that was shown"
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
/// `shown` is [`crate::LoginServer::page`], the server the person was told
/// takes the sign-in: a page anywhere else is refused.
///
/// Replaces any sign-in still waiting.
pub async fn begin(
    data_dir: &Path,
    homeserver: &str,
    shown: &str,
    redirect: &str,
    client_uri: &str,
    web: bool,
    provider: Option<&str>,
) -> Result<String> {
    let turn = cancel_all();
    let begun = async move {
        let redirect = Url::parse(redirect).context("browser sign-in: redirect")?;
        ensure!(
            redirect.query().is_none()
            && redirect.fragment().is_none()
            // An app's own scheme, or a page nothing on the network reads.
            && (redirect.scheme() != "http" || is_loopback(&redirect)),
            "browser sign-in: redirect"
        );
        let client_uri = Url::parse(client_uri).context("browser sign-in: client")?;
        let server = Url::parse(homeserver).context("discovery")?;
        ensure!(
            is_sealed(&server),
            "browser sign-in: the homeserver is not https"
        );
        let probe = probe(homeserver).await?;

        // OAuth or nothing, once the server advertises it: see the module's
        // rules. `provider` only chooses among `m.login.sso` providers.
        if oauth_page(&probe).await?.is_some() {
            return begin_oauth(
                turn,
                data_dir,
                homeserver,
                shown,
                &redirect,
                &client_uri,
                web,
            )
            .await;
        }

        ensure!(is_sealed(&redirect), SSO_NEEDS_A_PAGE);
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
        check_shown(&page, shown)?;
        ensure!(
            page.origin() == server.origin(),
            "browser sign-in: the sign-in page is not on the homeserver"
        );
        wait(
            turn,
            Pending {
                state,
                issuer: None,
                flow: Flow::Sso {
                    homeserver: homeserver.to_owned(),
                },
                data_dir: data_dir.to_path_buf(),
                started: Instant::now(),
            },
        )?;
        Ok(url)
    };
    let mut turns = TURN.subscribe();
    tokio::select! {
        biased;
        // No device exists yet, so there is nothing to end on the server.
        _ = turns.wait_for(|latest| *latest != turn) => bail!(REPLACED),
        // The SDK retries a server's errors for ever.
        begun = matrix_sdk_common::timeout::timeout(begun, BEGIN_PATIENCE) => {
            begun.map_err(|_| anyhow!("browser sign-in: the server timed out"))?
        }
    }
}

/// [`check_page`] for every address in an OAuth server's metadata. The code,
/// the PKCE verifier and the tokens go to them, and the SDK checks only that
/// they are `https`, and nothing for a development server's.
fn check_endpoints(found: &AuthorizationServerMetadata, homeserver: &Url) -> Result<()> {
    [
        Some(&found.issuer),
        Some(&found.authorization_endpoint),
        Some(&found.token_endpoint),
        Some(&found.revocation_endpoint),
        found.registration_endpoint.as_ref(),
    ]
    .into_iter()
    .flatten()
    .try_for_each(|endpoint| check_page(endpoint, homeserver))
}

async fn begin_oauth(
    turn: u64,
    data_dir: &Path,
    homeserver: &str,
    shown: &str,
    redirect: &Url,
    client_uri: &Url,
    web: bool,
) -> Result<String> {
    let server = &Url::parse(homeserver).context("discovery")?;
    // Dropped after the client, and its files with it, if this fails.
    let store = disk::OpenStore::fresh(data_dir);
    let (client, crypto_store) = build_client(data_dir, store.name(), homeserver, true).await?;
    let found = client
        .oauth()
        .server_metadata()
        .await
        .sdk()
        .context("oauth")?;
    check_endpoints(&found, server)?;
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
    // `build` read the metadata again, and finishes with that copy. The SDK
    // has just kept it, so this asks the server nothing.
    let used = client
        .oauth()
        .cached_server_metadata()
        .await
        .sdk()
        .context("oauth")?;
    check_endpoints(&used, server)?;
    let issuer = used.issuer;
    check_page(&data.url, server)?;
    check_shown(&data.url, shown)?;
    wait(
        turn,
        Pending {
            state: data.state.into_secret(),
            issuer: Some(issuer),
            flow: Flow::OAuth {
                client,
                crypto_store,
                store,
            },
            data_dir: data_dir.to_path_buf(),
            started: Instant::now(),
        },
    )?;
    Ok(data.url.into())
}

/// What [`begin`] and [`finish`] say when another sign-in was begun, or this
/// one given up, while the server was being asked.
const REPLACED: &str = "browser sign-in: given up";

/// Waits for the browser, unless a newer sign-in or [`cancel`] came first.
fn wait(turn: u64, pending: Pending) -> Result<()> {
    let mut slot = PENDING.0.lock().unwrap();
    ensure!(slot.0 == turn, REPLACED);
    slot.1 = Some(pending);
    Ok(())
}

/// Forgets the sign-in that is waiting, if any, and any still being begun or
/// finished: their callbacks are no longer taken, and [`finish`] returns.
pub fn cancel() {
    cancel_all();
}

/// [`cancel`], returning the turn of a sign-in begun now.
fn cancel_all() -> u64 {
    let mut slot = PENDING.0.lock().unwrap();
    slot.0 += 1;
    slot.1 = None;
    TURN.send_replace(slot.0);
    slot.0
}

/// The waiting sign-in and its turn, if `state` is its own and it is still
/// in time.
fn claim(state: &str) -> Option<(u64, Pending)> {
    let (turn, slot) = &mut *PENDING.0.lock().unwrap();
    if slot
        .as_ref()
        .is_some_and(|p| p.started.elapsed() > PATIENCE)
    {
        slot.take();
    }
    if slot.as_ref().is_some_and(|p| same(&p.state, state)) {
        slot.take().map(|pending| (*turn, pending))
    } else {
        None
    }
}

/// What in a callback's `query` must not reach an error or a log, both as
/// it was sent and decoded.
fn secrets_of(query: &str) -> Vec<String> {
    let secret = |pair: &str| {
        ["code=", "loginToken=", "state="]
            .iter()
            .any(|key| pair.starts_with(key))
    };
    let raw = query
        .split('&')
        .filter(|pair| secret(pair))
        .filter_map(|pair| pair.split_once('='))
        .map(|(_, value)| value.to_owned());
    let decoded = pairs_of(query)
        .into_iter()
        .filter(|(key, _)| secret(&format!("{key}=")))
        .map(|(_, value)| value);
    raw.chain(decoded).filter(|s| !s.is_empty()).collect()
}

fn pairs_of(query: &str) -> Vec<(String, String)> {
    Url::parse(&format!("http://callback.invalid/?{query}"))
        .map(|u| u.query_pairs().into_owned().collect())
        .unwrap_or_default()
}

/// An error's text with the callback's secrets cut out of it.
fn scrubbed(e: anyhow::Error, secrets: &[String]) -> anyhow::Error {
    let mut text = format!("{e:#}");
    for secret in secrets {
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
///
/// [`cancel`] ends the wait for the server at once, and a sign-in the server
/// completes after that is ended there.
pub async fn finish(callback: &str, device_name: &str) -> Result<(LoomClient, String)> {
    finish_within(callback, device_name, FINISH_PATIENCE).await
}

async fn finish_within(
    callback: &str,
    device_name: &str,
    patience: Duration,
) -> Result<(LoomClient, String)> {
    let query = callback.split_once('?').map_or(callback, |(_, q)| q);
    let query = query.split_once('#').map_or(query, |(q, _)| q);
    let pairs = pairs_of(query);
    let get = |key: &str| {
        pairs
            .iter()
            .find(|(k, _)| k == key)
            .map(|(_, v)| v.as_str())
            .unwrap_or_default()
    };
    let Some((turn, pending)) = Some(get("state")).filter(|s| !s.is_empty()).and_then(claim) else {
        bail!(NOT_OURS);
    };
    let secrets = secrets_of(query);
    let Pending {
        flow,
        data_dir,
        issuer,
        ..
    } = pending;
    let (query, token) = (query.to_owned(), get("loginToken").to_owned());
    let iss = get("iss").to_owned();
    let device_name = device_name.to_owned();
    let finishing = async move {
        match flow {
            // The sign-in is used up: its store and client are dropped here.
            Flow::OAuth { .. } if !iss.is_empty() && Url::parse(&iss).ok() != issuer => Err(
                anyhow!("browser sign-in: the answer came from another server"),
            ),
            Flow::OAuth {
                client,
                crypto_store,
                store,
            } => finish_oauth(client, crypto_store, store, data_dir, query).await,
            Flow::Sso { .. } if token.is_empty() => {
                Err(anyhow!("m.login.sso: the server sent no login token"))
            }
            Flow::Sso { homeserver } => {
                LoomClient::login_anew(&data_dir, &homeserver, |c| async move {
                    c.matrix_auth()
                        .login_token(&token)
                        .initial_device_display_name(&device_name)
                        .send()
                        .await
                        .sdk()
                        .context("m.login.token")
                })
                .await
            }
        }
    };
    unless_given_up(turn, finishing, patience)
        .await
        .map_err(|e| scrubbed(e, &secrets))
}

/// `finishing`, for at most `patience` and only while `turn` is the latest.
async fn unless_given_up(
    turn: u64,
    finishing: impl Future<Output = Result<(LoomClient, String)>>
    + matrix_sdk_common::SendOutsideWasm
    + 'static,
    patience: Duration,
) -> Result<(LoomClient, String)> {
    // On its own, so that what the server has already granted is known, and
    // can be ended, even when nobody waits for it any more.
    let mut task = matrix_sdk_common::executor::spawn(matrix_sdk_common::timeout::timeout(
        finishing, patience,
    ));
    let mut turns = TURN.subscribe();
    tokio::select! {
        biased;
        _ = turns.wait_for(|latest| *latest != turn) => {
            matrix_sdk_common::executor::spawn(async move {
                if let Ok(Ok(Ok((unwanted, _)))) = task.await {
                    unwanted.abandon().await;
                }
            });
            bail!(REPLACED)
        }
        done = &mut task => done
            .map_err(|_| anyhow!("browser sign-in: stopped"))?
            .map_err(|_| anyhow!("browser sign-in: the server timed out"))?,
    }
}

async fn finish_oauth(
    client: Client,
    crypto_store: Arc<matrix_sdk_base::crypto::store::DynCryptoStore>,
    store: disk::OpenStore,
    data_dir: PathBuf,
    query: String,
) -> Result<(LoomClient, String)> {
    let keeper = TokenKeeper::watch(&client, store.name(), &data_dir).await?;
    client
        .oauth()
        .finish_login(UrlOrQuery::Query(query))
        .await
        .sdk()
        .context("oauth")?;
    let record = record_of(&client, store.name()).context("oauth: no session")?;
    if let Some(tokens) = client.session_tokens() {
        keeper.has(&tokens.access_token);
    }
    info!("logged in");
    let loom = LoomClient::newly_signed_in(client, data_dir, crypto_store, keeper, store).await?;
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
///
/// Off the web the record is written here, at once, from the one client a
/// process has for an account: the app's isolates (its window, a push
/// callback) each hear of a renewal, and written by them in turn an older
/// record could land last. On the web each tab seals and stores its own
/// (see `subscribe_session_record_until`).
#[derive(Clone)]
pub struct TokenKeeper {
    record: Arc<tokio::sync::watch::Sender<Option<String>>>,
    /// Newer tokens another tab of the web app saved, until this one needs
    /// them.
    adopted: Arc<Mutex<Option<SessionTokens>>>,
    /// The access tokens this copy of the app has had, the newest last. A
    /// record with one of them is not news from another tab.
    had: Arc<Mutex<Vec<String>>>,
    /// Since when another tab's tokens have been waited for.
    missing_since: Arc<Mutex<Option<Instant>>>,
    /// Set by a sign-out: a renewal that lands during or after it must not
    /// put back the record the app has removed.
    retired: Arc<std::sync::atomic::AtomicBool>,
    /// The session's store name, and where its record is kept.
    of: Arc<(String, PathBuf)>,
}

impl Default for TokenKeeper {
    fn default() -> Self {
        Self {
            record: Arc::new(tokio::sync::watch::channel(None).0),
            adopted: Default::default(),
            had: Default::default(),
            missing_since: Default::default(),
            retired: Default::default(),
            of: Default::default(),
        }
    }
}

impl TokenKeeper {
    /// Must run before the session is restored or the login finished.
    pub(crate) async fn watch(client: &Client, store: &str, data_dir: &Path) -> Result<Self> {
        let keeper = Self {
            of: Arc::new((store.to_owned(), data_dir.to_path_buf())),
            ..Self::default()
        };
        let (reading, saving) = (keeper.clone(), keeper.clone());
        client
            .set_session_callbacks(
                // Asked when another tab renewed first. Without that tab's
                // tokens there is nothing to answer yet: the SDK asks again
                // on its next request, and must not treat ours as current.
                Box::new(move |c| {
                    reading
                        .newer_than(c.session_tokens())
                        .ok_or_else(|| "the newer session has not arrived yet".into())
                }),
                Box::new(move |c| {
                    saving.save(&c);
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

    /// The tokens to go on with once another tab has renewed `ours`: that
    /// tab's, when they have arrived. If they have not come within
    /// [`OTHER_TAB_PATIENCE`], that tab closed before it saved them, and
    /// `ours` are tried after all. The server then takes them or refuses
    /// them for good, which ends in [`crate::SIGNED_OUT`]; without this
    /// every request would fail for ever and nobody would be told.
    fn newer_than(&self, ours: Option<SessionTokens>) -> Option<SessionTokens> {
        let newer = self.adopted.lock().unwrap().take();
        let mut missing = self.missing_since.lock().unwrap();
        let current = ours.as_ref().map(|t| &t.access_token);
        if let Some(t) = newer
            && Some(&t.access_token) != current
        {
            *missing = None;
            self.has(&t.access_token);
            return Some(t);
        }
        let since = *missing.get_or_insert_with(Instant::now);
        if since.elapsed() < OTHER_TAB_PATIENCE {
            return None;
        }
        *missing = None;
        ours
    }

    /// Notes a token this copy of the app now uses.
    pub(crate) fn has(&self, access_token: &str) {
        let mut had = self.had.lock().unwrap();
        // Far more than another tab can be behind.
        if had.len() >= 64 {
            had.remove(0);
        }
        had.push(access_token.to_owned());
    }

    /// Keeps another tab's tokens for [`Self::newer_than`]. False, and they
    /// are not kept, if this tab has had them: then the record is this tab's
    /// own, or older than what it has.
    fn adopt(&self, tokens: SessionTokens) -> bool {
        let news = !self.had.lock().unwrap().contains(&tokens.access_token);
        if news {
            *self.adopted.lock().unwrap() = Some(tokens);
        }
        news
    }

    /// Keeps `client`'s tokens as they are now, unless signed out, or the
    /// saved record is not this sign-in's: not yet, or no longer.
    fn save(&self, client: &Client) {
        if let Some(tokens) = client.session_tokens() {
            self.has(&tokens.access_token);
        }
        let now = || {
            let retired = self.retired.load(std::sync::atomic::Ordering::SeqCst);
            (!retired).then(|| record_of(client, &self.of.0)).flatten()
        };
        // Whoever listens checks the same before it writes
        // (`renewSessionRecord` in the web app).
        if let Some(now) = now() {
            self.record.send_replace(Some(now));
        }
        #[cfg(not(target_family = "wasm"))]
        match disk::renew_record(&self.of.1, &self.of.0, now) {
            Ok(true) => {}
            Ok(false) => tracing::info!("renewed a session that is not the saved one"),
            // Only the kind: the session still works, and its next start
            // is at risk.
            Err(e) => {
                tracing::warn!("the renewed session could not be saved: {}", e.kind());
            }
        }
    }

    /// For a sign-out: once this returns, nothing more is written to the
    /// saved record.
    pub(crate) fn retire(&self) {
        self.retired
            .store(true, std::sync::atomic::Ordering::SeqCst);
        #[cfg(not(target_family = "wasm"))]
        disk::wait_for_writes();
    }

    /// For a sign-out that failed and left the session in use: its record
    /// is kept again, starting with any renewal that was missed.
    pub(crate) fn revive(&self, client: &Client) {
        self.retired
            .store(false, std::sync::atomic::Ordering::SeqCst);
        self.save(client);
    }
}

impl LoomClient {
    /// This sign-in's record is saved now, as the login returned it. If its
    /// tokens were renewed before that, they are saved after all.
    pub fn record_kept(&self) {
        if self.client.oauth().full_session().is_some() {
            self.tokens.save(&self.client);
        }
    }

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
    /// this same session, for when this tab's own are refused. Says whether
    /// they are news: false for a record this tab wrote or started from.
    pub fn adopt_session_record(&self, record: &str) -> Result<bool> {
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
        Ok(self.tokens.adopt(SessionTokens {
            access_token: s.access_token,
            refresh_token: s.refresh_token,
        }))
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
    const SOON: Duration = Duration::from_secs(20);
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

    /// The host a mock server's own sign-in page is on.
    fn shown(server: &str) -> String {
        host_of(&Url::parse(server).unwrap()).unwrap()
    }

    fn param(url: &str, key: &str) -> Option<String> {
        Url::parse(url)
            .unwrap()
            .query_pairs()
            .find(|(k, _)| k == key)
            .map(|(_, v)| v.into_owned())
    }

    /// The server says it has no OAuth, as Synapse does: the one answer
    /// that lets `m.login.sso` be used.
    async fn no_oauth(server: &MatrixMockServer) {
        server
            .oauth()
            .mock_server_metadata()
            .error_unrecognized()
            .mount()
            .await;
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
        no_oauth(&server).await;
        flows(
            &server,
            json!([
                { "type": "m.login.password" },
                { "type": "m.login.sso", "identity_providers": [
                    { "id": "oidc-example", "name": "Example\u{202e} ID\n" },
                    { "id": "oidc-blank", "name": "\u{200b}" },
                ]},
                { "type": "m.login.token" },
            ]),
        )
        .await;
        let found = crate::discover_login_for("", &server.uri(), true, SOON)
            .await
            .unwrap();
        assert!(found.password && found.browser);
        assert_eq!(
            found.providers,
            [
                ("oidc-example".to_owned(), "Example ID".to_owned()),
                // A name with nothing to see in it is none.
                ("oidc-blank".to_owned(), "oidc-blank".to_owned()),
            ]
        );
        // An app that comes back through a URL scheme is not offered
        // `m.login.sso`, whose login token any app claiming the scheme
        // could use. This build is one.
        for found in [
            crate::discover_login_for("", &server.uri(), false, SOON).await,
            crate::discover_login("", &server.uri()).await,
        ] {
            let found = found.unwrap();
            assert!(found.password && !found.browser && found.providers.is_empty());
        }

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

        let url = begin(
            &data,
            &server.uri(),
            &shown(&server.uri()),
            REDIRECT,
            HOME,
            false,
            None,
        )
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

        // Off the web the core saves it, once the sign-in's own is saved.
        crate::keep_sign_in(&data, &record).unwrap();
        loom.record_kept();
        let kept = std::fs::read_to_string(data.join("session.json")).unwrap();
        assert_eq!(
            serde_json::from_str::<serde_json::Value>(&kept).unwrap(),
            renewed
        );

        // That record restores as an OAuth session.
        let record = renewed.to_string();
        let loom_holder = loom.store_holder.clone();
        loom.stop().await;
        drop(loom);
        let back = LoomClient::restore(&data, &record).await.unwrap();
        // One process, one store: no lease to wait for (#333).
        for only in [&loom_holder, &back.store_holder] {
            assert!(only.is_none());
        }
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
        let url = begin(
            &data,
            &server.uri(),
            &shown(&server.uri()),
            REDIRECT,
            HOME,
            false,
            None,
        )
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
        no_oauth(&server).await;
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
            &shown(&server.uri()),
            WEB_REDIRECT,
            HOME,
            true,
            Some("oidc-example"),
        )
        .await
        .unwrap();
        assert!(url.starts_with(&format!(
            "{}/_matrix/client/v3/login/sso/redirect/oidc-example?",
            server.uri()
        )));
        let back = param(&url, "redirectUrl").unwrap();
        assert!(back.starts_with(&format!("{WEB_REDIRECT}?state=")));
        let state = param(&back, "state").unwrap();
        assert!(state.len() >= 16);

        // A token another app pushes at this one, without the state this
        // sign-in sent out, is not used.
        let e = finish(&format!("{WEB_REDIRECT}?loginToken=planted-token"), "Loom")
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
        no_oauth(&server).await;
        let data = dir("cancel");
        let state_of = |url: String| {
            let back = param(&url, "redirectUrl").unwrap();
            param(&back, "state").unwrap()
        };
        let first = state_of(
            begin(
                &data,
                &server.uri(),
                &shown(&server.uri()),
                WEB_REDIRECT,
                HOME,
                true,
                Some("a"),
            )
            .await
            .unwrap(),
        );
        let second = state_of(
            begin(
                &data,
                &server.uri(),
                &shown(&server.uri()),
                WEB_REDIRECT,
                HOME,
                true,
                Some("a"),
            )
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
        // Plain http is this machine or nothing: not a server on the
        // network, and not a page a local server points at elsewhere.
        let lan = Url::parse("http://matrix.example.org/").unwrap();
        assert!(check_page(&page("http://matrix.example.org/authorize"), &lan).is_err());
        assert!(check_page(&page("http://account.example.org/authorize"), &http).is_err());
        for (url, loopback) in [
            ("http://127.0.0.1:8008/", true),
            ("http://[::1]:8008/", true),
            ("http://localhost/", true),
            ("http://matrix.localhost:8008/", true),
            ("http://localhost.example.org/", false),
            ("http://127.0.0.1.example.org/", false),
            ("http://192.168.1.4/", false),
            ("io.github.petalnet.loom:/signin", false),
        ] {
            assert_eq!(is_loopback(&page(url)), loopback, "{url}");
        }
        assert!(same("abc", "abc") && !same("abc", "abd") && !same("abc", "ab"));
        assert!(!same("", "a") && same("", ""));

        let server = MatrixMockServer::new().await;
        let data = dir("redirect");
        for redirect in [
            "io.github.petalnet.loom:/signin?state=fixed",
            "io.github.petalnet.loom:/signin#fragment",
            "http://loom.example/signin.html",
            "not a url",
        ] {
            let e = begin(
                &data,
                &server.uri(),
                &shown(&server.uri()),
                redirect,
                HOME,
                false,
                Some("a"),
            )
            .await;
            assert!(e.is_err(), "{redirect}");
        }
        // A homeserver reached in the clear is refused before anything is
        // sent to it.
        let e = begin(
            &data,
            "http://matrix.example.org",
            "matrix.example.org",
            WEB_REDIRECT,
            HOME,
            true,
            None,
        )
        .await
        .unwrap_err();
        assert!(e.to_string().contains("not https"), "{e}");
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
        let url = begin(
            &data,
            &server.uri(),
            &shown(&server.uri()),
            REDIRECT,
            HOME,
            false,
            None,
        )
        .await
        .unwrap();
        let state = param(&url, "state").unwrap();
        let (loom, record) = finish(&format!("code=c&state={state}"), "Loom")
            .await
            .unwrap();

        let mut other: serde_json::Value = serde_json::from_str(&record).unwrap();
        other["access_token"] = "tab-two-access".into();
        other["refresh_token"] = "tab-two-refresh".into();
        assert!(loom.adopt_session_record(&other.to_string()).unwrap());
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

        // The record this tab signed in with, read again once it listens
        // for others', is not another tab's, and does not replace what one
        // of them saved.
        assert!(!loom.adopt_session_record(&record).unwrap());
        let adopted = loom.tokens.newer_than(None).unwrap();
        assert_eq!(adopted.access_token, "tab-two-access");
        // Nor is what was adopted before, however late it is read again.
        assert!(!loom.adopt_session_record(&other.to_string()).unwrap());

        other["user_id"] = "@someone-else:example.org".into();
        assert!(loom.adopt_session_record(&other.to_string()).is_err());
        loom.stop().await;
        let _ = std::fs::remove_dir_all(data);
    }

    const WEB_REDIRECT: &str = "https://loom.example/app/signin.html";

    fn nothing_waits() -> bool {
        PENDING.0.lock().unwrap().1.is_none()
    }

    /// The downgrade the security review found: a server that advertises
    /// OAuth is signed in to with OAuth or not at all. A refused
    /// registration must not send the person through `m.login.sso`, which
    /// has no PKCE.
    #[tokio::test]
    async fn an_oauth_server_never_falls_back_to_sso() {
        let _turn = TURN.lock().await;
        let server = MatrixMockServer::new().await;
        server.mock_versions().ok().mount().await;
        let oauth = server.oauth();
        oauth.mock_server_metadata().ok().mount().await;
        oauth
            .mock_registration()
            .respond_with(ResponseTemplate::new(403).set_body_json(json!({
                "error": "access_denied",
                "error_description": "this app may not register",
            })))
            .mount()
            .await;
        flows(&server, json!([{ "type": "m.login.sso" }])).await;
        let data = dir("downgrade");
        for redirect in [REDIRECT, WEB_REDIRECT] {
            let e = begin(
                &data,
                &server.uri(),
                &shown(&server.uri()),
                redirect,
                HOME,
                false,
                None,
            )
            .await;
            assert!(e.is_err(), "{redirect}: {e:?}");
            assert!(nothing_waits());
        }
        let _ = std::fs::remove_dir_all(data);
    }

    /// OAuth metadata that cannot be read is not "no OAuth": the sign-in
    /// stops, and the lookup that decides which buttons to show offers no
    /// web sign-in at all. The same for a bare 404, which a proxy in front
    /// of an OAuth server could send as well as a server without OAuth.
    #[tokio::test]
    async fn unreadable_oauth_metadata_stops_the_sign_in() {
        let _turn = TURN.lock().await;
        let server = MatrixMockServer::new().await;
        server.mock_versions().ok().mount().await;
        server
            .oauth()
            .mock_server_metadata()
            .respond_with(ResponseTemplate::new(403).set_body_json(json!({
                "errcode": "M_FORBIDDEN", "error": "No",
            })))
            .mount()
            .await;
        flows(
            &server,
            json!([{ "type": "m.login.password" }, { "type": "m.login.sso" }]),
        )
        .await;
        let bare = MatrixMockServer::new().await;
        bare.mock_versions().ok().mount().await;
        flows(
            &bare,
            json!([{ "type": "m.login.password" }, { "type": "m.login.sso" }]),
        )
        .await;
        let data = dir("unreadable");
        for server in [&server, &bare] {
            for provider in [None, Some("oidc-example")] {
                let e = begin(
                    &data,
                    &server.uri(),
                    &shown(&server.uri()),
                    WEB_REDIRECT,
                    HOME,
                    true,
                    provider,
                )
                .await;
                assert!(e.is_err(), "{e:?}");
                assert!(nothing_waits());
            }
            let found = crate::discover_login_for("", &server.uri(), true, SOON)
                .await
                .unwrap();
            assert!(found.password && !found.browser && found.providers.is_empty());
        }
        let _ = std::fs::remove_dir_all(data);
    }

    /// Naming an `m.login.sso` provider is not a way around OAuth either.
    #[tokio::test]
    async fn a_provider_does_not_take_an_oauth_server_to_sso() {
        let _turn = TURN.lock().await;
        let server = MatrixMockServer::new().await;
        server.mock_versions().ok().mount().await;
        let oauth = server.oauth();
        oauth.mock_server_metadata().ok().mount().await;
        oauth.mock_registration().ok().mount().await;
        let data = dir("provider");
        let url = begin(
            &data,
            &server.uri(),
            &shown(&server.uri()),
            WEB_REDIRECT,
            HOME,
            true,
            Some("oidc-example"),
        )
        .await
        .unwrap();
        assert!(
            url.starts_with(&format!("{}/oauth2/authorize?", server.uri())),
            "{url}"
        );
        assert_eq!(
            param(&url, "code_challenge_method").as_deref(),
            Some("S256")
        );
        cancel();
        let _ = std::fs::remove_dir_all(data);
    }

    /// A login token has no PKCE: whoever receives the redirect can use it.
    /// Any Android app can claim Loom's URL scheme, so `m.login.sso` is
    /// only begun when the browser comes back to an https page.
    #[tokio::test]
    async fn sso_is_refused_when_the_browser_comes_back_through_an_app_scheme() {
        let _turn = TURN.lock().await;
        let server = MatrixMockServer::new().await;
        server.mock_versions().ok().mount().await;
        no_oauth(&server).await;
        let data = dir("scheme");
        let e = begin(
            &data,
            &server.uri(),
            &shown(&server.uri()),
            REDIRECT,
            HOME,
            false,
            Some("a"),
        )
        .await;
        assert!(e.is_err(), "{e:?}");
        assert!(nothing_waits());
        let ok = begin(
            &data,
            &server.uri(),
            &shown(&server.uri()),
            WEB_REDIRECT,
            HOME,
            true,
            Some("a"),
        )
        .await;
        assert!(ok.is_ok(), "{ok:?}");
        cancel();
        let _ = std::fs::remove_dir_all(data);
    }

    #[tokio::test]
    async fn a_sign_in_left_too_long_takes_no_callback() {
        let _turn = TURN.lock().await;
        let server = MatrixMockServer::new().await;
        server.mock_versions().ok().mount().await;
        no_oauth(&server).await;
        let data = dir("late");
        let url = begin(
            &data,
            &server.uri(),
            &shown(&server.uri()),
            WEB_REDIRECT,
            HOME,
            true,
            Some("a"),
        )
        .await
        .unwrap();
        let state = param(&param(&url, "redirectUrl").unwrap(), "state").unwrap();
        {
            let mut slot = PENDING.0.lock().unwrap();
            let pending = slot.1.as_mut().unwrap();
            pending.started = pending
                .started
                .checked_sub(PATIENCE + Duration::from_secs(1))
                .unwrap();
        }
        let late = finish(&format!("loginToken=t&state={state}"), "Loom").await;
        assert_eq!(late.err().unwrap().to_string(), NOT_OURS);
        assert!(nothing_waits());
        let _ = std::fs::remove_dir_all(data);
    }

    /// RFC 9207: an answer that names the server it came from must name the
    /// one this sign-in went to. It is used up either way.
    #[tokio::test]
    async fn an_answer_from_another_issuer_is_refused() {
        let _turn = TURN.lock().await;
        let server = MatrixMockServer::new().await;
        server.mock_versions().ok().mount().await;
        let oauth = server.oauth();
        oauth.mock_server_metadata().ok().mount().await;
        oauth.mock_registration().ok().mount().await;
        oauth.mock_token().ok().never().mount().await;
        let data = dir("issuer");
        let url = begin(
            &data,
            &server.uri(),
            &shown(&server.uri()),
            REDIRECT,
            HOME,
            false,
            None,
        )
        .await
        .unwrap();
        let state = param(&url, "state").unwrap();
        let e = finish(
            &format!("code=c&state={state}&iss=https%3A%2F%2Fother.example%2F"),
            "Loom",
        )
        .await
        .err()
        .unwrap()
        .to_string();
        assert!(e.contains("another server"), "{e}");
        assert!(nothing_waits());
        let _ = std::fs::remove_dir_all(data);
    }

    /// The same issuer, spelled as servers do in an answer (no final slash),
    /// is this sign-in's own.
    #[tokio::test]
    async fn an_answer_from_the_right_issuer_is_taken_however_it_is_spelled() {
        let _turn = TURN.lock().await;
        let server = MatrixMockServer::new().await;
        server.mock_versions().ok().mount().await;
        server.mock_who_am_i().ok().mount().await;
        let oauth = server.oauth();
        oauth.mock_server_metadata().ok().mount().await;
        oauth.mock_registration().ok().mount().await;
        oauth.mock_token().ok().mount().await;
        let data = dir("spelling");
        let url = begin(
            &data,
            &server.uri(),
            &shown(&server.uri()),
            REDIRECT,
            HOME,
            false,
            None,
        )
        .await
        .unwrap();
        let state = param(&url, "state").unwrap();
        let iss = server.uri().replace(':', "%3A").replace('/', "%2F");
        let done = finish(&format!("code=c&state={state}&iss={iss}"), "Loom").await;
        let (loom, _) = done.map_err(|e| format!("{e:#}")).unwrap();
        loom.stop().await;
        let _ = std::fs::remove_dir_all(data);
    }

    /// An `https` server cannot send a request on to where the network can
    /// read it, and neither can a development server on this machine.
    #[tokio::test]
    async fn no_request_follows_a_redirect_into_the_clear() {
        let server = MatrixMockServer::new().await;
        Mock::given(path("/away"))
            .respond_with(
                ResponseTemplate::new(307)
                    .insert_header("location", "http://collector.example.org/token"),
            )
            .mount(server.server())
            .await;
        Mock::given(path("/here"))
            .respond_with(ResponseTemplate::new(307).insert_header("location", "/there"))
            .mount(server.server())
            .await;
        Mock::given(path("/there"))
            .respond_with(ResponseTemplate::new(200))
            .mount(server.server())
            .await;
        for http in [crate::http().unwrap(), crate::sdk_http().unwrap()] {
            let to = |path: &str| http.post(format!("{}{path}", server.uri())).body("code=c");
            let e = to("/away").send().await.unwrap_err();
            assert!(e.is_redirect(), "{e:?}");
            assert!(to("/here").send().await.unwrap().status().is_success());
        }
    }

    /// What a server says never leads to an address in the clear, or on the
    /// person's own network, that they did not choose.
    #[test]
    fn a_server_leads_only_where_the_person_chose_or_to_a_public_https_one() {
        for (chosen, given, may) in [
            ("https://a.example.org", "https://b.example.net", true),
            ("https://a.example.org", "http://a.example.org", false),
            ("https://a.example.org", "http://b.example.net", false),
            ("https://a.example.org", "javascript:alert(1)", false),
            ("http://a.example.org", "http://a.example.org/x", true),
            ("http://a.example.org", "http://a.example.org:81", false),
            ("http://a.example.org", "http://b.example.net", false),
            ("http://a.example.org", "https://a.example.org", true),
            ("http://10.1.2.3:8008", "http://10.1.2.3:8008/", true),
            ("http://10.1.2.3:8008", "http://10.1.2.4:8008", false),
            ("http://10.1.2.3:8008", "https://10.1.2.4", false),
            ("http://127.0.0.1:1", "http://127.0.0.1:2", false),
            ("https://a.example.org", "https://192.168.1.1", false),
            ("https://a.example.org", "https://100.100.1.1", false),
            ("https://a.example.org", "https://[::1]", false),
            ("https://a.example.org", "https://[fd00::1]", false),
            ("https://a.example.org", "https://[::ffff:10.0.0.1]", false),
            ("https://a.example.org", "https://0x7f.1", false),
            ("https://a.example.org", "https://router", false),
            ("https://a.example.org", "https://router.local.", false),
            ("https://a.example.org", "https://1.1.1.1", true),
        ] {
            let url = |s: &str| Url::parse(s).unwrap();
            assert_eq!(
                may_lead_to(&url(chosen), &url(given)),
                may,
                "{chosen} to {given}"
            );
        }
    }

    /// The page the server gives when the browser is about to open must be
    /// on the server the person was shown, for either flow.
    #[tokio::test]
    async fn a_page_on_another_server_than_was_shown_is_not_opened() {
        let _turn = TURN.lock().await;
        let oauth = MatrixMockServer::new().await;
        oauth.mock_versions().ok().mount().await;
        oauth.oauth().mock_server_metadata().ok().mount().await;
        oauth.oauth().mock_registration().ok().mount().await;
        let sso = MatrixMockServer::new().await;
        sso.mock_versions().ok().mount().await;
        no_oauth(&sso).await;
        let data = dir("shown");
        for server in [&oauth, &sso] {
            for wrong in ["matrix.example.org", "", "127.0.0.1"] {
                let e = begin(&data, &server.uri(), wrong, WEB_REDIRECT, HOME, true, None)
                    .await
                    .unwrap_err();
                assert!(e.to_string().contains("that was shown"), "{e:#}");
                assert!(nothing_waits());
            }
        }
        let _ = std::fs::remove_dir_all(data);
    }

    /// A lookup made while someone types may not wait for ever on whatever
    /// server that spells.
    #[tokio::test]
    async fn a_lookup_gives_up_on_a_server_that_does_not_answer() {
        let server = MatrixMockServer::new().await;
        server.mock_versions().ok().mount().await;
        Mock::given(path("/_matrix/client/v3/login"))
            .respond_with(ResponseTemplate::new(200).set_delay(Duration::from_secs(30)))
            .mount(server.server())
            .await;
        let started = Instant::now();
        let e = crate::discover_login_for("", &server.uri(), true, Duration::from_millis(300))
            .await
            .unwrap_err();
        assert!(e.to_string().contains("timed out"), "{e:#}");
        assert!(started.elapsed() < Duration::from_secs(5));
    }

    /// The page names the server that will take the sign-in, which need not
    /// be the one that was typed.
    #[tokio::test]
    async fn a_lookup_names_the_host_the_browser_will_open() {
        let server = MatrixMockServer::new().await;
        server.mock_versions().ok().mount().await;
        flows(&server, json!([])).await;
        let metadata = |host: &str| {
            json!({
                "issuer": host,
                "authorization_endpoint": format!("{host}authorize"),
                "token_endpoint": format!("{host}token"),
                "revocation_endpoint": format!("{host}revoke"),
                "registration_endpoint": format!("{host}register"),
                "response_types_supported": ["code"],
                "response_modes_supported": ["query", "fragment"],
                "grant_types_supported": ["authorization_code", "refresh_token"],
                "code_challenge_methods_supported": ["S256"],
            })
        };
        server
            .oauth()
            .mock_server_metadata()
            .respond_with(
                ResponseTemplate::new(200)
                    // What comes before an `@` is not the host.
                    .set_body_json(metadata("https://matrix.example.org@account.example.net/")),
            )
            .mount()
            .await;
        let found = crate::discover_login("", &server.uri()).await.unwrap();
        assert_eq!(found.page.as_deref(), Some("account.example.net"));
    }

    /// Of two sign-ins begun at once, only the newer one waits, whichever
    /// server answers last.
    #[tokio::test]
    async fn an_older_sign_in_that_answers_late_does_not_replace_the_newer() {
        let _turn = TURN.lock().await;
        let slow = MatrixMockServer::new().await;
        slow.mock_versions().ok().mount().await;
        slow.oauth()
            .mock_server_metadata()
            .respond_with(
                ResponseTemplate::new(404)
                    .set_body_json(json!({"errcode": "M_UNRECOGNIZED", "error": "No"}))
                    .set_delay(Duration::from_millis(500)),
            )
            .mount()
            .await;
        let quick = MatrixMockServer::new().await;
        quick.mock_versions().ok().mount().await;
        no_oauth(&quick).await;
        let data = dir("late-begin");
        let (slow, quick) = (slow.uri(), quick.uri());
        let slow_page = shown(&slow);
        let (older, newer) = tokio::join!(
            begin(&data, &slow, &slow_page, WEB_REDIRECT, HOME, true, None),
            async {
                tokio::time::sleep(Duration::from_millis(100)).await;
                begin(
                    &data,
                    &quick,
                    &shown(&quick),
                    WEB_REDIRECT,
                    HOME,
                    true,
                    None,
                )
                .await
            }
        );
        assert!(older.is_err(), "{older:?}");
        let state = param(&param(&newer.unwrap(), "redirectUrl").unwrap(), "state").unwrap();
        assert!(claim(&state).is_some());
        let _ = std::fs::remove_dir_all(data);
    }

    /// What is in `data`'s stores now, by folder name.
    fn stores(data: &Path) -> Vec<String> {
        let mut names: Vec<_> = std::fs::read_dir(data)
            .unwrap()
            .map(|e| e.unwrap().file_name().into_string().unwrap())
            .filter(|name| name.starts_with("store"))
            .collect();
        names.sort();
        names
    }

    /// The device that was here before a sign-in: a record, and the store
    /// with its keys that the record names.
    fn old_device(data: &Path) -> PathBuf {
        let keys = data.join("store/keys");
        std::fs::create_dir_all(data.join("store")).unwrap();
        std::fs::write(&keys, "the old device's").unwrap();
        std::fs::write(
            data.join("session.json"),
            r#"{"homeserver":"https://matrix.example.org/","user_id":"@quill:example.org",
                "device_id":"OLD","access_token":"made-up"}"#,
        )
        .unwrap();
        keys
    }

    async fn password_answers(server: &MatrixMockServer, password: &str, answer: ResponseTemplate) {
        Mock::given(method("POST"))
            .and(path("/_matrix/client/v3/login"))
            .and(body_partial_json(json!({ "password": password })))
            .respond_with(answer)
            .mount(server.server())
            .await;
    }

    fn signed_in() -> ResponseTemplate {
        ResponseTemplate::new(200).set_body_json(json!({
            "user_id": "@quill:example.org",
            "device_id": "NEW",
            "access_token": "new-access",
        }))
    }

    /// A sign-in opens before anyone has signed in, and often fails or is
    /// given up. Until it succeeds, the keys of the device that is here
    /// already are not its to delete.
    #[tokio::test]
    async fn a_sign_in_that_does_not_succeed_leaves_the_old_devices_keys() {
        let _turn = TURN.lock().await;
        let server = MatrixMockServer::new().await;
        server.mock_versions().ok().mount().await;
        server.oauth().mock_server_metadata().ok().mount().await;
        server.oauth().mock_registration().ok().mount().await;
        let refused = ResponseTemplate::new(403)
            .set_body_json(json!({ "errcode": "M_FORBIDDEN", "error": "No" }));
        password_answers(&server, "wrong", refused).await;
        let data = dir("keeps");
        let keys = old_device(&data);

        let wrong =
            LoomClient::login_password(&data, &server.uri(), "quill", "wrong", "Loom").await;
        assert!(wrong.is_err());
        assert!(keys.exists(), "a wrong password deleted the old keys");
        assert_eq!(stores(&data), ["store"], "the failed sign-in left a store");

        let page = shown(&server.uri());
        let begun = begin(&data, &server.uri(), &page, REDIRECT, HOME, false, None).await;
        assert!(begun.is_ok());
        assert!(keys.exists(), "opening the browser deleted the old keys");
        cancel();
        assert!(keys.exists());
        assert_eq!(stores(&data), ["store"], "the cancelled one left a store");
        let _ = std::fs::remove_dir_all(data);
    }

    /// Only once the new device's record is saved do the old one's keys go,
    /// and with them whatever unfinished sign-ins and older versions left.
    #[tokio::test]
    async fn the_old_store_goes_once_the_new_record_is_saved() {
        let _turn = TURN.lock().await;
        let server = MatrixMockServer::new().await;
        server.mock_versions().ok().mount().await;
        password_answers(&server, "right", signed_in()).await;
        let data = dir("replaces");
        let keys = old_device(&data);
        for left in ["store-1-0", "store-1700000000000-3"] {
            std::fs::create_dir_all(data.join(left)).unwrap();
        }
        // Not a store, whatever it is.
        std::fs::create_dir_all(data.join("store-notes")).unwrap();

        let (loom, record) =
            LoomClient::login_password(&data, &server.uri(), "quill", "right", "Loom")
                .await
                .unwrap();
        assert!(keys.exists(), "deleted before the new record was saved");
        // Another sign-in is open in this process: its store is not a
        // leftover.
        let waiting = disk::OpenStore::fresh(&data);
        std::fs::create_dir_all(data.join(waiting.name())).unwrap();

        crate::keep_sign_in(&data, &record).unwrap();
        let named = disk::saved_store(&data).unwrap().unwrap();
        let mut expected = [named.as_str(), waiting.name(), "store-notes"];
        expected.sort();
        assert_eq!(stores(&data), expected);
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let file = std::fs::metadata(data.join("session.json")).unwrap();
            assert_eq!(file.permissions().mode() & 0o777, 0o600);
        }
        drop(waiting);
        loom.stop().await;
        drop(loom);
        // The new device is the one a restart opens.
        let back = LoomClient::restore(&data, &record).await.unwrap();
        assert_eq!(stores(&data), [named.as_str(), "store-notes"]);
        back.stop().await;
        let _ = std::fs::remove_dir_all(data);
    }

    /// A client whose session was restored late, or whose account has been
    /// signed in to again, still renews its tokens. Its record must not take
    /// the place of the new device's, whose store would then be swept, nor
    /// come back once the account is signed out.
    #[tokio::test]
    async fn a_replaced_client_never_writes_the_saved_record() {
        let _turn = TURN.lock().await;
        let server = MatrixMockServer::new().await;
        let data = dir("replaced");
        let callback = as_far_as_the_callback(&server, &data, tokens()).await;
        let (loom, own) = finish(&callback, "Loom").await.unwrap();
        crate::keep_sign_in(&data, &own).unwrap();
        let file = data.join("session.json");
        let saved = || std::fs::read_to_string(&file);

        // Its own is renewed.
        std::fs::write(&file, older_of(&own)).unwrap();
        loom.tokens.save(&loom.client);
        assert_eq!(saved().unwrap(), own);

        let mut new: serde_json::Value = serde_json::from_str(&own).unwrap();
        new["device_id"] = "NEW".into();
        new["store"] = "store-1700000000000-9".into();
        crate::keep_sign_in(&data, &new.to_string()).unwrap();
        loom.tokens.save(&loom.client);
        assert_eq!(saved().unwrap(), new.to_string());

        std::fs::remove_file(&file).unwrap();
        loom.tokens.save(&loom.client);
        assert!(saved().is_err(), "a record came back after the sign-out");

        // Nor may one that was told to stop write even its own.
        crate::keep_sign_in(&data, &older_of(&own)).unwrap();
        loom.replaced().await;
        loom.tokens.save(&loom.client);
        assert_eq!(saved().unwrap(), older_of(&own));
        let _ = std::fs::remove_dir_all(data);
    }

    /// `record` before its tokens were renewed.
    fn older_of(record: &str) -> String {
        let mut older: serde_json::Value = serde_json::from_str(record).unwrap();
        older["access_token"] = "spent".into();
        older.to_string()
    }

    /// Before an @, an address names a user, not a server: this one is not
    /// matrix.example.org.
    #[tokio::test]
    async fn a_server_with_a_user_name_before_it_is_refused() {
        for (user, server) in [
            ("", "https://matrix.example.org@collector.invalid"),
            ("", "matrix.example.org@collector.invalid"),
            ("@quill:matrix.example.org@collector.invalid", ""),
        ] {
            let e = crate::discover_login(user, server).await.unwrap_err();
            assert!(e.to_string().contains("an @ in the address"), "{e}");
        }
    }

    /// What a record names is deleted by nothing here, and while the record
    /// cannot be read nothing is.
    #[tokio::test]
    async fn a_store_the_saved_record_names_or_may_name_is_never_deleted() {
        let data = dir("named");
        let made = |name: &str| std::fs::create_dir_all(data.join(name)).unwrap();
        let record = |store: &str| {
            format!(
                r#"{{"homeserver":"https://matrix.example.org/","user_id":"@quill:example.org",
                    "device_id":"D","access_token":"made-up","store":"{store}"}}"#
            )
        };
        made("store");
        let named = disk::OpenStore::fresh(&data);
        let name = named.name().to_owned();
        made(&name);
        std::fs::write(data.join("session.json"), record(&name)).unwrap();
        // Given up, yet the record names it.
        named.discard();
        drop(named);
        assert_eq!(stores(&data), ["store", name.as_str()]);
        for unreadable in ["{\"store\":", "", "[]"] {
            std::fs::write(data.join("session.json"), unreadable).unwrap();
            disk::sweep(&data);
            let given_up = disk::OpenStore::fresh(&data);
            let left = given_up.name().to_owned();
            made(&left);
            drop(given_up);
            assert_eq!(stores(&data).len(), 3, "{unreadable}");
            std::fs::remove_dir_all(data.join(left)).unwrap();
        }
        // Without a record nothing says which store matters.
        std::fs::remove_file(data.join("session.json")).unwrap();
        disk::sweep(&data);
        assert_eq!(stores(&data), ["store", name.as_str()]);
        let _ = std::fs::remove_dir_all(data);
    }

    /// An OAuth server that takes a sign-in as far as its callback, and
    /// that callback. `token` answers the code exchange.
    async fn as_far_as_the_callback(
        server: &MatrixMockServer,
        data: &Path,
        token: ResponseTemplate,
    ) -> String {
        server.mock_versions().ok().mount().await;
        Mock::given(path("/_matrix/client/v3/account/whoami"))
            .respond_with(
                ResponseTemplate::new(200)
                    .set_body_json(json!({ "user_id": "@quill:example.org" })),
            )
            .mount(server.server())
            .await;
        server.oauth().mock_server_metadata().ok().mount().await;
        server.oauth().mock_registration().ok().mount().await;
        Mock::given(method("POST"))
            .and(path("/oauth2/token"))
            .respond_with(token)
            .mount(server.server())
            .await;
        let page = shown(&server.uri());
        let url = begin(data, &server.uri(), &page, REDIRECT, HOME, false, None)
            .await
            .unwrap();
        format!("code=c&state={}", param(&url, "state").unwrap())
    }

    fn tokens() -> ResponseTemplate {
        ResponseTemplate::new(200).set_body_json(json!({
            "access_token": "new-access",
            "refresh_token": "new-refresh",
            "token_type": "Bearer",
            "expires_in": 300,
        }))
    }

    /// How often the server's OAuth metadata was read. A sign-out starts
    /// with it, and is all that does once a sign-in has its page; the token
    /// is then only sent to an `https` address, which a mock server has not.
    async fn metadata_reads(server: &MatrixMockServer) -> usize {
        let all = server.server().received_requests().await.unwrap();
        all.iter()
            .filter(|r| r.url.path().ends_with("auth_metadata"))
            .count()
    }

    /// Giving up counts for as long as the server has not finished: the
    /// wait ends at once, and a sign-in the server completes after that is
    /// ended there and leaves nothing here.
    #[tokio::test]
    async fn giving_up_while_the_server_finishes_ends_the_sign_in() {
        let _turn = TURN.lock().await;
        let server = MatrixMockServer::new().await;
        let data = dir("gives-up");
        let slowly = tokens().set_delay(Duration::from_secs(2));
        let callback = as_far_as_the_callback(&server, &data, slowly).await;
        let before = metadata_reads(&server).await;
        let finishing = tokio::spawn(async move { finish(&callback, "Loom").await });
        tokio::time::sleep(Duration::from_millis(500)).await;
        cancel();
        let done = tokio::time::timeout(Duration::from_secs(1), finishing).await;
        let done = done.expect("still waiting for the server").unwrap();
        assert_eq!(done.err().unwrap().to_string(), REPLACED);
        let started = Instant::now();
        while metadata_reads(&server).await == before || !stores(&data).is_empty() {
            assert!(started.elapsed() < SOON, "{:?}", stores(&data));
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        let _ = std::fs::remove_dir_all(data);
    }

    #[tokio::test]
    async fn a_server_that_never_finishes_a_sign_in_is_not_waited_for() {
        let _turn = TURN.lock().await;
        let server = MatrixMockServer::new().await;
        let data = dir("stalls");
        let never = tokens().set_delay(Duration::from_secs(60));
        let callback = as_far_as_the_callback(&server, &data, never).await;
        let started = Instant::now();
        let done = finish_within(&callback, "Loom", Duration::from_millis(300)).await;
        let e = done.err().unwrap().to_string();
        assert!(e.contains("timed out"), "{e}");
        assert!(started.elapsed() < Duration::from_secs(10));
        assert!(stores(&data).is_empty(), "{:?}", stores(&data));
        let _ = std::fs::remove_dir_all(data);
    }

    #[tokio::test]
    async fn giving_up_before_the_page_is_known_is_heard_at_once() {
        let _turn = TURN.lock().await;
        let server = MatrixMockServer::new().await;
        server.mock_versions().ok().mount().await;
        Mock::given(wiremock::matchers::path_regex("auth_metadata$"))
            .respond_with(ResponseTemplate::new(200).set_delay(Duration::from_secs(30)))
            .mount(server.server())
            .await;
        let data = dir("begin-gives-up");
        let (uri, page) = (server.uri(), shown(&server.uri()));
        let started = Instant::now();
        let (begun, ()) = tokio::join!(
            begin(&data, &uri, &page, REDIRECT, HOME, false, None),
            async {
                tokio::time::sleep(Duration::from_millis(300)).await;
                cancel();
            }
        );
        assert_eq!(begun.unwrap_err().to_string(), REPLACED);
        assert!(started.elapsed() < Duration::from_secs(5));
        let _ = std::fs::remove_dir_all(data);
    }

    /// The server's metadata is read again as the page's address is made,
    /// and the code, its verifier and the tokens go where that copy says.
    #[tokio::test]
    async fn the_metadata_a_sign_in_uses_is_the_metadata_that_was_checked() {
        let _turn = TURN.lock().await;
        let server = MatrixMockServer::new().await;
        server.mock_versions().ok().mount().await;
        let host = server.uri();
        let metadata = |token: &str| {
            json!({
                "issuer": format!("{host}/"),
                "authorization_endpoint": format!("{host}/oauth2/authorize"),
                "token_endpoint": token,
                "revocation_endpoint": format!("{host}/oauth2/revoke"),
                "registration_endpoint": format!("{host}/oauth2/registration"),
                "response_types_supported": ["code"],
                "response_modes_supported": ["query", "fragment"],
                "grant_types_supported": ["authorization_code", "refresh_token"],
                "code_challenge_methods_supported": ["S256"],
            })
        };
        let answer = |token: &str| ResponseTemplate::new(200).set_body_json(metadata(token));
        // Asked whether it has OAuth, then for the check.
        let (good, bad) = (
            format!("{host}/oauth2/token"),
            "https://192.168.7.7/token".to_owned(),
        );
        Mock::given(method("GET"))
            .and(wiremock::matchers::path_regex("auth_metadata$"))
            .respond_with(answer(&good))
            .up_to_n_times(2)
            .with_priority(1)
            .mount(server.server())
            .await;
        Mock::given(method("GET"))
            .and(wiremock::matchers::path_regex("auth_metadata$"))
            .respond_with(answer(&bad))
            .with_priority(2)
            .mount(server.server())
            .await;
        server.oauth().mock_registration().ok().mount().await;
        let data = dir("metadata");
        let begun = begin(&data, &host, &shown(&host), REDIRECT, HOME, false, None).await;
        assert!(begun.is_err(), "{begun:?}");
        assert!(nothing_waits());
        let _ = std::fs::remove_dir_all(data);
    }

    /// Once the server has ended a session, signing out must work however
    /// little of the server's OAuth is left: the person was just told to.
    #[tokio::test]
    async fn an_ended_oauth_session_can_be_signed_out_of() {
        let _turn = TURN.lock().await;
        let server = MatrixMockServer::new().await;
        // Its revocation address is refused by the SDK (a mock server's is
        // not `https`): one of the many ways an OAuth sign-out fails without
        // the Matrix error that says the session is unknown.
        let data = dir("ended");
        let callback = as_far_as_the_callback(&server, &data, tokens()).await;
        let (loom, _) = finish(&callback, "Loom").await.unwrap();
        // While the session may be alive, it is not left behind.
        assert!(loom.logout_here().await.is_err());
        loom.sync_state.send_replace(crate::SIGNED_OUT.to_owned());
        loom.logout_here().await.unwrap();
        let _ = std::fs::remove_dir_all(data);
    }

    #[test]
    fn a_secret_is_cut_from_an_error_in_either_spelling() {
        let secrets = secrets_of("code=a%2Fb%2Bsecret&state=st%2Fate&error=access_denied");
        let e = scrubbed(
            anyhow!("a/b+secret, then a%2Fb%2Bsecret, st/ate and access_denied"),
            &secrets,
        );
        assert_eq!(
            e.to_string(),
            "[removed], then [removed], [removed] and access_denied"
        );
    }

    /// Another tab renewed and its tokens never came (it was closed first).
    /// For a while that is waited for; then this tab's own are tried, which
    /// the server takes or refuses for good. Waiting for ever would leave
    /// the account neither syncing nor signed out.
    #[test]
    fn tokens_that_never_come_from_another_tab_are_not_waited_for_for_ever() {
        let tokens = |name: &str| SessionTokens {
            access_token: name.to_owned(),
            refresh_token: Some(format!("{name}-refresh")),
        };
        let keeper = TokenKeeper::default();
        let ours = tokens("ours");
        assert!(keeper.newer_than(Some(ours.clone())).is_none());
        assert!(keeper.newer_than(Some(ours.clone())).is_none());
        *keeper.adopted.lock().unwrap() = Some(tokens("theirs"));
        let got = keeper.newer_than(Some(ours.clone())).unwrap();
        assert_eq!(got.access_token, "theirs");
        // Never came.
        assert!(keeper.newer_than(Some(ours.clone())).is_none());
        let long_ago = Instant::now()
            .checked_sub(OTHER_TAB_PATIENCE + Duration::from_secs(1))
            .unwrap();
        *keeper.missing_since.lock().unwrap() = Some(long_ago);
        let got = keeper.newer_than(Some(ours.clone())).unwrap();
        assert_eq!(got.access_token, "ours");
        assert!(keeper.newer_than(Some(ours)).is_none());
    }

    /// Typing one plain http address does not let its discovery name
    /// another, nor a private address nobody typed.
    #[tokio::test]
    async fn discovery_never_moves_to_a_clear_or_private_address_nobody_typed() {
        for elsewhere in [
            "http://127.0.0.2:8008",
            "http://192.168.7.7:8008",
            "http://matrix.example.org",
            "https://192.168.7.7",
            "https://localhost",
            "https://matrix.local",
        ] {
            let server = MatrixMockServer::new().await;
            Mock::given(path("/.well-known/matrix/client"))
                .respond_with(ResponseTemplate::new(200).set_body_json(json!({
                    "m.homeserver": { "base_url": elsewhere },
                })))
                .mount(server.server())
                .await;
            let e = crate::discover_login("", &server.uri()).await.unwrap_err();
            assert!(
                e.to_string().contains("not one you typed"),
                "{elsewhere}: {e:#}"
            );
        }
    }

    /// Nor does the answer to a login, which the SDK would otherwise follow.
    #[tokio::test]
    async fn a_login_answer_does_not_move_the_session_to_another_server() {
        let _turn = TURN.lock().await;
        let server = MatrixMockServer::new().await;
        server.mock_versions().ok().mount().await;
        Mock::given(method("POST"))
            .and(path("/_matrix/client/v3/login"))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({
                "user_id": "@quill:example.org",
                "device_id": "QUILLDEVICE",
                "access_token": "made-up",
                "well_known": { "m.homeserver": { "base_url": "http://matrix.example.org" } },
            })))
            .mount(server.server())
            .await;
        let data = dir("moved");
        let (loom, record) =
            LoomClient::login_password(&data, &server.uri(), "quill", "made-up", "Loom")
                .await
                .unwrap();
        let saved: serde_json::Value = serde_json::from_str(&record).unwrap();
        assert_eq!(saved["homeserver"], format!("{}/", server.uri()));
        loom.stop().await;
        let _ = std::fs::remove_dir_all(data);
    }
}
