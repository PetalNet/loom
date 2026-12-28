//! Joining an invite that nobody tapped, for the accounts the user trusts
//! (the agents' auto-joiner), and remembering the rooms this account left.
//!
//! Which accounts are trusted is decided by the UI, which reads the rules
//! from the encrypted contact book. This end holds the lines that must not
//! depend on what a screen was last drawn from: the invite is still open,
//! its own sender is the account that was judged, and this account has not
//! left the room.
use super::{LoomClient, SdkResult, SubscriptionStop};
use anyhow::Result;
use matrix_sdk::{
    Client, Room, RoomState,
    deserialized_responses::RawAnySyncOrStrippedState,
    ruma::{
        OwnedRoomId, RoomId, UserId,
        events::{
            StateEventType,
            room::member::{MembershipState, SyncRoomMemberEvent},
        },
    },
};
use matrix_sdk_common::{SendOutsideWasm, SyncOutsideWasm, timeout::timeout};
use std::{collections::BTreeSet, sync::Arc, time::Duration};

/// Where the store keeps every room this account left. The contact book gets
/// them from here, which may be a while after the leave.
const LEFT: &[u8] = b"loom.left_rooms";

/// How long the server gets to let this account in.
const ANSWER: Duration = Duration::from_secs(120);

/// One writer of [`LEFT`] at a time.
static NOTING: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

#[derive(Default)]
pub(crate) struct AutoJoin {
    /// The rooms joined by [`LoomClient::auto_join`] this run.
    joined: std::sync::Mutex<BTreeSet<OwnedRoomId>>,
    /// Told when [`LEFT`] grows.
    changes: Arc<tokio::sync::watch::Sender<u64>>,
}

async fn left(client: &Client) -> BTreeSet<OwnedRoomId> {
    let stored = client.state_store().get_custom_value(LEFT).await;
    stored
        .ok()
        .flatten()
        .and_then(|bytes| serde_json::from_slice(&bytes).ok())
        .unwrap_or_default()
}

/// Adds `room` to the rooms this account left.
async fn note(
    client: &Client,
    changes: &tokio::sync::watch::Sender<u64>,
    room: &RoomId,
) -> Result<()> {
    let _one = NOTING.lock().await;
    let mut rooms = left(client).await;
    if rooms.insert(room.to_owned()) {
        client
            .state_store()
            .set_custom_value_no_read(LEFT, serde_json::to_vec(&rooms)?)
            .await
            .sdk()?;
        changes.send_modify(|v| *v = v.wrapping_add(1));
    }
    Ok(())
}

impl AutoJoin {
    pub(crate) fn joined(&self, room: &RoomId) -> bool {
        self.joined.lock().unwrap().contains(room)
    }

    /// Notes every leave this account makes, here or in another client, as
    /// sync brings it. Being removed, banned or uninvited is someone else's
    /// doing and is not noted.
    pub(crate) fn watch_leaves(&self, client: &Client) {
        let changes = self.changes.clone();
        client.add_event_handler(move |ev: SyncRoomMemberEvent, room: Room, client: Client| {
            let changes = changes.clone();
            async move {
                let me = room.own_user_id();
                if ev.state_key() == me
                    && ev.sender() == me
                    && *ev.membership() == MembershipState::Leave
                    // Not an old leave in the history of a room we are back in.
                    && room.state() == RoomState::Left
                    && let Err(e) = note(&client, &changes, room.room_id()).await
                {
                    tracing::warn!("auto-join: a leave was not kept: {e}");
                }
            }
        });
    }
}

/// Who sent the invite this account has to `room`, by the open invite alone:
/// the sender of its own stripped membership event, which says `invite`.
/// Anything less is no answer.
async fn invite_sender(room: &Room) -> Option<String> {
    let me = room.own_user_id();
    let Ok(Some(RawAnySyncOrStrippedState::Stripped(event))) = room
        .get_state_event(StateEventType::RoomMember, me.as_str())
        .await
    else {
        return None;
    };
    let content = event.get_field::<serde_json::Value>("content").ok()??;
    if content["membership"] != "invite" {
        return None;
    }
    let sender = event.get_field::<String>("sender").ok()??;
    UserId::parse(sender).ok().map(|id| id.to_string())
}

