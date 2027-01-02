//! Reels, posts and stories shared in Instagram and Messenger chats
//! (`docs/shared-posts.md`), made from what bridges send today: the media,
//! `external_url` and `com.beeper.meta.*`. Nothing here asks anybody
//! anything.

use matrix_sdk::ruma::events::AnySyncTimelineEvent;
use serde_json::Value;

use crate::room_details::clean_text;

/// The most of a caption or of a sender's words a card holds, as long as an
/// Instagram caption can be.
const TEXT_LIMIT: usize = 2200;

/// A network whose shares get cards.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Network {
    Instagram,
    Messenger,
}

impl Network {
    /// By the protocol a bridge's portal says it is on.
    pub(crate) fn of(protocol: &str) -> Option<Self> {
        match protocol {
            "instagram" | "instagramgo" => Some(Self::Instagram),
            "facebook" | "facebookgo" | "messenger" | "meta" => Some(Self::Messenger),
            _ => None,
        }
    }

    fn domains(self) -> &'static [&'static str] {
        match self {
            Self::Instagram => &["instagram.com"],
            // A reel from Instagram can be sent on in Messenger.
            Self::Messenger => &["facebook.com", "messenger.com", "fb.watch", "instagram.com"],
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ShareKind {
    Reel,
    Post,
    Story,
    /// A reply to a story, which only Messenger tells apart.
    StoryReply,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SharedPost {
    pub kind: ShareKind,
    /// The post on its network, without the codes that say who shared it.
    pub url: Option<String>,
    /// What the post's author wrote on it.
    pub caption: Option<String>,
    /// What the sender wrote with it, shown as a message of its own.
    pub words: Option<String>,
}

impl ShareKind {
    /// What the inbox and notifications call a share, never its link.
    pub(crate) fn label(self) -> &'static str {
        match self {
            Self::Reel => "Reel",
            Self::Post => "Post",
            Self::Story | Self::StoryReply => "Story",
        }
    }
}

/// `link` as Open may open it: `https`, on the network's own domains, with no
/// query, fragment, user or port. With what its path says it is. There is
/// none for a `/share/` link, whose path says who shared it.
fn address(link: &str, network: Network) -> Option<(ShareKind, Option<String>)> {
    let mut url = url::Url::parse(link).ok()?;
    if url.scheme() != "https"
        || !url.username().is_empty()
        || url.password().is_some()
        || url.port().is_some()
    {
        return None;
    }
    let host = url.host_str()?;
    let theirs = network.domains().iter().any(|domain| {
        host.strip_suffix(domain)
            .is_some_and(|sub| sub.is_empty() || sub.ends_with('.'))
    });
    if !theirs {
        return None;
    }
    let parts: Vec<&str> = url.path_segments()?.filter(|p| !p.is_empty()).collect();
    // A name or a group may come before the `reel` or `p`.
    let kind = if parts.len() > 1 && parts[0] == "stories" {
        ShareKind::Story
    } else {
        parts.windows(2).find_map(|pair| match pair[0] {
            "reel" | "reels" => Some(ShareKind::Reel),
            "p" => Some(ShareKind::Post),
            _ => None,
        })?
    };
    let personal = parts.first() == Some(&"share");
    url.set_query(None);
    url.set_fragment(None);
    Some((kind, (!personal).then(|| url.into())))
}

/// `text` with the link of `content`'s post as Open would have it, or without
/// it where no such address can be made. The Messenger bridge writes the link
/// into a message's text as Meta sent it, codes and all.
pub(crate) fn untracked(text: &str, content: &Value) -> String {
    let Some(link) = content["external_url"].as_str() else {
        return text.to_owned();
    };
    match address(link, Network::Messenger) {
        Some((_, url)) => text
            .replace(link, url.as_deref().unwrap_or_default())
            .trim()
            .to_owned(),
        None => text.to_owned(),
    }
}

fn text(value: &Value) -> Option<String> {
    clean_text(value.as_str()?, TEXT_LIMIT)
}

/// What a message's `content` shares, in a portal of `network`.
pub(crate) fn read(content: &Value, network: Network) -> Option<SharedPost> {
    // Media is what the homeserver holds: an address out on the web is not.
    let held = [&content["url"], &content["file"]["url"]]
        .iter()
        .any(|at| at.as_str().is_some_and(|at| at.starts_with("mxc://")));
    let pictured = held && matches!(content["msgtype"].as_str(), Some("m.image" | "m.video"));
    let link = content["external_url"].as_str();
    let found = link.and_then(|link| address(link, network));
    let replies_to_story = network == Network::Messenger
        && content["com.beeper.relation_preview_type"] == "story_reply";
    if replies_to_story && (pictured || content["com.beeper.raw_reply_text"].is_string()) {
        return Some(SharedPost {
            kind: ShareKind::StoryReply,
            url: found.and_then(|(_, url)| url),
            caption: None,
            words: text(&content["com.beeper.raw_reply_text"]),
        });
    }
    let (kind, url) = found.filter(|_| pictured)?;
    Some(SharedPost {
        kind,
        url,
        caption: text(&content["com.beeper.meta.full_post_title"])
            .or_else(|| text(&content["com.beeper.meta.caption_body_text"])),
        words: link.and_then(|link| written_with(content, link, network)),
    })
}

/// The sender's own words, which the Messenger bridge puts in one message
/// with the share, under its link. The Instagram bridge sends them apart, and
/// its caption is the post's.
fn written_with(content: &Value, link: &str, network: Network) -> Option<String> {
    let (name, body) = (content["filename"].as_str()?, content["body"].as_str()?);
    if network != Network::Messenger || name == body {
        return None;
    }
    let (_, words) = body.split_once(&format!("{link}\n\n"))?;
    clean_text(words, TEXT_LIMIT)
}

/// The content an event holds now: an edit's new content, or its own.
pub(crate) fn current(event: &Value) -> &Value {
    let content = &event["content"];
    let new = &content["m.new_content"];
    if content["m.relates_to"]["rel_type"] == "m.replace" && new.is_object() {
        new
    } else {
        content
    }
}

/// What an `m.room.message` event, or the latest edit of one, shares.
pub(crate) fn read_event(event: &Value, network: Network) -> Option<SharedPost> {
    read(current(event), network)
}

/// What the inbox or a notification says in place of a share's text.
pub(crate) fn label(event: &Value, network: Network) -> Option<&'static str> {
    let share = read_event(event, network)?;
    Some(share.kind.label())
}

/// [`label`] for an event as the SDK hands it over.
pub(crate) fn label_of(
    raw: &matrix_sdk::ruma::serde::Raw<AnySyncTimelineEvent>,
    network: Network,
) -> Option<&'static str> {
    label(&raw.deserialize_as::<Value>().ok()?, network)
}

