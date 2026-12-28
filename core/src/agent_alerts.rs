//! "Mentions only" for agents (#537): push rules that keep the messages of
//! given senders quiet, on every chat at once.
//!
//! They are underride rules, so whatever says more about a message still
//! decides: a mute, a mention (both override rules), a keyword (content) and a
//! chat's own level (room). Other senders in the same chat are not touched.
//!
//! Each names the kinds of event that can be read without keys, never
//! `m.room.encrypted`. A rule for every event of a sender would stop the
//! homeserver pushing their encrypted messages, and it cannot see which of
//! those mention this account. So encrypted messages are still pushed, and the
//! rules are applied to them once decrypted, here and by other clients.
use super::{LoomClient, SdkResult};
use anyhow::Result;
use matrix_sdk::{
    Room,
    ruma::{
        api::client::push::{delete_pushrule, get_pushrules_all, set_pushrule},
        api::error::ErrorKind,
        push::{
            EventMatchConditionData, NewConditionalPushRule, NewPushRule, PushCondition, RuleKind,
        },
        serde::Raw,
    },
};
use std::collections::BTreeMap;

const PREFIX: &str = "dev.petalnet.loom.agent.";

/// The kinds of message that alert on their own, and their part of a rule ID.
const KINDS: [(&str, &str); 3] = [
    ("message", "m.room.message"),
    ("sticker", "m.sticker"),
    ("poll", "org.matrix.msc3381.poll.start"),
];

/// One change of the rules at a time: each reads them before it writes.
static WRITING: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

/// The rules that quiet `senders`, by rule ID: the sender and the event kind.
fn rules(senders: &[String]) -> BTreeMap<String, (&str, &'static str)> {
    let mut rules = BTreeMap::new();
    for sender in senders {
        // A rule ID takes no slash, which a Matrix ID may have.
        let name = sender.replace('%', "%25").replace('/', "%2F");
        for (short, kind) in KINDS {
            rules.insert(format!("{PREFIX}{short}.{name}"), (sender.as_str(), kind));
        }
    }
    rules
}

fn rule(id: String, sender: &str, kind: &str) -> NewPushRule {
    let is = |key: &str, pattern: &str| {
        PushCondition::EventMatch(EventMatchConditionData::new(key.into(), pattern.into()))
    };
    NewPushRule::Underride(NewConditionalPushRule::new(
        id,
        vec![is("sender", sender), is("type", kind)],
        vec![],
    ))
}

impl LoomClient {
    /// Makes `senders` alert only when they mention this account or use one
    /// of its keywords, and nobody else this was asked for before. A sender is
    /// a Matrix ID, or a pattern of them where `*` stands for any run of
    /// characters. None takes every such rule away.
    ///
    /// The rules are read from the server, not from the last sync, so that
    /// one just written is seen.
    pub async fn set_quiet_senders(&self, senders: Vec<String>) -> Result<()> {
        let _one = WRITING.lock().await;
        let now = self
            .client
            .send(get_pushrules_all::v3::Request::new())
            .await
            .sdk()?
            .global;
        let want = rules(&senders);
        let have: Vec<String> = now
            .underride
            .iter()
            .filter(|r| r.rule_id.starts_with(PREFIX))
            .map(|r| r.rule_id.clone())
            .collect();
        for (id, (sender, kind)) in &want {
            if !have.contains(id) {
                self.client
                    .send(set_pushrule::v3::Request::new(rule(
                        id.clone(),
                        sender,
                        kind,
                    )))
                    .await
                    .sdk()?;
            }
        }
        for id in have.into_iter().filter(|id| !want.contains_key(id)) {
            let gone = self
                .client
                .send(delete_pushrule::v3::Request::new(RuleKind::Underride, id))
                .await;
            // Another device may have taken it away first.
            if let Err(e) = gone
                && !matches!(e.client_api_error_kind(), Some(ErrorKind::NotFound))
            {
                return Err(e).sdk();
            }
        }
        Ok(())
    }

