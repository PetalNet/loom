//! Which members of a room may be agents.
//!
//! The rules and marks live in the encrypted contact book, which the UI
//! reads. Here they only narrow a room's member list to the few the UI has
//! to judge, so a room's answer does not depend on which members a screen
//! happens to have loaded, and no list of everyone goes over the bridge.
use super::{LoomClient, RoomSummary};
use matrix_sdk::{
    Room, RoomMemberships, RoomState,
    deserialized_responses::RawAnySyncOrStrippedState,
    ruma::{OwnedUserId, UserId, events::StateEventType},
    sync::{JoinedRoomUpdate, State},
};
use std::collections::BTreeSet;

/// What the room list looks for: MXID rules (`@<glob>:<server>`) and the
/// accounts marked by hand.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub(crate) struct Watch {
    rules: BTreeSet<String>,
    users: BTreeSet<String>,
}

impl LoomClient {
    /// Has every room's row name the members that match one of `rules` or
    /// are one of `users` ([`RoomSummary::agent_members`]).
    pub fn watch_agents(&self, rules: Vec<String>, users: Vec<String>) {
        let next = Some(Watch {
            rules: rules.into_iter().collect(),
            users: users.into_iter().collect(),
        });
        self.agents.send_if_modified(|now| {
            let changed = *now != next;
            if changed {
                *now = next;
            }
            changed
        });
    }
}

/// The state [`members`] answers from, besides which members are watched for.
const READ_FROM: [&str; 4] = [
    "m.room.member",
    "m.bridge",
    "uk.half-shot.bridge",
    "io.element.functional_members",
];

/// Whether `update` may have changed a room's answer. Reading a crowd's
/// members takes long, so a row made again for a message keeps the last one.
pub(crate) fn changed_by(update: &JoinedRoomUpdate) -> bool {
    let (State::Before(state) | State::After(state)) = &update.state;
    let read = |kind: Option<String>| kind.is_some_and(|k| READ_FROM.contains(&k.as_str()));
    state
        .iter()
        .any(|event| read(event.get_field("type").ok().flatten()))
        || update
            .timeline
            .events
            .iter()
            .any(|event| read(event.raw().get_field("type").ok().flatten()))
}

/// Whether `user` matches `rule`: `*` in the localpart stands for any run of
/// characters, and the server is compared whole. Display names play no part.
pub(crate) fn matches(rule: &str, user: &str) -> bool {
    let split = |id: &'_ str| -> Option<(String, String)> {
        let (name, server) = id.strip_prefix('@')?.split_once(':')?;
        Some((name.to_owned(), server.to_owned()))
    };
    match (split(rule), split(user)) {
        (Some((glob, at)), Some((name, server))) => at == server && glob_matches(&glob, &name),
        _ => false,
    }
}

fn glob_matches(glob: &str, name: &str) -> bool {
    let mut parts = glob.split('*');
    let first = parts.next().unwrap_or_default();
    let Some(mut rest) = name.strip_prefix(first) else {
        return false;
    };
    let mut parts: Vec<&str> = parts.collect();
    let Some(last) = parts.pop() else {
        return rest.is_empty();
    };
    for part in parts {
        let Some(at) = rest.find(part) else {
            return false;
        };
        rest = &rest[at + part.len()..];
    }
    rest.ends_with(last)
}

/// [`RoomSummary::agent_members`] of `room`, whose row is `row`.
pub(crate) async fn members(
    room: &Room,
    row: &RoomSummary,
    watch: Option<&Watch>,
) -> Option<Vec<String>> {
    let watch = watch?;
    // An invitation is described by whoever sent it, and a bridge bot's own
    // chat is no agent's.
    if (watch.rules.is_empty() && watch.users.is_empty())
        || row.invite
        || row.is_space
        || row.is_bridge_bot
        || room.state() != RoomState::Joined
    {
        return Some(Vec::new());
    }
    let mut candidates: BTreeSet<OwnedUserId> = watch
        .users
        .iter()
        .filter_map(|id| UserId::parse(id.as_str()).ok())
        .collect();
    if !watch.rules.is_empty() {
        let joined = room
            .client()
            .state_store()
            .get_user_ids(room.room_id(), RoomMemberships::JOIN)
            .await
            .ok()?;
        candidates.extend(
            joined
                .into_iter()
                .filter(|id| watch.rules.iter().any(|rule| matches(rule, id.as_str()))),
        );
    }
    // Most rooms have nobody to check further.
    let (service, bots) = if candidates.is_empty() {
        Default::default()
    } else {
        (
            room.service_members().unwrap_or_default(),
            bridge_bots(room).await,
        )
    };
    let mut found = Vec::new();
    for user in candidates {
        if user == room.own_user_id()
            || service.iter().any(|id| *id == user)
            || bots.contains(user.as_str())
            || !is_joined_person(room, &user).await
        {
            continue;
        }
        found.push(user.to_string());
    }
    // Who is there but not yet known may be one too.
    let whole = room.is_state_fully_synced() || matrix_sdk::local_rooms::is_local(room.room_id());
    (whole || !found.is_empty()).then_some(found)
}

