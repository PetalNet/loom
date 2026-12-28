//! Keeps encrypted messages pushed where only mentions alert (#538).
//!
//! The homeserver cannot read `m.mentions` in an encrypted message. A rule
//! that quiets a chat, or `.m.rule.encrypted`, therefore stops every push for
//! it, mentions too, and a closed app never hears of them. So the server is
//! told to push the encrypted events, and the rules that ask for mentions only
//! decide once an event is decrypted ([`LoomClient::quieted`]):
//!
//! - A chat's own "mentions only" stays a `room` rule without actions, which
//!   every client reads as such. An `override` rule beside it, for
//!   `m.room.encrypted` in that room alone, has its events pushed.
//! - "Mentions" for a kind of chat quiets the rule for plain messages and
//!   leaves the one for encrypted events notifying.
//!
//! A muted chat gets no such rule, and neither does a kind of chat that is off.
use super::{LoomClient, SdkResult, actions::off_rule};
use anyhow::Result;
use matrix_sdk::{
    Client, Room,
    ruma::{
        api::{
            client::push::{
                delete_pushrule, get_pushrules_all, set_pushrule, set_pushrule_actions,
                set_pushrule_enabled,
            },
            error::ErrorKind,
        },
        events::push_rules::PushRulesEvent,
        push::{
            Action, ConditionalPushRule, EventMatchConditionData, NewConditionalPushRule,
            NewPushRule, PushCondition, RoomMemberCountConditionData, RoomMemberCountIs, RuleKind,
            Ruleset,
        },
        serde::Raw,
        uint,
    },
};

pub(crate) const PREFIX: &str = "dev.petalnet.loom.sealed.";

/// The defaults for plain and for encrypted messages, by kind of chat.
const DEFAULTS: [(&str, &str); 2] = [
    (
        ".m.rule.room_one_to_one",
        ".m.rule.encrypted_room_one_to_one",
    ),
    (".m.rule.message", ".m.rule.encrypted"),
];

/// The first wait after a failure.
const RETRY: std::time::Duration = std::time::Duration::from_secs(5);

/// One change of the rules at a time: each reads them before it writes.
static WRITING: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

fn alerts(actions: &[Action]) -> bool {
    actions.iter().any(Action::should_notify)
}

/// Whether the room is muted: a rule of nothing but its ID that is silent.
fn muted(rules: &Ruleset, room: &str) -> bool {
    let is_room = |c: &PushCondition| matches!(c, PushCondition::EventMatch(e) if e.key == "room_id" && e.pattern == room);
    rules.override_.iter().any(|r| {
        r.enabled
            && !r.rule_id.starts_with(PREFIX)
            && !alerts(&r.actions)
            && !r.conditions.is_empty()
            && r.conditions.iter().all(is_room)
    })
}

/// The kinds of chat still to be pushed: all of them, or by member count when
/// one kind is off. None when both are.
fn still_on(rules: &Ruleset) -> Option<Option<RoomMemberCountIs>> {
    let off = |direct: bool| {
        rules
            .get(RuleKind::Override, off_rule(direct))
            .is_some_and(|r| r.enabled())
    };
    match (off(true), off(false)) {
        (false, false) => Some(None),
        (true, false) => Some(Some(RoomMemberCountIs::gt(uint!(2)))),
        (false, true) => Some(Some(RoomMemberCountIs::from(..=uint!(2)))),
        (true, true) => None,
    }
}

/// The rule that has `room`'s encrypted events pushed.
fn wanted(room: &str, members: Option<&RoomMemberCountIs>) -> NewConditionalPushRule {
    let is = |key: &str, pattern: &str| {
        PushCondition::EventMatch(EventMatchConditionData::new(key.into(), pattern.into()))
    };
    let mut conditions = vec![is("room_id", room), is("type", "m.room.encrypted")];
    if let Some(members) = members {
        conditions.push(PushCondition::RoomMemberCount(
            RoomMemberCountConditionData::new(*members),
        ));
    }
    // A rule ID takes no slash, which a room ID may have.
    let name = room.replace('%', "%25").replace('/', "%2F");
    NewConditionalPushRule::new(format!("{PREFIX}{name}"), conditions, vec![Action::Notify])
}

fn same(have: &ConditionalPushRule, want: &NewConditionalPushRule) -> bool {
    let json = |c: &[PushCondition]| serde_json::to_value(c).ok();
    have.enabled && json(&have.conditions) == json(&want.conditions)
}

impl LoomClient {
    /// [`keep_sealed_pushed`] where the change that led here stands whether
    /// or not this succeeds. The next change of the rules tries again.
    pub(crate) async fn try_keep_sealed_pushed(&self) {
        if keep_sealed_pushed(&self.client).await.is_err() {
            tracing::warn!("encrypted mentions: the push rules were not updated");
        }
    }

