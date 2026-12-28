//! Forwarding: a message sent again, as this account's own, to another chat.
//!
//! The new message is built field by field from what the original says, never
//! copied from its event, so nothing else comes with it: no reply or thread
//! relation, no edit history and nobody to notify. A file is read (and
//! decrypted) here and uploaded again, so the new chat gets an upload of its
//! own, encrypted exactly when that chat is. The original's address and keys
//! never leave the chat it was sent to.

use anyhow::{Context, Result, bail, ensure};
use matrix_sdk::{
    RoomState,
    attachment::{
        AttachmentConfig, AttachmentInfo, BaseAudioInfo, BaseFileInfo, BaseImageInfo,
        BaseVideoInfo, Thumbnail,
    },
    ruma::{
        UInt,
        events::{
            AnyMessageLikeEventContent, Mentions, MessageLikeEventType,
            room::{
                MediaSource, ThumbnailInfo,
                message::{
                    FormattedBody, LocationMessageEventContent, MessageFormat, MessageType,
                    RoomMessageEventContent, TextMessageEventContent,
                },
            },
        },
    },
};
use matrix_sdk_ui::timeline::{MsgLikeKind, TimelineItemContent};

use crate::{ChatView, LoomClient, SdkResult, features, strip_reply_fallback};

/// What of a message goes on to another chat.
enum Carried {
    Text { body: String, html: Option<String> },
    Location { body: String, geo_uri: String },
    File(Box<File>),
}

struct File {
    source: MediaSource,
    filename: String,
    mime: mime::Mime,
    info: AttachmentInfo,
    thumbnail: Option<(MediaSource, Box<ThumbnailInfo>)>,
    /// Its text and HTML.
    caption: Option<(String, Option<String>)>,
}

fn html_of(formatted: Option<&FormattedBody>) -> Option<String> {
    let formatted = formatted?;
    (formatted.format == MessageFormat::Html && !formatted.body.trim().is_empty())
        .then(|| without_mentions(&formatted.body))
}

/// HTML with each link to a person turned into the words it showed. With
/// `m.mentions` empty Matrix notifies nobody, but some bridges still read
/// these links and ping the person on their network.
fn without_mentions(html: &str) -> String {
    let mut out = String::with_capacity(html.len());
    let mut rest = html;
    let mut unwrapped = false;
    while let Some(at) = rest.find('<') {
        out.push_str(&rest[..at]);
        rest = &rest[at..];
        // The end of this tag: a ">" outside any quoted attribute.
        let mut quote = None;
        let end = rest.char_indices().find_map(|(i, c)| match (quote, c) {
            (None, '>') => Some(i + 1),
            (None, '"' | '\'') => {
                quote = Some(c);
                None
            }
            (Some(q), c) if q == c => {
                quote = None;
                None
            }
            _ => None,
        });
        let Some(end) = end else { break };
        let tag = &rest[..end];
        rest = &rest[end..];
        let lower = tag.to_ascii_lowercase();
        // Links do not nest, so the next closing one is its own.
        if lower.starts_with("<a ") && names_a_person(&lower) {
            unwrapped = true;
        } else if unwrapped && lower == "</a>" {
            unwrapped = false;
        } else {
            out.push_str(tag);
        }
    }
    out.push_str(rest);
    out
}

fn names_a_person(tag: &str) -> bool {
    ["matrix.to/#/@", "matrix.to/#/%40", "matrix:u/"]
        .iter()
        .any(|to| tag.contains(to))
}

/// `name`, unless it is a bridge's caption standing where a filename goes:
/// one holds a link or runs over lines, as no file's name does.
fn file_name(name: &str, fallback: &str) -> String {
    if name.contains("://") || name.contains('\n') {
        fallback.to_owned()
    } else {
        name.to_owned()
    }
}

fn size(bytes: usize) -> Option<UInt> {
    UInt::try_from(bytes as u64).ok()
}

