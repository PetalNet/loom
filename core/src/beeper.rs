//! Beeper's passwordless login: email → emailed code → JWT, which Matrix
//! accepts as `org.matrix.login.jwt`. Mirrors beeper/bridge-manager's
//! `api/beeperapi/login.go`.

use anyhow::{Context, Result, bail};
use serde::Deserialize;
use serde_json::json;

const API: &str = "https://api.beeper.com";
/// Beeper's public client header for the login endpoints (same as bbctl).
const LOGIN_AUTH: &str = "Bearer BEEPER-PRIVATE-API-PLEASE-DONT-USE";
pub const HOMESERVER: &str = "https://matrix.beeper.com";

#[derive(Deserialize)]
struct StartLogin {
    request: String,
}

#[derive(Deserialize)]
struct CodeResponse {
    token: String,
}

/// The most bytes of one answer that are read: each is a few fields.
const MOST: usize = 64 * 1024;

async fn post(path: &str, body: serde_json::Value) -> Result<Vec<u8>> {
    let resp = crate::http()?
        .post(format!("{API}{path}"))
        .header("Authorization", LOGIN_AUTH)
        .json(&body)
        .send()
        .await
        .with_context(|| format!("POST {path}"))?;
    let status = resp.status();
    let answer = crate::actions::read_within(resp, MOST).await;
    if !status.is_success() {
        let text = String::from_utf8_lossy(&answer.unwrap_or_default()).into_owned();
        bail!("POST {path}: HTTP {status}: {text}");
    }
    answer.with_context(|| format!("POST {path}"))
}

/// Starts a login and asks Beeper to email a code. Returns the request ID.
pub async fn request_email_code(email: &str) -> Result<String> {
    let start: StartLogin = serde_json::from_slice(&post("/user/login", json!({})).await?)?;
    post(
        "/user/login/email",
        json!({ "request": start.request, "email": email, "appType": "loom", "onlyExistingAccounts": true }),
    )
    .await?;
    Ok(start.request)
}

/// Exchanges the emailed code for a JWT usable with `org.matrix.login.jwt`.
pub async fn submit_code(request: &str, code: &str) -> Result<String> {
    let answer = post(
        "/user/login/response",
        json!({ "request": request, "response": code.trim(), "appType": "loom", "onlyExistingAccounts": true }),
    )
    .await?;
    Ok(serde_json::from_slice::<CodeResponse>(&answer)?.token)
}