    /// Runs [`keep_sealed_pushed`] once this run's first sync is through, for
    /// rules stored before, and again each time sync brings changed rules,
    /// which another client may have written.
    pub(crate) fn watch_sealed(&self) {
        let (told, mut changed) = tokio::sync::watch::channel(());
        self.client.add_event_handler(move |_: PushRulesEvent| {
            told.send_replace(());
            async {}
        });
        let client = self.client.clone();
        let mut state = self.sync_state.subscribe();
        self.spawn(async move {
            let mut wait = RETRY;
            while state.wait_for(|s| s == "synced").await.is_ok() {
                changed.borrow_and_update();
                if keep_sealed_pushed(&client).await.is_ok() {
                    wait = RETRY;
                    if changed.changed().await.is_err() {
                        break;
                    }
                } else {
                    tracing::warn!("encrypted mentions: the push rules were not updated");
                    crate::sleep(wait).await;
                    wait = (wait * 2).min(std::time::Duration::from_secs(60 * 60));
                }
            }
        });
    }
}

/// Brings the account's push rules to where a mention in an encrypted chat is
/// pushed, wherever a mention would alert. The rules are read from the server:
/// the last sync may not have them as they now stand.
async fn keep_sealed_pushed(client: &Client) -> Result<()> {
    let _one = WRITING.lock().await;
    let now = client
        .send(get_pushrules_all::v3::Request::new())
        .await
        .sdk()?
        .global;
    let want: Vec<NewConditionalPushRule> = match still_on(&now) {
        Some(members) => now
            .room
            .iter()
            .filter(|r| r.enabled && !alerts(&r.actions))
            .map(|r| r.rule_id.as_str())
            .filter(|room| !muted(&now, room))
            .map(|room| wanted(room, members.as_ref()))
            .collect(),
        None => Vec::new(),
    };
    // Taken away first, so a chat muted meanwhile is quiet at once.
    for old in now
        .override_
        .iter()
        .filter(|r| r.rule_id.starts_with(PREFIX) && !want.iter().any(|w| w.rule_id == r.rule_id))
    {
        let gone = client
            .send(delete_pushrule::v3::Request::new(
                RuleKind::Override,
                old.rule_id.clone(),
            ))
            .await;
        // Another device may have taken it away first.
        if let Err(e) = gone
            && !matches!(e.client_api_error_kind(), Some(ErrorKind::NotFound))
        {
            return Err(e).sdk();
        }
    }
    for rule in want {
        if now
            .override_
            .get(rule.rule_id.as_str())
            .is_some_and(|have| same(have, &rule))
        {
            continue;
        }
        client
            .send(set_pushrule::v3::Request::new(NewPushRule::Override(rule)))
            .await
            .sdk()?;
    }
    // "Mentions" for a kind of chat, as Loom before this and other
    // clients write it, quiets encrypted events too.
    for (plain, sealed) in DEFAULTS {
        let rule = |id| now.underride.get(id);
        let (Some(plain), Some(sealed)) = (rule(plain), rule(sealed)) else {
            continue;
        };
        if plain.enabled && alerts(&plain.actions) {
            continue;
        }
        if !alerts(&sealed.actions) {
            client
                .send(set_pushrule_actions::v3::Request::new(
                    RuleKind::Underride,
                    sealed.rule_id.clone(),
                    vec![Action::Notify],
                ))
                .await
                .sdk()?;
        }
        if !sealed.enabled {
            client
                .send(set_pushrule_enabled::v3::Request::new(
                    RuleKind::Underride,
                    sealed.rule_id.clone(),
                    true,
                ))
                .await
                .sdk()?;
        }
    }
    Ok(())
}