/// What `content` sends on, or an error for what can't be forwarded: a poll,
/// a call, a room change, or a message that is deleted or can't be read.
fn carried(content: &TimelineItemContent) -> Result<Carried> {
    let TimelineItemContent::MsgLike(message) = content else {
        bail!("this can't be forwarded");
    };
    let msg = match &message.kind {
        MsgLikeKind::Message(msg) => msg,
        MsgLikeKind::Sticker(sticker) => {
            let sticker = sticker.content();
            let info = &sticker.info;
            let source = MediaSource::from(sticker.source.clone());
            let mime = info
                .mimetype
                .as_deref()
                .and_then(|m| m.parse::<mime::Mime>().ok())
                .filter(|m| m.type_() == mime::IMAGE)
                .unwrap_or(mime::IMAGE_PNG);
            return Ok(Carried::File(Box::new(File {
                source,
                filename: sticker.body.clone(),
                info: AttachmentInfo::Image(BaseImageInfo {
                    width: info.width,
                    height: info.height,
                    size: info.size,
                    ..Default::default()
                }),
                mime,
                thumbnail: None,
                caption: None,
            })));
        }
        _ => bail!("this can't be forwarded"),
    };
    let unquoted = |body: &str| {
        if message.in_reply_to.is_some() {
            strip_reply_fallback(body).to_owned()
        } else {
            body.to_owned()
        }
    };
    let mime_or = |given: Option<&String>, kind: &str, fallback: mime::Mime| {
        given
            .and_then(|m| m.parse::<mime::Mime>().ok())
            // The type decides what kind of message the upload becomes.
            .filter(|m| kind.is_empty() || m.type_().as_str() == kind)
            .unwrap_or(fallback)
    };
    Ok(match msg.msgtype() {
        MessageType::Text(t) => Carried::Text {
            body: unquoted(&t.body),
            html: html_of(t.formatted.as_ref()),
        },
        MessageType::Notice(t) => Carried::Text {
            body: unquoted(&t.body),
            html: html_of(t.formatted.as_ref()),
        },
        // An action sent on as one would say that the forwarder did it.
        MessageType::Emote(t) => Carried::Text {
            body: unquoted(&t.body),
            html: html_of(t.formatted.as_ref()),
        },
        MessageType::Location(l) => Carried::Location {
            body: l.body.clone(),
            geo_uri: l.geo_uri.clone(),
        },
        MessageType::Image(i) => {
            let info = i.info.as_deref();
            Carried::File(Box::new(File {
                source: i.source.clone(),
                filename: file_name(i.filename(), "image.jpg"),
                mime: mime_or(
                    info.and_then(|i| i.mimetype.as_ref()),
                    "image",
                    mime::IMAGE_JPEG,
                ),
                info: AttachmentInfo::Image(BaseImageInfo {
                    width: info.and_then(|i| i.width),
                    height: info.and_then(|i| i.height),
                    size: info.and_then(|i| i.size),
                    ..Default::default()
                }),
                thumbnail: info
                    .and_then(|i| i.thumbnail_source.clone().zip(i.thumbnail_info.clone())),
                caption: i
                    .caption()
                    .map(|c| (c.to_owned(), html_of(i.formatted_caption()))),
            }))
        }
        MessageType::Video(v) => {
            let info = v.info.as_deref();
            Carried::File(Box::new(File {
                source: v.source.clone(),
                filename: file_name(v.filename(), "video.mp4"),
                mime: mime_or(
                    info.and_then(|i| i.mimetype.as_ref()),
                    "video",
                    "video/mp4".parse()?,
                ),
                info: AttachmentInfo::Video(BaseVideoInfo {
                    duration: info.and_then(|i| i.duration),
                    width: info.and_then(|i| i.width),
                    height: info.and_then(|i| i.height),
                    size: info.and_then(|i| i.size),
                    ..Default::default()
                }),
                thumbnail: info
                    .and_then(|i| i.thumbnail_source.clone().zip(i.thumbnail_info.clone())),
                caption: v
                    .caption()
                    .map(|c| (c.to_owned(), html_of(v.formatted_caption()))),
            }))
        }
        MessageType::Audio(a) => {
            let info = a.info.as_deref();
            let base = BaseAudioInfo {
                duration: info.and_then(|i| i.duration),
                size: info.and_then(|i| i.size),
                waveform: a.audio.as_ref().map(|d| {
                    d.waveform
                        .iter()
                        .map(|level| {
                            f32::from(u16::try_from(u64::from(level.get())).unwrap_or(1024))
                                / 1024.0
                        })
                        .collect()
                }),
            };
            Carried::File(Box::new(File {
                source: a.source.clone(),
                filename: a.filename().to_owned(),
                mime: mime_or(
                    info.and_then(|i| i.mimetype.as_ref()),
                    "audio",
                    "audio/ogg".parse()?,
                ),
                info: if a.voice.is_some() {
                    AttachmentInfo::Voice(base)
                } else {
                    AttachmentInfo::Audio(base)
                },
                thumbnail: None,
                caption: a
                    .caption()
                    .map(|c| (c.to_owned(), html_of(a.formatted_caption()))),
            }))
        }
        MessageType::File(f) => {
            let info = f.info.as_deref();
            Carried::File(Box::new(File {
                source: f.source.clone(),
                filename: f.filename().to_owned(),
                mime: mime_or(
                    info.and_then(|i| i.mimetype.as_ref()),
                    "",
                    mime::APPLICATION_OCTET_STREAM,
                ),
                info: AttachmentInfo::File(BaseFileInfo {
                    size: info.and_then(|i| i.size),
                }),
                thumbnail: info
                    .and_then(|i| i.thumbnail_source.clone().zip(i.thumbnail_info.clone())),
                caption: f
                    .caption()
                    .map(|c| (c.to_owned(), html_of(f.formatted_caption()))),
            }))
        }
        _ => bail!("this can't be forwarded"),
    })
}

