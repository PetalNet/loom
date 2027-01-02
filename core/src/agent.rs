//! Carry only the opaque MSC4564 extension to the account's contact book.
//! The book has the final say, including explicit opt-outs from wildcard rules.
use serde::Deserialize;
use serde_json::value::RawValue;

#[derive(Deserialize)]
struct Envelope<'a> {
    #[serde(borrow)]
    content: Fields<'a>,
}

#[derive(Deserialize)]
struct Fields<'a> {
    #[serde(borrow, rename = "m.agent")]
    stable: Option<&'a RawValue>,
    #[serde(borrow, rename = "org.fluxchat.agent")]
    unstable: Option<&'a RawValue>,
    #[serde(borrow, rename = "m.new_content")]
    replacement: Option<&'a RawValue>,
}

/// Only the SDK's accepted edit may replace the original. An edit without
/// the extension clears it, even if the fallback still contains an old claim.
pub(crate) fn envelope(json: &str, edited: bool) -> Option<String> {
    let mut fields = serde_json::from_str::<Envelope>(json).ok()?.content;
    if edited {
        fields = serde_json::from_str(fields.replacement?.get()).ok()?;
    }
    let raw = fields.stable.or(fields.unstable)?.get();
    (raw.len() <= 8192 && raw.starts_with('{')).then(|| raw.to_owned())
}

/// The room list carries only the current pool reading alongside the run.
/// Never trust an internal field supplied inside the status by the sender.
fn inbox_claim(json: &str, edited: bool, encrypted: bool) -> Option<String> {
    let claim = envelope(json, edited)?;
    let mut data: serde_json::Value = serde_json::from_str(&claim).ok()?;
    let map = data.as_object_mut()?;
    map.remove("_loom_pool");
    if encrypted
        && json.contains("dev.petalnet.loom.quota")
        && let Some(parts) = extensions(json, edited, encrypted)
        && let Ok(mut fields) = serde_json::from_str::<serde_json::Value>(&parts)
        && let Some(pool) = fields.get_mut("dev.petalnet.loom.quota")
    {
        map.insert("_loom_pool".to_owned(), pool.take());
    }
    serde_json::to_string(&data).ok()
}

/// A recent effective message from a possible agent. Only the contact book
/// knows about explicit opt-outs, so keep the extension opaque here.
#[derive(Clone, Debug, PartialEq)]
pub struct AgentUpdate {
    pub sender: String,
    pub event_id: String,
    pub ts: u64,
    pub claim: String,
}

/// Fold only the local cache. Do not open timelines or fetch history for the
/// inbox. An edit can clear a claim, but cannot supply its own author or
/// resurrect a hidden, missing or redacted original.
pub(crate) async fn updates(
    room: &matrix_sdk::Room,
    candidates: &[String],
    muted: &crate::Muted,
    hidden: &crate::Hidden,
) -> Option<Vec<AgentUpdate>> {
    use matrix_sdk::ruma::events::room::message::{MessageType, Relation};
    use matrix_sdk::ruma::events::{AnySyncMessageLikeEvent as M, AnySyncTimelineEvent as T};
    use std::collections::HashMap;
    if candidates.is_empty() {
        return None;
    }
    let client = room.client();
    let (cache, _keep) = client.event_cache()?.room(room.room_id()).await.ok()?;
    let mut edits = HashMap::new();
    let mut found = Vec::new();
    let mut scanned = 0;
    cache
        .rfind_map_event_in_memory_by(|e| {
            scanned += 1;
            if scanned > 512 || found.len() >= 32 {
                return Some(());
            }
            let sender = e.sender()?;
            if muted.contains(sender.as_str())
                || !candidates.iter().any(|id| id == sender.as_str())
                || crate::deleted_for_me(e, hidden)
            {
                return None;
            }
            let T::MessageLike(M::RoomMessage(m)) = e.raw().deserialize().ok()? else {
                return None;
            };
            let m = m.as_original()?;
            let ts = u64::from(m.origin_server_ts.0);
            let raw = e.raw().json().get();
            if let Some(Relation::Replacement(edit)) = &m.content.relates_to {
                let key = (m.sender.clone(), edit.event_id.clone());
                let claim = matches!(
                    edit.new_content.msgtype,
                    MessageType::Text(_) | MessageType::Notice(_)
                )
                .then(|| inbox_claim(raw, true, e.encryption_info().is_some()))
                .flatten();
                if edits.get(&key).is_none_or(|(last, _)| ts > *last) {
                    edits.insert(key, (ts, claim));
                }
                return None;
            }
            if !matches!(
                m.content.msgtype,
                MessageType::Text(_) | MessageType::Notice(_)
            ) {
                return None;
            }
            let (ts, claim) = edits
                .remove(&(m.sender.clone(), m.event_id.clone()))
                .unwrap_or_else(|| (ts, inbox_claim(raw, false, e.encryption_info().is_some())));
            found.push(AgentUpdate {
                sender: m.sender.to_string(),
                event_id: m.event_id.to_string(),
                ts,
                claim: claim?,
            });
            None
        })
        .await
        .ok()?;
    found.sort_by_key(|event| std::cmp::Reverse(event.ts));
    (!found.is_empty()).then_some(found)
}

