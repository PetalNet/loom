//! A room's details page (#244): its topic, what this account may change in
//! it, and renaming it, setting its photo, inviting someone and leaving.
//!
//! Everything read here is room state, which other people write. The topic
//! is cleaned before it leaves the core, and nothing in a room's state is
//! followed anywhere: leaving a room leaves that room and no other.
use crate::{LoomClient, SdkResult, Stale};
use anyhow::{Result, ensure};
use matrix_sdk::ruma::{
    UserId,
    api::client::membership::leave_room,
    events::{StateEventType, room::power_levels::RoomPowerLevels},
};

/// The longest topic the details page is given, in characters. A topic is
/// free text from whoever may set it and can run to the event size limit.
const TOPIC_LIMIT: usize = 1000;

/// The longest room name Loom sends, in characters.
const NAME_LIMIT: usize = 255;

/// How long leaving waits for this device to see that it left, so the chat
/// is gone from the list when the call returns.
const LEFT_WAIT: std::time::Duration = std::time::Duration::from_secs(3);

/// What the details page shows about a room beyond its summary row.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct RoomDetails {
    /// `m.room.topic`, cleaned by [`clean_topic`]; None when there is none.
    pub topic: Option<String>,
    /// This account's power level lets it send `m.room.name`.
    pub can_rename: bool,
    /// This account's power level lets it send `m.room.avatar`.
    pub can_set_avatar: bool,
    /// This account's power level lets it invite.
    pub can_invite: bool,
}

/// A topic as plain text that is safe to draw: no control characters other
/// than line breaks, none of the characters that reorder or hide the text
/// around them, runs of blank lines closed up, and at most [`TOPIC_LIMIT`]
/// characters. None when nothing is left.
pub fn clean_topic(raw: &str) -> Option<String> {
    let mut out = String::new();
    let mut blank = 0;
    for line in raw.lines() {
        let line: String = line
            .chars()
            .filter(|c| !c.is_control() && !reorders(*c))
            .collect();
        let line = line.trim();
        if line.is_empty() {
            blank += 1;
            continue;
        }
        if !out.is_empty() {
            out.push_str(if blank > 0 { "\n\n" } else { "\n" });
        }
        blank = 0;
        out.push_str(line);
    }
    if out.chars().count() > TOPIC_LIMIT {
        out = out.chars().take(TOPIC_LIMIT).collect::<String>();
        out.truncate(out.trim_end().len());
        out.push('\u{2026}');
    }
    (!out.is_empty()).then_some(out)
}

/// Bidirectional overrides, embeddings and isolates, and invisible marks: a
/// topic using them can read as something other than what was typed.
pub(crate) fn reorders(c: char) -> bool {
    matches!(
        c,
        '\u{200b}'..='\u{200f}'
            | '\u{202a}'..='\u{202e}'
            | '\u{2060}'..='\u{2069}'
            | '\u{feff}'
            | '\u{061c}'
    )
}

fn permissions(levels: &RoomPowerLevels, me: &UserId) -> (bool, bool, bool) {
    (
        levels.user_can_send_state(me, StateEventType::RoomName),
        levels.user_can_send_state(me, StateEventType::RoomAvatar),
        levels.user_can_invite(me),
    )
}

impl LoomClient {
    /// The room's topic and what this account may change in it. Only a
    /// joined room can be changed; a failure to read the power levels allows
    /// nothing, so the page offers no control that would be refused.
    pub async fn room_details(&self, room_id: &str) -> Result<RoomDetails> {
        let room = self.room(room_id)?;
        let topic = room.topic().as_deref().and_then(clean_topic);
        let joined = room.state() == matrix_sdk::RoomState::Joined;
        let (can_rename, can_set_avatar, can_invite) = match room.power_levels().await {
            Ok(levels) if joined => permissions(&levels, room.own_user_id()),
            _ => (false, false, false),
        };
        Ok(RoomDetails {
            topic,
            can_rename,
            can_set_avatar,
            can_invite,
        })
    }

    /// Renames the room for everyone in it (`m.room.name`).
    pub async fn set_room_name(&self, room_id: &str, name: &str) -> Result<()> {
        let name: String = name.chars().filter(|c| !c.is_control()).collect();
        let name = name.trim();
        ensure!(!name.is_empty(), "Empty chat name");
        ensure!(name.chars().count() <= NAME_LIMIT, "That name is too long");
        self.room(room_id)?.set_name(name.to_owned()).await.sdk()?;
        Ok(())
    }