/// Text, formatted only where `formatting` says the network carries it (#402).
fn written(body: String, html: Option<String>, formatting: bool) -> TextMessageEventContent {
    match html.filter(|_| formatting) {
        Some(html) => TextMessageEventContent::html(body, html),
        None => TextMessageEventContent::plain(body),
    }
}

impl LoomClient {
    /// Sends the message `item_id` of `view` to the chat `to`, through the
    /// send queue. See the [module](self) for what goes with it.
    pub async fn forward(
        &self,
        view: impl Into<ChatView<'_>>,
        item_id: &str,
        to: &str,
    ) -> Result<()> {
        let view = view.into();
        let root = self.thread_root(view).await?;
        let (_, item) = self.item_in(view.room, root.as_ref(), item_id).await?;
        let mut carried = carried(item.content())?;
        // A shared post's caption can hold its link, which goes on only
        // without the codes that say who shared it.
        if let Carried::File(file) = &mut carried
            && let Some((caption, html)) = &mut file.caption
            && let Some(raw) = item.latest_edit_json().or_else(|| item.original_json())
            && let Ok(event) = raw.deserialize_as::<serde_json::Value>()
        {
            let clean = crate::shares::untracked(caption, crate::shares::current(&event));
            if clean != *caption {
                *html = None;
                *caption = clean;
                file.caption.take_if(|(caption, _)| caption.is_empty());
            }
        }
        let room = self.room(to)?;
        ensure!(room.state() == RoomState::Joined, "not in that chat");
        // A refusal found only by sending would leave a failed message there.
        if let Ok(levels) = room.power_levels().await {
            ensure!(
                levels.user_can_send_message(room.own_user_id(), MessageLikeEventType::RoomMessage),
                "not allowed to write in that chat"
            );
        }
        let features = features(&room).await;
        let content = match carried {
            Carried::Text { body, html } => {
                MessageType::Text(written(body, html, features.formatting))
            }
            Carried::Location { body, geo_uri } => {
                ensure!(features.locations, "that chat takes no locations");
                MessageType::Location(LocationMessageEventContent::new(body, geo_uri))
            }
            Carried::File(file) => {
                return self.forward_file(&room, *file, features.formatting).await;
            }
        };
        let mut content = RoomMessageEventContent::new(content);
        // Present and empty: without it the server goes by the words, and
        // "@room" or a name would notify.
        content.mentions = Some(Mentions::new());
        room.send_queue()
            .send(AnyMessageLikeEventContent::RoomMessage(content))
            .await
            .sdk()?;
        Ok(())
    }