#[cfg(test)]
mod tests {
    use serde_json::{Value, json};

    use super::{Network, ShareKind, SharedPost, label, read, read_event};

    const REEL: &str = "https://www.instagram.com/reel/EXAMPLE/";

    fn video(link: &str) -> Value {
        json!({"msgtype": "m.video", "body": "clip.mp4", "url": "mxc://loom.test/clip",
            "external_url": link})
    }

    fn kind(link: &str, network: Network) -> Option<ShareKind> {
        read(&video(link), network).map(|s| s.kind)
    }

    #[test]
    fn the_link_says_what_was_shared() {
        for (link, expected) in [
            (REEL, ShareKind::Reel),
            ("https://www.instagram.com/reels/EXAMPLE/", ShareKind::Reel),
            (
                "https://instagram.com/lena.outside/reel/EXAMPLE",
                ShareKind::Reel,
            ),
            ("https://www.instagram.com/p/EXAMPLE/", ShareKind::Post),
            (
                "https://www.instagram.com/stories/lena.outside/123/",
                ShareKind::Story,
            ),
        ] {
            assert_eq!(kind(link, Network::Instagram), Some(expected), "{link}");
        }
        assert_eq!(
            kind("https://www.facebook.com/reel/123", Network::Messenger),
            Some(ShareKind::Reel)
        );
        assert_eq!(kind(REEL, Network::Messenger), Some(ShareKind::Reel));
    }

