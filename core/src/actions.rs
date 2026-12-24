//! UI actions delegate to the SDK objects that own their state.
use crate::LoomClient;
use crate::SdkResult;
use anyhow::{Context, Result, ensure};
use matrix_sdk::{
    encryption::verification::{
        SasState, SasVerification, VerificationRequest, VerificationRequestState,
    },
    room::edit::EditedContent,
    ruma::{
        EventId, OwnedEventId, RoomId,
        api::client::receipt::create_receipt::v3::ReceiptType,
        events::{
            key::verification::VerificationMethod,
            room::message::RoomMessageEventContentWithoutRelation as Message,
        },
        push::RuleKind,
    },
};
use matrix_sdk_ui::timeline::{
    AttachmentConfig, AttachmentSource, SendTarget, Timeline, TimelineEventItemId,
};

/// The room's `m.fully_read` marker as the last sync left it.
async fn server_marker(room: &matrix_sdk::Room) -> Result<Option<OwnedEventId>> {
    use matrix_sdk::ruma::events::fully_read::FullyReadEventContent;
    Ok(
        match room
            .account_data_static::<FullyReadEventContent>()
            .await
            .sdk()?
        {
            Some(raw) => Some(raw.deserialize()?.content.event_id),
            None => None,
        },
    )
}

/// The event an account has read up to in a room, and when it was sent
/// (milliseconds), if this device holds it (#250).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ReadMarker {
    pub event_id: String,
    pub ts: Option<u64>,
}

/// What alerts by default in one kind of chat (#253).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AlertLevel {
    All,
    /// Mentions and keywords only.
    Mentions,
    Off,
}

/// The account's push rules the Notifications page edits.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AlertRules {
    pub direct: AlertLevel,
    pub groups: AlertLevel,
    pub keywords: Vec<String>,
}

/// The most characters an alert keyword has.
const ALERT_KEYWORD: usize = 100;

async fn alert_rules(
    settings: &matrix_sdk::notification_settings::NotificationSettings,
) -> AlertRules {
    use matrix_sdk::notification_settings::{
        IsEncrypted as E, IsOneToOne as O, RoomNotificationMode as M,
    };
    let rules = settings.ruleset().await;
    let level = async |direct: bool| {
        let silenced = rules
            .get(RuleKind::Override, off_rule(direct))
            .is_some_and(|r| r.enabled());
        if silenced {
            return AlertLevel::Off;
        }
        // A room is encrypted or it is not, and each has its own rule.
        // "All" is only true when both alert.
        let one = if direct { O::Yes } else { O::No };
        for encrypted in [E::Yes, E::No] {
            if settings
                .get_default_room_notification_mode(encrypted, one)
                .await
                != M::AllMessages
            {
                return AlertLevel::Mentions;
            }
        }
        AlertLevel::All
    };
    AlertRules {
        direct: level(true).await,
        groups: level(false).await,
        keywords: settings.enabled_keywords().await.into_iter().collect(),
    }
}

/// The override rule that silences every chat of two people, or every
/// larger one.
fn off_rule(direct: bool) -> &'static str {
    if direct {
        "dev.petalnet.loom.direct_off"
    } else {
        "dev.petalnet.loom.groups_off"
    }
}

pub enum ItemAction {
    Edit(String),
    Reply(String),
    React(String),
    /// Votes in a poll for these answer IDs, replacing this account's
    /// earlier vote; none takes the vote back.
    Vote(Vec<String>),
    Read {
        private: bool,
    },
    /// Re-sends a failed local echo with its original transaction ID.
    Retry,
    /// Same for this account's reaction, edit or redaction of the item.
    RetryReaction(String),
    RetryEdit,
    RetryRedaction,
    /// Drops a local echo that has not gone out.
    Cancel,
    Redact {
        reason: Option<String>,
    },
}

#[derive(Clone)]
pub enum PushResult {
    Message {
        room: String,
        sender: String,
        sender_id: String,
        /// `MediaSource` JSON for `media_bytes`, like `RoomSummary.avatar`.
        sender_avatar: Option<String>,
        room_avatar: Option<String>,
        /// The caption of a photo or video, or its kind ("Photo") when it
        /// has none.
        body: Option<String>,
        /// A photo's thumbnail (or the photo) as `MediaSource` JSON.
        image: Option<String>,
        is_direct: bool,
        ts: u64,
    },
    Filtered,
    Redacted,
    NotFound,
}

impl LoomClient {
    /// `item_id` comes from a timeline snapshot, not from the homeserver. A
    /// reply also takes the original's event ID, which outlives the snapshot
    /// (a reply draft restored after a reload) and needs no loaded item.
    pub async fn item_action(
        &self,
        room_id: &str,
        item_id: &str,
        action: ItemAction,
    ) -> Result<bool> {
        let tl = self.timeline(room_id).await?;
        // Formatting only where the network carries it (#402).
        // "@room" only where this account may call on everyone (#239).
        let text = async |body: &str| {
            crate::text_message(
                body,
                self.formatting(room_id).await,
                self.may_call_room(room_id, body).await,
            )
        };
        if let (ItemAction::Reply(body), Ok(original)) = (&action, EventId::parse(item_id)) {
            tl.send_reply(text(body).await, original).await.sdk()?;
            return Ok(true);
        }
        let items = tl.items().await;
        let event = items
            .iter()
            .find(|i| i.unique_id().0 == item_id)
            .and_then(|i| i.as_event())
            .context("item no longer in this timeline")?;
        let id = event.identifier();
        let remote = || match &id {
            TimelineEventItemId::EventId(id) => Ok(id.clone()),
            _ => anyhow::bail!("item has no remote event ID yet"),
        };
        match action {
            ItemAction::Edit(body) => {
                let content = EditedContent::RoomMessage(text(&body).await);
                let edit = async { tl.edit(&id, content).await.sdk() };
                // Editing a queued reply to an unsent message would send it
                // without its original.
                if matches!(id, TimelineEventItemId::TransactionId(_)) {
                    self.outbox.park_replies(tl.room(), edit).await?;
                } else {
                    edit.await?;
                }
                Ok(true)
            }
            ItemAction::Reply(body) => {
                let content = text(&body).await;
                // A sent local echo keeps its transaction ID until it syncs.
                match (&id, event.event_id()) {
                    (_, Some(original)) => {
                        tl.send_reply(content, original.to_owned()).await.sdk()?;
                    }
                    (TimelineEventItemId::TransactionId(original), None) => {
                        let reply = crate::outbox::reply_to_unsent(
                            content,
                            original,
                            event.content().thread_root(),
                        )?;
                        let send = async { tl.send(reply.into()).await.sdk() };
                        self.outbox.park_replies(tl.room(), send).await?;
                    }
                    (_, None) => anyhow::bail!("no message to reply to"),
                }
                Ok(true)
            }
            ItemAction::React(key) => Ok(tl.toggle_reaction(&id, &key).await.sdk()?),
            ItemAction::Vote(answers) => {
                use matrix_sdk::ruma::events::poll::unstable_response::UnstablePollResponseEventContent as Response;
                // An end nobody had the right to send closes no poll.
                let room = self.room(room_id)?;
                let cache = self
                    .client
                    .event_cache()
                    .context("event cache")?
                    .room(room.room_id())
                    .await
                    .sdk()?;
                let polls = crate::polls_of(&room, &cache.0.events().await.sdk()?).await;
                let me = self.client.user_id();
                let (poll, tally) = crate::poll_tally(event, me, &polls).context("not a poll")?;
                ensure!(!tally.ended, "this poll has ended");
                // A vote naming an answer the poll lacks is spoiled, and
                // one past the limit loses its later choices.
                ensure!(
                    answers
                        .iter()
                        .all(|a| poll.answers.iter().any(|(id, _)| id == a)),
                    "not an answer of this poll"
                );
                ensure!(
                    answers.len() as u64 <= poll.max_selections,
                    "too many answers for this poll"
                );
                // A second tap before the first vote is back sends nothing
                // twice: this is already this account's choice.
                let mine = |id: &String| {
                    tally
                        .votes
                        .get(id)
                        .is_some_and(|v| me.is_some_and(|me| v.contains(me)))
                };
                let chosen = poll.answers.iter().filter(|(id, _)| mine(id)).count();
                if chosen == answers.len() && answers.iter().all(mine) {
                    return Ok(true);
                }
                tl.send(Response::new(answers, remote()?).into())
                    .await
                    .sdk()?;
                Ok(true)
            }
            ItemAction::Read { private } => Ok(tl
                .send_single_receipt(
                    if private {
                        ReceiptType::ReadPrivate
                    } else {
                        ReceiptType::Read
                    },
                    remote()?,
                )
                .await
                .sdk()?),
            // A local send failure re-sends the queued request with its
            // transaction ID. Otherwise the homeserver has the event and the
            // bridge reported FAIL_RETRIABLE, so it goes out again as a new
            // event, once per failed event.
            ItemAction::Retry => {
                if tl.retry_send(&id, SendTarget::Event).await.sdk()? {
                    return Ok(true);
                }
                let target = remote()?;
                ensure!(
                    event.content().as_message().is_some(),
                    "only messages can be re-sent"
                );
                // The copy keeps the original content (reply relation,
                // mentions, media) and carries mautrix's retry marker, so
                // every device and every restart sees it was re-sent.
                let raw = event.original_json().context("no original event")?;
                let mut content: serde_json::Value =
                    raw.get_field("content")?.context("no content")?;
                content[crate::bridged::RETRY] =
                    serde_json::json!({"original_event_id": target.as_str(), "retry_count": 1});
                let b = self.bridged(room_id).await?;
                self.bridge_retry(&b, target.as_str(), b.event(target.as_str()))?;
                self.room(room_id)?
                    .send_queue()
                    .send_raw(
                        matrix_sdk::ruma::serde::Raw::new(&content)?.cast_unchecked(),
                        "m.room.message".to_owned(),
                    )
                    .await
                    .sdk()?;
                // The marker already records the re-send; hiding is cosmetic.
                if let Err(e) = self.hide_event(target.to_string()).await {
                    tracing::warn!("hide re-sent original: {e}");
                }
                Ok(true)
            }
            ItemAction::RetryReaction(key) => {
                if tl
                    .retry_send(&id, SendTarget::Reaction { key: key.clone() })
                    .await
                    .sdk()?
                {
                    return Ok(true);
                }
                let target = remote()?;
                let b = self.bridged(room_id).await?;
                let reaction = b
                    .reaction_event(target.as_str(), &key)
                    .context("no reaction of ours")?
                    .to_owned();
                self.bridge_retry(&b, &reaction, b.reaction(target.as_str(), &key))?;
                // Toggle off (redacts the failed reaction), then on again.
                tl.toggle_reaction(&id, &key).await.sdk()?;
                tl.toggle_reaction(&id, &key).await.sdk()?;
                Ok(true)
            }
            ItemAction::RetryEdit => {
                if tl.retry_send(&id, SendTarget::Edit).await.sdk()? {
                    return Ok(true);
                }
                let target = remote()?;
                let b = self.bridged(room_id).await?;
                let edit = b
                    .edit_event(target.as_str())
                    .context("no edit of ours")?
                    .to_owned();
                self.bridge_retry(&b, &edit, b.edit(target.as_str()))?;
                let msg = event.content().as_message().context("not a message")?;
                tl.edit(
                    &id,
                    EditedContent::RoomMessage(Message::new(msg.msgtype().clone())),
                )
                .await
                .sdk()?;
                Ok(true)
            }
            ItemAction::RetryRedaction => {
                if tl.retry_send(&id, SendTarget::Redaction).await.sdk()? {
                    return Ok(true);
                }
                // Beeper accepts a second redaction of an already redacted
                // event without creating one (verified 2026-12-03), so the
                // bridge never sees it: a bridge failure here is final.
                anyhow::bail!("the network still has this message; the bridge did not delete it")
            }
            ItemAction::Cancel => Ok(tl.abort_send(&id, SendTarget::Event).await.sdk()?),
            ItemAction::Redact { reason } => {
                tl.redact(&id, reason.as_deref()).await.sdk()?;
                Ok(true)
            }
        }
    }

    /// What the room's bridge said about this account's events.
    pub(crate) async fn bridged(&self, room_id: &str) -> Result<crate::bridged::Bridged> {
        let room = self.room(room_id)?;
        let bots = crate::bridge_bots(&room).await;
        let (cache, _drop) = self
            .client()
            .event_cache()
            .context("event cache")?
            .room(room.room_id())
            .await
            .sdk()?;
        let events = cache.events().await.sdk()?;
        Ok(crate::bridged::Bridged::new(
            &self.user_id(),
            &bots,
            &events,
        ))
    }

    /// Allows one re-send per failed event, and only for FAIL_RETRIABLE.
    fn bridge_retry(
        &self,
        b: &crate::bridged::Bridged,
        failed_event: &str,
        status: Option<&crate::BridgeStatus>,
    ) -> Result<()> {
        match status.map(|s| s.status.as_str()) {
            Some("FAIL_RETRIABLE") => {}
            Some("FAIL_PERMANENT") => anyhow::bail!("the bridge rejected this permanently"),
            _ => anyhow::bail!("nothing to retry"),
        }
        anyhow::ensure!(!b.retried(failed_event), "already re-sent");
        anyhow::ensure!(
            self.resent.lock().unwrap().insert(failed_event.to_owned()),
            "already re-sent"
        );
        Ok(())
    }

    /// The newest event the server has given this room, which
    /// [`mark_read`](Self::mark_read) reads up to by default.
    pub async fn newest_event(&self, room_id: &str) -> Result<Option<String>> {
        let newest = self.timeline(room_id).await?.latest_event_id().await;
        Ok(newest.map(|id| id.to_string()))
    }

    /// Moves the fully-read marker and the selected receipt to `up_to`, or to
    /// the newest event. An empty timeline can still clear a manual unread
    /// marker.
    pub async fn mark_read(
        &self,
        room_id: &str,
        private: bool,
        up_to: Option<&str>,
    ) -> Result<ReadMark> {
        let tl = self.timeline(room_id).await?;
        let newest = tl.latest_event_id().await;
        let target = match up_to {
            Some(id) => Some(OwnedEventId::try_from(id)?),
            None => newest.clone(),
        };
        let Some(target) = target else {
            let room = self.room(room_id)?;
            if !room.is_marked_unread() {
                return Ok(ReadMark::Nothing);
            }
            return read_mark(room.set_unread_flag(false).await);
        };
        // Where the marker was, to tell its move from the server's echo of it.
        let room = self.room(room_id)?;
        let before = server_marker(&room).await;
        let mark = read_mark(send_read(&tl, target.clone(), newest.as_ref(), private).await)?;
        if mark == ReadMark::Sent {
            let mut marked = self.marked.lock().unwrap();
            match before {
                // The marker moved: until a sync brings it back it is here.
                Ok(before) if before.as_ref() != Some(&target) => {
                    marked.insert(room.room_id().to_owned(), (before, target));
                }
                // It was already there, so nothing is awaited.
                _ => {
                    marked.remove(room.room_id());
                }
            }
        }
        Ok(mark)
    }

    /// Where the account last read up to in the room, on any device: the
    /// server's `m.fully_read` marker (#250). None when the room has none.
    ///
    /// The marker can sit on an event no chat draws (a reaction, an edit), so
    /// its time comes too when this device holds the event. Nothing is
    /// fetched for it: a chat asks as it opens, and must not wait on the
    /// network before it marks itself read.
    ///
    /// The server's echo of a marker this device moved comes with a later
    /// sync. Until it does the marker is where `mark_read` put it, not where
    /// the server last said: that would mark as new what was just read.
    pub async fn fully_read(&self, room_id: &str) -> Result<Option<ReadMarker>> {
        let room = self.room(room_id)?;
        let server = server_marker(&room).await?;
        let id = {
            let mut marked = self.marked.lock().unwrap();
            match marked.get(room.room_id()) {
                Some((before, to)) if *before == server => Some(to.clone()),
                // The server has moved it since, here or on another device.
                Some(_) => {
                    marked.remove(room.room_id());
                    server
                }
                None => server,
            }
        };
        let Some(id) = id else {
            return Ok(None);
        };
        let ts = match self.client().event_cache() {
            Some(caches) => match caches.room(room.room_id()).await {
                Ok((cache, _drop)) => cache
                    .find_event(&id)
                    .await
                    .ok()
                    .flatten()
                    .and_then(|e| e.timestamp())
                    .map(|t| u64::from(t.get())),
                Err(_) => None,
            },
            None => None,
        };
        Ok(Some(ReadMarker {
            event_id: id.to_string(),
            ts,
        }))
    }

    /// Tells the room this account is typing, or has stopped. The SDK
    /// sends at most one "typing" every few seconds while it holds.
    pub async fn send_typing(&self, room_id: &str, typing: bool) -> Result<()> {
        self.room(room_id)?.typing_notice(typing).await.sdk()?;
        Ok(())
    }