/// Carry only the named application payloads. Never expose the entire
/// decrypted event (or arbitrary relations) to a widget.
pub(crate) fn extensions(json: &str, edited: bool, encrypted: bool) -> Option<String> {
    if !json.contains("dev.petalnet.loom.") {
        return None;
    }
    let mut event: serde_json::Value = serde_json::from_str(json).ok()?;
    let mut content = event.get_mut("content")?;
    if edited {
        content = content.get_mut("m.new_content")?;
    }
    let mut fields = serde_json::Map::new();
    for name in [
        "dev.petalnet.loom.run",
        "dev.petalnet.loom.ui",
        "dev.petalnet.loom.ui_event",
        "dev.petalnet.loom.artifact",
        "dev.petalnet.loom.prompt",
        "dev.petalnet.loom.quota",
    ] {
        if name == "dev.petalnet.loom.quota" && !encrypted {
            continue;
        }
        if let Some(value) = content.get_mut(name).filter(|v| v.is_object()) {
            fields.insert(name.to_owned(), value.take());
        }
    }
    if fields.is_empty() {
        return None;
    }
    let raw = serde_json::to_string(&fields).ok()?;
    (raw.len() <= 49152).then_some(raw)
}

fn attach(content: &mut serde_json::Value, field: &str, data: &str) -> anyhow::Result<()> {
    anyhow::ensure!(data.len() <= 32768, "agent response too large");
    let value: serde_json::Value = serde_json::from_str(data)?;
    match field {
        "dev.petalnet.loom.delivery" => anyhow::ensure!(
            matches!(value.as_str(), Some("steer" | "queue")),
            "invalid delivery"
        ),
        "dev.petalnet.loom.control"
        | "dev.petalnet.loom.ui_event"
        | "dev.petalnet.loom.prompt_reply" => {
            anyhow::ensure!(value["v"].as_u64() == Some(1), "invalid version")
        }
        _ => anyhow::bail!("unsupported agent response"),
    }
    content[field] = value;
    Ok(())
}