    #[test]
    fn other_links_are_no_share() {
        for link in [
            "http://www.instagram.com/reel/EXAMPLE/",
            "https://instagram.com.example.org/reel/EXAMPLE/",
            "https://notinstagram.com/reel/EXAMPLE/",
            "https://someone@www.instagram.com/reel/EXAMPLE/",
            "https://www.instagram.com:8443/reel/EXAMPLE/",
            "https://www.instagram.com/lena.outside/",
            "https://www.instagram.com/reel/",
            "https://l.instagram.com/?u=https%3A%2F%2Fexample.org%2Freel%2Fx",
            "mxc://loom.test/reel/EXAMPLE",
            "reel",
        ] {
            assert_eq!(kind(link, Network::Instagram), None, "{link}");
        }
        // Facebook's own is not Instagram's.
        assert_eq!(
            kind("https://www.facebook.com/reel/1", Network::Instagram),
            None
        );
    }

    /// A `/share/` link's path is itself the code that says who shared it.
    #[test]
    fn a_share_link_is_never_opened() {
        for link in [
            "https://www.instagram.com/share/reel/EXAMPLEcode/",
            "https://www.facebook.com/share/p/EXAMPLEcode/",
        ] {
            let share = read(&video(link), Network::Messenger).unwrap();
            assert_eq!(share.url, None, "{link}");
        }
    }

    #[test]
    fn a_web_address_where_media_belongs_is_no_share() {
        let mut content = video(REEL);
        content["url"] = json!("https://scontent.example.org/clip.mp4");
        assert_eq!(read(&content, Network::Instagram), None);
        content["url"] = Value::Null;
        content["file"] = json!({"url": "mxc://loom.test/sealed"});
        assert!(read(&content, Network::Instagram).is_some());
    }

    #[test]
    fn open_gets_the_link_without_the_codes_that_name_the_sharer() {
        let share = read(&video(&format!("{REEL}?igsh=abc#x")), Network::Instagram);
        assert_eq!(share.unwrap().url.as_deref(), Some(REEL));
    }

    #[test]
    fn a_link_somebody_typed_stays_a_link() {
        let typed = json!({"msgtype": "m.text", "body": REEL, "external_url": REEL});
        assert_eq!(read(&typed, Network::Instagram), None);
        let captioned = json!({"msgtype": "m.image", "body": REEL, "filename": "a.jpg"});
        assert_eq!(read(&captioned, Network::Instagram), None);
    }

    #[test]
    fn the_caption_is_the_posts_title_or_body() {
        let mut content = video(REEL);
        content["com.beeper.meta.full_post_title"] = json!("");
        content["com.beeper.meta.caption_body_text"] = json!("last swim of the year");
        let caption = |c: &Value| read(c, Network::Instagram).unwrap().caption;
        assert_eq!(caption(&content).as_deref(), Some("last swim of the year"));
        content["com.beeper.meta.full_post_title"] = json!("a title\u{202e}");
        assert_eq!(caption(&content).as_deref(), Some("a title"));
        assert_eq!(caption(&video(REEL)), None);
    }

    #[test]
    fn words_messenger_merged_into_the_message_are_the_senders() {
        let link = "https://www.facebook.com/reel/123?mibextid=x";
        let content = json!({"msgtype": "m.video", "filename": "clip.mp4",
            "url": "mxc://loom.test/clip",
            "body": format!("{link}\n\nthis is so you"), "external_url": link});
        let words = |n| read(&content, n).unwrap().words;
        assert_eq!(words(Network::Messenger).as_deref(), Some("this is so you"));
        // Instagram's body is the post's caption, and its words come apart.
        let mut instagram = content.clone();
        instagram["external_url"] = json!(REEL);
        instagram["body"] = json!(format!("{REEL}\n\nbridge text"));
        assert_eq!(read(&instagram, Network::Instagram).unwrap().words, None);
    }