impl LoomClient {
    /// Joins `room_id` for the user without a tap, if it is still an invite
    /// from `inviter`, the account the user's rules were asked about. False
    /// when it is not joined because it may not be: there is no open invite, it
    /// does not say it is from them, the user ignores them, or this account
    /// left the room before.
    pub async fn auto_join(&self, room_id: &str, inviter: &str) -> Result<bool> {
        let room = self.room(room_id)?;
        if room.state() != RoomState::Invited
            || room.is_space()
            || left(&self.client).await.contains(room.room_id())
            || invite_sender(&room).await.as_deref() != Some(inviter)
        {
            return Ok(false);
        }
        self.load_ignored().await?;
        if self.ignored.borrow().contains(inviter) {
            return Ok(false);
        }
        timeout(room.join(), ANSWER)
            .await
            .map_err(|_| anyhow::anyhow!("joining took too long"))?
            .sdk()?;
        self.auto_join
            .joined
            .lock()
            .unwrap()
            .insert(room.room_id().to_owned());
        crate::room_details::joined(&self.client, [room.room_id().to_owned()]).await;
        self.room_changed(&room);
        // Declined or left while the join was on its way.
        if left(&self.client).await.contains(room.room_id()) {
            self.leave_room(room_id).await?;
            return Ok(false);
        }
        Ok(true)
    }

    /// Notes that the user is leaving or declining `room`, before the server
    /// is asked: nothing may join it again by itself.
    pub(crate) async fn leaving(&self, room: &RoomId) {
        if let Err(e) = note(&self.client, &self.auto_join.changes, room).await {
            tracing::warn!("auto-join: a leave was not kept: {e}");
        }
    }

    /// Every room this account is known to have left or declined.
    pub async fn left_rooms(&self) -> BTreeSet<String> {
        left(&self.client)
            .await
            .into_iter()
            .map(|id| id.to_string())
            .collect()
    }

    /// Tells `on_change` [`Self::left_rooms`] now and whenever it grows.
    pub async fn subscribe_left_rooms_until(
        &self,
        stop: SubscriptionStop,
        on_change: impl Fn(Vec<String>) -> bool + SendOutsideWasm + SyncOutsideWasm + 'static,
    ) -> Result<()> {
        let mut changes = self.auto_join.changes.subscribe();
        let client = self.client.clone();
        self.spawn_subscription(stop, async move {
            loop {
                changes.borrow_and_update();
                let rooms = left(&client).await;
                if !on_change(rooms.iter().map(|id| id.to_string()).collect())
                    || changes.changed().await.is_err()
                {
                    break;
                }
            }
        });
        Ok(())
    }
}

#[cfg(all(test, not(target_family = "wasm")))]
mod tests {
    use crate::LoomClient;
    use matrix_sdk::{
        Client, RoomState,
        ruma::{RoomId, room_id},
        test_utils::mocks::MatrixMockServer,
    };
    use serde_json::{Value, json};
    use std::{
        collections::BTreeSet,
        sync::atomic::{AtomicU64, Ordering},
    };

    const AGENT: &str = "@ada-agent:agents.example.org";

    async fn account() -> (MatrixMockServer, Client, LoomClient) {
        let server = crate::tests::own_server().await;
        let client = server.client_builder().build().await;
        let loom = LoomClient::new(client.clone(), std::env::temp_dir());
        (server, client, loom)
    }

    async fn sync(server: &MatrixMockServer, client: &Client, rooms: Value) {
        // A response with the last one's token is taken for the same one.
        static BATCH: AtomicU64 = AtomicU64::new(0);
        let next = format!("s{}", BATCH.fetch_add(1, Ordering::SeqCst));
        let _once = server
            .mock_sync()
            .respond_with_code_and_json(200, json!({"next_batch": next, "rooms": rooms}))
            .up_to_n_times(1)
            .mount_as_scoped()
            .await;
        client.sync_once(Default::default()).await.unwrap();
    }