impl crate::LoomClient {
    /// Use the SDK send queue for encryption, ordering, retries and local echo.
    pub async fn send_agent_message(
        &self,
        view: crate::ChatView<'_>,
        body: &str,
        field: &str,
        data: &str,
        reply_to: Option<&str>,
    ) -> anyhow::Result<()> {
        use crate::SdkResult;
        use matrix_sdk::ruma::{EventId, serde::Raw};
        let room = self.room(view.room)?;
        anyhow::ensure!(
            room.encryption_state().is_encrypted(),
            "agent controls require encryption"
        );
        anyhow::ensure!(!body.trim().is_empty(), "missing text fallback");
        let message = self.typed_message(view.room, body).await;
        let relation = self.relation_in(view).await?;
        let mut content = serde_json::to_value(message.with_relation(relation))?;
        attach(&mut content, field, data)?;
        if let Some(id) = reply_to {
            let id = EventId::parse(id)?;
            let rel = &mut content["m.relates_to"];
            rel["m.in_reply_to"] = serde_json::json!({"event_id":id});
            if let Some(map) = rel.as_object_mut() {
                map.remove("is_falling_back");
            }
        }
        room.send_queue()
            .send_raw(
                Raw::new(&content)?.cast_unchecked(),
                "m.room.message".to_owned(),
            )
            .await
            .sdk()?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::envelope;

    #[cfg(not(target_family = "wasm"))]
    #[tokio::test]
    async fn inbox_status_folds_same_sender_edits_and_honours_deletions() {
        use matrix_sdk::{ruma::room_id, test_utils::mocks::MatrixMockServer};
        use serde_json::json;
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        let _loom = crate::LoomClient::new(client.clone(), std::env::temp_dir());
        let room_id = room_id!("!desk:loom.test");
        let agent = "@desk:loom.test";
        let other = "@other:loom.test";
        let event = |id: &str, sender: &str, ts: u64, state: &str| {
            let mut content =
                json!({"msgtype":"m.notice","body":"Fallback","m.agent":{"v":1,"state":state}});
            if ts > 1 {
                content = json!({"msgtype":"m.notice","body":"* Fallback","m.new_content":content,
                    "m.relates_to":{"rel_type":"m.replace","event_id":"$start"}});
            }
            json!({"type":"m.room.message","sender":sender,"event_id":id,"origin_server_ts":ts,"content":content})
        };
        server.mock_sync().respond_with_code_and_json(200,json!({"next_batch":"one","rooms":{"join":{room_id.as_str():{"timeline":{"events":[
            event("$start",agent,1,"working"), event("$next",agent,2,"waiting"),event("$false",other,3,"done")
        ]}}}}})).mount().await;
        client.sync_once(Default::default()).await.unwrap();
        let room = client.get_room(room_id).unwrap();
        let (cache, _keep) = client.event_cache().unwrap().room(room_id).await.unwrap();
        tokio::time::timeout(std::time::Duration::from_secs(5), async {
            while cache.events().await.unwrap().len() < 3 {
                tokio::task::yield_now().await;
            }
        })
        .await
        .unwrap();
        let members = [agent.to_owned(), other.to_owned()];
        let updates = super::updates(&room, &members, &Default::default(), &Default::default())
            .await
            .unwrap();
        assert_eq!(updates.len(), 1);
        assert_eq!(updates[0].event_id, "$start");
        assert_eq!(updates[0].ts, 2);
        assert!(updates[0].claim.contains("waiting"));
        assert!(
            super::updates(
                &room,
                &members,
                &Default::default(),
                &["$start".to_owned()].into()
            )
            .await
            .is_none()
        );
    }

    #[test]
    fn usage_requires_an_encrypted_effective_status() {
        let raw = r#"{"content":{"m.agent":{"v":1,"_loom_pool":{"forged":true}},"dev.petalnet.loom.quota":{"v":1},"m.new_content":{"m.agent":{"v":1}}}}"#;
        assert_eq!(super::inbox_claim(raw, false, false).unwrap(), r#"{"v":1}"#);
        assert!(
            !super::inbox_claim(raw, true, true)
                .unwrap()
                .contains("_loom_pool")
        );
        assert!(super::extensions(raw, false, false).is_none());
        let pool = super::inbox_claim(raw, false, true).unwrap();
        assert!(pool.contains("_loom_pool"));
        assert!(!pool.contains("forged"));
    }

    #[test]
    fn extensions_are_scoped_and_cannot_overwrite_matrix_fields() {
        let event = r#"{"content":{"dev.petalnet.loom.run":{"v":1},"m.new_content":{"dev.petalnet.loom.prompt":{"v":1},"private":"hidden"}}}"#;
        assert_eq!(
            super::extensions(event, true, false).as_deref(),
            Some(r#"{"dev.petalnet.loom.prompt":{"v":1}}"#)
        );
        let mut content = serde_json::json!({"msgtype":"m.text","body":"Follow up"});
        assert!(super::attach(&mut content, "body", r#""replacement""#).is_err());
        assert!(
            super::attach(&mut content, "dev.petalnet.loom.delivery", r#""interrupt""#).is_err()
        );
        super::attach(&mut content, "dev.petalnet.loom.delivery", r#""queue""#).unwrap();
        assert_eq!(content["dev.petalnet.loom.delivery"], "queue");
        assert_eq!(content["body"], "Follow up");
    }

    #[test]
    fn only_the_effective_content_crosses_the_bridge() {
        let event = r#"{"content":{"body":"fallback","org.fluxchat.agent":{"state":"working"},"m.new_content":{"m.agent":{"state":"done"},"org.fluxchat.agent":{"state":"failed"}}}}"#;
        assert_eq!(
            envelope(event, false).as_deref(),
            Some(r#"{"state":"working"}"#)
        );
        assert_eq!(
            envelope(event, true).as_deref(),
            Some(r#"{"state":"done"}"#)
        );
        assert_eq!(
            envelope(r#"{"content":{"m.agent":{},"m.new_content":{}}}"#, true),
            None
        );
        assert_eq!(envelope(r#"{"content":{"m.agent":[]}}"#, false), None);
        let large = serde_json::json!({"content":{"m.agent":{"step":"a".repeat(8192)}}});
        assert_eq!(envelope(&large.to_string(), false), None);
    }
}