/// The bots the room's bridge events name.
async fn bridge_bots(room: &Room) -> BTreeSet<String> {
    let mut bots = BTreeSet::new();
    for kind in ["m.bridge", "uk.half-shot.bridge"] {
        for event in super::raw_state(room, kind).await {
            if let Some(bot) = event["content"]["bridgebot"].as_str() {
                bots.insert(bot.to_owned());
            }
        }
    }
    bots
}

/// Whether `user`'s own membership says they are here and not a bridge's bot.
async fn is_joined_person(room: &Room, user: &UserId) -> bool {
    let Ok(Some(RawAnySyncOrStrippedState::Sync(raw))) = room
        .get_state_event(StateEventType::RoomMember, user.as_str())
        .await
    else {
        return false;
    };
    let Ok(event) = raw.deserialize_as::<serde_json::Value>() else {
        return false;
    };
    event["content"]["membership"] == "join"
        && event["content"]["com.beeper.bridge.is_bridge_bot"] != true
}

#[cfg(test)]
mod tests {
    use super::{Watch, matches};

    #[test]
    fn a_rule_needs_its_exact_server() {
        let rule = "@*-agent:agents.example.org";
        assert!(matches(rule, "@ada-agent:agents.example.org"));
        assert!(!matches(rule, "@ada-agent:example.org"));
        assert!(!matches(rule, "@ada-agent:agents.example.org.evil.test"));
        assert!(!matches(rule, "@ada-agent:evil.agents.example.org"));
        assert!(!matches(rule, "@ada-agent:agents.example.org:8448"));
        assert!(!matches(rule, "@agent:agents.example.org"));
        assert!(!matches(rule, "ada-agent:agents.example.org"));
    }

    #[test]
    fn a_star_stands_for_any_run_of_the_localpart() {
        assert!(matches("@*:example.org", "@petra:example.org"));
        assert!(matches("@bot-*-*:example.org", "@bot-a-b:example.org"));
        assert!(!matches("@bot-*-*:example.org", "@bot-a:example.org"));
        assert!(matches("@petra:example.org", "@petra:example.org"));
        assert!(!matches("@petra:example.org", "@petra2:example.org"));
        assert!(!matches("@a*a:example.org", "@a:example.org"));
    }

    #[cfg(not(target_family = "wasm"))]
    #[tokio::test]
    async fn a_room_names_joined_matches_and_never_a_bot() {
        use matrix_sdk::{ruma::room_id, test_utils::mocks::MatrixMockServer};
        use serde_json::json;
        let server = MatrixMockServer::new().await;
        server.mock_room_state_encryption().plain().mount().await;
        let client = server.client_builder().build().await;
        let me = client.user_id().unwrap().to_string();
        let state = |kind: &str, key: &str, content: serde_json::Value| {
            json!({"type": kind, "state_key": key, "sender": "@example:localhost",
                "event_id": format!("${kind}{key}"), "origin_server_ts": 1, "content": content})
        };
        let member = |user: &str, content| state("m.room.member", user, content);
        let joined = || json!({"membership": "join"});
        let ada = "@ada-agent:agents.example.org";
        let helper = "@helper:example.org";
        let events = vec![
            member(&me, joined()),
            member(ada, joined()),
            member(helper, joined()),
            member(
                "@petra:example.org",
                json!({"membership": "join", "displayname": "x-agent"}),
            ),
            member(
                "@gone-agent:agents.example.org",
                json!({"membership": "leave"}),
            ),
            member(
                "@asked-agent:agents.example.org",
                json!({"membership": "invite"}),
            ),
            member(
                "@flag-agent:agents.example.org",
                json!({"membership": "join", "com.beeper.bridge.is_bridge_bot": true}),
            ),
            member("@named-agent:agents.example.org", joined()),
            member("@service-agent:agents.example.org", joined()),
            state(
                "m.bridge",
                "b",
                json!({"bridgebot": "@named-agent:agents.example.org"}),
            ),
            state(
                "io.element.functional_members",
                "",
                json!({"service_members": ["@service-agent:agents.example.org"]}),
            ),
        ];
        server
            .mock_sync()
            .respond_with_code_and_json(
                200,
                json!({"next_batch": "s1", "rooms": {"join": {
                    "!team:example.org": {"state": {"events": events}}}}}),
            )
            .mount()
            .await;
        client.sync_once(Default::default()).await.unwrap();
        let room = client.get_room(room_id!("!team:example.org")).unwrap();
        let row = super::super::RoomSummary::default();
        let watch = Watch {
            rules: ["@*-agent:agents.example.org".to_owned()].into(),
            users: [helper.to_owned(), "@stranger:example.org".to_owned()].into(),
        };
        assert_eq!(
            super::members(&room, &row, Some(&watch)).await,
            Some(vec![ada.to_owned(), helper.to_owned()])
        );
        // Nothing watched for: nothing to say, and said at once.
        assert_eq!(
            super::members(&room, &row, Some(&Watch::default())).await,
            Some(Vec::new())
        );
        // Not told yet what to watch for.
        assert_eq!(super::members(&room, &row, None).await, None);
        // A bridge bot's own chat is no agent's.
        let bot = super::super::RoomSummary {
            is_bridge_bot: true,
            ..Default::default()
        };
        assert_eq!(
            super::members(&room, &bot, Some(&watch)).await,
            Some(Vec::new())
        );
    }