    fn member(client: &Client, sender: &str, membership: &str, event_id: &str) -> Value {
        let me = client.user_id().unwrap().to_string();
        json!({"type": "m.room.member", "state_key": me, "sender": sender,
            "event_id": event_id, "origin_server_ts": 1,
            "content": {"membership": membership}})
    }

    fn invite(client: &Client, room: &str, sender: &str) -> Value {
        let me = client.user_id().unwrap().to_string();
        json!({"invite": {room: {"invite_state": {"events": [
            {"type": "m.room.member", "state_key": me, "sender": sender,
                "content": {"membership": "invite"}}]}}}})
    }

    fn left(client: &Client, room: &str, sender: &str, membership: &str) -> Value {
        json!({"leave": {room: {"timeline": {"events":
            [member(client, sender, membership, "$out")]}}}})
    }

    async fn never_joins(server: &MatrixMockServer, room: &RoomId) {
        server.mock_room_join(room).ok().expect(0).mount().await;
    }

    #[tokio::test]
    async fn an_invite_from_the_judged_account_is_joined() {
        let (server, client, loom) = account().await;
        let room = room_id!("!new:agents.example.org");
        sync(&server, &client, invite(&client, room.as_str(), AGENT)).await;
        server.mock_room_join(room).ok().mock_once().mount().await;
        assert!(loom.auto_join(room.as_str(), AGENT).await.unwrap());
        assert_eq!(client.get_room(room).unwrap().state(), RoomState::Joined);
        // Already in: nothing more is asked of the server.
        assert!(!loom.auto_join(room.as_str(), AGENT).await.unwrap());
    }

    #[tokio::test]
    async fn another_sender_than_the_judged_one_is_not_joined() {
        let (server, client, loom) = account().await;
        let room = room_id!("!new:agents.example.org");
        let evil = "@eve:evil.test";
        sync(&server, &client, invite(&client, room.as_str(), evil)).await;
        never_joins(&server, room).await;
        assert!(!loom.auto_join(room.as_str(), AGENT).await.unwrap());
    }

    #[tokio::test]
    async fn an_invite_that_does_not_say_who_sent_it_is_not_joined() {
        let (server, client, loom) = account().await;
        let room = room_id!("!new:agents.example.org");
        let me = client.user_id().unwrap().to_string();
        let rooms = json!({"invite": {room.as_str(): {"invite_state": {"events": [
            {"type": "m.room.member", "state_key": me, "content": {"membership": "invite"}},
            {"type": "m.room.name", "state_key": "", "sender": AGENT,
                "content": {"name": "From Ada"}}]}}}});
        sync(&server, &client, rooms).await;
        never_joins(&server, room).await;
        assert!(!loom.auto_join(room.as_str(), AGENT).await.unwrap());
        assert!(!loom.auto_join(room.as_str(), "").await.unwrap());
    }

    #[tokio::test]
    async fn an_ignored_account_is_not_joined() {
        let (server, client, loom) = account().await;
        let room = room_id!("!new:agents.example.org");
        loom.ignored
            .send_replace(BTreeSet::from([AGENT.to_owned()]));
        loom.ignored_loaded.set(()).unwrap();
        sync(&server, &client, invite(&client, room.as_str(), AGENT)).await;
        never_joins(&server, room).await;
        assert!(!loom.auto_join(room.as_str(), AGENT).await.unwrap());
    }