    /// Chat-row actions (stock1, 4): Pin is the `m.favourite` tag, Low is
    /// `m.lowpriority`, and Mute is the room's notification mode, so all
    /// three follow the account to other clients.
    pub async fn set_favourite(&self, room_id: &str, on: bool) -> Result<()> {
        self.room(room_id)?.set_is_favourite(on, None).await.sdk()?;
        Ok(())
    }

    /// Beeper's Archive. On Beeper this is the server's inbox_state call
    /// (what mautrix bridges use), which stores `com.beeper.inbox.done`
    /// room account data with the `com.beeper.hs.order` it was archived at;
    /// `at_order` 0 unarchives (a null `done` is a server error). Elsewhere
    /// Loom writes the same account data itself so it reads back the same.
    pub async fn set_archived(&self, room_id: &str, on: bool) -> Result<()> {
        let room = self.room(room_id)?;
        let beeper = self
            .client
            .unstable_features()
            .await
            .is_ok_and(|f| f.iter().any(|f| f.as_str() == "com.beeper.inbox_state"));
        if !beeper {
            let now = u64::from(matrix_sdk::ruma::MilliSecondsSinceUnixEpoch::now().0);
            let content =
                serde_json::json!({"at_order": u64::from(on), "at_ts": now, "updated_ts": now});
            room.set_account_data_raw(
                crate::INBOX_DONE.into(),
                matrix_sdk::ruma::serde::Raw::new(&content)?.cast_unchecked(),
            )
            .await
            .sdk()?;
            return Ok(());
        }
        let order = if on { latest_order(&room).await? } else { 0 };
        let mut url = self.client.homeserver();
        url.path_segments_mut()
            .map_err(|()| anyhow::anyhow!("homeserver URL"))?
            .pop_if_empty()
            .extend(["_matrix", "client", "unstable", "com.beeper.inbox", "user"])
            .push(self.client.user_id().context("signed out")?.as_str())
            .extend(["rooms", room.room_id().as_str(), "inbox_state"]);
        let resp = crate::http()?
            .put(url)
            .bearer_auth(self.client.access_token().context("signed out")?)
            .json(&serde_json::json!({"done": {"at_delta": 0, "at_order": order}}))
            .send()
            .await?;
        ensure!(
            resp.status().is_success(),
            "inbox_state: HTTP {}",
            resp.status()
        );
        Ok(())
    }

    /// Joins a room this account was invited to (#242). Only ever called
    /// for the user's own tap: Loom never joins on its own.
    pub async fn accept_invite(&self, room_id: &str) -> Result<()> {
        let room = self.room(room_id)?;
        ensure!(
            room.state() != matrix_sdk::RoomState::Invited || crate::inviter(&room).await.is_some(),
            "the invite does not say who sent it"
        );
        room.join().await.sdk()?;
        self.room_changed(&room);
        Ok(())
    }

    /// Turns an invite down: leaves the room, then forgets it so the server
    /// stops listing it. A forget that fails leaves a declined invite, which
    /// is still declined.
    pub async fn decline_invite(&self, room_id: &str) -> Result<()> {
        let room = self.room(room_id)?;
        room.leave().await.sdk()?;
        let _ = room.forget().await;
        self.room_changed(&room);
        Ok(())
    }

    /// Has the room list read this room again.
    fn room_changed(&self, room: &matrix_sdk::Room) {
        let _ = self.changes.send(crate::Stale {
            all: false,
            rooms: [room.room_id().to_owned()].into(),
        });
    }

    pub async fn set_low_priority(&self, room_id: &str, on: bool) -> Result<()> {
        self.room(room_id)?
            .set_is_low_priority(on, None)
            .await
            .sdk()?;
        Ok(())
    }

    pub async fn set_muted(&self, room_id: &str, on: bool) -> Result<()> {
        use matrix_sdk::notification_settings::RoomNotificationMode as M;
        let room = self.room(room_id)?;
        self.set_room_rule(&room, on.then_some(M::Mute)).await?;
        // Refresh the cached mode the room list reads.
        room.user_defined_notification_mode().await;
        Ok(())
    }

    /// The account's push rules, one copy for the session: it takes each
    /// change as the server accepts it, so a change that failed halfway is
    /// told as far as it got, before a sync brings the rules back.
    async fn push_settings(&self) -> matrix_sdk::notification_settings::NotificationSettings {
        // Rules that cannot be read now may be the next time.
        if self.push_settings.get().is_none() && self.client.account().push_rules().await.is_err() {
            return self.client.notification_settings().await;
        }
        self.push_settings
            .get_or_init(|| self.client.notification_settings())
            .await
            .clone()
    }

    /// Sets the room's own rule, or with no mode takes it away. The SDK
    /// clears every rule that names the room on the way; where another
    /// client wrote one of its own, under another ID, only the rules whose
    /// ID is the room's are touched here.
    async fn set_room_rule(
        &self,
        room: &matrix_sdk::Room,
        mode: Option<matrix_sdk::notification_settings::RoomNotificationMode>,
    ) -> Result<()> {
        use matrix_sdk::{
            notification_settings::RoomNotificationMode as M,
            ruma::{
                api::client::push::{delete_pushrule, set_pushrule},
                push::{
                    EventMatchConditionData, NewConditionalPushRule, NewPushRule,
                    NewSimplePushRule, PushCondition,
                },
            },
        };
        let settings = self.push_settings().await;
        let id = room.room_id();
        let rules = settings.ruleset().await;
        let names_room = |c: &PushCondition| matches!(c, PushCondition::EventMatch(e) if e.key == "room_id" && e.pattern == *id);
        let others = rules
            .override_
            .iter()
            .chain(&rules.underride)
            .any(|r| r.rule_id != *id && r.conditions.iter().any(names_room));
        if !others {
            match mode {
                Some(mode) => settings.set_room_notification_mode(id, mode).await?,
                None => settings.delete_user_defined_room_rules(id).await?,
            }
            return Ok(());
        }
        let new = mode.map(|mode| match mode {
            M::Mute => NewPushRule::Override(NewConditionalPushRule::new(
                id.to_string(),
                vec![PushCondition::EventMatch(EventMatchConditionData::new(
                    "room_id".into(),
                    id.to_string(),
                ))],
                vec![],
            )),
            M::MentionsAndKeywordsOnly => {
                NewPushRule::Room(NewSimplePushRule::new(id.to_owned(), vec![]))
            }
            M::AllMessages => NewPushRule::Room(NewSimplePushRule::new(
                id.to_owned(),
                vec![matrix_sdk::ruma::push::Action::Notify],
            )),
        });
        let kept = new.as_ref().map(NewPushRule::kind);
        if let Some(rule) = new {
            self.client
                .send(set_pushrule::v3::Request::new(rule))
                .await
                .sdk()?;
        }
        for kind in [RuleKind::Override, RuleKind::Room, RuleKind::Underride] {
            if Some(&kind) != kept.as_ref() && rules.get(kind.clone(), id).is_some() {
                self.client
                    .send(delete_pushrule::v3::Request::new(kind, id.to_string()))
                    .await
                    .sdk()?;
            }
        }
        Ok(())
    }

    /// The account's push rules as the Notifications page shows them
    /// (#253): what alerts by default in chats of two people and in larger
    /// ones, and the words that alert like a mention.
    pub async fn alert_rules(&self) -> AlertRules {
        alert_rules(&self.push_settings().await).await
    }

    /// Sets what alerts by default in chats of two people (`direct`) or in
    /// larger ones. The spec's own rules cover "all" and "mentions"; "off"
    /// is one more override rule of this account, which every client and
    /// the push gateway obey, so a mention stays quiet there too.
    ///
    /// Each change answers with the rules as they now stand: the SDK only
    /// stores them once the server sends them back down the sync.
    pub async fn set_default_alerts(&self, direct: bool, level: AlertLevel) -> Result<AlertRules> {
        use matrix_sdk::notification_settings::{
            IsEncrypted as E, IsOneToOne as O, RoomNotificationMode as M,
        };
        use matrix_sdk::ruma::{
            push::{PushCondition, RoomMemberCountConditionData, RoomMemberCountIs},
            uint,
        };
        let settings = self.push_settings().await;
        let id = off_rule(direct);
        let known = settings
            .ruleset()
            .await
            .get(RuleKind::Override, id)
            .map(|r| r.enabled());
        if level == AlertLevel::Off {
            match known {
                Some(true) => {}
                Some(false) => {
                    settings
                        .set_push_rule_enabled(RuleKind::Override, id, true)
                        .await?
                }
                None => {
                    let people = if direct {
                        RoomMemberCountIs::from(uint!(2))
                    } else {
                        RoomMemberCountIs::gt(uint!(2))
                    };
                    settings
                        .create_custom_conditional_push_rule(
                            id.to_owned(),
                            RuleKind::Override,
                            vec![],
                            vec![PushCondition::RoomMemberCount(
                                RoomMemberCountConditionData::new(people),
                            )],
                        )
                        .await?
                }
            }
            return Ok(alert_rules(&settings).await);
        }
        let mode = if level == AlertLevel::All {
            M::AllMessages
        } else {
            M::MentionsAndKeywordsOnly
        };
        let one = if direct { O::Yes } else { O::No };
        for encrypted in [E::Yes, E::No] {
            settings
                .set_default_room_notification_mode(encrypted, one, mode)
                .await?;
        }
        if known == Some(true) {
            settings
                .set_push_rule_enabled(RuleKind::Override, id, false)
                .await?;
        }
        Ok(alert_rules(&settings).await)
    }

    /// Adds a word that alerts like a mention, as a content push rule
    /// other clients list too.
    pub async fn add_alert_keyword(&self, word: &str) -> Result<AlertRules> {
        let word = word.trim();
        ensure!(!word.is_empty(), "empty keyword");
        // `*` and `?` match anything in a rule's pattern and cannot be
        // escaped: a lone `*` would alert for every message. The word is
        // also the rule's ID, which takes no slash and no leading dot.
        ensure!(
            word.chars().count() <= ALERT_KEYWORD
                && !word.starts_with('.')
                && !word.contains(|c: char| c.is_control() || "*?/\\".contains(c)),
            "not a keyword"
        );
        let settings = self.push_settings().await;
        // The SDK's own error can name the rule, which is the word.
        settings
            .add_keyword(word.to_owned())
            .await
            .map_err(|_| anyhow::anyhow!("keyword not added"))?;
        Ok(alert_rules(&settings).await)
    }

    pub async fn remove_alert_keyword(&self, word: &str) -> Result<AlertRules> {
        let settings = self.push_settings().await;
        settings
            .remove_keyword(word)
            .await
            .map_err(|_| anyhow::anyhow!("keyword not removed"))?;
        Ok(alert_rules(&settings).await)
    }

    /// Whether the room only alerts for mentions and keywords: a room push
    /// rule of this account that does not notify.
    pub async fn mentions_only(&self, room_id: &str) -> Result<bool> {
        use matrix_sdk::notification_settings::RoomNotificationMode as M;
        let room = self.room(room_id)?;
        let settings = self.push_settings().await;
        Ok(settings
            .get_user_defined_room_notification_mode(room.room_id())
            .await
            == Some(M::MentionsAndKeywordsOnly))
    }

    /// Turns mentions-only on for the room, or puts it back on the
    /// account's default. A muted room is left muted when turning it off.
    pub async fn set_mentions_only(&self, room_id: &str, on: bool) -> Result<()> {
        use matrix_sdk::notification_settings::RoomNotificationMode as M;
        let room = self.room(room_id)?;
        if on {
            self.set_room_rule(&room, Some(M::MentionsAndKeywordsOnly))
                .await?;
        } else if self.mentions_only(room_id).await? {
            self.set_room_rule(&room, None).await?;
        }
        room.user_defined_notification_mode().await;
        Ok(())
    }

    /// Marks the room unread (`m.marked_unread`), as other clients do.
    pub async fn mark_unread(&self, room_id: &str) -> Result<()> {
        self.room(room_id)?.set_unread_flag(true).await.sdk()?;
        Ok(())
    }

    /// Sends a photo, video, audio clip or file through the SDK queue (local echo,
    /// upload, encryption, retry). `width`/`height` describe an image or
    /// video; `thumbnail` is its small preview (a video's poster frame).
    /// `waveform` is a recording's loudness over time, each level from 0 to 1.
    pub async fn send_media(
        &self,
        room_id: &str,
        bytes: Vec<u8>,
        filename: &str,
        mimetype: &str,
        caption: Option<String>,
        width: Option<u32>,
        height: Option<u32>,
        duration_ms: Option<u64>,
        waveform: Option<Vec<f32>>,
        thumbnail: Option<MediaThumbnail>,
    ) -> Result<()> {
        use matrix_sdk::attachment::{AttachmentInfo, BaseFileInfo, BaseImageInfo, BaseVideoInfo};
        let mime: mime::Mime = mimetype.parse().context("mimetype")?;
        let size = Some(matrix_sdk::ruma::UInt::try_from(bytes.len() as u64)?);
        let info = if mime.type_() == "image" {
            AttachmentInfo::Image(BaseImageInfo {
                width: width.map(Into::into),
                height: height.map(Into::into),
                size,
                ..Default::default()
            })
        } else if mime.type_() == "video" {
            // info.duration, width and height let every client show the
            // length and reserve the frame before it downloads.
            AttachmentInfo::Video(BaseVideoInfo {
                duration: duration_ms.map(std::time::Duration::from_millis),
                width: width.map(Into::into),
                height: height.map(Into::into),
                size,
                ..Default::default()
            })
        } else if mime.type_() == mime::AUDIO {
            audio_metadata(size, duration_ms, waveform)
        } else {
            AttachmentInfo::File(BaseFileInfo { size })
        };
        use matrix_sdk::ruma::events::room::message::TextMessageEventContent;
        // A caption is formatted only where the network carries it (#402).
        let formatting = self.formatting(room_id).await;
        let config = AttachmentConfig {
            info: Some(info),
            caption: caption.filter(|c| !c.trim().is_empty()).map(|c| {
                if formatting {
                    TextMessageEventContent::markdown(c)
                } else {
                    TextMessageEventContent::plain(c)
                }
            }),
            thumbnail: attachment_thumbnail(&mime, thumbnail),
            ..Default::default()
        };
        self.timeline(room_id)
            .await?
            .send_attachment(
                AttachmentSource::Data {
                    bytes,
                    filename: filename.to_owned(),
                },
                mime,
                config,
            )
            .use_send_queue()
            .await
            .sdk()?;
        Ok(())
    }

    /// Account data holding the "Delete for me" list, synced to every
    /// device of this account and never sent to the room.
    pub(crate) const HIDDEN: &'static str = "dev.petalnet.loom.hidden_events";

    pub(crate) async fn load_hidden(&self) {
        use matrix_sdk::ruma::events::GlobalAccountDataEventType as T;
        let Ok(Some(raw)) = self
            .client()
            .account()
            .account_data_raw(T::from(Self::HIDDEN))
            .await
        else {
            return;
        };
        if let Ok(v) = raw.deserialize_as::<serde_json::Value>() {
            Self::merge_hidden(&self.hidden, &v);
        }
    }

    pub(crate) fn merge_hidden(
        hidden: &tokio::sync::watch::Sender<std::collections::HashSet<String>>,
        content: &serde_json::Value,
    ) {
        if let Some(ids) = content["events"].as_array() {
            hidden.send_if_modified(|seen| {
                let before = seen.len();
                seen.extend(ids.iter().filter_map(|i| i.as_str().map(ToOwned::to_owned)));
                seen.len() != before
            });
        }
    }

    /// Hides another person's message on this account only (no redaction).
    pub async fn hide_for_me(&self, room_id: &str, item_id: &str) -> Result<()> {
        let tl = self.timeline(room_id).await?;
        let items = tl.items().await;
        let id = items
            .iter()
            .find(|i| i.unique_id().0 == item_id)
            .and_then(|i| i.as_event())
            .and_then(|e| e.event_id().map(ToString::to_string))
            .context("item has no remote event ID")?;
        self.hide_event(id).await
    }

    /// Adds an event ID to the account's "Delete for me" list.
    pub(crate) async fn hide_event(&self, id: String) -> Result<()> {
        use matrix_sdk::ruma::{events::GlobalAccountDataEventType as T, serde::Raw};
        self.load_hidden().await;
        let mut all: Vec<String> = self.hidden.borrow().iter().cloned().collect();
        all.push(id.clone());
        let content = Raw::from_json(serde_json::value::to_raw_value(
            &serde_json::json!({ "events": all }),
        )?);
        self.client()
            .account()
            .set_account_data_raw(T::from(Self::HIDDEN), content)
            .await
            .sdk()?;
        self.hidden.send_if_modified(|h| h.insert(id));
        Ok(())
    }

    /// Account data holding contacts combined or split by hand (#111), as
    /// JSON `{"links": [[room IDs]], "apart": [room IDs]}`.
    const PEOPLE: &'static str = "dev.petalnet.loom.people";

    /// The account's manual contact links as JSON, or `{}` when none are set.
    pub async fn people_links(&self) -> Result<String> {
        use matrix_sdk::ruma::events::GlobalAccountDataEventType as T;
        let raw = self
            .client()
            .account()
            .account_data_raw(T::from(Self::PEOPLE))
            .await
            .sdk()?;
        Ok(raw.map_or_else(|| "{}".to_owned(), |r| r.json().get().to_owned()))
    }