    /// Whether one of these rules is what decides `event`, as decrypted. The
    /// homeserver pushes an encrypted message without having seen it.
    pub(crate) async fn quieted<T>(&self, room: &Room, event: &Raw<T>) -> bool {
        let Ok(rules) = self.client.account().push_rules().await else {
            return false;
        };
        let Ok(Some(context)) = room.push_condition_room_ctx().await else {
            return false;
        };
        rules
            .get_match(event, &context)
            .await
            .is_some_and(|r| r.rule_id().starts_with(PREFIX))
    }
}

#[cfg(all(test, not(target_family = "wasm")))]
mod tests {
    use crate::{LoomClient, actions::PushResult, tests::own_server};
    use matrix_sdk::{
        ruma::{push::Ruleset, room_id},
        test_utils::mocks::MatrixMockServer,
    };
    use serde_json::{Value, json};
    use wiremock::{
        Mock, ResponseTemplate,
        matchers::{method, path_regex},
    };

    const ADA: &str = "@ada-agent:agents.example.org";
    const RULES: &str = "^/_matrix/client/v3/pushrules/global/";

    /// A server that holds `underride` rules of this account, and takes every
    /// change to them.
    async fn account(underride: Vec<Value>) -> (MatrixMockServer, LoomClient) {
        // Not a pooled one: what it received is counted.
        let server = own_server().await;
        Mock::given(method("GET"))
            .and(path_regex("^/_matrix/client/v3/pushrules/"))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({
                "global": {"underride": underride}})))
            .mount(server.server())
            .await;
        for verb in ["PUT", "DELETE"] {
            Mock::given(method(verb))
                .and(path_regex(RULES))
                .respond_with(ResponseTemplate::new(200).set_body_json(json!({})))
                .mount(server.server())
                .await;
        }
        let client = server.client_builder().build().await;
        let loom = LoomClient::new(client, std::env::temp_dir());
        (server, loom)
    }

    /// The writes that reached the server: verb, rule ID and body.
    async fn writes(server: &MatrixMockServer) -> Vec<(String, String, Value)> {
        let all = server.server().received_requests().await.unwrap();
        all.iter()
            .filter(|r| r.method.as_str() != "GET")
            .filter_map(|r| {
                let rule = r.url.path().split_once("/pushrules/global/")?.1;
                let rule = rule.replace("%40", "@").replace("%3A", ":");
                let rule = rule.replace("%2A", "*");
                let body = serde_json::from_slice(&r.body).unwrap_or(Value::Null);
                Some((r.method.to_string(), rule, body))
            })
            .collect()
    }

    fn stored(id: &str) -> Value {
        json!({"rule_id": id, "default": false, "enabled": true, "actions": [],
            "conditions": []})
    }

    #[tokio::test]
    async fn a_quiet_sender_is_an_underride_rule_that_spares_encrypted_events() {
        let (server, loom) = account(vec![]).await;
        loom.set_quiet_senders(vec!["@*-agent:agents.example.org".to_owned()])
            .await
            .unwrap();
        let puts = writes(&server).await;
        let kinds: Vec<&str> = puts
            .iter()
            .map(|(_, _, body)| body["conditions"][1]["pattern"].as_str().unwrap())
            .collect();
        assert_eq!(
            kinds,
            [
                "m.room.message",
                "org.matrix.msc3381.poll.start",
                "m.sticker"
            ]
        );
        assert_eq!(
            puts[0],
            (
                "PUT".to_owned(),
                "underride/dev.petalnet.loom.agent.message.@*-agent:agents.example.org".to_owned(),
                json!({"actions": [], "conditions": [
                    {"kind": "event_match", "key": "sender",
                        "pattern": "@*-agent:agents.example.org"},
                    {"kind": "event_match", "key": "type", "pattern": "m.room.message"}]}),
            )
        );
    }

    #[tokio::test]
    async fn turning_off_takes_away_only_these_rules() {
        let (server, loom) = account(vec![
            stored("dev.petalnet.loom.agent.message.@ada-agent:agents.example.org"),
            stored("org.other.rule"),
        ])
        .await;
        loom.set_quiet_senders(Vec::new()).await.unwrap();
        let sent = writes(&server).await;
        assert_eq!(sent.len(), 1, "{sent:?}");
        assert_eq!(
            (sent[0].0.as_str(), sent[0].1.as_str()),
            (
                "DELETE",
                "underride/dev.petalnet.loom.agent.message.@ada-agent:agents.example.org"
            )
        );
    }

    #[tokio::test]
    async fn rules_already_there_are_not_written_again() {
        let have: Vec<Value> = super::rules(&[ADA.to_owned()])
            .keys()
            .map(|id| stored(id))
            .collect();
        let (server, loom) = account(have).await;
        loom.set_quiet_senders(vec![ADA.to_owned()]).await.unwrap();
        assert!(writes(&server).await.is_empty());
    }

    /// A joined room whose account has these rules on top of the defaults,
    /// and a server that answers `$pushed` with `event`.
    async fn pushed(event: Value, room_rule: Option<Value>) -> PushResult {
        let server = MatrixMockServer::new().await;
        server.mock_room_state_encryption().plain().mount().await;
        let client = server.client_builder().build().await;
        let me = client.user_id().unwrap().to_owned();
        let mut global = serde_json::to_value(Ruleset::server_default(&me)).unwrap();
        for (id, (sender, kind)) in super::rules(&["@*-agent:agents.example.org".to_owned()]) {
            global["underride"].as_array_mut().unwrap().insert(
                0,
                json!({"rule_id": id, "default": false, "enabled": true, "actions": [],
                    "conditions": [
                        {"kind": "event_match", "key": "sender", "pattern": sender},
                        {"kind": "event_match", "key": "type", "pattern": kind}]}),
            );
        }
        if let Some(rule) = room_rule {
            global["room"] = json!([rule]);
        }
        let joined = json!({"type": "m.room.member", "state_key": me, "sender": me,
            "event_id": "$me", "origin_server_ts": 1, "content": {"membership": "join"}});
        server
            .mock_sync()
            .respond_with_code_and_json(
                200,
                json!({"next_batch": "s1",
                    "account_data": {"events": [
                        {"type": "m.push_rules", "content": {"global": global}}]},
                    "rooms": {"join": {"!den:example.org": {
                        "summary": {"m.joined_member_count": 2},
                        "state": {"events": [joined]}}}}}),
            )
            .mount()
            .await;
        Mock::given(method("GET"))
            .and(path_regex("/event/"))
            .respond_with(ResponseTemplate::new(200).set_body_json(event))
            .mount(server.server())
            .await;
        client.sync_once(Default::default()).await.unwrap();
        let loom = LoomClient::new(client, std::env::temp_dir());
        loom.notification(room_id!("!den:example.org").as_str(), "$pushed")
            .await
            .unwrap()
    }

    fn says(sender: &str, mentions: Value) -> Value {
        json!({"type": "m.room.message", "event_id": "$pushed", "sender": sender,
            "origin_server_ts": 5, "room_id": "!den:example.org",
            "content": {"msgtype": "m.text", "body": "the kiln is done",
                "m.mentions": mentions}})
    }

    #[tokio::test]
    async fn an_agents_pushed_message_is_not_shown() {
        let got = pushed(says(ADA, json!({})), None).await;
        assert!(matches!(got, PushResult::Filtered));
    }

    #[tokio::test]
    async fn an_agents_pushed_mention_is_shown() {
        // The test client is `@example:localhost`.
        let mention = json!({"user_ids": ["@example:localhost"]});
        let got = pushed(says(ADA, mention), None).await;
        assert!(matches!(got, PushResult::Message { .. }));
    }

    #[tokio::test]
    async fn a_persons_pushed_message_is_shown() {
        let got = pushed(says("@petra:agents.example.org", json!({})), None).await;
        assert!(matches!(got, PushResult::Message { .. }));
    }

    #[tokio::test]
    async fn a_chat_set_to_all_messages_shows_its_agent() {
        let all = json!({"rule_id": "!den:example.org", "default": false,
            "enabled": true, "actions": ["notify"]});
        let got = pushed(says(ADA, json!({})), Some(all)).await;
        assert!(matches!(got, PushResult::Message { .. }));
    }
}