    #[tokio::test]
    async fn a_leave_made_in_another_client_is_remembered_and_not_rejoined() {
        let (server, client, loom) = account().await;
        let me = client.user_id().unwrap().to_string();
        let room = room_id!("!team:agents.example.org");
        let joined = json!({"join": {room.as_str(): {"state": {"events":
            [member(&client, &me, "join", "$in")]}}}});
        sync(&server, &client, joined).await;
        sync(&server, &client, left(&client, room.as_str(), &me, "leave")).await;
        assert!(loom.left_rooms().await.contains(room.as_str()));
        // Asked back in: the invite waits for a tap.
        sync(&server, &client, invite(&client, room.as_str(), AGENT)).await;
        never_joins(&server, room).await;
        assert!(!loom.auto_join(room.as_str(), AGENT).await.unwrap());
        // The next start remembers it too.
        let again = LoomClient::new(client.clone(), std::env::temp_dir());
        assert!(again.left_rooms().await.contains(room.as_str()));
    }

    #[tokio::test]
    async fn an_invite_turned_down_in_another_client_is_remembered() {
        let (server, client, loom) = account().await;
        let me = client.user_id().unwrap().to_string();
        let room = room_id!("!new:agents.example.org");
        sync(&server, &client, invite(&client, room.as_str(), AGENT)).await;
        sync(&server, &client, left(&client, room.as_str(), &me, "leave")).await;
        assert!(loom.left_rooms().await.contains(room.as_str()));
    }

    #[tokio::test]
    async fn being_removed_or_uninvited_is_not_our_own_leave() {
        let (server, client, loom) = account().await;
        let me = client.user_id().unwrap().to_string();
        let kicked = room_id!("!kicked:agents.example.org");
        let banned = room_id!("!banned:agents.example.org");
        for (room, membership) in [(kicked, "leave"), (banned, "ban")] {
            let joined = json!({"join": {room.as_str(): {"state": {"events":
                [member(&client, &me, "join", "$in")]}}}});
            sync(&server, &client, joined).await;
            sync(
                &server,
                &client,
                left(&client, room.as_str(), AGENT, membership),
            )
            .await;
        }
        assert!(loom.left_rooms().await.is_empty());
    }

    #[tokio::test]
    async fn declining_here_is_remembered() {
        let (server, client, loom) = account().await;
        let room = room_id!("!no:agents.example.org");
        sync(&server, &client, invite(&client, room.as_str(), AGENT)).await;
        server.mock_room_leave().ok(room).mock_once().mount().await;
        server.mock_room_forget().ok().mount().await;
        loom.decline_invite(room.as_str()).await.unwrap();
        assert!(loom.left_rooms().await.contains(room.as_str()));
    }

    /// Declined while the join was on its way: it does not stay joined.
    #[tokio::test]
    async fn a_decline_during_the_join_wins() {
        let (server, client, loom) = account().await;
        let room = room_id!("!new:agents.example.org");
        sync(&server, &client, invite(&client, room.as_str(), AGENT)).await;
        wiremock::Mock::given(wiremock::matchers::path_regex("/join$"))
            .respond_with(
                wiremock::ResponseTemplate::new(200)
                    .set_body_json(json!({"room_id": room}))
                    .set_delay(std::time::Duration::from_millis(500)),
            )
            .mount(server.server())
            .await;
        // Once by the decline, and once more when the join got there after it.
        server.mock_room_leave().ok(room).expect(2).mount().await;
        server.mock_room_forget().ok().mount().await;
        let decline = async {
            tokio::time::sleep(std::time::Duration::from_millis(100)).await;
            loom.decline_invite(room.as_str()).await.unwrap();
        };
        let (joined, ()) = tokio::join!(loom.auto_join(room.as_str(), AGENT), decline);
        assert!(!joined.unwrap());
    }

    /// Decline tapped on the invite while it was being joined by itself.
    #[tokio::test]
    async fn declining_a_chat_just_joined_by_itself_leaves_it() {
        let (server, client, loom) = account().await;
        let room = room_id!("!new:agents.example.org");
        sync(&server, &client, invite(&client, room.as_str(), AGENT)).await;
        server.mock_room_join(room).ok().mock_once().mount().await;
        assert!(loom.auto_join(room.as_str(), AGENT).await.unwrap());
        server.mock_room_leave().ok(room).mock_once().mount().await;
        loom.decline_invite(room.as_str()).await.unwrap();
        assert!(loom.left_rooms().await.contains(room.as_str()));
    }
}