    /// Replaces the account's manual contact links with `json`.
    pub async fn set_people_links(&self, json: &str) -> Result<()> {
        use matrix_sdk::ruma::{events::GlobalAccountDataEventType as T, serde::Raw};
        let value: serde_json::Value = serde_json::from_str(json)?;
        ensure!(value.is_object(), "people links must be a JSON object");
        let content = Raw::from_json(serde_json::value::to_raw_value(&value)?);
        self.client()
            .account()
            .set_account_data_raw(T::from(Self::PEOPLE), content)
            .await
            .sdk()?;
        Ok(())
    }

    /// Registers (or with `pushkey` None, removes) this device's HTTP pusher.
    /// With UnifiedPush the pushkey is the distributor's endpoint URL and the
    /// gateway is the distributor's Matrix gateway (`…/_matrix/push/v1/notify`).
    pub async fn set_pusher(
        &self,
        app_id: &str,
        pushkey: &str,
        gateway: Option<&str>,
        device_name: &str,
    ) -> Result<()> {
        use matrix_sdk::ruma::{
            api::client::push::{PusherIds, PusherInit, PusherKind},
            push::{HttpPusherData, PushFormat},
        };
        let ids = PusherIds::new(pushkey.to_owned(), app_id.to_owned());
        let Some(gateway) = gateway else {
            return Ok(self.client().pusher().delete(ids).await.sdk()?);
        };
        // UnifiedPush gateway discovery: the distributor's own Matrix gateway
        // answers GET with {"unifiedpush":{"gateway":"matrix"}}; otherwise
        // use the public one.
        let ok = async {
            let v: serde_json::Value = crate::http()
                .ok()?
                .get(gateway)
                .send()
                .await
                .ok()?
                .json()
                .await
                .ok()?;
            (v["unifiedpush"]["gateway"] == "matrix").then_some(())
        };
        let gateway = if ok.await.is_some() {
            gateway
        } else {
            tracing::warn!("{gateway} is not a Matrix push gateway; using the public one");
            "https://matrix.gateway.unifiedpush.org/_matrix/push/v1/notify"
        };
        let mut data = HttpPusherData::new(gateway.to_owned());
        data.format = Some(PushFormat::EventIdOnly);
        let pusher = PusherInit {
            ids,
            kind: PusherKind::Http(data),
            app_display_name: "Loom".to_owned(),
            device_display_name: device_name.to_owned(),
            profile_tag: None,
            lang: "en".to_owned(),
        };
        Ok(self
            .client()
            .pusher()
            .set(pusher.into(), false)
            .await
            .sdk()?)
    }

    /// Downloads (and decrypts) media from a `MediaInfo.source`. With a size
    /// and an unencrypted source, asks the server for a thumbnail instead: a
    /// square is cropped to fill it, any other box holds the whole image.
    pub async fn media_bytes(
        &self,
        source: &str,
        thumbnail: Option<(u32, u32)>,
    ) -> Result<Vec<u8>> {
        use matrix_sdk::media::{MediaFormat, MediaRequestParameters, MediaThumbnailSettings};
        use matrix_sdk::ruma::api::client::media::get_content_thumbnail::v3::Method;
        use matrix_sdk::ruma::events::room::MediaSource;
        let source: MediaSource = serde_json::from_str(source).context("media source")?;
        let format = match (&source, thumbnail) {
            (MediaSource::Plain(_), Some((w, h))) => {
                // Square avatars fill their circle at the size asked; photos
                // in a chat keep their shape.
                let method = if w == h { Method::Crop } else { Method::Scale };
                MediaFormat::Thumbnail(MediaThumbnailSettings::with_method(
                    method,
                    w.into(),
                    h.into(),
                ))
            }
            _ => MediaFormat::File,
        };
        Ok(self
            .client()
            .media()
            .get_media_content(&MediaRequestParameters { source, format }, true)
            .await
            .sdk()?)
    }

    /// Fetches and decrypts a pushed event for a notification. With no sync
    /// loop running (app closed), first syncs once so room keys arrive.
    pub async fn notification(&self, room_id: &str, event_id: &str) -> Result<PushResult> {
        self.catch_up().await?;
        let event = EventId::parse(event_id)?;
        let room = self.room(RoomId::parse(room_id)?.as_str())?;
        // An invite nobody has answered waits in the inbox (#242). Its name,
        // its people and their photos are the inviter's to choose, so it
        // never posts a notification that could pass for somebody else's.
        if room.state() == matrix_sdk::RoomState::Invited {
            return Ok(PushResult::Filtered);
        }
        // A queued push may arrive after the user muted this room.
        if room.user_defined_notification_mode().await
            == Some(matrix_sdk::notification_settings::RoomNotificationMode::Mute)
        {
            return Ok(PushResult::Filtered);
        }
        let ev = match room.event(&event, None).await {
            Ok(ev) => ev,
            Err(e) => {
                tracing::warn!("push event {event_id}: {e}");
                return Ok(PushResult::NotFound);
            }
        };
        let Ok(parsed) = ev.raw().deserialize() else {
            return Ok(PushResult::NotFound);
        };
        if Some(parsed.sender()) == self.client().user_id() {
            return Ok(PushResult::Filtered);
        }
        // The server may push what an ignored person sent, or have queued
        // it before they were ignored (#252).
        self.show_ignored().await;
        if self.ignored.borrow().contains(parsed.sender().as_str()) {
            return Ok(PushResult::Filtered);
        }
        Ok(push_result(&room, &parsed).await)
    }

    /// While the app is open (web, #95): each event synced from now on that
    /// the account's push rules say should notify, so mutes and mention
    /// rules apply, except this account's own, with the room and event IDs.
    /// Call once per session.
    pub async fn subscribe_notifications(
        &self,
        on: impl Fn(String, String, PushResult)
        + matrix_sdk_common::SendOutsideWasm
        + matrix_sdk_common::SyncOutsideWasm
        + 'static,
    ) {
        self.subscribe_notifications_until(move |room, event, notice| {
            on(room, event, notice);
            true
        })
        .await
    }

    /// The foreground app and background worker share one SDK handler,
    /// but their Dart listeners have independent lifetimes and delivery rules.
    pub async fn subscribe_notifications_until(
        &self,
        on: impl Fn(String, String, PushResult) -> bool
        + matrix_sdk_common::SendOutsideWasm
        + matrix_sdk_common::SyncOutsideWasm
        + 'static,
    ) {
        let mut notices = self.notices.subscribe();
        self.notice_handler
            .get_or_init(|| self.install_notice_handler())
            .await;
        self.spawn(async move {
            use tokio::sync::broadcast::error::RecvError;
            loop {
                match notices.recv().await {
                    Ok((room, event, notice)) => {
                        if !on(room, event, notice) {
                            break;
                        }
                    }
                    Err(RecvError::Lagged(n)) => tracing::warn!(n, "slow notice listener"),
                    Err(RecvError::Closed) => break,
                }
            }
        });
    }

    async fn install_notice_handler(&self) {
        let since = u64::from(matrix_sdk::ruma::MilliSecondsSinceUnixEpoch::now().0);
        let on = self.notices.clone();
        self.show_ignored().await;
        let ignored = self.ignored.clone();
        self.client()
            .register_notification_handler(move |n, room, client| {
                let on = on.clone();
                let ignored = ignored.clone();
                async move {
                    use matrix_sdk::deserialized_responses::RawAnySyncOrStrippedTimelineEvent as E;
                    // Invites arrive stripped; only timeline messages notify here.
                    let E::Sync(raw) = n.event else { return };
                    let Ok(parsed) = raw.deserialize() else {
                        return;
                    };
                    // The first sync after opening brings back what arrived
                    // while the app was closed; that is not new.
                    if on.receiver_count() == 0
                        || Some(parsed.sender()) == client.user_id()
                        || ignored.borrow().contains(parsed.sender().as_str())
                        || u64::from(parsed.origin_server_ts().0) < since
                    {
                        return;
                    }
                    if let r @ PushResult::Message { .. } = push_result(&room, &parsed).await {
                        let _ =
                            on.send((room.room_id().to_string(), parsed.event_id().to_string(), r));
                    }
                }
            })
            .await;
    }
}

/// A notification's text, sender and media for a fetched or synced event.
pub(crate) async fn push_result(
    room: &matrix_sdk::Room,
    parsed: &matrix_sdk::ruma::events::AnySyncTimelineEvent,
) -> PushResult {
    use matrix_sdk::ruma::events::room::message::MessageType;
    use matrix_sdk::ruma::events::{AnySyncMessageLikeEvent as M, AnySyncTimelineEvent as T};
    let mut image = None;
    let body = match parsed {
        T::MessageLike(M::RoomMessage(m)) => match m.as_original() {
            None => return PushResult::Redacted,
            Some(m) => Some(match &m.content.msgtype {
                MessageType::Image(i) => {
                    let source = i
                        .info
                        .as_ref()
                        .and_then(|i| i.thumbnail_source.as_ref())
                        .unwrap_or(&i.source);
                    image = serde_json::to_string(source).ok();
                    i.caption().unwrap_or("Photo").to_owned()
                }
                MessageType::Video(v) => v.caption().unwrap_or("Video").to_owned(),
                MessageType::Audio(a) => a.caption().unwrap_or("Voice message").to_owned(),
                MessageType::Location(_) => "Location".to_owned(),
                // Its own body is a fallback that says this app can't verify.
                MessageType::VerificationRequest(_) => "Verification request".to_owned(),
                // As the inbox previews it: without markup or Markdown links.
                other
                    if let Some(text) = crate::html_body(other).map(|h| crate::html_text(&h))
                        && !text.is_empty() =>
                {
                    text
                }
                other
                    if matches!(
                        m.content.relates_to,
                        Some(matrix_sdk::ruma::events::room::message::Relation::Reply { .. })
                    ) =>
                {
                    crate::strip_reply_fallback(other.body()).to_owned()
                }
                other => other.body().to_owned(),
            }),
        },
        T::MessageLike(M::RoomEncrypted(_)) => None,
        T::MessageLike(M::Sticker(_)) => Some("Sticker".to_owned()),
        // A new poll notifies with its question; votes and edits do not.
        T::MessageLike(M::UnstablePollStart(p)) => match p.as_original().map(|p| &p.content) {
            Some(
                matrix_sdk::ruma::events::poll::unstable_start::UnstablePollStartEventContent::New(
                    p,
                ),
            ) => Some(crate::poll_preview(&p.poll_start.question.text)),
            _ => return PushResult::Filtered,
        },
        T::MessageLike(M::Reaction(r)) => r
            .as_original()
            .map(|r| format!("Reacted {}", r.content.relates_to.key)),
        _ => return PushResult::Filtered,
    };
    let (sender, sender_avatar) = match room.get_member_no_sync(parsed.sender()).await {
        Ok(Some(m)) => (
            m.name().to_owned(),
            m.avatar_url().and_then(crate::avatar_source),
        ),
        _ => (parsed.sender().to_string(), None),
    };
    let accounts = crate::bridge_accounts(&room.client()).await;
    let identity = crate::identity(room, &accounts, &crate::Roster::default()).await;
    PushResult::Message {
        room: identity.name,
        sender,
        sender_id: parsed.sender().to_string(),
        sender_avatar,
        room_avatar: identity.avatar.as_deref().and_then(crate::avatar_source),
        body,
        image,
        is_direct: identity.is_direct,
        ts: parsed.origin_server_ts().0.into(),
    }
}

impl LoomClient {
    /// Asks all of this account's other devices to verify this one (the
    /// own identity's request goes to every device; the first to accept
    /// wins). Returns the flow ID.
    pub async fn request_self_verification(&self) -> Result<String> {
        let me = self.client.user_id().context("not logged in")?;
        let identity = self
            .client
            .encryption()
            .get_user_identity(me)
            .await?
            .context("no cross-signing identity")?;
        let req = identity
            .request_verification_with_methods(vec![VerificationMethod::SasV1])
            .await
            .sdk()?;
        self.follow_verification(&req);
        Ok(req.flow_id().to_owned())
    }

    /// A request from another of this account's devices, or from someone
    /// else in the chat with them, still waiting for an answer here.
    pub async fn incoming_verification(&self) -> Option<String> {
        let flow = self.incoming_verification.lock().unwrap().clone()?;
        let req = self.verification_request(&flow).await.ok()?;
        matches!(req.state(), VerificationRequestState::Requested { .. }).then_some(flow)
    }

    /// Initiate SAS with one of our other devices, never auto-confirm it.
    pub async fn request_sas(&self, device_id: &str) -> Result<String> {
        let me = self.client.user_id().context("not logged in")?;
        let dev = self
            .client
            .encryption()
            .get_device(me, device_id.into())
            .await?
            .context("unknown device")?;
        let req = dev
            .request_verification_with_methods(vec![VerificationMethod::SasV1])
            .await
            .sdk()?;
        self.follow_verification(&req);
        Ok(req.flow_id().to_owned())
    }

    /// Whether someone else's identity is verified, and whether this device
    /// can verify it: they have cross-signing keys, and this device holds
    /// the key that signs other people (#257).
    pub async fn user_trust(&self, user_id: &str) -> Result<UserTrust> {
        let user = <&matrix_sdk::ruma::UserId>::try_from(user_id)?;
        let enc = self.client.encryption();
        let identity = match enc.get_user_identity(user).await {
            Ok(Some(i)) => Some(i),
            // Not tracked yet (no encrypted chat synced with them).
            _ => enc.request_user_identity(user).await.ok().flatten(),
        };
        let signs = crate::signs_people(&self.client).await;
        Ok(UserTrust {
            verified: identity.as_ref().is_some_and(|i| i.is_verified()),
            can_verify: identity.is_some() && signs && self.client.user_id() != Some(user),
        })
    }

    /// Asks someone else to compare emoji, in the direct chat with them.
    /// Returns the flow ID.
    pub async fn request_user_verification(&self, user_id: &str) -> Result<String> {
        let user = <&matrix_sdk::ruma::UserId>::try_from(user_id)?;
        ensure!(self.client.user_id() != Some(user), "that is this account");
        let enc = self.client.encryption();
        let identity = match enc.get_user_identity(user).await? {
            Some(i) => i,
            None => enc
                .request_user_identity(user)
                .await
                .sdk()?
                .context("no cross-signing identity")?,
        };
        let req = identity
            .request_verification_with_methods(vec![VerificationMethod::SasV1])
            .await
            .sdk()?;
        let flow = req.flow_id().to_owned();
        self.verification_peers
            .lock()
            .unwrap()
            .insert(flow.clone(), user.to_owned());
        self.follow_verification(&req);
        Ok(flow)
    }

    /// The other person in a verification and their name; None when the
    /// flow is between this account's own devices. Anyone can take any
    /// display name, and the same localpart on another server, so the name
    /// is only ever shown beside the whole user ID, and is that ID for
    /// someone who has set none.
    pub async fn verification_peer(&self, flow_id: &str) -> Option<(String, String)> {
        let user = self
            .verification_peers
            .lock()
            .unwrap()
            .get(flow_id)
            .cloned()?;
        let member = match self.client.get_dm_room(&user) {
            Some(room) => room.get_member_no_sync(&user).await.ok().flatten(),
            None => None,
        };
        let name = member
            .as_ref()
            .and_then(|m| m.display_name())
            .map(str::trim)
            .filter(|n| !n.is_empty())
            .map_or_else(|| user.to_string(), str::to_owned);
        Some((user.to_string(), name))
    }

    /// Follows a flow to its end and keeps how it ended. Every flow this
    /// device learns of passes through here.
    fn follow_verification(&self, req: &VerificationRequest) {
        let flow = req.flow_id().to_owned();
        {
            let mut ends = self.verification_ends.lock().unwrap();
            if ends.contains_key(&flow) {
                return;
            }
            ends.insert(flow.clone(), None);
        }
        let peer = self.verification_peer_id(&flow);
        let (req, ends) = (req.clone(), self.verification_ends.clone());
        self.spawn(async move {
            if let Some(compared) = flow_end(&req, peer.as_deref()).await {
                note_end(&ends, &flow, compared);
            }
        });
    }

    fn verification_peer_id(&self, flow_id: &str) -> Option<matrix_sdk::ruma::OwnedUserId> {
        self.verification_peers
            .lock()
            .unwrap()
            .get(flow_id)
            .cloned()
    }

    /// The emoji compare of a flow, while the SDK still has it.
    async fn flow_sas(&self, flow_id: &str) -> Option<SasVerification> {
        let peer = self.verification_peer_id(flow_id);
        let user = peer.as_deref().or(self.client.user_id())?;
        let enc = self.client.encryption();
        enc.get_verification(user, flow_id).await?.sas()
    }

    /// Keeps the end `state` and `sas` show, if they show one.
    fn observe(
        &self,
        flow_id: &str,
        state: Option<&VerificationRequestState>,
        sas: Option<&SasVerification>,
    ) {
        let peer = self.verification_peer_id(flow_id);
        let end = match (state, sas) {
            (Some(VerificationRequestState::Cancelled(_)), _) => Some(false),
            (_, Some(sas)) => compared(sas, peer.as_deref()),
            _ => None,
        };
        if let Some(end) = end {
            note_end(&self.verification_ends, flow_id, end);
        }
    }