    #[test]
    fn a_story_reply_is_told_on_messenger_only() {
        let content = json!({"msgtype": "m.text", "body": "Lena replied\n\nwhere is that?",
            "com.beeper.relation_preview_type": "story_reply",
            "com.beeper.raw_reply_text": "where is that?"});
        assert_eq!(
            read(&content, Network::Messenger),
            Some(SharedPost {
                kind: ShareKind::StoryReply,
                url: None,
                caption: None,
                words: Some("where is that?".into()),
            })
        );
        assert_eq!(read(&content, Network::Instagram), None);
    }

    #[test]
    fn an_edit_that_brings_the_video_is_what_counts() {
        let edit = json!({"content": {"msgtype": "m.video", "body": "* clip.mp4",
            "m.relates_to": {"rel_type": "m.replace", "event_id": "$a"},
            "m.new_content": video(REEL)}});
        assert_eq!(
            read_event(&edit, Network::Instagram).unwrap().kind,
            ShareKind::Reel
        );
        assert_eq!(label(&edit, Network::Instagram), Some("Reel"));
    }

    #[test]
    fn only_these_protocols_get_cards() {
        assert_eq!(Network::of("instagramgo"), Some(Network::Instagram));
        assert_eq!(Network::of("facebookgo"), Some(Network::Messenger));
        assert_eq!(Network::of("whatsapp"), None);
        assert_eq!(Network::of("matrix"), None);
    }
}

/// What a chat, its row and its notification show of a share.
#[cfg(all(test, not(target_family = "wasm")))]
mod room_tests {
    use matrix_sdk::{ruma::room_id, test_utils::mocks::MatrixMockServer};
    use serde_json::{Value, json};

    use super::ShareKind;
    use crate::{LoomClient, TimelineEntry, actions::PushResult};

    const PORTAL: &str = "!portal:loom.test";
    const PLAIN: &str = "!plain:loom.test";

    fn reel(sender: &str, id: &str) -> Value {
        json!({"type": "m.room.message", "event_id": id, "sender": sender,
            "origin_server_ts": 5, "content": {"msgtype": "m.video", "body": "clip.mp4",
            "url": "mxc://loom.test/clip", "info": {"mimetype": "video/mp4"},
            "external_url": "https://www.instagram.com/reel/EXAMPLE/?igsh=abc"}})
    }

    fn message_of(sender: &str, id: &str, content: &Value) -> Value {
        let mut event = reel(sender, id);
        event["content"] = content.clone();
        event
    }

    /// An Instagram portal and a plain room, each ending on the same reel.
    async fn home(server: &MatrixMockServer, mine: bool) -> LoomClient {
        let content = reel("", "")["content"].clone();
        home_with(server, mine, content).await
    }

    async fn home_with(server: &MatrixMockServer, mine: bool, content: Value) -> LoomClient {
        let client = server.client_builder().build().await;
        let me = client.user_id().unwrap().to_string();
        let sender = if mine {
            me.as_str()
        } else {
            "@instagram_2:loom.test"
        };
        let joined = json!({"type": "m.room.member", "state_key": me, "sender": me,
            "event_id": "$own", "origin_server_ts": 1, "content": {"membership": "join"}});
        let bridge = json!({"type": "m.bridge", "state_key": "ig", "event_id": "$bridge",
            "sender": "@instagrambot:loom.test", "origin_server_ts": 2, "content": {
                "protocol": {"id": "instagramgo"}, "bridgebot": "@instagrambot:loom.test",
                "channel": {"id": "1"}}});
        server
            .mock_sync()
            .respond_with_code_and_json(
                200,
                json!({"next_batch": "s1", "rooms": {"join": {
                    PORTAL: {"state": {"events": [joined, bridge]},
                        "timeline": {"events": [message_of(sender, "$in", &content)]}},
                    PLAIN: {"state": {"events": [joined]},
                        "timeline": {"events": [message_of(sender, "$out", &content)]}},
                }}}),
            )
            .mount()
            .await;
        server.mock_room_state_encryption().plain().mount().await;
        client.sync_once(Default::default()).await.unwrap();
        LoomClient::new(client, std::env::temp_dir())
    }