    #[cfg(not(target_family = "wasm"))]
    #[tokio::test]
    async fn members_are_read_again_when_a_sync_brings_them_not_on_each_message() {
        use matrix_sdk::{ruma::room_id, test_utils::mocks::MatrixMockServer};
        use serde_json::json;
        let server = MatrixMockServer::new().await;
        server.mock_room_state_encryption().plain().mount().await;
        let client = server.client_builder().build().await;
        let me = client.user_id().unwrap().to_string();
        let loom = super::LoomClient::new(client.clone(), std::env::temp_dir());
        let room = room_id!("!team:example.org");
        let joins = |user: &str| {
            json!({"type": "m.room.member", "state_key": user, "sender": user,
                "event_id": format!("$join{user}"), "origin_server_ts": 1,
                "content": {"membership": "join"}})
        };
        let sync = |batch: &str, update: serde_json::Value| json!({"next_batch": batch, "rooms": {"join": {"!team:example.org": update}}});
        let answer = |body: serde_json::Value| {
            server
                .mock_sync()
                .respond_with_code_and_json(200, body)
                .up_to_n_times(1)
                .mount_as_scoped()
        };
        let (ada, bea, cy) = (
            "@ada-agent:example.org",
            "@bea-agent:example.org",
            "@cy-agent:example.org",
        );
        let _first = answer(sync("s1", json!({"state": {"events": [joins(&me)]}}))).await;
        client.sync_once(Default::default()).await.unwrap();
        loom.watch_agents(vec!["@*-agent:example.org".to_owned()], Vec::new());
        let (tx, mut rows) = tokio::sync::mpsc::unbounded_channel();
        loom.subscribe_rooms(move |rooms| {
            let _ = tx.send(rooms);
        })
        .await
        .unwrap();
        // The next list whose room `told` accepts, and what it names there.
        macro_rules! names {
            ($told:expr) => {
                tokio::time::timeout(std::time::Duration::from_secs(5), async {
                    loop {
                        let rooms: Vec<super::super::RoomSummary> = rows.recv().await.unwrap();
                        let row = rooms.into_iter().find(|r| r.id == room.as_str());
                        if let Some(row) = row.filter($told) {
                            break row.agent_members;
                        }
                    }
                })
                .await
                .unwrap()
            };
        }
        assert_eq!(names!(|_| true), Some(Vec::new()));

        let _join = answer(sync("s2", json!({"timeline": {"events": [joins(ada)]}}))).await;
        let response = client.sync_once(Default::default()).await.unwrap();
        loom.sync_news().apply(&response);
        assert_eq!(
            names!(|r| r.agent_members.as_ref().is_some_and(|m| !m.is_empty())),
            Some(vec![ada.to_owned()])
        );

        // Bea is put in the store without the list being told of a member,
        // then a message is: the row is made again, its members are not read.
        let _quiet = answer(sync("s3", json!({"state": {"events": [joins(bea)]}}))).await;
        client.sync_once(Default::default()).await.unwrap();
        let said = json!({"type": "m.room.message", "sender": ada, "event_id": "$hi",
            "origin_server_ts": 5, "content": {"msgtype": "m.text", "body": "hi"}});
        let _message = answer(sync("s4", json!({"timeline": {"events": [said]}}))).await;
        let response = client.sync_once(Default::default()).await.unwrap();
        loom.sync_news().apply(&response);
        assert_eq!(
            names!(|r| r.last_message.as_deref() == Some("hi")),
            Some(vec![ada.to_owned()])
        );

        // A member event is told of: everyone is read again.
        let _third = answer(sync("s5", json!({"timeline": {"events": [joins(cy)]}}))).await;
        let response = client.sync_once(Default::default()).await.unwrap();
        loom.sync_news().apply(&response);
        assert_eq!(
            names!(|r| r.agent_members.as_ref().is_some_and(|m| m.len() > 1)),
            Some(vec![ada.to_owned(), bea.to_owned(), cy.to_owned()])
        );
    }
}