    /// Whether the trust a flow is for is there now: the other person's
    /// identity is verified, or this device is signed by its account. Asks
    /// the server once when the store does not say so yet, since the
    /// signature a compare makes comes back from there.
    async fn flow_trusted(&self, flow_id: &str) -> bool {
        let enc = self.client.encryption();
        let peer = self.verification_peer_id(flow_id);
        for ask in [false, true] {
            let user = peer.as_deref().or(self.client.user_id());
            if ask && let Some(user) = user {
                let _ = enc.request_user_identity(user).await;
            }
            let trusted = match &peer {
                Some(user) => enc
                    .get_user_identity(user)
                    .await
                    .ok()
                    .flatten()
                    .is_some_and(|i| i.is_verified()),
                None => enc
                    .get_own_device()
                    .await
                    .ok()
                    .flatten()
                    .is_some_and(|d| d.is_cross_signed_by_owner()),
            };
            if trusted {
                return true;
            }
        }
        false
    }

    /// How a flow that has ended reads; None while it runs. "done" takes
    /// both a compare this device saw succeed and the trust it was for:
    /// trust alone may be older than the flow, and a compare alone may have
    /// verified a device and not the person.
    async fn flow_outcome(&self, flow_id: &str) -> Option<&'static str> {
        let end = *self.verification_ends.lock().unwrap().get(flow_id)?;
        Some(match end? {
            FlowEnd::Failed => "cancelled",
            FlowEnd::Compared(_) if self.flow_trusted(flow_id).await => "done",
            FlowEnd::Compared(at) if at.elapsed() < TRUST_WAIT => "confirming",
            FlowEnd::Compared(_) => {
                let mut ends = self.verification_ends.lock().unwrap();
                ends.insert(flow_id.to_owned(), Some(FlowEnd::Failed));
                "cancelled"
            }
        })
    }

    async fn verification_request(&self, flow_id: &str) -> Result<VerificationRequest> {
        let peer = self.verification_peer_id(flow_id);
        let user = match &peer {
            Some(user) => user,
            None => self.client.user_id().context("not logged in")?,
        };
        let req = self
            .client
            .encryption()
            .get_verification_request(user, flow_id)
            .await
            .context("unknown verification flow")?;
        self.follow_verification(&req);
        Ok(req)
    }

    /// Where a flow is: "requested", "incoming", "ready", "sas" (with the
    /// numbers and emoji to compare), "confirming" (compared; the trust is
    /// not in yet), "done" or "cancelled".
    pub async fn sas_state(
        &self,
        flow_id: &str,
    ) -> Result<(&'static str, Option<(u16, u16, u16)>, Vec<(String, String)>)> {
        use VerificationRequestState::*;
        // The SDK forgets a request on the sync after it ends, and the
        // other side's "done" ends a request whatever became of the
        // compare. So the request never says a flow succeeded: the compare
        // this device followed does, and a flow that ended unseen is one
        // that verified nobody.
        let req = self.verification_request(flow_id).await.ok();
        let state = req.as_ref().map(|r| r.state());
        let sas = match &state {
            Some(Transitioned { verification }) => verification.clone().sas(),
            _ => self.flow_sas(flow_id).await,
        };
        self.observe(flow_id, state.as_ref(), sas.as_ref());
        if let Some(outcome) = self.flow_outcome(flow_id).await {
            return Ok((outcome, None, vec![]));
        }
        Ok(match state {
            Some(Created { .. }) => ("requested", None, vec![]),
            Some(Requested { .. }) => ("incoming", None, vec![]),
            Some(Ready { .. }) => ("ready", None, vec![]),
            Some(Transitioned { .. }) => {
                let sas = sas.context("not a SAS flow")?;
                let emoji = sas
                    .emoji()
                    .map(|e| {
                        e.iter()
                            .map(|e| (e.symbol.to_owned(), e.description.to_owned()))
                            .collect()
                    })
                    .unwrap_or_default();
                ("sas", sas.decimals(), emoji)
            }
            // They say done and this side's compare has not ended: it
            // either ends in a moment or the flow is forgotten unfinished.
            Some(Done) if sas.is_some() => ("confirming", None, vec![]),
            _ => ("cancelled", None, vec![]),
        })
    }

    pub async fn advance_sas(&self, flow_id: &str, action: SasAction) -> Result<()> {
        let req = self.verification_request(flow_id).await?;
        match action {
            SasAction::AcceptRequest => req
                .accept_with_methods(vec![VerificationMethod::SasV1])
                .await
                .sdk()?,
            SasAction::Start => {
                req.start_sas()
                    .await
                    .sdk()?
                    .context("request is not ready")?;
            }
            SasAction::Cancel => req.cancel().await.sdk()?,
            SasAction::AcceptSas | SasAction::ConfirmMatch => {
                let VerificationRequestState::Transitioned { verification } = req.state() else {
                    anyhow::bail!("no SAS exchange")
                };
                let sas = verification.sas().context("not a SAS flow")?;
                if matches!(action, SasAction::ConfirmMatch) {
                    ensure!(sas.decimals().is_some(), "no comparison available");
                    sas.confirm().await.sdk()?;
                    self.notify_contacts_changed();
                } else {
                    sas.accept().await.sdk()?;
                }
            }
        }
        let sas = self.flow_sas(flow_id).await;
        self.observe(flow_id, Some(&req.state()), sas.as_ref());
        Ok(())
    }
}

/// How a flow this device followed ended.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum FlowEnd {
    /// Cancelled, timed out, or it verified nobody.
    Failed,
    /// The emoji compare succeeded, at this time. Not yet "done": the trust
    /// it was for has to be there too.
    Compared(web_time::Instant),
}

/// How long after a compare its trust may take to show (a signature
/// upload and a key query) before the flow counts as failed.
const TRUST_WAIT: std::time::Duration = std::time::Duration::from_secs(30);

/// Keeps how a flow ended; the first end stands.
fn note_end(
    ends: &std::sync::Mutex<std::collections::HashMap<String, Option<FlowEnd>>>,
    flow_id: &str,
    compared: bool,
) {
    let end = if compared {
        FlowEnd::Compared(web_time::Instant::now())
    } else {
        FlowEnd::Failed
    };
    let mut ends = ends.lock().unwrap();
    ends.entry(flow_id.to_owned())
        .or_default()
        .get_or_insert(end);
}

/// Whether an emoji compare has ended, and if it verified who the flow is
/// for: with `peer`, that person's identity, not just the device they held.
fn compared(sas: &SasVerification, peer: Option<&matrix_sdk::ruma::UserId>) -> Option<bool> {
    match sas.state() {
        SasState::Done {
            verified_identities,
            ..
        } => Some(peer.is_none_or(|p| verified_identities.iter().any(|i| i.user_id() == p))),
        SasState::Cancelled(_) => Some(false),
        _ => None,
    }
}

/// Waits for a flow to end: true when its compare succeeded. None when the
/// SDK drops the flow without ending it.
async fn flow_end(
    req: &VerificationRequest,
    peer: Option<&matrix_sdk::ruma::UserId>,
) -> Option<bool> {
    use VerificationRequestState::*;
    use futures_util::StreamExt;
    let changes = req.changes();
    futures_util::pin_mut!(changes);
    let mut state = req.state();
    let sas = loop {
        match &state {
            Transitioned { verification } => {
                if let Some(sas) = verification.clone().sas() {
                    break sas;
                }
            }
            // Ended with no compare: whatever the request says, nothing
            // was verified.
            Done | Cancelled(_) => return Some(false),
            _ => {}
        }
        state = changes.next().await?;
    };
    // From here only the compare says how it went. The request turns Done
    // on the other side's word alone.
    let steps = sas.changes();
    futures_util::pin_mut!(steps);
    loop {
        if let Some(end) = compared(&sas, peer) {
            return Some(end);
        }
        if req.is_cancelled() {
            return Some(false);
        }
        tokio::select! {
            step = steps.next() => {
                step?;
            }
            next = changes.next() => {
                next?;
            }
        }
    }
}

/// Trust in someone else's identity, from `user_trust`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct UserTrust {
    pub verified: bool,
    pub can_verify: bool,
}

pub enum SasAction {
    AcceptRequest,
    Start,
    AcceptSas,
    ConfirmMatch,
    Cancel,
}

/// Beeper's `com.beeper.hs.order` of the room's newest event, which Beeper
/// compares with the archive's `at_order` to bring a chat back on activity.
async fn latest_order(room: &matrix_sdk::Room) -> Result<u64> {
    let mut opts = matrix_sdk::room::MessagesOptions::backward();
    opts.limit = 1u32.into();
    let page = room.messages(opts).await.sdk()?;
    let order = page.chunk.first().and_then(|e| {
        let v: serde_json::Value = serde_json::from_str(e.raw().json().get()).ok()?;
        v["unsigned"]["com.beeper.hs.order"].as_u64()
    });
    Ok(order.unwrap_or(1).max(1))
}

/// A small preview sent with a photo or video (`info.thumbnail_url`, or
/// `info.thumbnail_file` in an encrypted room), so other clients show a
/// poster without downloading the whole file.
#[derive(Clone, Debug)]
pub struct MediaThumbnail {
    pub bytes: Vec<u8>,
    pub mimetype: String,
    pub width: u32,
    pub height: u32,
}

/// Only photos and videos carry a preview, and only a usable one is sent:
/// a bad preview must never stop the attachment itself.
fn attachment_thumbnail(
    mime: &mime::Mime,
    thumbnail: Option<MediaThumbnail>,
) -> Option<matrix_sdk::attachment::Thumbnail> {
    let t = thumbnail?;
    if !matches!(mime.type_(), mime::IMAGE | mime::VIDEO)
        || t.bytes.is_empty()
        || t.width == 0
        || t.height == 0
    {
        return None;
    }
    let content_type = t
        .mimetype
        .parse::<mime::Mime>()
        .ok()
        .filter(|m| m.type_() == mime::IMAGE)?;
    Some(matrix_sdk::attachment::Thumbnail {
        size: u32::try_from(t.bytes.len()).ok()?.into(),
        data: t.bytes,
        content_type,
        width: t.width.into(),
        height: t.height.into(),
    })
}

/// The composer supplies an audio duration only for recordings. Picking an
/// existing file, even one named voice.m4a, must not mark it as a voice note.
fn audio_metadata(
    size: Option<matrix_sdk::ruma::UInt>,
    duration_ms: Option<u64>,
    waveform: Option<Vec<f32>>,
) -> matrix_sdk::attachment::AttachmentInfo {
    use matrix_sdk::attachment::{AttachmentInfo, BaseAudioInfo};

    let duration = duration_ms
        .filter(|ms| *ms > 0)
        .map(std::time::Duration::from_millis);
    let info = BaseAudioInfo {
        size,
        duration,
        // Only a recording has a waveform: the one its recorder drew.
        waveform: duration.and(waveform).and_then(|w| sent_waveform(&w)),
    };
    if duration.is_some() {
        AttachmentInfo::Voice(info)
    } else {
        AttachmentInfo::Audio(info)
    }
}

/// The loudest level in each of at most 100 equal stretches, which is what
/// other clients expect of a voice message. None if there is nothing to draw.
fn sent_waveform(levels: &[f32]) -> Option<Vec<f32>> {
    let level = |v: &f32| {
        if v.is_finite() {
            v.clamp(0.0, 1.0)
        } else {
            0.0
        }
    };
    if !levels.iter().any(|v| level(v) > 0.0) {
        return None;
    }
    let bars = levels.len().min(100);
    Some(
        (0..bars)
            .map(|i| {
                levels[i * levels.len() / bars..(i + 1) * levels.len() / bars]
                    .iter()
                    .map(level)
                    .fold(0.0, f32::max)
            })
            .collect(),
    )
}

#[cfg(all(test, not(target_family = "wasm")))]
mod audio_metadata_tests {
    use matrix_sdk::{
        ruma::room_id, send_queue::LocalEchoContent, test_utils::mocks::MatrixMockServer,
    };

    use super::audio_metadata;
    use matrix_sdk::{attachment::AttachmentInfo, ruma::events::room::message::AudioInfo};

    // Check the event content the real SDK queue retains before upload.
    #[tokio::test]
    async fn audio_metadata_survives_the_send_queue() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        let room = server
            .sync_joined_room(&client, room_id!("!audio:loom.test"))
            .await;
        let queue = room.send_queue();
        queue.set_enabled(false);
        let loom = crate::LoomClient::new(client, std::env::temp_dir());
        for duration in [Some(1234), None] {
            let waveform = Some(vec![0.0, 0.5, 1.0]);
            loom.send_media(
                room.room_id().as_str(),
                vec![1, 2, 3],
                "voice.m4a",
                "audio/mp4",
                None,
                None,
                None,
                duration,
                waveform,
                None,
            )
            .await
            .unwrap();
        }
        let (echoes, _) = queue.subscribe().await.unwrap();
        assert_eq!(echoes.len(), 2);
        for (echo, voice) in echoes.iter().zip([true, false]) {
            let LocalEchoContent::Event {
                serialized_event, ..
            } = &echo.content
            else {
                panic!("missing audio event");
            };
            let content: serde_json::Value =
                serde_json::from_str(serialized_event.raw().0.json().get()).unwrap();
            assert_eq!(content["msgtype"], "m.audio");
            assert_eq!(content["info"]["size"], 3);
            assert_eq!(content["info"]["mimetype"], "audio/mp4");
            assert_eq!(content["org.matrix.msc3245.voice"].is_object(), voice);
            let audio = &content["org.matrix.msc1767.audio"];
            if voice {
                assert_eq!(content["info"]["duration"], 1234);
                assert_eq!(audio["duration"], 1234);
                assert_eq!(audio["waveform"], serde_json::json!([0, 512, 1024]));
            } else {
                assert!(content["info"]["duration"].is_null());
                assert!(audio.is_null());
            }
        }
    }

    #[test]
    fn recording_keeps_voice_type_and_serializes_duration_and_size() {
        let info = audio_metadata(Some(4000u32.into()), Some(1234), None);
        assert!(matches!(info, AttachmentInfo::Voice(_)));
        let serialized = serde_json::to_value(AudioInfo::from(info)).unwrap();
        assert_eq!(serialized["duration"], 1234);
        assert_eq!(serialized["size"], 4000);
    }

    #[test]
    fn ordinary_audio_does_not_claim_voice_or_zero_duration() {
        for duration in [None, Some(0)] {
            let info = audio_metadata(Some(512u32.into()), duration, Some(vec![0.5]));
            let AttachmentInfo::Audio(base) = &info else {
                panic!("not plain audio");
            };
            assert!(base.waveform.is_none());
            let audio = AudioInfo::from(info);
            assert_eq!(audio.size, Some(512u32.into()));
            assert!(audio.duration.is_none());
        }
    }

    #[test]
    fn sent_waveform_is_bounded_and_skips_silence() {
        use super::sent_waveform;
        assert_eq!(sent_waveform(&[]), None);
        assert_eq!(sent_waveform(&[0.0, f32::NAN, -1.0]), None);
        assert_eq!(
            sent_waveform(&[0.25, 2.0, f32::INFINITY]),
            Some(vec![0.25, 1.0, 0.0])
        );
        let long: Vec<f32> = (0..3000).map(|i| (i % 30) as f32 / 29.0).collect();
        let bars = sent_waveform(&long).unwrap();
        assert_eq!(bars.len(), 100);
        assert!(bars.iter().all(|b| *b == 1.0));
    }
}

/// What became of a request to mark a room read.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ReadMark {
    Sent,
    /// The room has no event to read up to.
    Nothing,
    /// The server could not be reached, or could not answer: worth sending
    /// again later.
    Unreachable,
}

fn read_mark(sent: Result<(), matrix_sdk::Error>) -> Result<ReadMark> {
    match sent {
        Ok(()) => Ok(ReadMark::Sent),
        Err(matrix_sdk::Error::Http(e))
            if e.as_client_api_error().is_none_or(|e| {
                e.status_code.is_server_error() || e.status_code.as_u16() == 429
            }) =>
        {
            Ok(ReadMark::Unreachable)
        }
        Err(e) => Err(e).sdk(),
    }
}

async fn send_read(
    tl: &Timeline,
    target: OwnedEventId,
    newest: Option<&OwnedEventId>,
    private: bool,
) -> Result<(), matrix_sdk::Error> {
    use matrix_sdk::room::Receipts;
    let marker = Receipts::new().fully_read_marker(target.clone());
    // The SDK's batch path suppresses receipts when the only events
    // loaded are ours. Its whole-room path has a specific fallback that
    // lets the server recompute badges in that case. Hidden events may
    // have no visible item, so use the same path if ownership is unknown.
    // It always reads the whole room, so not when newer events came in.
    let whole = newest == Some(&target)
        && tl
            .item_by_event_id(&target)
            .await
            .is_none_or(|e| e.is_own());
    if whole {
        let kind = if private {
            ReceiptType::ReadPrivate
        } else {
            ReceiptType::Read
        };
        tl.mark_as_read(kind).await?;
        return tl.send_multiple_receipts(marker).await;
    }
    tl.send_multiple_receipts(if private {
        marker.private_read_receipt(target)
    } else {
        marker.public_read_receipt(target)
    })
    .await
}