    async fn message(loom: &LoomClient, room: &str) -> TimelineEntry {
        let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
        loom.subscribe_timeline(room, move |items| {
            let _ = tx.send(items);
        })
        .await
        .unwrap();
        loop {
            let items: Vec<TimelineEntry> = rx.recv().await.unwrap();
            if let Some(found) = items.into_iter().find(|e| e.kind == "video") {
                return found;
            }
        }
    }

    #[tokio::test]
    async fn a_portals_reel_is_a_share_even_your_own() {
        for mine in [false, true] {
            let server = MatrixMockServer::new().await;
            let loom = home(&server, mine).await;
            let share = message(&loom, PORTAL).await.share.unwrap();
            assert_eq!(share.kind, ShareKind::Reel, "mine: {mine}");
            assert_eq!(
                share.url.as_deref(),
                Some("https://www.instagram.com/reel/EXAMPLE/")
            );
            loom.stop().await;
        }
    }

    #[tokio::test]
    async fn a_room_that_is_no_portal_shows_the_video_alone() {
        let server = MatrixMockServer::new().await;
        let loom = home(&server, false).await;
        assert_eq!(message(&loom, PLAIN).await.share, None);
        loom.stop().await;
    }

    /// Copy, search and the menu take a message's text: never the link as
    /// the bridge sent it.
    #[tokio::test]
    async fn a_shares_text_holds_no_sharing_codes() {
        let server = MatrixMockServer::new().await;
        let link = "https://www.instagram.com/reel/EXAMPLE/?igsh=who";
        let loom = home_with(
            &server,
            false,
            json!({"msgtype": "m.video", "url": "mxc://loom.test/clip",
                "body": format!("Lena ({link})"), "external_url": link,
                "format": "org.matrix.custom.html",
                "formatted_body": format!("<a href=\"{link}\">Lena</a>")}),
        )
        .await;
        let shown = message(&loom, PORTAL).await;
        assert_eq!(shown.body, "https://www.instagram.com/reel/EXAMPLE/");
        assert_eq!(shown.html, None);
        assert_eq!(shown.media.unwrap().caption, None);
        loom.stop().await;
    }

    #[tokio::test]
    async fn the_row_says_reel() {
        let server = MatrixMockServer::new().await;
        let loom = home(&server, false).await;
        let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
        loom.subscribe_rooms(move |rooms| {
            let _ = tx.send(rooms);
        })
        .await
        .unwrap();
        let said = loop {
            let rooms = rx.recv().await.unwrap();
            let said = |id: &str| {
                rooms
                    .iter()
                    .find(|r| r.id == id)
                    .and_then(|r| r.last_message.clone())
            };
            if let (Some(portal), Some(plain)) = (said(PORTAL), said(PLAIN)) {
                break (portal, plain);
            }
        };
        assert_eq!(said, ("Reel".to_owned(), "Video".to_owned()));
        loom.stop().await;
    }

    #[tokio::test]
    async fn a_notification_says_sent_a_reel() {
        let server = MatrixMockServer::new().await;
        let loom = home(&server, false).await;
        server
            .mock_room_event()
            .room(room_id!("!portal:loom.test"))
            .ok(
                matrix_sdk::deserialized_responses::TimelineEvent::from_plaintext(
                    matrix_sdk::ruma::serde::Raw::new(&reel("@instagram_2:loom.test", "$pushed"))
                        .unwrap()
                        .cast_unchecked(),
                ),
            )
            .mount()
            .await;
        let got = loom.notification(PORTAL, "$pushed").await.unwrap();
        let PushResult::Message { body, .. } = got else {
            panic!("no notification");
        };
        assert_eq!(body.as_deref(), Some("Sent a Reel"));
        loom.stop().await;
    }
}