    /// Uploads a PNG or JPEG and makes it the room's photo for everyone
    /// (`m.room.avatar`).
    pub async fn set_room_avatar(&self, room_id: &str, bytes: Vec<u8>) -> Result<()> {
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
        self.room(room_id)?
            .upload_avatar(&image_type, bytes, None)
            .await
            .sdk()?;
        Ok(())
    }

    /// Invites a Matrix account to the room.
    pub async fn invite_to_room(&self, room_id: &str, user_id: &str) -> Result<()> {
        let user =
            UserId::parse(user_id.trim()).map_err(|_| anyhow::anyhow!("Not a Matrix user ID"))?;
        let room = self.room(room_id)?;
        ensure!(room.own_user_id() != user, "You are already in this chat");
        room.invite_user_by_id(&user).await.sdk()
    }

    /// Leaves this room, and only this room.
    ///
    /// The SDK's own `Room::leave` also leaves the room named as this one's
    /// predecessor in `m.room.create`. That event is written by whoever made
    /// the room, so it could name any other room this account is in and
    /// take the account out of it. The request here names one room.
    pub async fn leave_room(&self, room_id: &str) -> Result<()> {
        let room = self.room(room_id)?;
        ensure!(
            room.state() == matrix_sdk::RoomState::Joined,
            "You are not in this chat"
        );
        self.client
            .send(leave_room::v3::Request::new(room.room_id().to_owned()))
            .await
            .sdk()?;
        // The room list drops the chat when sync reports the leave, which
        // the server sends at once. A slow sync only delays that.
        let mut info = room.subscribe_info();
        let left = async {
            while room.state() == matrix_sdk::RoomState::Joined {
                if info.next().await.is_none() {
                    break;
                }
            }
        };
        let _ = matrix_sdk_common::timeout::timeout(left, LEFT_WAIT).await;
        let _ = self.changes.send(Stale {
            all: false,
            rooms: [room.room_id().to_owned()].into(),
        });
        Ok(())
    }
}

#[cfg(test)]
mod topic_tests {
    use super::clean_topic;

    #[test]
    fn a_topic_keeps_its_words_and_line_breaks() {
        assert_eq!(
            clean_topic("  Saturday loops\nBring water  ").as_deref(),
            Some("Saturday loops\nBring water")
        );
        assert_eq!(clean_topic(" \n\t "), None);
        assert_eq!(clean_topic(""), None);
    }

    #[test]
    fn a_topic_cannot_reorder_or_hide_text() {
        // A right-to-left override would draw "txt.exe" as "exe.txt".
        assert_eq!(
            clean_topic("notes\u{202e}txt.exe\u{202c}").as_deref(),
            Some("notestxt.exe")
        );
        assert_eq!(
            clean_topic("a\u{0}b\u{7}c\u{200b}d\u{2066}e\u{feff}").as_deref(),
            Some("abcde")
        );
    }

    #[test]
    fn a_topic_cannot_push_the_page_away_with_blank_lines() {
        assert_eq!(
            clean_topic("one\n\n\n\n\n\ntwo\r\nthree").as_deref(),
            Some("one\n\ntwo\nthree")
        );
    }

    #[test]
    fn a_long_topic_is_cut() {
        let cut = clean_topic(&"word ".repeat(1000)).unwrap();
        assert_eq!(cut.chars().count(), 1000);
        assert!(cut.ends_with("word\u{2026}"));
    }
}

#[cfg(all(test, not(target_family = "wasm")))]
pub(crate) mod tests {
    use super::RoomDetails;
    use crate::LoomClient;
    use matrix_sdk::{RoomState, test_utils::mocks::MatrixMockServer};
    use serde_json::{Value, json};
    use wiremock::{
        Mock, Request, ResponseTemplate,
        matchers::{body_json, method, path_regex},
    };

    pub(crate) const ROOM: &str = "!walks:loom.test";