#[cfg(all(test, not(target_family = "wasm")))]
mod read_tests {
    use super::ReadMark;
    use matrix_sdk::test_utils::mocks::MatrixMockServer;
    use serde_json::json;
    use wiremock::{
        Mock, ResponseTemplate,
        matchers::{body_json, method, path_regex},
    };

    #[tokio::test]
    async fn room_list_wakes_on_a_marker_only_update() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        let loom = crate::LoomClient::new(client.clone(), std::env::temp_dir());
        server
            .sync_joined_room(&client, matrix_sdk::ruma::room_id!("!changed:loom.test"))
            .await;
        let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel();
        loom.subscribe_rooms(move |rooms| {
            let _ = tx.send(rooms[0].marked_unread);
        })
        .await
        .unwrap();
        assert_eq!(rx.recv().await, Some(false));
        server
            .mock_sync()
            .respond_with_code_and_json(
                200,
                json!({
                    "next_batch":"changed", "rooms":{"join":{
                        "!changed:loom.test":{"account_data":{"events":[{
                            "type":"m.marked_unread","content":{"unread":true}
                        }]}}
                    }}
                }),
            )
            .mount()
            .await;
        // Exercise the notable-update channel without Loom's periodic sync wake.
        client.sync_once(Default::default()).await.unwrap();
        tokio::time::timeout(std::time::Duration::from_secs(5), async {
            while let Some(marked) = rx.recv().await {
                if marked {
                    return;
                }
            }
            panic!("room list stopped");
        })
        .await
        .unwrap();
    }

    #[tokio::test]
    async fn mark_read_falls_back_to_own_event_and_batches_peer_receipts() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        let loom = crate::LoomClient::new(client.clone(), std::env::temp_dir());
        let me = client.user_id().unwrap().to_string();
        let room = |sender: &str, id: &str| {
            json!({"timeline":{"events":[{
                "type":"m.room.message", "sender":sender, "event_id":id,
                "origin_server_ts":100, "content":{"msgtype":"m.text","body":"hi"}
            }]}})
        };
        server
            .mock_sync()
            .respond_with_code_and_json(
                200,
                json!({
                    "next_batch":"s1", "rooms":{"join":{
                        "!mine:loom.test":room(&me,"$mine"),
                        "!peer:loom.test":room("@bob:loom.test","$peer"),
                        "!empty:loom.test":{},
                        "!flagged:loom.test":{"account_data":{"events":[{
                            "type":"m.marked_unread","content":{"unread":true}
                        }]}}
                    }}
                }),
            )
            .mount()
            .await;
        client.sync_once(Default::default()).await.unwrap();
        Mock::given(method("POST"))
            .and(path_regex(r"/receipt/m\.read\.private/.*mine$"))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({})))
            .expect(1)
            .mount(server.server())
            .await;
        for body in [
            json!({"m.fully_read":"$mine"}),
            json!({"m.fully_read":"$peer","m.read":"$peer"}),
        ] {
            Mock::given(method("POST"))
                .and(path_regex("/read_markers$"))
                .and(body_json(body))
                .respond_with(ResponseTemplate::new(200).set_body_json(json!({})))
                .expect(1)
                .mount(server.server())
                .await;
        }
        Mock::given(method("PUT"))
            .and(path_regex(r"/account_data/m\.marked_unread$"))
            .and(body_json(json!({"unread":false})))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({})))
            .expect(1)
            .mount(server.server())
            .await;
        for (room, private, mark) in [
            ("!empty:loom.test", false, ReadMark::Nothing),
            ("!flagged:loom.test", false, ReadMark::Sent),
            ("!mine:loom.test", true, ReadMark::Sent),
            ("!peer:loom.test", false, ReadMark::Sent),
        ] {
            let sent = loom.mark_read(room, private, None).await.unwrap();
            assert_eq!(sent, mark, "{room}");
        }
    }

    /// A read sent after a wait leaves what came in since unread (#462).
    #[tokio::test]
    async fn mark_read_stops_at_the_event_that_was_read() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        let loom = crate::LoomClient::new(client.clone(), std::env::temp_dir());
        let room = "!r:loom.test";
        let sync = |id: &str| {
            json!({"next_batch": id, "rooms": {"join": {room: {"timeline": {"events": [{
                "type": "m.room.message", "sender": "@bob:loom.test", "event_id": id,
                "origin_server_ts": 100, "content": {"msgtype": "m.text", "body": "hi"}
            }]}}}}})
        };
        for id in ["$read", "$since"] {
            let _sync = server
                .mock_sync()
                .respond_with_code_and_json(200, sync(id))
                .mount_as_scoped()
                .await;
            client.sync_once(Default::default()).await.unwrap();
            assert_eq!(loom.newest_event(room).await.unwrap().unwrap(), id);
        }
        for (status, body, times) in [
            (502, json!({}), 1),
            (403, json!({"errcode": "M_FORBIDDEN", "error": "no"}), 1),
            (200, json!({}), 1),
        ] {
            Mock::given(method("POST"))
                .and(path_regex("/read_markers$"))
                .and(body_json(
                    json!({"m.fully_read": "$read", "m.read.private": "$read"}),
                ))
                .respond_with(ResponseTemplate::new(status).set_body_json(body))
                .up_to_n_times(times)
                .expect(times)
                .mount(server.server())
                .await;
        }
        let read = || loom.mark_read(room, true, Some("$read"));
        assert_eq!(read().await.unwrap(), ReadMark::Unreachable);
        assert!(read().await.is_err());
        assert_eq!(read().await.unwrap(), ReadMark::Sent);
    }

    /// #250: the marker a chat asks for is where this device just put it,
    /// before the server says so; and reading a chat with nothing new in it
    /// leaves the marker to the server, so what arrives later is new.
    #[tokio::test]
    async fn fully_read_follows_a_mark_read_and_then_the_server() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        let loom = crate::LoomClient::new(client.clone(), std::env::temp_dir());
        let room = "!pottery:loom.test";
        let message = |id: &str, ts: u64| {
            json!({"type":"m.room.message", "sender":"@noor:loom.test", "event_id":id,
                "origin_server_ts":ts, "content":{"msgtype":"m.text","body":"hi"}})
        };
        let marker =
            |id: &str| json!({"events":[{"type":"m.fully_read","content":{"event_id":id}}]});
        let sync = async |batch: &str, body: serde_json::Value| {
            let mock = server
                .mock_sync()
                .respond_with_code_and_json(
                    200,
                    json!({"next_batch":batch, "rooms":{"join":{room:body}}}),
                )
                .mount_as_scoped()
                .await;
            client.sync_once(Default::default()).await.unwrap();
            drop(mock);
        };
        Mock::given(method("POST"))
            .and(path_regex("/read_markers$"))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({})))
            .mount(server.server())
            .await;
        let read = || loom.mark_read(room, false, None);
        let at = async || loom.fully_read(room).await.unwrap().map(|m| m.event_id);
        sync(
            "s1",
            json!({"timeline":{"events":[message("$one", 100), message("$two", 200)]},
                "account_data":marker("$one")}),
        )
        .await;
        assert_eq!(at().await.as_deref(), Some("$one"));

        // Read to the end: the marker is there at once, and stays there
        // when the server's echo comes.
        assert_eq!(read().await.unwrap(), ReadMark::Sent);
        assert_eq!(at().await.as_deref(), Some("$two"));
        sync("s2", json!({"account_data":marker("$two")})).await;
        assert_eq!(at().await.as_deref(), Some("$two"));

        // Opened again with nothing new, then two messages arrive: they
        // are after the marker, which is told as it is.
        assert_eq!(read().await.unwrap(), ReadMark::Sent);
        sync(
            "s3",
            json!({"timeline":{"events":[message("$three", 300), message("$four", 400)]}}),
        )
        .await;
        assert_eq!(at().await.as_deref(), Some("$two"));

        // Another device reads on before this one's echo: the server wins.
        assert_eq!(read().await.unwrap(), ReadMark::Sent);
        assert_eq!(at().await.as_deref(), Some("$four"));
        sync("s4", json!({"account_data":marker("$three")})).await;
        assert_eq!(at().await.as_deref(), Some("$three"));
    }

    #[tokio::test]
    async fn fully_read_is_the_marker_the_server_holds() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        let loom = crate::LoomClient::new(client.clone(), std::env::temp_dir());
        server
            .mock_sync()
            .respond_with_code_and_json(
                200,
                json!({
                    "next_batch":"s1", "rooms":{"join":{
                        "!read:loom.test":{"account_data":{"events":[{
                            "type":"m.fully_read","content":{"event_id":"$seen:loom.test"}
                        }]}},
                        "!never:loom.test":{}
                    }}
                }),
            )
            .mount()
            .await;
        client.sync_once(Default::default()).await.unwrap();
        let marker = loom.fully_read("!read:loom.test").await.unwrap().unwrap();
        assert_eq!(marker.event_id, "$seen:loom.test");
        // Its event was never on this device, and nothing is fetched for it.
        assert_eq!(marker.ts, None);
        assert_eq!(loom.fully_read("!never:loom.test").await.unwrap(), None);
        assert!(loom.fully_read("!gone:loom.test").await.is_err());
    }

    #[tokio::test]
    async fn push_result_uses_plain_media_labels_without_emojis() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        server
            .mock_sync()
            .respond_with_code_and_json(
                200,
                json!({
                    "next_batch": "s1",
                    "rooms": {"join": {"!r:loom.test": {}}}
                }),
            )
            .mount()
            .await;
        client.sync_once(Default::default()).await.unwrap();
        let room = client
            .get_room(matrix_sdk::ruma::room_id!("!r:loom.test"))
            .unwrap();
        let cases = [
            (
                json!({"msgtype": "m.image", "body": "a.jpg", "url": "mxc://loom.test/1"}),
                "Photo",
            ),
            (
                json!({"msgtype": "m.video", "body": "a.mp4", "url": "mxc://loom.test/2"}),
                "Video",
            ),
            (
                json!({"msgtype": "m.audio", "body": "a.m4a", "url": "mxc://loom.test/3"}),
                "Voice message",
            ),
            (
                json!({"msgtype": "m.location", "body": "geo:38.6,-90.3", "geo_uri": "geo:38.6,-90.3"}),
                "Location",
            ),
            (
                json!({"msgtype": "m.text", "body": "[https://a.example/x](https://a.example/x)",
                    "format": "org.matrix.custom.html",
                    "formatted_body": "<a href=\"https://a.example/x\">https://a.example/x</a>"}),
                "https://a.example/x",
            ),
        ];
        for (content, expected) in cases {
            let parsed: matrix_sdk::ruma::events::AnySyncTimelineEvent =
                serde_json::from_value(json!({
                    "type": "m.room.message",
                    "sender": "@bob:loom.test",
                    "event_id": "$e",
                    "origin_server_ts": 100,
                    "content": content,
                }))
                .unwrap();
            let super::PushResult::Message { body, .. } = super::push_result(&room, &parsed).await
            else {
                panic!("expected message push result");
            };
            assert_eq!(body.as_deref(), Some(expected));
        }
        // #237: a new poll notifies with its question; a vote does not.
        let poll = |kind: &str, content: serde_json::Value| {
            let parsed: matrix_sdk::ruma::events::AnySyncTimelineEvent =
                serde_json::from_value(json!({
                    "type": format!("org.matrix.msc3381.poll.{kind}"),
                    "sender": "@bob:loom.test",
                    "event_id": "$p",
                    "origin_server_ts": 100,
                    "content": content,
                }))
                .unwrap();
            parsed
        };
        let start = poll(
            "start",
            json!({"org.matrix.msc1767.text": "Where for lunch?",
                "org.matrix.msc3381.poll.start": {
                    "kind": "org.matrix.msc3381.poll.disclosed", "max_selections": 1,
                    "question": {"org.matrix.msc1767.text": "Where for lunch?"},
                    "answers": [{"id": "a", "org.matrix.msc1767.text": "Noodles"}]}}),
        );
        let super::PushResult::Message { body, .. } = super::push_result(&room, &start).await
        else {
            panic!("expected a poll to notify");
        };
        assert_eq!(body.as_deref(), Some("Poll: Where for lunch?"));
        let vote = poll(
            "response",
            json!({"m.relates_to": {"rel_type": "m.reference", "event_id": "$p"},
                "org.matrix.msc3381.poll.response": {"answers": ["a"]}}),
        );
        assert!(matches!(
            super::push_result(&room, &vote).await,
            super::PushResult::Filtered
        ));
        // #241: a room change is never a notification, whoever makes it and
        // whether or not the timeline shows it.
        let changes = [
            json!({"type": "m.room.member", "state_key": "@bob:loom.test",
                "content": {"membership": "join", "displayname": "Bobby"},
                "unsigned": {"prev_content": {"membership": "join", "displayname": "Bob"}}}),
            json!({"type": "m.room.name", "state_key": "", "content": {"name": "Plans"}}),
            json!({"type": "m.room.topic", "state_key": "", "content": {"topic": "Friday"}}),
        ];
        for mut change in changes {
            change["sender"] = json!("@bob:loom.test");
            change["event_id"] = json!("$s");
            change["origin_server_ts"] = json!(100);
            let parsed: matrix_sdk::ruma::events::AnySyncTimelineEvent =
                serde_json::from_value(change).unwrap();
            assert!(matches!(
                super::push_result(&room, &parsed).await,
                super::PushResult::Filtered
            ));
        }
    }
}

#[cfg(all(test, not(target_family = "wasm")))]
mod recovery_tests {
    use matrix_sdk::test_utils::mocks::MatrixMockServer;
    use serde_json::json;
    use wiremock::{
        Mock, ResponseTemplate,
        matchers::{method, path_regex},
    };