impl LoomClient {
    /// Whether the rules keep `event` quiet, as decrypted. The homeserver
    /// pushes an encrypted message without having seen it.
    pub(crate) async fn quieted<T>(&self, room: &Room, event: &Raw<T>) -> bool {
        let Ok(rules) = self.client.account().push_rules().await else {
            return false;
        };
        let Ok(Some(context)) = room.push_condition_room_ctx().await else {
            return false;
        };
        let by = rules.get_match(event, &context).await;
        if by.is_some_and(|r| r.triggers_notification()) {
            return false;
        }
        if by.is_some_and(|r| r.rule_id().starts_with(crate::agent_alerts::PREFIX)) {
            return true;
        }
        // Otherwise only where mentions only was asked for, by the chat or
        // for its kind: a sticker or an encrypted notice matches no rule that
        // says so.
        let asked = match rules.get(RuleKind::Room, room.room_id()) {
            Some(own) => own.enabled() && !own.triggers_notification(),
            None => {
                let kind = usize::from(room.joined_members_count() != 2);
                rules
                    .underride
                    .get(DEFAULTS[kind].0)
                    .is_some_and(|r| !r.enabled || !alerts(&r.actions))
            }
        };
        // A mention can come in a message that a rule ahead of the mention
        // rules quiets, such as a notice.
        let mentioned = event
            .get_field::<serde_json::Value>("content")
            .ok()
            .flatten()
            .and_then(|c| c["m.mentions"]["user_ids"].as_array().cloned())
            .is_some_and(|ids| ids.iter().any(|id| *id == *room.own_user_id().as_str()));
        asked && !mentioned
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

    const DEN: &str = "!den:example.org";

    fn defaults() -> Value {
        let me = matrix_sdk::ruma::user_id!("@example:localhost");
        serde_json::to_value(Ruleset::server_default(me)).unwrap()
    }

    /// Puts `rule` ahead of the other rules of `kind`.
    fn add(rules: &mut Value, kind: &str, rule: Value) {
        let list = rules.as_object_mut().unwrap();
        let list = list.entry(kind).or_insert(json!([]));
        list.as_array_mut().unwrap().insert(0, rule);
    }

    fn quiet_chat(room: &str) -> Value {
        json!({"rule_id": room, "default": false, "enabled": true, "actions": []})
    }

    fn mute(room: &str) -> Value {
        json!({"rule_id": room, "default": false, "enabled": true, "actions": [],
            "conditions": [{"kind": "event_match", "key": "room_id", "pattern": room}]})
    }

    /// The default `.m.rule.<name>` with no actions.
    fn silence(rules: &mut Value, name: &str) {
        let id = format!(".m.rule.{name}");
        let all = rules["underride"].as_array_mut().unwrap();
        let rule = all
            .iter_mut()
            .find(|r| r["rule_id"] == id.as_str())
            .unwrap();
        rule["actions"] = json!([]);
    }

    /// What is written to a server that holds `rules`, to have encrypted
    /// mentions pushed: verb, the rule's path and the body.
    async fn writes(rules: Value) -> Vec<(String, String, Value)> {
        let server = own_server().await;
        Mock::given(method("GET"))
            .and(path_regex("^/_matrix/client/v3/pushrules/"))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({"global": rules})))
            .mount(server.server())
            .await;
        for verb in ["PUT", "DELETE"] {
            Mock::given(method(verb))
                .respond_with(ResponseTemplate::new(200).set_body_json(json!({})))
                .mount(server.server())
                .await;
        }
        let client = server.client_builder().build().await;
        super::keep_sealed_pushed(&client).await.unwrap();
        let all = server.server().received_requests().await.unwrap();
        all.iter()
            .filter(|r| r.method.as_str() != "GET")
            .filter_map(|r| {
                let rule = r.url.path().split_once("/pushrules/global/")?.1;
                let rule = rule.replace("%21", "!").replace("%3A", ":");
                let body = serde_json::from_slice(&r.body).unwrap_or(Value::Null);
                Some((r.method.to_string(), rule, body))
            })
            .collect()
    }

    const COMPANION: &str = "override/dev.petalnet.loom.sealed.!den:example.org";

    fn companion_body(more: Option<&str>) -> Value {
        let mut conditions = vec![
            json!({"kind": "event_match", "key": "room_id", "pattern": DEN}),
            json!({"kind": "event_match", "key": "type", "pattern": "m.room.encrypted"}),
        ];
        conditions.extend(more.map(|is| json!({"kind": "room_member_count", "is": is})));
        json!({"actions": ["notify"], "conditions": conditions})
    }

    fn companion() -> Value {
        let mut rule = companion_body(None);
        rule["rule_id"] = json!(format!("dev.petalnet.loom.sealed.{DEN}"));
        rule["default"] = json!(false);
        rule["enabled"] = json!(true);
        rule
    }

    #[tokio::test]
    async fn a_chat_stored_as_mentions_only_has_its_encrypted_events_pushed() {
        let mut rules = defaults();
        add(&mut rules, "room", quiet_chat(DEN));
        assert_eq!(
            writes(rules).await,
            [("PUT".to_owned(), COMPANION.to_owned(), companion_body(None))]
        );
    }

    #[tokio::test]
    async fn a_muted_chat_is_given_no_rule() {
        let mut rules = defaults();
        add(&mut rules, "room", quiet_chat(DEN));
        add(&mut rules, "override", mute(DEN));
        assert_eq!(writes(rules).await, []);
    }

    #[tokio::test]
    async fn muting_a_chat_takes_its_rule_away() {
        let mut rules = defaults();
        add(&mut rules, "override", companion());
        add(&mut rules, "override", mute(DEN));
        assert_eq!(
            writes(rules).await,
            [("DELETE".to_owned(), COMPANION.to_owned(), json!({}))]
        );
    }

    #[tokio::test]
    async fn a_rule_already_there_is_not_written_again() {
        let mut rules = defaults();
        add(&mut rules, "room", quiet_chat(DEN));
        add(&mut rules, "override", companion());
        assert_eq!(writes(rules).await, []);
    }

    #[tokio::test]
    async fn a_kind_of_chat_that_is_off_is_not_pushed() {
        let mut rules = defaults();
        add(&mut rules, "room", quiet_chat(DEN));
        add(
            &mut rules,
            "override",
            json!({"rule_id": "dev.petalnet.loom.direct_off", "default": false,
                "enabled": true, "actions": [],
                "conditions": [{"kind": "room_member_count", "is": "2"}]}),
        );
        assert_eq!(
            writes(rules).await,
            [(
                "PUT".to_owned(),
                COMPANION.to_owned(),
                companion_body(Some(">2"))
            )]
        );
    }

    #[tokio::test]
    async fn groups_stored_as_mentions_only_have_encrypted_events_pushed_again() {
        let mut rules = defaults();
        silence(&mut rules, "message");
        silence(&mut rules, "encrypted");
        assert_eq!(
            writes(rules).await,
            [(
                "PUT".to_owned(),
                "underride/.m.rule.encrypted/actions".to_owned(),
                json!({"actions": ["notify"]}),
            )]
        );
    }

    #[tokio::test]
    async fn encrypted_chats_quieted_on_their_own_are_left_so() {
        let mut rules = defaults();
        silence(&mut rules, "encrypted");
        assert_eq!(writes(rules).await, []);
    }

    /// What a push for `$pushed` shows, in a chat of the account that holds
    /// `rules`.
    async fn pushed(rules: Value, content: Value) -> PushResult {
        let server = MatrixMockServer::new().await;
        server.mock_room_state_encryption().plain().mount().await;
        let client = server.client_builder().build().await;
        let me = client.user_id().unwrap().to_owned();
        let joined = json!({"type": "m.room.member", "state_key": me, "sender": me,
            "event_id": "$me", "origin_server_ts": 1, "content": {"membership": "join"}});
        server
            .mock_sync()
            .respond_with_code_and_json(
                200,
                json!({"next_batch": "s1",
                    "account_data": {"events": [
                        {"type": "m.push_rules", "content": {"global": rules}}]},
                    "rooms": {"join": {(DEN): {
                        "summary": {"m.joined_member_count": 3},
                        "state": {"events": [joined]}}}}}),
            )
            .mount()
            .await;
        Mock::given(method("GET"))
            .and(path_regex("/event/"))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({
                "type": "m.room.message", "event_id": "$pushed",
                "sender": "@petra:example.org", "origin_server_ts": 5,
                "room_id": DEN, "content": content})))
            .mount(server.server())
            .await;
        client.sync_once(Default::default()).await.unwrap();
        let loom = LoomClient::new(client, std::env::temp_dir());
        loom.notification(room_id!("!den:example.org").as_str(), "$pushed")
            .await
            .unwrap()
    }

    fn text(msgtype: &str, mentioned: &[&str]) -> Value {
        json!({"msgtype": msgtype, "body": "the kiln is done",
            "m.mentions": {"user_ids": mentioned}})
    }

    fn quiet_rules() -> Value {
        let mut rules = defaults();
        add(&mut rules, "room", quiet_chat(DEN));
        add(&mut rules, "override", companion());
        rules
    }

    #[tokio::test]
    async fn a_plain_message_pushed_to_a_mentions_only_chat_is_not_shown() {
        let got = pushed(quiet_rules(), text("m.text", &[])).await;
        assert!(matches!(got, PushResult::Filtered));
    }

    #[tokio::test]
    async fn a_mention_pushed_to_a_mentions_only_chat_is_shown() {
        let got = pushed(quiet_rules(), text("m.text", &["@example:localhost"])).await;
        assert!(matches!(got, PushResult::Message { .. }));
    }

    #[tokio::test]
    async fn a_mention_in_a_notice_is_shown() {
        let got = pushed(quiet_rules(), text("m.notice", &["@example:localhost"])).await;
        assert!(matches!(got, PushResult::Message { .. }));
    }

    #[tokio::test]
    async fn a_plain_message_to_a_group_set_to_mentions_is_not_shown() {
        let mut rules = defaults();
        silence(&mut rules, "message");
        let got = pushed(rules, text("m.text", &[])).await;
        assert!(matches!(got, PushResult::Filtered));
    }

    #[tokio::test]
    async fn a_notice_to_a_chat_that_alerts_for_everything_is_still_shown() {
        let got = pushed(defaults(), text("m.notice", &[])).await;
        assert!(matches!(got, PushResult::Message { .. }));
    }
}