    /// A client that has synced `ROOM` with this state.
    pub(crate) async fn joined(
        state: Vec<Value>,
    ) -> (MatrixMockServer, matrix_sdk::Client, LoomClient) {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        let loom = LoomClient::new(client.clone(), std::env::temp_dir());
        let me = client.user_id().unwrap().to_string();
        let mut events = vec![
            json!({"type": "m.room.create", "state_key": "", "sender": "@noor:loom.test",
                "content": {"room_version": "10", "creator": "@noor:loom.test"}}),
            json!({"type": "m.room.member", "state_key": me, "sender": me,
                "content": {"membership": "join"}}),
        ];
        events.extend(state);
        for (i, e) in events.iter_mut().enumerate() {
            e["event_id"] = json!(format!("$state{i}"));
            e["origin_server_ts"] = json!(100 + i);
            if e.get("sender").is_none() {
                e["sender"] = json!("@noor:loom.test");
            }
        }
        sync(
            &server,
            &client,
            json!({"join": {ROOM: {"state": {"events": events}}}}),
        )
        .await;
        (server, client, loom)
    }

    pub(crate) async fn sync(server: &MatrixMockServer, client: &matrix_sdk::Client, rooms: Value) {
        // The SDK takes a response whose token it already holds for a repeat
        // and skips it.
        static BATCH: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);
        let batch = BATCH.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let _scope = server
            .mock_sync()
            .respond_with_code_and_json(
                200,
                json!({"next_batch": format!("s{batch}"), "rooms": rooms}),
            )
            .mount_as_scoped()
            .await;
        client.sync_once(Default::default()).await.unwrap();
    }

    fn levels(me: &str, mine: i64, state_default: i64, invite: i64) -> Value {
        json!({"type": "m.room.power_levels", "state_key": "",
            "content": {"users": {"@noor:loom.test": 100, me: mine},
                "state_default": state_default, "invite": invite,
                "events": {"m.room.avatar": 100}}})
    }

    #[tokio::test]
    async fn details_give_the_cleaned_topic_and_only_what_the_power_levels_allow() {
        let server = MatrixMockServer::new().await;
        let me = server
            .client_builder()
            .build()
            .await
            .user_id()
            .unwrap()
            .to_string();
        drop(server);
        // A moderator: may rename and invite, but the photo needs an admin.
        let (_server, _client, loom) = joined(vec![
            levels(&me, 50, 50, 50),
            json!({"type": "m.room.topic", "state_key": "",
                "content": {"topic": "Saturday loops\u{202e}\n\n\n\nBring water"}}),
        ])
        .await;
        assert_eq!(
            loom.room_details(ROOM).await.unwrap(),
            RoomDetails {
                topic: Some("Saturday loops\n\nBring water".into()),
                can_rename: true,
                can_set_avatar: false,
                can_invite: true,
            }
        );
        // An ordinary member of a room that keeps all three for moderators.
        let (_server, _client, loom) = joined(vec![levels(&me, 0, 50, 50)]).await;
        assert_eq!(
            loom.room_details(ROOM).await.unwrap(),
            RoomDetails::default()
        );
        assert!(loom.room_details("!nowhere:loom.test").await.is_err());
    }

    #[tokio::test]
    async fn rename_sends_the_trimmed_name_and_refuses_an_empty_one() {
        let (server, _client, loom) = joined(vec![]).await;
        Mock::given(method("PUT"))
            .and(path_regex(r".*/rooms/.*/state/m\.room\.name/.*"))
            .and(body_json(json!({"name": "Weekend walks"})))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({"event_id": "$name"})))
            .expect(1)
            .mount(server.server())
            .await;
        assert!(loom.set_room_name(ROOM, "  \n ").await.is_err());
        assert!(loom.set_room_name(ROOM, &"n".repeat(300)).await.is_err());
        loom.set_room_name(ROOM, "  Weekend\u{0} walks\n")
            .await
            .unwrap();
    }

    #[tokio::test]
    async fn a_room_photo_is_uploaded_then_set_and_must_be_a_png_or_jpeg() {
        let (server, _client, loom) = joined(vec![]).await;
        Mock::given(method("GET"))
            .and(path_regex(r".*/media/config$"))
            .respond_with(
                ResponseTemplate::new(200).set_body_json(json!({"m.upload.size": 10_000_000})),
            )
            .mount(server.server())
            .await;
        Mock::given(method("POST"))
            .and(path_regex(r".*/media/v3/upload$"))
            .respond_with(
                ResponseTemplate::new(200)
                    .set_body_json(json!({"content_uri": "mxc://loom.test/photo"})),
            )
            .expect(1)
            .mount(server.server())
            .await;
        Mock::given(method("PUT"))
            .and(path_regex(r".*/rooms/.*/state/m\.room\.avatar/.*"))
            .respond_with(|req: &Request| {
                let body: Value = req.body_json().unwrap();
                assert_eq!(body["url"], "mxc://loom.test/photo");
                assert_eq!(body["info"]["mimetype"], "image/png");
                ResponseTemplate::new(200).set_body_json(json!({"event_id": "$photo"}))
            })
            .expect(1)
            .mount(server.server())
            .await;
        assert!(
            loom.set_room_avatar(ROOM, b"GIF89a not allowed".to_vec())
                .await
                .is_err()
        );
        loom.set_room_avatar(ROOM, b"\x89PNG\r\n\x1a\nrest".to_vec())
            .await
            .unwrap();
    }

    #[tokio::test]
    async fn invite_names_one_matrix_account() {
        let (server, client, loom) = joined(vec![]).await;
        Mock::given(method("POST"))
            .and(path_regex(r".*/rooms/.*/invite$"))
            .and(body_json(json!({"user_id": "@theo:loom.test"})))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({})))
            .expect(1)
            .mount(server.server())
            .await;
        assert!(loom.invite_to_room(ROOM, "theo").await.is_err());
        let me = client.user_id().unwrap().to_string();
        assert!(loom.invite_to_room(ROOM, &me).await.is_err());
        loom.invite_to_room(ROOM, " @theo:loom.test ")
            .await
            .unwrap();
    }

    /// The room's creator writes `m.room.create`, so a predecessor named
    /// there is their claim. Leaving their room must not leave the room
    /// they named.
    #[tokio::test]
    async fn leaving_leaves_only_this_room_whatever_its_create_event_names() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        let loom = LoomClient::new(client.clone(), std::env::temp_dir());
        let me = client.user_id().unwrap().to_string();
        let member = json!({"type": "m.room.member", "state_key": me, "sender": me,
            "event_id": "$join", "origin_server_ts": 1, "content": {"membership": "join"}});
        sync(
            &server,
            &client,
            json!({"join": {
                "!family:loom.test": {"state": {"events": [member]}},
                ROOM: {"state": {"events": [member,
                    {"type": "m.room.create", "state_key": "", "sender": "@mallory:loom.test",
                     "event_id": "$create", "origin_server_ts": 1,
                     "content": {"room_version": "10", "creator": "@mallory:loom.test",
                        "predecessor": {"room_id": "!family:loom.test",
                            "event_id": "$last"}}}]}},
            }}),
        )
        .await;
        let left = std::sync::Arc::new(std::sync::Mutex::new(Vec::<String>::new()));
        let seen = left.clone();
        Mock::given(method("POST"))
            .and(path_regex(r".*/rooms/.*/leave$"))
            .respond_with(move |req: &Request| {
                seen.lock().unwrap().push(req.url.path().to_owned());
                ResponseTemplate::new(200).set_body_json(json!({}))
            })
            .mount(server.server())
            .await;
        let started = std::time::Instant::now();
        let (result, ()) = tokio::join!(loom.leave_room(ROOM), async {
            tokio::time::sleep(std::time::Duration::from_millis(50)).await;
            let gone = json!({"type": "m.room.member", "state_key": me, "sender": me,
                "event_id": "$gone", "origin_server_ts": 2,
                "content": {"membership": "leave"}});
            sync(
                &server,
                &client,
                json!({"leave": {ROOM: {"timeline": {"events": [gone]}}}}),
            )
            .await;
        });
        result.unwrap();
        // Returned on the sync's news, not on the wait running out.
        assert!(started.elapsed() < super::LEFT_WAIT);
        let left = left.lock().unwrap().clone();
        assert_eq!(left.len(), 1, "{left:?}");
        assert!(left[0].contains("walks"), "{left:?}");
        let state = |id: &str| {
            client
                .get_room(<&matrix_sdk::ruma::RoomId>::try_from(id).unwrap())
                .unwrap()
                .state()
        };
        assert_eq!(state(ROOM), RoomState::Left);
        assert_eq!(state("!family:loom.test"), RoomState::Joined);
        // A room already left has nothing to leave.
        assert!(loom.leave_room(ROOM).await.is_err());
    }
}