    /// A fresh account with no other client (#257): no cross-signing keys,
    /// no backup, no secret storage.
    pub(super) async fn fresh_account(backup: bool) -> (MatrixMockServer, crate::LoomClient) {
        let server = MatrixMockServer::new().await;
        server.mock_crypto_endpoints_preset().await;
        Mock::given(method("GET"))
            .and(path_regex(r"/_matrix/client/v3/room_keys/version"))
            .respond_with(if backup {
                ResponseTemplate::new(200).set_body_json(json!({
                    "algorithm": "m.megolm_backup.v1.curve25519-aes-sha2",
                    "auth_data": {"public_key": "abcdefg", "signatures": {}},
                    "count": 42, "etag": "anopaquestring", "version": "1",
                }))
            } else {
                ResponseTemplate::new(404)
                    .set_body_json(json!({"errcode": "M_NOT_FOUND", "error": "none"}))
            })
            .mount(server.server())
            .await;
        Mock::given(method("POST"))
            .and(path_regex(r"/_matrix/client/v3/room_keys/version"))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({"version": "1"})))
            .mount(server.server())
            .await;
        for verb in ["GET", "PUT"] {
            Mock::given(method(verb))
                .and(path_regex(r"/_matrix/client/v3/user/[^/]+/account_data/.+"))
                .respond_with(if verb == "GET" {
                    ResponseTemplate::new(404)
                        .set_body_json(json!({"errcode": "M_NOT_FOUND", "error": "none"}))
                } else {
                    ResponseTemplate::new(200).set_body_json(json!({}))
                })
                .mount(server.server())
                .await;
        }
        let client = server
            .client_builder_for_crypto_end_to_end(
                matrix_sdk::ruma::user_id!("@mira:loom.test"),
                matrix_sdk::ruma::device_id!("FRESHDEVICE"),
            )
            .build()
            .await;
        let loom = crate::LoomClient::new(client, std::env::temp_dir());
        (server, loom)
    }

    #[tokio::test]
    async fn a_fresh_account_gets_keys_and_a_recovery_key() {
        let (_server, loom) = fresh_account(false).await;
        let before = loom.e2ee_status().await.unwrap();
        assert!(!before.has_identity && !before.device_verified);

        let crate::RecoverySetup::Done(key) = loom.setup_recovery(None).await.unwrap() else {
            panic!("setup did not finish");
        };
        assert!(!key.trim().is_empty());
        let after = loom.e2ee_status().await.unwrap();
        assert!(after.has_identity && after.cross_signing_complete && after.device_verified);
    }

    const PASSWORD: &str = "correct horse battery";
    const UPLOAD: &str = "/keys/device_signing/upload";

    /// The server takes new signing keys only with what `passes` accepts,
    /// and answers anything else 401 with `stage` to complete.
    async fn asks_before_taking_keys(
        server: &MatrixMockServer,
        stage: &'static str,
        passes: fn(&serde_json::Value) -> bool,
    ) {
        Mock::given(method("POST"))
            .and(path_regex(UPLOAD))
            .and(move |req: &wiremock::Request| {
                !passes(&req.body_json().unwrap_or(serde_json::Value::Null))
            })
            .respond_with(ResponseTemplate::new(401).set_body_json(json!({
                "flows": [{"stages": [stage]}], "params": {}, "session": "uiaa-1",
            })))
            .with_priority(1)
            .mount(server.server())
            .await;
    }

    fn right_password(body: &serde_json::Value) -> bool {
        body["auth"]
            == json!({
                "type": "m.login.password", "session": "uiaa-1", "password": PASSWORD,
                "identifier": {"type": "m.id.user", "user": "@mira:loom.test"},
            })
    }

    /// The bodies of the signing-key uploads the server was sent.
    async fn uploads(server: &MatrixMockServer) -> Vec<serde_json::Value> {
        let all = server.server().received_requests().await.unwrap();
        all.iter()
            .filter(|r| r.url.path().ends_with(UPLOAD))
            .map(|r| r.body_json().unwrap())
            .collect()
    }

    async fn assert_not_set_up(loom: &crate::LoomClient) {
        let s = loom.e2ee_status().await.unwrap();
        assert!(!s.has_identity && !s.cross_signing_complete && !s.device_verified);
        assert_eq!(s.recovery, "Disabled");
        assert!(!crate::signs_people(&loom.client).await);
    }

    #[tokio::test]
    async fn keys_the_server_refused_are_never_reported_set_up() {
        let (server, loom) = fresh_account(false).await;
        asks_before_taking_keys(&server, "m.login.password", right_password).await;
        use crate::RecoverySetup::{Done, PasswordNeeded};

        assert_eq!(loom.setup_recovery(None).await.unwrap(), PasswordNeeded);
        assert_not_set_up(&loom).await;
        // Asked again (after a restart, say) the keys made the first time
        // are still not on the server, so nothing is finished.
        assert_eq!(loom.setup_recovery(None).await.unwrap(), PasswordNeeded);
        assert_eq!(
            loom.setup_recovery(Some("wrong")).await.unwrap(),
            PasswordNeeded
        );
        assert_not_set_up(&loom).await;
        assert!(!uploads(&server).await.iter().any(right_password));

        let Done(key) = loom.setup_recovery(Some(PASSWORD)).await.unwrap() else {
            panic!("setup did not finish");
        };
        assert!(!key.trim().is_empty());
        // The password went with the keys, once, in the session the server
        // opened for that attempt.
        let sent = uploads(&server).await;
        assert_eq!(sent.iter().filter(|b| right_password(b)).count(), 1);
        assert!(right_password(sent.last().unwrap()));
        let after = loom.e2ee_status().await.unwrap();
        assert!(after.has_identity && after.cross_signing_complete && after.device_verified);
        assert!(crate::signs_people(&loom.client).await);
    }

    #[tokio::test]
    async fn a_server_that_approves_keys_elsewhere_stays_not_set_up() {
        let (server, loom) = fresh_account(false).await;
        asks_before_taking_keys(&server, "m.login.sso", |_| false).await;
        use crate::RecoverySetup::Unsupported;
        for password in [None, Some(PASSWORD), None] {
            assert_eq!(loom.setup_recovery(password).await.unwrap(), Unsupported);
            assert_not_set_up(&loom).await;
        }
    }

    #[tokio::test]
    async fn keys_left_unsent_by_an_older_build_are_sent_before_finishing() {
        // Keys in the store that the server never took, with nothing
        // recording that: what a refused upload used to leave behind.
        let (server, loom) = fresh_account(false).await;
        asks_before_taking_keys(&server, "m.login.password", right_password).await;
        let enc = loom.client.encryption();
        assert!(enc.bootstrap_cross_signing(None).await.is_err());
        let me = loom.client.user_id().unwrap();
        assert!(enc.get_user_identity(me).await.unwrap().is_some());

        assert_eq!(
            loom.setup_recovery(None).await.unwrap(),
            crate::RecoverySetup::PasswordNeeded
        );
        assert_not_set_up(&loom).await;
        assert!(matches!(
            loom.setup_recovery(Some(PASSWORD)).await.unwrap(),
            crate::RecoverySetup::Done(_)
        ));
        assert_eq!(
            uploads(&server)
                .await
                .iter()
                .filter(|b| right_password(b))
                .count(),
            1
        );
    }

    /// Another of Mira's devices sets the account up, answering the server
    /// with her password when it asks. Returns it with the master key the
    /// server now holds.
    async fn set_up_elsewhere(server: &MatrixMockServer) -> (matrix_sdk::Client, String) {
        use matrix_sdk::ruma::api::client::uiaa;
        let me = matrix_sdk::ruma::user_id!("@mira:loom.test");
        let other = server
            .client_builder_for_crypto_end_to_end(me, matrix_sdk::ruma::device_id!("OTHERDEVICE"))
            .build()
            .await;
        let mut auth = uiaa::Password::new(
            uiaa::UserIdentifier::Matrix(uiaa::MatrixUserIdentifier::new(me.to_string())),
            PASSWORD.to_owned(),
        );
        auth.session = Some("uiaa-1".to_owned());
        let enc = other.encryption();
        enc.bootstrap_cross_signing(Some(uiaa::AuthData::Password(auth)))
            .await
            .unwrap();
        let key = master_key(&other).await.unwrap();
        (other, key)
    }

    /// The master key of the account's identity in `client`'s store.
    async fn master_key(client: &matrix_sdk::Client) -> Option<String> {
        let me = client.user_id().unwrap();
        let identity = client.encryption().get_user_identity(me).await.unwrap()?;
        Some(identity.master_key().get_first_key()?.to_base64())
    }

    /// This device holds none of the private keys and reads as one that
    /// still has to be verified on an account that is set up.
    async fn assert_theirs_stand(loom: &crate::LoomClient, theirs: &str) {
        let cs = loom.client.encryption().cross_signing_status().await;
        let cs = cs.unwrap();
        assert!(!cs.has_master && !cs.has_self_signing && !cs.has_user_signing);
        assert_eq!(master_key(&loom.client).await.as_deref(), Some(theirs));
        assert!(!crate::keys_unsent(&loom.client).await);
        assert!(!crate::signs_people(&loom.client).await);
        let s = loom.e2ee_status().await.unwrap();
        assert!(s.has_identity && !s.cross_signing_complete && !s.device_verified);
        assert_eq!(s.recovery, "Disabled");
    }

    #[tokio::test]
    async fn keys_another_app_made_meanwhile_replace_the_unsent_ones() {
        // The server refused this device's keys; before the password came,
        // another device set the account up.
        let (server, loom) = fresh_account(false).await;
        asks_before_taking_keys(&server, "m.login.password", right_password).await;
        assert_eq!(
            loom.setup_recovery(None).await.unwrap(),
            crate::RecoverySetup::PasswordNeeded
        );
        let stale = master_key(&loom.client).await.unwrap();
        let (_other, theirs) = set_up_elsewhere(&server).await;
        assert_ne!(stale, theirs);

        assert_eq!(
            loom.setup_recovery(Some(PASSWORD)).await.unwrap(),
            crate::RecoverySetup::Exists
        );
        // Its own keys are gone with the marker, not left to sign with.
        assert_theirs_stand(&loom, &theirs).await;
        assert_eq!(uploads(&server).await.len(), 2);
    }

    #[tokio::test]
    async fn keys_the_refresh_could_not_replace_stay_marked_unsent() {
        let (server, loom) = fresh_account(false).await;
        asks_before_taking_keys(&server, "m.login.password", right_password).await;
        assert_eq!(
            loom.setup_recovery(None).await.unwrap(),
            crate::RecoverySetup::PasswordNeeded
        );
        let stale = master_key(&loom.client).await.unwrap();
        let (_other, _theirs) = set_up_elsewhere(&server).await;
        // The server answers one more key query, then no more.
        let asked = std::sync::atomic::AtomicUsize::new(0);
        Mock::given(method("POST"))
            .and(path_regex(r"/keys/query"))
            .and(move |_: &wiremock::Request| {
                asked.fetch_add(1, std::sync::atomic::Ordering::SeqCst) > 0
            })
            .respond_with(
                ResponseTemplate::new(403)
                    .set_body_json(json!({"errcode": "M_FORBIDDEN", "error": "no"})),
            )
            .with_priority(1)
            .mount(server.server())
            .await;

        assert!(loom.setup_recovery(Some(PASSWORD)).await.is_err());
        assert_eq!(master_key(&loom.client).await, Some(stale));
        assert!(crate::keys_unsent(&loom.client).await);
        assert_not_set_up(&loom).await;
    }

    #[tokio::test]
    async fn an_account_set_up_elsewhere_gets_no_second_recovery() {
        // No marker: one device never made keys, one holds keys an older
        // build left unsent. The account's keys are another device's, and
        // it has no backup.
        for unsent_keys in [false, true] {
            let (server, loom) = fresh_account(false).await;
            asks_before_taking_keys(&server, "m.login.password", right_password).await;
            if unsent_keys {
                let enc = loom.client.encryption();
                assert!(enc.bootstrap_cross_signing(None).await.is_err());
                assert!(enc.cross_signing_status().await.unwrap().has_master);
            }
            let (_other, theirs) = set_up_elsewhere(&server).await;
            assert!(!crate::keys_unsent(&loom.client).await);

            assert_eq!(
                loom.setup_recovery(Some(PASSWORD)).await.unwrap(),
                crate::RecoverySetup::Exists
            );
            assert_theirs_stand(&loom, &theirs).await;
            let sent = uploads(&server).await;
            assert_eq!(sent.len(), 1 + usize::from(unsent_keys));
        }
    }

    #[tokio::test]
    async fn an_identity_this_device_cannot_sign_for_is_never_replaced() {
        // The store knows the account's identity and holds none of its
        // private keys; the server then answers as if it had no keys.
        let (server, loom) = fresh_account(false).await;
        let (_other, theirs) = set_up_elsewhere(&server).await;
        let enc = loom.client.encryption();
        let me = loom.client.user_id().unwrap();
        enc.request_user_identity(me).await.unwrap();
        assert_eq!(master_key(&loom.client).await.as_deref(), Some(&*theirs));
        Mock::given(method("POST"))
            .and(path_regex(r"/keys/query"))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({"device_keys": {}})))
            .with_priority(1)
            .mount(server.server())
            .await;

        assert!(loom.setup_recovery(None).await.is_err());
        // Nothing new was made or sent.
        assert_eq!(uploads(&server).await.len(), 1);
        assert_eq!(master_key(&loom.client).await.as_deref(), Some(&*theirs));
        assert!(!enc.cross_signing_status().await.unwrap().has_master);
        assert_eq!(loom.e2ee_status().await.unwrap().recovery, "Disabled");
    }

    #[tokio::test]
    async fn an_account_with_a_backup_is_sent_to_its_recovery_key() {
        let (_server, loom) = fresh_account(true).await;
        assert_eq!(
            loom.setup_recovery(None).await.unwrap(),
            crate::RecoverySetup::Exists
        );
        // Sent to a key it already has, the account keeps no new keys.
        let after = loom.e2ee_status().await.unwrap();
        assert!(!after.has_identity && !after.cross_signing_complete && !after.device_verified);
    }
}

/// Verifying someone else in the chat with them (#257).
#[cfg(all(test, not(target_family = "wasm")))]
mod person_verification_tests {
    use super::recovery_tests::fresh_account;
    use matrix_sdk::{
        ruma::{MilliSecondsSinceUnixEpoch, device_id, user_id},
        test_utils::mocks::MatrixMockServer,
    };
    use serde_json::json;
    use wiremock::{
        Mock, ResponseTemplate,
        matchers::{method, path_regex},
    };

    const DM: &str = "!dm:loom.test";

    fn member(user: &str) -> serde_json::Value {
        json!({
            "type": "m.room.member", "state_key": user, "sender": user, "room_id": DM,
            "event_id": format!("$member-{user}"), "origin_server_ts": 1,
            "content": {"membership": "join"},
        })
    }

    /// Dev signs in with cross-signing keys, and Mira's device learns of
    /// his: the SDK ignores a request from a device it has not seen.
    async fn dev_with_keys(
        server: &MatrixMockServer,
        loom: &crate::LoomClient,
    ) -> matrix_sdk::Client {
        let dev = server
            .client_builder_for_crypto_end_to_end(
                user_id!("@dev:loom.test"),
                device_id!("DEVDEVICE"),
            )
            .build()
            .await;
        dev.encryption()
            .bootstrap_cross_signing(None)
            .await
            .unwrap();
        server.mock_sync().ok_and_run(&dev, |_| {}).await;
        let trust = loom.user_trust("@dev:loom.test").await.unwrap();
        assert_eq!(
            trust,
            super::UserTrust {
                verified: false,
                can_verify: true
            }
        );
        dev
    }

    /// Mira's chat with Dev gets `timeline` on her next sync.
    async fn sync_dm(
        server: &MatrixMockServer,
        loom: &crate::LoomClient,
        timeline: serde_json::Value,
    ) {
        sync_dm_to(server, loom, "s1", timeline).await;
    }

    /// The same, as the sync that ends at `batch`: the SDK skips a response
    /// that ends where the last one did.
    async fn sync_dm_to(
        server: &MatrixMockServer,
        loom: &crate::LoomClient,
        batch: &str,
        timeline: serde_json::Value,
    ) {
        sync_chat(server, &loom.client, batch, timeline).await;
    }

    /// The chat as either of them gets it.
    async fn sync_chat(
        server: &MatrixMockServer,
        client: &matrix_sdk::Client,
        batch: &str,
        timeline: serde_json::Value,
    ) {
        let _sync = server
            .mock_sync()
            .respond_with_code_and_json(
                200,
                json!({
                    "next_batch": batch,
                    // Enough one-time keys, so no sync stops to make more.
                    "device_one_time_keys_count": {"signed_curve25519": 50},
                    "account_data": {"events": [
                        {"type": "m.direct", "content": {"@dev:loom.test": [DM]}},
                    ]},
                    "rooms": {"join": {DM: {
                        "state": {"events": [member("@mira:loom.test"), member("@dev:loom.test")]},
                        "timeline": {"events": timeline},
                    }}},
                }),
            )
            .mount_as_scoped()
            .await;
        client.sync_once(Default::default()).await.unwrap();
    }

    /// Delivers what each of them sent to the chat to the other, sync after
    /// sync, until neither has more to send. `seen` counts the requests the
    /// server has had; the first event sent is the flow's, `$flow`.
    async fn deliver(
        server: &MatrixMockServer,
        loom: &crate::LoomClient,
        dev: &matrix_sdk::Client,
        seen: &mut usize,
    ) {
        let hers = format!("Bearer {}", loom.client.access_token().unwrap());
        let mut quiet = 0;
        while quiet < 2 {
            let all = server.server().received_requests().await.unwrap();
            let (mut for_her, mut for_him) = (vec![], vec![]);
            for (n, sent) in all.iter().enumerate().skip(*seen) {
                let path: Vec<&str> = sent.url.path().split('/').collect();
                if sent.method.as_str() != "PUT" || path.len() < 3 || path[path.len() - 3] != "send"
                {
                    continue;
                }
                let from_her = sent.headers["authorization"].to_str().unwrap() == hers;
                let first = sent.url.path().contains("m.room.message");
                let event = json!({
                    "type": path[path.len() - 2], "room_id": DM,
                    "sender": if from_her { "@mira:loom.test" } else { "@dev:loom.test" },
                    "event_id": if first { "$flow".to_owned() } else { format!("$sent{n}") },
                    "origin_server_ts": MilliSecondsSinceUnixEpoch::now(),
                    "content": sent.body_json::<serde_json::Value>().unwrap(),
                });
                if from_her { &mut for_him } else { &mut for_her }.push(event);
            }
            quiet = if for_her.is_empty() && for_him.is_empty() {
                quiet + 1
            } else {
                0
            };
            *seen = all.len();
            // Each sync also sends what the SDK queued in answer to the last.
            sync_chat(server, &loom.client, &format!("h{seen}"), json!(for_her)).await;
            sync_chat(server, dev, &format!("d{seen}"), json!(for_him)).await;
        }
    }