    async fn forward_file(
        &self,
        room: &matrix_sdk::Room,
        file: File,
        formatting: bool,
    ) -> Result<()> {
        let source = serde_json::to_string(&file.source).context("media source")?;
        let bytes = self.media_bytes(&source, None).await?;
        // The preview is only a preview: without it the file still goes.
        let thumbnail = match file.thumbnail {
            Some((source, info)) => {
                let source = serde_json::to_string(&source).context("media source")?;
                match (
                    self.media_bytes(&source, None).await,
                    info.mimetype.and_then(|m| m.parse().ok()),
                    info.width.zip(info.height),
                ) {
                    (Ok(data), Some(content_type), Some((width, height))) => {
                        size(data.len()).map(|size| Thumbnail {
                            size,
                            data,
                            content_type,
                            width,
                            height,
                        })
                    }
                    _ => None,
                }
            }
            None => None,
        };
        let config = AttachmentConfig {
            info: Some(file.info),
            caption: file
                .caption
                .map(|(body, html)| written(body, html, formatting)),
            mentions: Some(Mentions::new()),
            thumbnail,
            ..Default::default()
        };
        room.send_queue()
            .send_attachment(file.filename, file.mime, bytes, config)
            .await
            .sdk()?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::without_mentions;

    #[test]
    fn links_to_people_become_their_words() {
        assert_eq!(
            without_mentions(
                r#"Ask <a href="https://matrix.to/#/@maya:loom.test"><b>Maya</b></a> about <a href="https://example.org/a>b">this</a>"#
            ),
            r#"Ask <b>Maya</b> about <a href="https://example.org/a>b">this</a>"#
        );
        for to in [
            "https://matrix.to/#/%40maya%3Aloom.test",
            "matrix:u/maya:loom.test",
        ] {
            assert_eq!(without_mentions(&format!(r#"<a href="{to}">M</a>!"#)), "M!");
        }
        // A room's link pings nobody, and stays.
        let room = r#"<a href="https://matrix.to/#/#garden:loom.test">#garden</a>"#;
        assert_eq!(without_mentions(room), room);
        assert_eq!(without_mentions("2 < 3 <br"), "2 < 3 <br");
    }
}

#[cfg(all(test, not(target_family = "wasm")))]
mod send_tests {
    use std::{
        io::Read as _,
        sync::{Arc, Mutex},
        time::Duration,
    };

    use matrix_sdk::{
        Client,
        ruma::{RoomId, device_id, room_id, user_id},
        test_utils::mocks::MatrixMockServer,
    };
    use matrix_sdk_base::crypto::AttachmentEncryptor;
    use matrix_sdk_test::JoinedRoomBuilder;
    use serde_json::{Value, json};
    use wiremock::{
        Mock, Request, ResponseTemplate,
        matchers::{method, path_regex},
    };

    use crate::LoomClient;

    const ROOM: &str = "!from:loom.test";
    const BOB: &str = "@bob:loom.test";

    fn to() -> &'static RoomId {
        room_id!("!to:loom.test")
    }

    /// What the server was given: each event sent, with its type, and each
    /// file uploaded.
    #[derive(Default)]
    struct Given {
        events: Vec<(String, Value)>,
        uploads: Vec<Vec<u8>>,
    }

    struct Home {
        server: MatrixMockServer,
        loom: LoomClient,
        given: Arc<Mutex<Given>>,
    }

    impl Home {
        /// Two chats, the first holding `source`; `file` is what a download
        /// gives.
        async fn new(source: Value, file: Vec<u8>) -> Self {
            let server = MatrixMockServer::new().await;
            server.mock_room_state_encryption().plain().mount().await;
            let client = server.client_builder().build().await;
            let destination = JoinedRoomBuilder::new(to());
            Self::with(server, client, destination, source, file).await
        }

        async fn with(
            server: MatrixMockServer,
            client: Client,
            destination: JoinedRoomBuilder,
            source: Value,
            file: Vec<u8>,
        ) -> Self {
            let given = Arc::new(Mutex::new(Given::default()));
            let log = given.clone();
            Mock::given(method("PUT"))
                .and(path_regex(r"/rooms/.*/send/"))
                .respond_with(move |request: &Request| {
                    let path = request.url.path();
                    let kind = path.rsplit('/').nth(1).unwrap_or_default().to_owned();
                    let mut given = log.lock().unwrap();
                    given
                        .events
                        .push((kind, request.body_json().unwrap_or_default()));
                    ResponseTemplate::new(200)
                        .set_body_json(json!({"event_id": format!("$sent{}", given.events.len())}))
                })
                .mount(server.server())
                .await;
            let log = given.clone();
            Mock::given(method("POST"))
                .and(path_regex(r"/media/v3/upload"))
                .respond_with(move |request: &Request| {
                    log.lock().unwrap().uploads.push(request.body.clone());
                    ResponseTemplate::new(200)
                        .set_body_json(json!({"content_uri": "mxc://loom.test/again"}))
                })
                .mount(server.server())
                .await;
            Mock::given(method("GET"))
                .and(path_regex(r"/media/.*download/"))
                .respond_with(ResponseTemplate::new(200).set_body_bytes(file))
                .mount(server.server())
                .await;
            Mock::given(method("GET"))
                .and(path_regex(r"/media/config$"))
                .respond_with(
                    ResponseTemplate::new(200).set_body_json(json!({"m.upload.size": 1_000_000})),
                )
                .mount(server.server())
                .await;
            server.sync_room(&client, destination).await;
            let next = json!({
                "next_batch": "s1",
                "rooms": {"join": {ROOM: {"timeline": {"events": [source]}}}}
            });
            let _sync = server
                .mock_sync()
                .respond_with_code_and_json(200, next)
                .mount_as_scoped()
                .await;
            client.sync_once(Default::default()).await.unwrap();
            let loom = LoomClient::new(client, std::env::temp_dir());
            Self {
                server,
                loom,
                given,
            }
        }

        /// Forwards `$source` and gives the one event it sent.
        async fn forward(&self) -> (String, Value) {
            let timeline = self.loom.timeline_at(ROOM, None).await.unwrap();
            let item = tokio::time::timeout(Duration::from_secs(10), async {
                loop {
                    let found = timeline.items().await.iter().find_map(|i| {
                        let event = i.as_event()?;
                        (event.event_id()?.as_str() == "$source").then(|| i.unique_id().0.clone())
                    });
                    if let Some(found) = found {
                        return found;
                    }
                    tokio::time::sleep(Duration::from_millis(20)).await;
                }
            })
            .await
            .unwrap();
            self.loom.forward(ROOM, &item, to().as_str()).await.unwrap();
            tokio::time::timeout(Duration::from_secs(10), async {
                loop {
                    if let Some(sent) = self.given.lock().unwrap().events.first() {
                        return sent.clone();
                    }
                    tokio::time::sleep(Duration::from_millis(20)).await;
                }
            })
            .await
            .unwrap()
        }
    }

    fn event(content: Value) -> Value {
        json!({
            "type": "m.room.message", "event_id": "$source", "sender": BOB,
            "origin_server_ts": 100, "content": content
        })
    }

    #[tokio::test]
    async fn text_goes_without_its_reply_thread_or_mentions() {
        let home = Home::new(
            event(json!({
                "msgtype": "m.text",
                "body": "> <@cara:loom.test> lunch?\n\nMaya, **noon** @room",
                "format": "org.matrix.custom.html",
                "formatted_body": "<mx-reply><blockquote>lunch?</blockquote></mx-reply>\
                    <a href=\"https://matrix.to/#/@maya:loom.test\">Maya</a>, \
                    <strong>noon</strong> @room",
                "m.mentions": {"user_ids": ["@maya:loom.test"], "room": true},
                "m.relates_to": {
                    "rel_type": "m.thread", "event_id": "$root",
                    "m.in_reply_to": {"event_id": "$root"}
                }
            })),
            Vec::new(),
        )
        .await;
        let (kind, sent) = home.forward().await;
        assert_eq!(kind, "m.room.message");
        assert_eq!(
            sent,
            json!({
                "msgtype": "m.text",
                "body": "Maya, **noon** @room",
                "format": "org.matrix.custom.html",
                "formatted_body": "Maya, <strong>noon</strong> @room",
                "m.mentions": {}
            })
        );
        drop(home.server);
    }

    /// The Instagram bridge gives a shared post no filename, so its caption,
    /// with the codes that say who shared it, would be taken for one.
    #[tokio::test]
    async fn a_bridges_caption_is_not_sent_on_as_a_filename() {
        let link = "https://www.instagram.com/reel/EXAMPLE/?igsh=who";
        let home = Home::new(
            event(json!({
                "msgtype": "m.video", "body": format!("Lena\n\n{link}"),
                "external_url": link, "url": "mxc://loom.test/clip",
                "info": {"mimetype": "video/mp4"}
            })),
            b"clip".to_vec(),
        )
        .await;
        let (_, sent) = home.forward().await;
        assert_eq!(sent["body"], "video.mp4");
        assert!(!sent.to_string().contains("igsh"));
        drop(home.server);
    }

    /// The Messenger bridge writes the link into the caption as Meta sent
    /// it, above the sender's words.
    #[tokio::test]
    async fn a_shares_link_is_sent_on_without_its_sharing_codes() {
        let link = "https://www.facebook.com/reel/123/?mibextid=who&s=1";
        let clean = "https://www.facebook.com/reel/123/";
        for (link, sent_on) in [
            (link, format!("{clean}\n\nthis is so you")),
            (
                "https://www.facebook.com/share/p/EXAMPLEcode/",
                "this is so you".to_owned(),
            ),
        ] {
            let home = Home::new(
                event(json!({
                    "msgtype": "m.video", "filename": "clip.mp4",
                    "body": format!("{link}\n\nthis is so you"),
                    "format": "org.matrix.custom.html",
                    "formatted_body": format!("<a href=\"{link}\">{link}</a><br>this is so you"),
                    "external_url": link, "url": "mxc://loom.test/clip",
                    "info": {"mimetype": "video/mp4"}
                })),
                b"clip".to_vec(),
            )
            .await;
            let (_, sent) = home.forward().await;
            assert_eq!(sent["body"], sent_on);
            assert!(!sent.to_string().contains("mibextid"), "{sent}");
            assert!(!sent.to_string().contains("EXAMPLEcode"), "{sent}");
            drop(home.server);
        }
    }

    #[tokio::test]
    async fn an_encrypted_file_is_read_and_uploaded_again() {
        let plain = b"the minutes of the garden club".to_vec();
        let mut source = std::io::Cursor::new(plain.clone());
        let mut encryptor = AttachmentEncryptor::new(&mut source);
        let mut secret = Vec::new();
        encryptor.read_to_end(&mut secret).unwrap();
        let mut file = serde_json::to_value(encryptor.finish()).unwrap();
        file["url"] = json!("mxc://loom.test/secret");
        let secret_key = file["key"]["k"].as_str().unwrap().to_owned();

        let home = Home::new(
            event(json!({
                "msgtype": "m.file", "body": "for Maya", "filename": "minutes.txt",
                "file": file, "info": {"mimetype": "text/plain", "size": plain.len()},
                "m.mentions": {"user_ids": ["@maya:loom.test"]}
            })),
            secret,
        )
        .await;
        let (_, sent) = home.forward().await;
        assert_eq!(home.given.lock().unwrap().uploads, [plain]);
        assert_eq!(sent["url"], "mxc://loom.test/again");
        assert_eq!(sent["filename"], "minutes.txt");
        assert_eq!(sent["body"], "for Maya");
        assert_eq!(sent["m.mentions"], json!({}));
        assert!(sent.get("file").is_none() && sent.get("m.relates_to").is_none());
        let all = sent.to_string();
        assert!(!all.contains(&secret_key) && !all.contains("mxc://loom.test/secret"));
    }

    /// Unencrypted here, encrypted there: nothing of it is sent in the clear.
    #[tokio::test]
    async fn an_encrypted_chat_gets_an_encrypted_upload() {
        // One no other test's client can still reach: a stray request breaks
        // its key server.
        let server = wiremock::MockServer::builder().start().await;
        let server = MatrixMockServer::from_server(server);
        server.mock_crypto_endpoints_preset().await;
        let client = server
            .client_builder_for_crypto_end_to_end(
                user_id!("@mina:loom.test"),
                device_id!("MINAPHONE"),
            )
            .build()
            .await;
        let me = json!({
            "type": "m.room.member", "event_id": "$me", "sender": "@mina:loom.test",
            "state_key": "@mina:loom.test", "origin_server_ts": 1,
            "content": {"membership": "join"}
        });
        let encryption = json!({
            "type": "m.room.encryption", "event_id": "$lock", "sender": "@mina:loom.test",
            "state_key": "", "origin_server_ts": 2,
            "content": {"algorithm": "m.megolm.v1.aes-sha2"}
        });
        Mock::given(method("GET"))
            .and(path_regex(r"/rooms/.*/members"))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({"chunk": [me]})))
            .mount(server.server())
            .await;
        let destination = JoinedRoomBuilder::new(to())
            .add_state_bulk([me, encryption].map(|e| serde_json::from_value(e).unwrap()));
        let plain = b"the minutes of the garden club".to_vec();
        let source = event(json!({
            "msgtype": "m.file", "body": "minutes.txt", "url": "mxc://loom.test/open",
            "info": {"mimetype": "text/plain"}
        }));
        let home = Home::with(server, client, destination, source, plain.clone()).await;

        let (kind, sent) = home.forward().await;

        assert_eq!(kind, "m.room.encrypted");
        assert_eq!(sent["algorithm"], "m.megolm.v1.aes-sha2");
        let uploads = &home.given.lock().unwrap().uploads;
        assert_eq!(uploads.len(), 1);
        assert_ne!(uploads[0], plain);
    }

    #[tokio::test]
    async fn a_voice_note_stays_one() {
        let home = Home::new(
            event(json!({
                "msgtype": "m.audio", "body": "Voice message.ogg",
                "url": "mxc://loom.test/voice",
                "info": {"mimetype": "audio/ogg", "duration": 3000, "size": 4},
                "org.matrix.msc3245.voice": {},
                "org.matrix.msc1767.audio": {"duration": 3000, "waveform": [0, 512, 1024]}
            })),
            b"OggS".to_vec(),
        )
        .await;
        let (_, sent) = home.forward().await;
        assert_eq!(sent["msgtype"], "m.audio");
        assert_eq!(sent["info"]["duration"], 3000);
        assert!(sent.get("org.matrix.msc3245.voice").is_some(), "{sent}");
        assert_eq!(
            sent["org.matrix.msc1767.audio"]["waveform"],
            json!([0, 512, 1024])
        );
    }
}