    /// Mira asks Dev to verify and both get as far as the emoji. Returns
    /// the flow, Dev's side of the compare and the requests the server has
    /// had.
    async fn emoji_on_both(
        server: &MatrixMockServer,
        loom: &crate::LoomClient,
        dev: &matrix_sdk::Client,
    ) -> (
        String,
        matrix_sdk::encryption::verification::SasVerification,
        usize,
    ) {
        use matrix_sdk::encryption::verification::VerificationRequestState as State;
        let mira = loom.client.user_id().unwrap();
        let his = dev.encryption();
        // Her sync uploads her device's keys, if nothing has yet; he
        // ignores a request from a device he has not seen.
        sync_dm(server, loom, json!([])).await;
        his.request_user_identity(mira).await.unwrap();
        sync_chat(server, dev, "d0", json!([])).await;
        sends_as(server, "$flow").await;
        // The mock server counts one one-time key per device, so every sync
        // here would stop to make fifty more. Their device keys are up
        // already.
        Mock::given(method("POST"))
            .and(path_regex(r"/keys/upload"))
            .respond_with(
                ResponseTemplate::new(200)
                    .set_body_json(json!({"one_time_key_counts": {"signed_curve25519": 50}})),
            )
            .with_priority(1)
            .mount(server.server())
            .await;
        let mut seen = server.server().received_requests().await.unwrap().len();

        let flow = loom
            .request_user_verification("@dev:loom.test")
            .await
            .unwrap();
        deliver(server, loom, dev, &mut seen).await;
        let asked = his.get_verification_request(mira, &flow).await.unwrap();
        asked.accept().await.unwrap();
        deliver(server, loom, dev, &mut seen).await;
        assert_eq!(loom.sas_state(&flow).await.unwrap().0, "ready");
        loom.advance_sas(&flow, super::SasAction::Start)
            .await
            .unwrap();
        deliver(server, loom, dev, &mut seen).await;
        let State::Transitioned { verification } = asked.state() else {
            panic!("Dev has no compare: {:?}", asked.state());
        };
        let sas = verification.sas().unwrap();
        sas.accept().await.unwrap();
        deliver(server, loom, dev, &mut seen).await;
        let (state, _, emoji) = loom.sas_state(&flow).await.unwrap();
        assert_eq!((state, emoji.len()), ("sas", 7));
        (flow, sas, seen)
    }

    #[tokio::test]
    async fn a_compare_that_succeeded_reads_done_after_the_sdk_forgets_it() {
        let (server, loom) = fresh_account(false).await;
        loom.setup_recovery(None).await.unwrap();
        let dev = dev_with_keys(&server, &loom).await;
        let (flow, sas, mut seen) = emoji_on_both(&server, &loom, &dev).await;
        assert!(!loom.user_trust("@dev:loom.test").await.unwrap().verified);
        loom.advance_sas(&flow, super::SasAction::ConfirmMatch)
            .await
            .unwrap();
        sas.confirm().await.unwrap();
        deliver(&server, &loom, &dev, &mut seen).await;

        // Ended and forgotten, it still reads as the success it was.
        let dev_id = dev.user_id().unwrap();
        let enc = loom.client.encryption();
        assert!(enc.get_verification_request(dev_id, &flow).await.is_none());
        assert_eq!(loom.sas_state(&flow).await.unwrap().0, "done");
        enc.request_user_identity(dev_id).await.unwrap();
        assert!(loom.user_trust("@dev:loom.test").await.unwrap().verified);
    }

    #[tokio::test]
    async fn their_word_that_it_is_done_is_not_a_compare() {
        // Dev is verified already, so the trust a success would leave is
        // there before the flow starts.
        let (server, loom) = fresh_account(false).await;
        loom.setup_recovery(None).await.unwrap();
        let dev = dev_with_keys(&server, &loom).await;
        let dev_id = dev.user_id().unwrap();
        let enc = loom.client.encryption();
        let his = enc.get_user_identity(dev_id).await.unwrap().unwrap();
        his.verify().await.unwrap();
        enc.request_user_identity(dev_id).await.unwrap();
        assert!(loom.user_trust("@dev:loom.test").await.unwrap().verified);
        let (flow, _sas, _seen) = emoji_on_both(&server, &loom, &dev).await;

        // With the emoji up and nothing confirmed, his app says "done".
        let said = json!([{
            "type": "m.key.verification.done", "sender": "@dev:loom.test",
            "event_id": "$said", "origin_server_ts": MilliSecondsSinceUnixEpoch::now(),
            "content": {"m.relates_to": {"rel_type": "m.reference", "event_id": flow}},
        }]);
        sync_dm_to(&server, &loom, "said", said).await;
        use matrix_sdk::encryption::verification::VerificationRequestState as State;
        let req = enc.get_verification_request(dev_id, &flow).await.unwrap();
        assert!(matches!(req.state(), State::Done));
        assert_eq!(loom.sas_state(&flow).await.unwrap().0, "confirming");
        // The SDK forgets the request; no compare ever succeeded.
        sync_dm_to(&server, &loom, "after", json!([])).await;
        assert!(enc.get_verification_request(dev_id, &flow).await.is_none());
        assert_eq!(loom.sas_state(&flow).await.unwrap().0, "cancelled");
    }

    #[tokio::test]
    async fn a_compare_that_left_the_person_unverified_is_not_done() {
        // Mira has no keys of her own to sign Dev with: the emoji match and
        // the compare ends well, but it cannot verify him.
        let (server, loom) = fresh_account(false).await;
        let dev = server
            .client_builder_for_crypto_end_to_end(
                user_id!("@dev:loom.test"),
                device_id!("DEVDEVICE"),
            )
            .build()
            .await;
        dev.encryption()
            .bootstrap_cross_signing(None)
            .await
            .unwrap();
        server.mock_sync().ok_and_run(&dev, |_| {}).await;
        let dev_id = dev.user_id().unwrap();
        let enc = loom.client.encryption();
        enc.request_user_identity(dev_id).await.unwrap();
        let (flow, sas, mut seen) = emoji_on_both(&server, &loom, &dev).await;
        loom.advance_sas(&flow, super::SasAction::ConfirmMatch)
            .await
            .unwrap();
        sas.confirm().await.unwrap();
        deliver(&server, &loom, &dev, &mut seen).await;
        assert!(sas.is_done());
        assert!(!loom.user_trust("@dev:loom.test").await.unwrap().verified);

        // Not done while the trust could still arrive, nor once it has not.
        assert_ne!(loom.sas_state(&flow).await.unwrap().0, "done");
        for end in loom.verification_ends.lock().unwrap().values_mut() {
            if let Some(super::FlowEnd::Compared(at)) = end {
                *at -= super::TRUST_WAIT;
            }
        }
        assert_eq!(loom.sas_state(&flow).await.unwrap().0, "cancelled");
        assert_eq!(loom.sas_state(&flow).await.unwrap().0, "cancelled");
    }

    /// The chat is unencrypted, both are in it, and the server names the
    /// next event sent to it `event_id`.
    async fn sends_as(server: &MatrixMockServer, event_id: &str) {
        let routes = [
            (
                "GET",
                r"/rooms/[^/]+/state/m\.room\.encryption",
                404,
                json!({"errcode": "M_NOT_FOUND", "error": "none"}),
            ),
            (
                "GET",
                r"/rooms/[^/]+/members",
                200,
                json!({"chunk": [member("@mira:loom.test"), member("@dev:loom.test")]}),
            ),
            (
                "PUT",
                r"/rooms/[^/]+/send/",
                200,
                json!({"event_id": event_id}),
            ),
        ];
        for (verb, path, code, body) in routes {
            Mock::given(method(verb))
                .and(path_regex(path))
                .respond_with(ResponseTemplate::new(code).set_body_json(body))
                .mount(server.server())
                .await;
        }
    }

    /// Dev asks Mira to verify, just now.
    fn request(event_id: &str) -> serde_json::Value {
        json!([{
            "type": "m.room.message", "sender": "@dev:loom.test", "event_id": event_id,
            "origin_server_ts": MilliSecondsSinceUnixEpoch::now(),
            "content": {
                "msgtype": "m.key.verification.request",
                "body": "Dev is requesting to verify your key.",
                "from_device": "DEVDEVICE", "methods": ["m.sas.v1"],
                "to": "@mira:loom.test",
            },
        }])
    }

    #[tokio::test]
    async fn a_request_in_the_chat_prompts_under_its_event_id_and_sender() {
        let (server, loom) = fresh_account(false).await;
        loom.setup_recovery(None).await.unwrap();
        let _dev = dev_with_keys(&server, &loom).await;
        assert_eq!(loom.incoming_verification().await, None);

        sync_dm(&server, &loom, request("$ask")).await;
        assert_eq!(loom.incoming_verification().await.as_deref(), Some("$ask"));
        let (peer, _name) = loom.verification_peer("$ask").await.unwrap();
        assert_eq!(peer, "@dev:loom.test");
        assert_eq!(loom.sas_state("$ask").await.unwrap().0, "incoming");

        sends_as(&server, "$cancel").await;
        // Declined, it stops prompting and reads as cancelled.
        loom.advance_sas("$ask", super::SasAction::Cancel)
            .await
            .unwrap();
        assert_eq!(loom.incoming_verification().await, None);
        assert_eq!(loom.sas_state("$ask").await.unwrap().0, "cancelled");
    }

    #[tokio::test]
    async fn a_flow_that_ended_unseen_never_reads_as_done() {
        // Mira's device is verified and she has verified Dev already, so
        // trust alone would call any forgotten flow a success.
        let (server, loom) = fresh_account(false).await;
        loom.setup_recovery(None).await.unwrap();
        let dev = dev_with_keys(&server, &loom).await;
        let enc = loom.client.encryption();
        let his = enc
            .get_user_identity(dev.user_id().unwrap())
            .await
            .unwrap()
            .unwrap();
        his.verify().await.unwrap();
        enc.request_user_identity(dev.user_id().unwrap())
            .await
            .unwrap();
        assert!(loom.user_trust("@dev:loom.test").await.unwrap().verified);
        assert!(loom.e2ee_status().await.unwrap().device_verified);

        // Dev asks again and Mira declines; the SDK forgets the request on
        // the next sync.
        sync_dm(&server, &loom, request("$ask")).await;
        assert_eq!(loom.sas_state("$ask").await.unwrap().0, "incoming");
        sends_as(&server, "$cancel").await;
        loom.advance_sas("$ask", super::SasAction::Cancel)
            .await
            .unwrap();
        sync_dm_to(&server, &loom, "s2", json!([])).await;
        assert!(
            enc.get_verification_request(dev.user_id().unwrap(), "$ask")
                .await
                .is_none()
        );
        assert_eq!(loom.sas_state("$ask").await.unwrap().0, "cancelled");
    }

    #[tokio::test]
    async fn a_flow_this_device_never_saw_is_not_a_verified_device() {
        let (_server, loom) = fresh_account(false).await;
        loom.setup_recovery(None).await.unwrap();
        assert!(loom.e2ee_status().await.unwrap().device_verified);
        assert_eq!(loom.sas_state("$never").await.unwrap().0, "cancelled");
    }

    #[tokio::test]
    async fn a_request_from_someone_in_a_shared_room_does_not_prompt() {
        // Dev and Mira share a room that is not her chat with him.
        let (server, loom) = fresh_account(false).await;
        loom.setup_recovery(None).await.unwrap();
        let dev = dev_with_keys(&server, &loom).await;
        let _sync = server
            .mock_sync()
            .respond_with_code_and_json(
                200,
                json!({
                    "next_batch": "s1",
                    "rooms": {"join": {DM: {
                        "state": {"events": [member("@mira:loom.test"), member("@dev:loom.test")]},
                        "timeline": {"events": request("$ask")},
                    }}},
                }),
            )
            .mount_as_scoped()
            .await;
        loom.client.sync_once(Default::default()).await.unwrap();
        // The SDK has the request; Loom does not prompt for it.
        let enc = loom.client.encryption();
        assert!(
            enc.get_verification_request(dev.user_id().unwrap(), "$ask")
                .await
                .is_some()
        );
        assert_eq!(loom.incoming_verification().await, None);
        assert!(loom.verification_peer("$ask").await.is_none());
    }

    #[tokio::test]
    async fn someone_without_a_name_is_shown_by_their_whole_id() {
        let (server, loom) = fresh_account(false).await;
        loom.setup_recovery(None).await.unwrap();
        let _dev = dev_with_keys(&server, &loom).await;
        sync_dm(&server, &loom, request("$ask")).await;
        // No display name: the server part is never dropped, so the same
        // name on another server cannot pass for him.
        assert_eq!(
            loom.verification_peer("$ask").await.unwrap(),
            ("@dev:loom.test".to_owned(), "@dev:loom.test".to_owned())
        );
    }

    #[tokio::test]
    async fn a_device_that_cannot_sign_people_is_not_asked() {
        // No recovery set up, so no user-signing key: comparing emoji would
        // end "done" with nobody verified.
        let (server, loom) = fresh_account(false).await;
        let dev = server
            .client_builder_for_crypto_end_to_end(
                user_id!("@dev:loom.test"),
                device_id!("DEVDEVICE"),
            )
            .build()
            .await;
        server.mock_sync().ok_and_run(&dev, |_| {}).await;
        let known = loom
            .client
            .encryption()
            .request_user_identity(dev.user_id().unwrap())
            .await;
        assert!(known.is_ok());
        sync_dm(&server, &loom, request("$ask")).await;
        // The SDK has the request; Loom does not prompt for it.
        let enc = loom.client.encryption();
        assert!(
            enc.get_verification_request(dev.user_id().unwrap(), "$ask")
                .await
                .is_some()
        );
        assert_eq!(loom.incoming_verification().await, None);
        assert!(loom.verification_peer("$ask").await.is_none());
    }

    #[tokio::test]
    async fn someone_with_keys_can_be_asked_in_the_chat_with_them() {
        let (server, loom) = fresh_account(false).await;
        loom.setup_recovery(None).await.unwrap();
        // Before Dev has keys there is nothing to compare.
        let none = super::UserTrust {
            verified: false,
            can_verify: false,
        };
        assert_eq!(loom.user_trust("@dev:loom.test").await.unwrap(), none);
        assert!(
            loom.request_user_verification("@dev:loom.test")
                .await
                .is_err()
        );

        let _dev = dev_with_keys(&server, &loom).await;
        // Never this account itself.
        assert!(!loom.user_trust("@mira:loom.test").await.unwrap().can_verify);
        assert!(
            loom.request_user_verification("@mira:loom.test")
                .await
                .is_err()
        );

        sync_dm(&server, &loom, json!([])).await;
        sends_as(&server, "$flow").await;
        let flow = loom
            .request_user_verification("@dev:loom.test")
            .await
            .unwrap();
        assert_eq!(flow, "$flow");
        let (peer, _name) = loom.verification_peer(&flow).await.unwrap();
        assert_eq!(peer, "@dev:loom.test");
        assert_eq!(loom.sas_state(&flow).await.unwrap().0, "requested");
        // A request this device sent is not one waiting for its answer.
        assert_eq!(loom.incoming_verification().await, None);
    }

    #[test]
    fn a_request_is_not_a_message_in_the_chat() {
        use matrix_sdk::ruma::{
            events::AnySyncTimelineEvent, room_version_rules::RoomVersionRules,
        };
        let event = |content: serde_json::Value| -> AnySyncTimelineEvent {
            serde_json::from_value(json!({
                "type": "m.room.message", "sender": "@dev:loom.test", "event_id": "$e",
                "origin_server_ts": 100, "content": content,
            }))
            .unwrap()
        };
        let rules = RoomVersionRules::V11;
        assert!(!crate::timeline_event_filter(
            &event(request("$e")[0]["content"].clone()),
            &rules
        ));
        assert!(crate::timeline_event_filter(
            &event(json!({"msgtype": "m.text", "body": "see you at six"})),
            &rules
        ));
    }
}

#[cfg(all(test, not(target_family = "wasm")))]
mod thumbnail_tests {
    use matrix_sdk::{
        ruma::room_id, send_queue::LocalEchoContent, test_utils::mocks::MatrixMockServer,
    };

    use super::{MediaThumbnail, attachment_thumbnail};

    fn poster() -> MediaThumbnail {
        MediaThumbnail {
            bytes: vec![9; 40],
            mimetype: "image/jpeg".into(),
            width: 320,
            height: 180,
        }
    }

    // #258: a sent video carried no poster, so other clients drew a black tile.
    #[tokio::test]
    async fn a_sent_video_carries_its_poster() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        let room = server
            .sync_joined_room(&client, room_id!("!video:loom.test"))
            .await;
        let queue = room.send_queue();
        queue.set_enabled(false);
        let loom = crate::LoomClient::new(client, std::env::temp_dir());
        for thumbnail in [Some(poster()), None] {
            loom.send_media(
                room.room_id().as_str(),
                vec![1, 2, 3],
                "clip.mp4",
                "video/mp4",
                None,
                Some(1920),
                Some(1080),
                Some(4000),
                None,
                thumbnail,
            )
            .await
            .unwrap();
        }
        let (echoes, _) = queue.subscribe().await.unwrap();
        assert_eq!(echoes.len(), 2);
        for (echo, has_poster) in echoes.iter().zip([true, false]) {
            let LocalEchoContent::Event {
                serialized_event, ..
            } = &echo.content
            else {
                panic!("missing video event");
            };
            let content: serde_json::Value =
                serde_json::from_str(serialized_event.raw().0.json().get()).unwrap();
            assert_eq!(content["msgtype"], "m.video");
            let info = &content["info"];
            assert_eq!(info["w"], 1920);
            assert_eq!(info["thumbnail_url"].is_string(), has_poster);
            if has_poster {
                assert_eq!(info["thumbnail_info"]["mimetype"], "image/jpeg");
                assert_eq!(info["thumbnail_info"]["w"], 320);
                assert_eq!(info["thumbnail_info"]["h"], 180);
                assert_eq!(info["thumbnail_info"]["size"], 40);
            } else {
                assert!(info["thumbnail_info"].is_null());
            }
        }
    }

    #[test]
    fn photos_and_videos_keep_a_usable_preview() {
        for kind in ["image/jpeg", "video/mp4"] {
            let t = attachment_thumbnail(&kind.parse().unwrap(), Some(poster())).unwrap();
            assert_eq!(t.content_type, mime::IMAGE_JPEG);
            assert_eq!((u64::from(t.width), u64::from(t.height)), (320, 180));
            assert_eq!(u64::from(t.size), 40);
        }
    }

    #[test]
    fn an_unusable_preview_is_dropped_instead_of_failing_the_send() {
        let video: mime::Mime = "video/mp4".parse().unwrap();
        assert!(attachment_thumbnail(&video, None).is_none());
        assert!(attachment_thumbnail(&"audio/mp4".parse().unwrap(), Some(poster())).is_none());
        assert!(
            attachment_thumbnail(&"application/pdf".parse().unwrap(), Some(poster())).is_none()
        );
        for broken in [
            MediaThumbnail {
                bytes: vec![],
                ..poster()
            },
            MediaThumbnail {
                width: 0,
                ..poster()
            },
            MediaThumbnail {
                height: 0,
                ..poster()
            },
            MediaThumbnail {
                mimetype: "not a type".into(),
                ..poster()
            },
            MediaThumbnail {
                mimetype: "video/mp4".into(),
                ..poster()
            },
        ] {
            assert!(attachment_thumbnail(&video, Some(broken)).is_none());
        }
    }
}

#[cfg(all(test, not(target_family = "wasm")))]
mod alert_rule_tests {
    use super::{AlertLevel, AlertRules};
    use matrix_sdk::{ruma::room_id, test_utils::mocks::MatrixMockServer};
    use serde_json::{Value, json};
    use wiremock::{
        Mock, ResponseTemplate,
        matchers::{method, path_regex},
    };

    /// How many requests [`sent`] has looked at, by mock server.
    static SEEN: std::sync::Mutex<Vec<(std::net::SocketAddr, usize)>> =
        std::sync::Mutex::new(Vec::new());

    /// A signed-in account whose server accepts every push rule change.
    async fn account() -> (MatrixMockServer, crate::LoomClient) {
        let server = MatrixMockServer::new().await;
        // Mock servers are pooled: one a finished test used comes back at
        // the same address with nothing received.
        SEEN.lock()
            .unwrap()
            .retain(|(at, _)| at != server.server().address());
        let client = server.client_builder().build().await;
        for verb in ["PUT", "DELETE"] {
            Mock::given(method(verb))
                .and(path_regex("^/_matrix/client/v3/pushrules/global/"))
                .respond_with(ResponseTemplate::new(200).set_body_json(json!({})))
                .mount(server.server())
                .await;
        }
        let loom = crate::LoomClient::new(client, std::env::temp_dir());
        (server, loom)
    }

    /// What reached the server since the last look: verb, the rule's path
    /// under `pushrules/global/`, and the body.
    async fn sent(server: &MatrixMockServer) -> Vec<(String, String, Value)> {
        let all = server.server().received_requests().await.unwrap();
        let from = {
            let mut seen = SEEN.lock().unwrap();
            let at = *server.server().address();
            let before = seen.iter().position(|(a, _)| *a == at);
            let from = before.map_or(0, |i| seen[i].1);
            match before {
                Some(i) => seen[i].1 = all.len(),
                None => seen.push((at, all.len())),
            }
            from
        };
        all[from..]
            .iter()
            .filter_map(|r| {
                let rule = r.url.path().split_once("/pushrules/global/")?.1;
                let rule = rule.replace("%21", "!").replace("%3A", ":");
                let body = serde_json::from_slice(&r.body).unwrap_or(Value::Null);
                Some((r.method.to_string(), rule, body))
            })
            .collect()
    }

    #[tokio::test]
    async fn a_new_account_alerts_for_everything() {
        let (_server, loom) = account().await;
        assert_eq!(
            loom.alert_rules().await,
            AlertRules {
                direct: AlertLevel::All,
                groups: AlertLevel::All,
                keywords: vec![],
            }
        );
    }

    /// The server sends the account's rules back down the sync, with
    /// `extra` rules of `kind` added to the ones every account starts with.
    async fn synced(server: &MatrixMockServer, loom: &crate::LoomClient, kind: &str, extra: Value) {
        let me = loom.client.user_id().unwrap();
        let mut global =
            serde_json::to_value(matrix_sdk::ruma::push::Ruleset::server_default(me)).unwrap();
        let rules = global
            .as_object_mut()
            .unwrap()
            .entry(kind)
            .or_insert(json!([]));
        rules.as_array_mut().unwrap().insert(0, extra);
        // A sync that ends where the last one did changes nothing.
        static BATCH: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(2);
        let batch = format!(
            "s{}",
            BATCH.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
        );
        server
            .mock_sync()
            .respond_with_code_and_json(
                200,
                json!({"next_batch": batch, "account_data": {"events": [
                    {"type": "m.push_rules", "content": {"global": global}}]}}),
            )
            .mock_once()
            .mount()
            .await;
        loom.client.sync_once(Default::default()).await.unwrap();
        sent(server).await;
    }

    #[tokio::test]
    async fn mentions_only_in_groups_quiets_both_group_rules() {
        let (server, loom) = account().await;
        let rules = loom
            .set_default_alerts(false, AlertLevel::Mentions)
            .await
            .unwrap();
        let puts = sent(&server).await;
        for rule in ["underride/.m.rule.message", "underride/.m.rule.encrypted"] {
            assert!(
                puts.contains(&(
                    "PUT".into(),
                    format!("{rule}/actions"),
                    json!({"actions": []})
                )),
                "{rule} not quieted: {puts:?}"
            );
        }
        // Chats of two people are a different rule and keep alerting.
        assert!(puts.iter().all(|(_, rule, _)| !rule.contains("one_to_one")));
        assert_eq!(
            (rules.direct, rules.groups),
            (AlertLevel::All, AlertLevel::Mentions)
        );

        let rules = loom
            .set_default_alerts(false, AlertLevel::All)
            .await
            .unwrap();
        let puts = sent(&server).await;
        assert!(puts.iter().any(|(_, rule, body)| {
            rule == "underride/.m.rule.message/actions" && body["actions"][0] == "notify"
        }));
        assert_eq!(rules.groups, AlertLevel::All);
    }

    #[tokio::test]
    async fn off_for_direct_chats_is_an_override_rule_and_comes_back() {
        let (server, loom) = account().await;
        let rules = loom
            .set_default_alerts(true, AlertLevel::Off)
            .await
            .unwrap();
        let rule = json!({"actions": [], "conditions": [{"kind": "room_member_count", "is": "2"}]});
        assert_eq!(
            sent(&server).await,
            vec![(
                "PUT".to_owned(),
                "override/dev.petalnet.loom.direct_off".to_owned(),
                rule.clone(),
            )]
        );
        assert_eq!(
            (rules.direct, rules.groups),
            (AlertLevel::Off, AlertLevel::All)
        );

        // Leaving "off" switches the rule off and sets the level asked for.
        let mut stored = rule;
        stored["rule_id"] = json!("dev.petalnet.loom.direct_off");
        stored["default"] = json!(false);
        stored["enabled"] = json!(true);
        synced(&server, &loom, "override", stored.clone()).await;
        assert_eq!(loom.alert_rules().await.direct, AlertLevel::Off);
        let rules = loom
            .set_default_alerts(true, AlertLevel::Mentions)
            .await
            .unwrap();
        let puts = sent(&server).await;
        assert!(puts.contains(&(
            "PUT".into(),
            "override/dev.petalnet.loom.direct_off/enabled".into(),
            json!({"enabled": false}),
        )));
        assert!(puts.contains(&(
            "PUT".into(),
            "underride/.m.rule.room_one_to_one/actions".into(),
            json!({"actions": []}),
        )));
        assert_eq!(rules.direct, AlertLevel::Mentions);

        // Going back to "off" reuses the rule.
        stored["enabled"] = json!(false);
        synced(&server, &loom, "override", stored).await;
        assert_eq!(loom.alert_rules().await.direct, AlertLevel::All);
        loom.set_default_alerts(true, AlertLevel::Off)
            .await
            .unwrap();
        assert_eq!(
            sent(&server).await,
            vec![(
                "PUT".to_owned(),
                "override/dev.petalnet.loom.direct_off/enabled".to_owned(),
                json!({"enabled": true}),
            )]
        );
    }

    #[tokio::test]
    async fn off_for_groups_matches_more_than_two_people() {
        let (server, loom) = account().await;
        loom.set_default_alerts(false, AlertLevel::Off)
            .await
            .unwrap();
        let puts = sent(&server).await;
        assert_eq!(puts[0].1, "override/dev.petalnet.loom.groups_off");
        assert_eq!(puts[0].2["conditions"][0]["is"], ">2");
    }

    #[tokio::test]
    async fn keywords_are_content_rules_other_clients_list() {
        let (server, loom) = account().await;
        let rules = loom.add_alert_keyword("  kiln ").await.unwrap();
        let puts = sent(&server).await;
        assert_eq!(puts.len(), 1);
        assert_eq!(
            (puts[0].0.as_str(), puts[0].1.as_str()),
            ("PUT", "content/kiln")
        );
        assert_eq!(puts[0].2["pattern"], "kiln");
        assert_eq!(puts[0].2["actions"][0], "notify");
        assert_eq!(rules.keywords, vec!["kiln".to_owned()]);

        for refused in [
            "   ",
            "*",
            "kiln*",
            "wh?t",
            "a/b",
            "a\\b",
            ".kiln",
            "a\nb",
            &"k".repeat(101),
        ] {
            assert!(
                loom.add_alert_keyword(refused).await.is_err(),
                "{refused:?}"
            );
        }
        assert!(sent(&server).await.is_empty());

        // A keyword another client added is listed and can be removed here.
        synced(
            &server,
            &loom,
            "content",
            json!({"rule_id": "glaze", "default": false, "enabled": true,
                "pattern": "glaze", "actions": ["notify"]}),
        )
        .await;
        assert_eq!(loom.alert_rules().await.keywords, vec!["glaze".to_owned()]);
        let rules = loom.remove_alert_keyword("glaze").await.unwrap();
        let gone = sent(&server).await;
        assert_eq!(
            (gone[0].0.as_str(), gone[0].1.as_str()),
            ("DELETE", "content/glaze")
        );
        assert!(rules.keywords.is_empty());
    }

    /// A keyword is part of its rule's address and is the rule's name. When
    /// the request never reaches a server, the log says what failed without
    /// it, and so does the error.
    #[tokio::test]
    async fn a_keyword_that_did_not_save_is_not_logged_or_told() {
        use std::sync::{Arc, Mutex};
        use tracing_subscriber::{EnvFilter, filter::filter_fn, prelude::*};
        #[derive(Clone, Default)]
        struct Log(Arc<Mutex<Vec<u8>>>);
        impl std::io::Write for Log {
            fn write(&mut self, bytes: &[u8]) -> std::io::Result<usize> {
                self.0.lock().unwrap().extend_from_slice(bytes);
                Ok(bytes.len())
            }
            fn flush(&mut self) -> std::io::Result<()> {
                Ok(())
            }
        }
        // The server takes one word, and drops every connection after that.
        let server = MatrixMockServer::new().await;
        Mock::given(method("PUT"))
            .and(path_regex("/pushrules/global/content/zebraglaze$"))
            .respond_with(ResponseTemplate::new(200).set_body_json(json!({})))
            .mount(server.server())
            .await;
        Mock::given(path_regex("/pushrules/"))
            .respond_with_err(|_: &wiremock::Request| {
                std::io::Error::from(std::io::ErrorKind::ConnectionReset)
            })
            .mount(server.server())
            .await;
        let client = server.client_builder().build().await;
        let loom = crate::LoomClient::new(client, std::env::temp_dir());
        let log = Log::default();
        let writer = log.clone();
        let _guard = tracing::subscriber::set_default(
            tracing_subscriber::registry()
                .with(
                    tracing_subscriber::fmt::layer()
                        .with_ansi(false)
                        .fmt_fields(crate::log_text::Fields)
                        .with_writer(move || writer.clone())
                        .with_filter(filter_fn(|m| !crate::log_text::left_out(m))),
                )
                .with(EnvFilter::new("warn,loom_core=debug,matrix_sdk=debug")),
        );
        loom.add_alert_keyword("zebraglaze").await.unwrap();
        for failed in [
            loom.add_alert_keyword("zebrakiln").await,
            loom.remove_alert_keyword("zebraglaze").await,
        ] {
            let failed = failed.unwrap_err();
            assert!(!format!("{failed:?} {failed:#}").contains("zebra"));
        }
        let log = String::from_utf8(log.0.lock().unwrap().clone()).unwrap();
        assert!(log.contains("/pushrules/global/content/…"), "{log}");
        assert!(!log.contains("zebra"), "{log}");
    }

    /// Rules another client wrote about the same room, word or kind of chat
    /// are its own: no change here removes or rewrites them.
    #[tokio::test]
    async fn a_change_leaves_the_rules_of_other_clients_alone() {
        let (server, loom) = account().await;
        let room = room_id!("!pottery:loom.test");
        server.sync_joined_room(&loom.client, room).await;
        let foreign = json!({"rule_id": "org.other.noor_in_pottery", "default": false,
            "enabled": true, "actions": ["notify"], "conditions": [
                {"kind": "event_match", "key": "room_id", "pattern": room},
                {"kind": "event_match", "key": "sender", "pattern": "@noor:loom.test"}]});
        synced(&server, &loom, "override", foreign).await;
        let id = room.as_str();
        loom.set_mentions_only(id, true).await.unwrap();
        loom.set_muted(id, true).await.unwrap();
        loom.set_muted(id, false).await.unwrap();
        for level in [AlertLevel::Off, AlertLevel::Mentions, AlertLevel::All] {
            loom.set_default_alerts(false, level).await.unwrap();
        }
        loom.add_alert_keyword("kiln").await.unwrap();
        loom.remove_alert_keyword("kiln").await.unwrap();
        let rules: Vec<_> = sent(&server).await.into_iter().map(|(_, r, _)| r).collect();
        assert!(rules.iter().any(|r| r == "room/!pottery:loom.test"));
        assert!(rules.iter().any(|r| r == "override/!pottery:loom.test"));
        assert!(rules.iter().all(|r| !r.contains("org.other")), "{rules:?}");
    }

    /// A level is more than one rule. When the server takes the first and
    /// refuses the next, the rules are told as the server now has them.
    #[tokio::test]
    async fn a_change_that_fails_halfway_is_told_as_far_as_it_got() {
        let server = MatrixMockServer::new().await;
        let client = server.client_builder().build().await;
        let loom = crate::LoomClient::new(client, std::env::temp_dir());
        let answer = |path: &'static str, code: u16| {
            Mock::given(method("PUT"))
                .and(path_regex(path))
                .respond_with(ResponseTemplate::new(code).set_body_json(json!({
                    "errcode": "M_FORBIDDEN", "error": "no"})))
        };
        answer(r"/\.m\.rule\.encrypted/actions$", 200)
            .mount(server.server())
            .await;
        answer(r"/pushrules/", 403).mount(server.server()).await;
        let failed = loom.set_default_alerts(false, AlertLevel::Mentions).await;
        assert!(failed.is_err());
        // Encrypted groups are quiet now, so "All" would not be true.
        let rules = loom.alert_rules().await;
        assert_eq!(rules.groups, AlertLevel::Mentions);
        assert_eq!(rules.direct, AlertLevel::All);
    }

    #[tokio::test]
    async fn a_room_can_alert_for_mentions_only() {
        let (server, loom) = account().await;
        let room = room_id!("!pottery:loom.test");
        server.sync_joined_room(&loom.client, room).await;
        sent(&server).await;
        assert!(!loom.mentions_only(room.as_str()).await.unwrap());

        loom.set_mentions_only(room.as_str(), true).await.unwrap();
        assert_eq!(
            sent(&server).await,
            vec![(
                "PUT".to_owned(),
                "room/!pottery:loom.test".to_owned(),
                json!({"actions": []}),
            )]
        );

        synced(
            &server,
            &loom,
            "room",
            json!({"rule_id": room, "default": false, "enabled": true, "actions": []}),
        )
        .await;
        assert!(loom.mentions_only(room.as_str()).await.unwrap());
        loom.set_mentions_only(room.as_str(), false).await.unwrap();
        let gone = sent(&server).await;
        assert_eq!(
            (gone[0].0.as_str(), gone[0].1.as_str()),
            ("DELETE", "room/!pottery:loom.test")
        );

        // Turning it off never unmutes a muted room.
        synced(
            &server,
            &loom,
            "override",
            json!({"rule_id": room, "default": false, "enabled": true, "actions": [],
                "conditions": [{"kind": "event_match", "key": "room_id", "pattern": room}]}),
        )
        .await;
        assert!(!loom.mentions_only(room.as_str()).await.unwrap());
        loom.set_mentions_only(room.as_str(), false).await.unwrap();
        assert!(sent(&server).await.is_empty());
    }
}
