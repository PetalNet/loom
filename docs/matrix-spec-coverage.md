# Matrix Client-Server spec coverage in Loom

This is how much of the Matrix Client-Server spec Loom's UI can meet. It is the
living copy of the audit first written in issue #260, which was checked against
`1e673ef`. This copy was re-checked against `e8b08c1` on 23 December 2026.

**Summary.** Of 65 items, **37 are full, 21 partial and 7 missing** (the first
audit had 63 items: 19 full, 22 partial, 22 missing). Everyday messaging works:
text with HTML and Markdown, images, video, audio with an inline player, files,
location, replies, edits with an "Edited" mark, reactions, redactions, public
and private read receipts, typing in both directions, tags, marked-unread,
undecryptable messages with key-backup rescue, self-verification with recovery,
sign out, device management, profile editing, and sign-in by password, SSO or
OAuth. The gaps fall in three groups:

- **Information the core has but the UI does not draw.** Emote and notice
  styling, thread indicators and every state event. `RoomEvents` still skips
  every `kind == "state"` entry
  (`ui/lib/src/features/conversation/domain/room_events.dart:182`).
- **Room management that has no code at all.** Joining (other than by
  accepting an invite or following an upgrade). (Room settings, power levels,
  kick and ban arrived with #245, for Matrix's own rooms.)
- **Event types that show only a placeholder.** Calls, stickers and live
  location.

## How to read the table

"Rendered" means the timeline or inbox draws the item distinctly; the SDK
merely parsing it does not count. Paths are relative to the repo root.
Evidence names the file and the function or symbol, with a line number where
one was checked at `e8b08c1`. The symbol is the reference that lasts; line
numbers drift.

Short names used in the Evidence column:

| Short name | Path |
|---|---|
| core `lib.rs` | `core/src/lib.rs` |
| core `actions.rs` | `core/src/actions.rs` |
| core `account.rs` | `core/src/account.rs` |
| bridge API | `core/rust/src/api/loom.rs` |
| `session.dart` | `ui/lib/src/features/session/domain/session.dart` |
| `room_events.dart` | `ui/lib/src/features/conversation/domain/room_events.dart` |
| `conversation_page.dart` | `ui/lib/src/features/conversation/presentation/conversation_page.dart` |
| `message_parts.dart` | `ui/lib/src/features/conversation/presentation/message_parts.dart` |
| `html_body.dart` | `ui/lib/src/features/conversation/presentation/html_body.dart` |
| `matrix_adapter.dart` | `ui/lib/src/features/networks/matrix_adapter.dart` |
| `matrix_chat.dart` | `ui/lib/src/features/networks/matrix_chat.dart` |
| `account_devices.dart` | `ui/lib/src/features/settings/presentation/account_devices.dart` |
| `settings_page.dart` | `ui/lib/src/features/settings/presentation/settings_page.dart` |

The "Since #260" column says what changed since the first audit; empty means
the row's status is the same and only its references were refreshed.

## Coverage

| Item | Rendered | Sent | Status | Evidence | Notes | Issue | Since #260 |
|---|---|---|---|---|---|---|---|
| `m.text` | Yes | Yes | full | core `lib.rs:1881` `content_text` gives `"text"`; send core `lib.rs:1580` `send_text` through `markdown_message` (`lib.rs:1761`); UI `matrix_chat.dart` `send` | | | |
| `m.notice` | Partial | No | partial | core `lib.rs:1886` gives `"notice"`; `Event.kind` now carries it (`session.dart:285`, `room_events.dart:242`) but nothing in `conversation_page.dart` reads `kind` for it | Still drawn exactly like a normal text bubble. Nothing sends notices. | #233 | The kind now reaches the UI; the styling is not built. |
| `m.emote` | Partial | No | partial | core `lib.rs:1887` gives `"emote"`; carried in `Event.kind` as above, never drawn differently | The body shows without "* Name ..."; no `/me` command (no match for `/me` in `ui/lib`). | #233 | Same as notices. |
| `m.image` | Yes | Yes | full | core `lib.rs:1986` `media_info`; `message_parts.dart:91` `MediaView.isTile`, lightbox in `ui/lib/src/features/media/presentation/lightbox.dart`; send core `actions.rs:391` `send_media` (width, height, size), UI `matrix_chat.dart:140` `media` | Captions shown. | #119, #159 (closed) | |
| `m.video` | Yes | Yes | full | core `lib.rs:1986` `media_info` (duration, poster); send with duration, width and height in `send_media` | No thumbnail is generated on send (see the thumbnails row). | | |
| `m.audio` (incl. voice / `org.matrix.msc3245.voice`) | Yes | Yes | full | Inline player `message_parts.dart:153` `AudioPlayerTile` (`ui/lib/src/features/media/presentation/audio_player.dart:76`), duration and received waveform from core `lib.rs:2079` `waveform_bars`; recordings go out as `AttachmentInfo::Voice` with a duration and the waveform the recording bar drew (at most 100 levels, core `actions.rs` `audio_metadata` and `sent_waveform`), tested by `audio_metadata_survives_the_send_queue` | None in code. Not yet opened in Element. | #235 | Was partial: file chip, no player, no voice flag. |
| `m.file` | Yes | Yes | full | core `media_info`; row and download in `ui/lib/src/features/media/presentation/attachment_row.dart` `FileRow` | | #92 (closed) | |
| `m.location` | Yes | Yes | full | `geo_uri` in core `lib.rs` `entry` (`lib.rs:2324`); `conversation_page.dart:3573` `LocationCard`; send core `lib.rs:1606` `send_location`, UI `matrix_chat.dart:132` | | | |
| Formatted body (`org.matrix.custom.html`) | Yes | Yes | partial | core `lib.rs:1785` `html_body`; renderer `html_body.dart:321-452` (b/i/u/s/code/pre/a/h1-6/blockquote/lists/hr/tables/spoilers); send `text_markdown` in `markdown_message` | Inline `<img>` shows only its alt text (`html_body.dart:438`). `data-mx-color` and `font` colours are not applied. Formatting is not limited per network: italic can still be sent into an SMS-only chat. | #29 (closed); #240, #402 | |
| Edits (`m.replace`) | Yes | Yes | full | Send core `actions.rs` `ItemAction::Edit` (`tl.edit`), UI `matrix_chat.dart:99` `edit`; `edited` set in core `entry` (`lib.rs:2288`), carried in `Event.edited`, drawn as "Edited" under the bubble (`conversation_page.dart:3349`) | No edit history. | #234 (closed) | Was partial: no marker. |
| Redactions | Yes | Yes | full | core `content_text` gives `"redacted"`; "Message removed" in `room_events.dart:204`; send core `actions.rs:206` `ItemAction::Redact`, UI `matrix_chat.dart:96` `remove` | The UI never passes a `reason`. "Delete for me" is a separate Loom feature. | | |
| Reactions (`m.annotation`) | Yes | Yes | full | Aggregation in core `entry` (`lib.rs:2289-2300`); `ui/lib/src/features/conversation/presentation/tapback.dart`; send `ItemAction::React` (`toggle_reaction`), UI `matrix_chat.dart:82` `react` | Hidden on networks without reactions (`com.beeper.room_features`, core `lib.rs:3144` `reactions`). | #33, #35, #121 (closed); #69 (open, design) | |
| Replies (`m.in_reply_to`, fallback stripping) | Yes | Yes | full | core `lib.rs:1934` `strip_reply_fallback`; `mx-reply` dropped at `html_body.dart:321`; quote built in core `entry`, drawn by `message_parts.dart:403` `ReplyQuoteView`; send `ItemAction::Reply` (`send_reply`) | Missing originals are fetched (core `lib.rs:2092` `fetch_replies`). | #32, #151, #122 (closed); #350 (open, connector) | |
| Threads (`m.thread`) | No | No | missing | `thread_root` set in core `entry` (`lib.rs:2323`) and exposed on the bridge API (`loom.rs:183`), but `Event` has no thread field and the UI only compares it (`room_events.dart:140`); the timeline is the default `room.timeline()` (`lib.rs:1381`) | Thread replies show flat in the main timeline with no indicator or thread view; nothing sends `rel_type: m.thread`. | #31 (open, mocks only); #236 | |
| Polls (`m.poll.*`, `org.matrix.msc3381.*`) | Partial | Partial | partial | core `polls.rs` reads what a poll asks, its votes and its end from the room's own events (one vote a person, their latest valid one before an end by its creator or someone who could redact); core `lib.rs` `poll` builds `TimelineEntry.poll`; ignored voters dropped in `shown`; vote core `actions.rs` `ItemAction::Vote`, UI `matrix_chat.dart` `vote`; card `ui/lib/src/features/conversation/presentation/poll_card.dart`; question in previews and notifications (`poll_preview`) | MSC3381 (`org.matrix.msc3381.*`) polls are drawn and can be voted in; results of an undisclosed poll stay hidden until it ends. Creating and ending a poll are not built. Stable `m.poll.start` is still not shown: matrix-sdk-ui 0.20 drops it in `default_event_filter` and does not aggregate `m.poll.response`. | #237 | Was a "(poll)" placeholder. |
| Stickers (`m.sticker`) | Partial | No | partial | core `lib.rs:1904` gives `"sticker"` with the alt `body`; `media_info` only reads `as_message()` (`lib.rs:1989`), so stickers get no media | Shows as a text bubble with the sticker's alt text, not the image. | #238 | |
| Mentions (`m.mentions`) | Yes | Yes | full | Send core `text_message` (`Mentions::with_user_ids`, and `room` for a picked `@room`); autocomplete `ui/lib/src/features/composer/presentation/mentions.dart`, with `@room` where core `can_mention_room` allows it; render `mention_pill.dart` pills from `html_body.dart`, named by the saved contact, the room member or the Matrix ID (`mentionNamesProvider`, core `room_people`), never by the link's own words; highlight from core `TimelineEntry.mentions_me` (the account named in `m.mentions`, or a push-rule highlight; a room mention counts only through the push rules, so only from a sender allowed to notify the room) | `@room` is offered, and `m.mentions.room` sent, only in unbridged groups where the account's power level allows it. | #140 (closed, send); #239 | |
| Encrypted events / UTDs | Yes | Yes | full | core `content_text` gives `"utd"`; "Unable to decrypt this message" with a lock (`room_events.dart:202`, `conversation_page.dart:3146`); key-backup rescue core `lib.rs:2801` `rescue_utds`; the SDK encrypts sends in encrypted rooms | | | |
| `m.room.name` | Partial | Yes | partial | Current name in core `lib.rs:2983` `summarize`; change events become `"state"` (`lib.rs:1923-1925`) and are dropped at `room_events.dart:182` | Renamed from a Matrix group's details page when the power level allows (core `room_details.rs` `set_room_name`). | #114 (closed, unnamed rooms); #241, #244 | Could not be renamed. |
| `m.room.topic` | Yes | No | partial | core `room_details.rs` `room_details` (cleaned by `clean_topic`); UI `ui/lib/src/features/people/presentation/room_details.dart` `RoomAboutCard` on the chat's details page | Drawn as plain text, never as links. Can't set. | #244 | Was missing. |
| `m.room.avatar` | Partial | Yes | partial | core `lib.rs:2938` (room avatar, DM-peer fallback) | Set from a Matrix group's details page when the power level allows (core `room_details.rs` `set_room_avatar`), uploaded without the file's metadata (core `photo.rs`). | #44, #45 (closed), #118 (open); #241, #244 | Could not be set. |
| `m.room.member` (join/leave/invite/kick/ban/displayname/avatar) | Partial | No | partial | Core builds "X joined/left/was invited/was removed/was banned" (`lib.rs:1908-1921`) and "profile changed" (`lib.rs:1922`), but the UI drops `"state"` (`room_events.dart:182`) | Members are used for faces and mentions (core `lib.rs:1592` `mention_candidates`). Invite and leave are on a Matrix group's details page (core `room_details.rs` `invite_to_room`, `leave_room`, which leaves that one room only). Kick, ban (each with an optional reason) and an unban list are in core `moderation.rs`: on each person in the group profile's People list, and Room settings › Banned people; each asks first and names the full Matrix ID. If name-change notices are ever shown they must be opt-in. | #241, #245 | |
| `m.room.power_levels` | Yes | Yes | full | Core `moderation.rs` `room_powers` and `moderated_people` read the levels through the SDK; `set_role` grants member, moderator (50) or admin (100), never above this account's own level. Roles and the menu to change them are on each person in the group profile's People list (`reaction_people.dart`, `room_moderation.dart`). Edit and delete are checked in `actions.rs` (`ensure_may_change`) and in the message menu, which offers "Delete for everyone" on someone else's message only where the room allows it. Tested by the mock-server tests in `moderation.rs` and `ui/test/room_settings_test.dart` | Renaming, the photo, inviting and pinning are decided in `room_details.rs` and `pins.rs`, and an upgrade by its sender's power in `upgrade.rs`. Roles and their menu are for native Matrix rooms only: a bridged room shows none of this. Whether a room is bridged is decided from bridge state whose sender is this account's own bridge, or is vouched for and not outranked by this account, never from a member's profile fields; a doubt is settled toward Matrix. Stepping down from your own role is offered and warns when nobody could give it back. Custom levels and per-event levels have no UI. | #245 | Was missing. |
| `m.room.encryption` | Partial | Partial | partial | `encrypted` flag from the SDK's room state in the core's `summarize`; the chat header's lock and its card, and the line at the top of the details page of a chat on Matrix itself, read it with the core's `room_trust` and `bridge_host` (`ui/lib/src/features/conversation/domain/chat_trust.dart`); the SDK encrypts in encrypted rooms | The two always say the same, and claim nothing for a room read from the saved list or not joined yet. Can't enable; the enable event isn't shown. | #241, #244, #414 | Was not shown anywhere. |
| `m.room.tombstone` | Yes | No | partial | core `upgrade.rs`: `subscribe_room_move_until` and `join_successor` behind the banner `ui/lib/src/features/conversation/presentation/moved_banner.dart` | A tombstone counts only from a sender with the power to send it. The new room is joined only on the banner's Join, after a dialog that names it. If the tombstone names another room by then, nothing is joined and the dialog asks again about that one. The two are treated as one upgrade (`linked`) only when the new room's `m.room.create` names the old one back. The old room stays in the list, so its history stays within reach, and its settings are not carried over, except that the new room takes over a choice of Chats or Channels made by hand; the new chat has no link back to it. Can't upgrade a room. | #246 | Was missing. |
| `m.room.join_rules` | Yes | Yes | full | Group profile › Room settings › Who can join (`room_settings_page.dart`), core `moderation.rs` `set_join_rule`: public, invite, knock (room version 7+) and restricted to the room's spaces (version 8+). A space counts only when this account is in it and it lists the room with `m.space.child`, or whoever named it as parent could list it there; the confirmation names each space by ID and only those are sent. Asks first, naming the room ID and what the rule opens | Shown only to someone with the power to change it. `knock_restricted` is read but not set; asking to join and answering a knock are #241. | #245 | Was missing. |
| `m.room.history_visibility` | Yes | Yes | full | Room settings › Who can read history, core `moderation.rs` `set_history_visibility`; asks first, saying who can then read and that earlier messages may become readable | Shown only to someone with the power to change it. | #245 | Was missing. |
| `m.room.canonical_alias` | Yes | Yes | partial | Room settings › Address, core `moderation.rs` `set_room_alias`: registers the address in the directory (this account's server only; lowercase letters, digits, `-`, `_`, `.`), sets it as the main one and gives up the old one on this account's server when it led to this room. Still a display-name source: core `lib.rs` `cached_display_name` | Alternative addresses are kept but not edited. Joining by address is #241. | #245 | Was: not shown, can't be set. |
| `m.room.pinned_events` | Yes | Yes | full | core `pins.rs` (`subscribe_pins_until` over the SDK's pinned-events timeline, `set_pinned`); banner `ui/lib/src/features/conversation/presentation/pinned_banner.dart`; Pin and Unpin in the message menu (`message_menu.dart`), listed only when the power level allows | A tap scrolls to the message, reading at most 20 pages back; a text pinned further back opens in full from the banner's copy, and anything else says it is too far back. At most 100 pins. A chat's "Pin" in the inbox is still the `m.favourite` tag. | #247 | |
| `m.room.create` (room types, spaces) | Partial | No | partial | `is_space` core `lib.rs:3106`; spaces left out of chats and people lists (`ui/lib/src/features/people/domain/people_book.dart:115`) | Only used to hide spaces. Channels come from Beeper's bridge metadata (`is_channel`, core `lib.rs:3051`, from `bridge_info`), not room types. | #42, #103 (open, Beeper channels); #248 | |
| Read receipts `m.read` | Yes | Yes | full | Send core `actions.rs:255` `mark_read`, UI `matrix_adapter.dart:58` `markRead`; readers in core `entry` (`read_receipts`), drawn as reader faces and read state (`room_events.dart` `_event`) | | #34, #116 (closed) | |
| `m.read.private` | No | Yes | full | `mark_read(private)` sends `ReceiptType::ReadPrivate` (core `actions.rs:273-290`); the "Private Matrix receipts" setting drives it, app wide (`settings_page.dart:398`) and per chat account (`ui/lib/src/features/settings/presentation/chat_accounts.dart:688`), read in `matrix_adapter.dart:60` and for notification "mark read" in `ui/lib/src/features/push/application/push.dart:1022` | Private receipts are never shown to anyone, by design. | #250 | Was missing: no Dart caller. |
| Fully-read marker (`m.fully_read`) | Yes | Yes | full | `mark_read` sets the marker with every read (core `actions.rs` `mark_read`, tested by `mark_read_falls_back_to_own_event_and_batches_peer_receipts`). A chat reads it back as it opens (core `actions.rs` `fully_read`, test `fully_read_is_the_marker_the_server_holds`) and draws an accent "New" line above the first message from someone else since, so the line is in the same place on every device. The line is the timeline's one divider (`timeline_divider.dart` `newLineAbove`, `gapAbove`), so it joins the day or network divider at the same row, and it folds away on sending (from further up in history, once the reader is back at the newest message) or on leaving the chat. | A marker older than the history loaded so far draws no line until that history is paged in. | #250 | Was partial: the marker was sent but never read back. |
| Typing (`m.typing`) | Yes | Yes | full | Receive core `lib.rs:1533` `subscribe_typing`, typing bubble in `conversation_page.dart`; send core `actions.rs:298` `send_typing`, driven by `ui/lib/src/features/conversation/application/outgoing_typing.dart` and the typing setting (`settings_page.dart:393`) | | #24, #249 (closed) | Was partial: never sent. |
| Presence | Yes | Partial | partial | Receive core `presence.rs` `subscribe_presence_until` (asks `/presence/{userId}/status` once, then follows `m.presence` from /sync), shown as "Online" or "Active on Matrix · 12m" in a direct Matrix chat's header (`chat_header.dart` `_HeaderStatus`, `ui/lib/src/features/conversation/application/presence.dart`). Send core `account.rs:25` `set_ghost_presence` sets this account online or offline for Ghost Mode (`ui/lib/src/features/ghost/ghost_store.dart` `_presence`) | Only online and a last-active time are taken; the status message is never read. A server with presence off shows nothing. Not shown for groups, bridged chats or ignored people, or anywhere but the chat header. This account can't set a status message or "unavailable". Not yet checked against a live Synapse with presence on. | #251 | Was missing. |
| `m.tag` (`m.favourite`, `m.lowpriority`) | Yes | Partial | partial | core `actions.rs` `set_low_priority`; `m.favourite` is only read; pin order core `lib.rs:3341` `apply_favourites_order` | | #115 (closed) | |
| `m.direct` | Yes | Yes | full | read: core `lib.rs` (`room.is_direct()` plus Beeper bridge overrides, and `is_unlisted_direct` for an unnamed private room of two it leaves out); written by `start_direct_chat` (core `rooms.rs`) | A chat started from New chat is created `is_direct` and added to `m.direct`. | #243 | |
| `m.ignored_user_list` | No | No | missing | no match for `ignore_user` or `ignored_user` | | #252 | |
| `m.marked_unread` / `com.famedly.marked_unread` | Yes | Yes | full | core `actions.rs:384` `mark_unread`; cleared in `mark_read` (`actions.rs:260`); `marked_unread` core `lib.rs:3104` | | | |
| Push rules | Yes | Yes | partial | Room mute through `notification_settings` (core `actions.rs` `set_muted`); in-app notices follow push rules (core `actions.rs` `install_notice_handler`, test `in_app_notifications_follow_push_rules`). Account defaults for chats of two people and larger ones (all, mentions and keywords, off), keywords and a room's mentions-only rule: core `actions.rs` `alert_rules`, `set_default_alerts`, `add_alert_keyword`, `remove_alert_keyword`, `set_mentions_only` (tests `alert_rule_tests`, a mocked server); UI `AccountAlertControls` in `ui/lib/src/features/push/presentation/notification_settings.dart` and the chat's settings in `route_settings_page.dart` | "Off" for a kind of chat is an override rule of Loom's own (`dev.petalnet.loom.direct_off`, `dev.petalnet.loom.groups_off`, matching the room's member count): every client and the push gateway obey it, but Element's settings do not list it. Rules changed on another client show the next time the page opens. Rules per person and per network are #429. | #253 | Was room mute only. Not yet checked against Element on a live account. |
| Spaces (`m.space.child` / `m.space.parent`) | No | No | missing | no match for `space_child`, `m.space` or `SpaceRoomList` | Spaces are only hidden (row above). | #42, #103 (Beeper channels only); #248 | |
| Knocks | No | No | missing | Only `KnockAccepted` shown as "joined" text (core `lib.rs:1912`) | No knock, or accepting a knock. | #242 | |
| Invites (accept/decline) | Yes | Yes | full | Core `summarize_in` and `unanswered_invite` (`inviter`, and no avatar, bridge or people for an unanswered invite); `accept_invite` and `decline_invite` (core `actions.rs`); the Chats list's Invites view and envelope (`ui/lib/src/features/inbox/presentation/view_switcher.dart`); `InviteView` on the chat screen (`ui/lib/src/features/conversation/presentation/invite_view.dart`) | An invite, to a room or a space, is never joined automatically and nothing of its room is fetched before Accept. It posts no notification. Decline leaves and forgets; Ignore in the menu also ignores the sender. Knocking is the row above. | #242 | |
| Calls (`m.call.*`, MatrixRTC) | Placeholder | No | missing | Room-list fallback preview "Call" (core `lib.rs:2785`); timeline call events fall to `"(unsupported event)"` (`lib.rs:1926`) | Matrix calls are wanted, as a later feature. Today the call button only hands the phone number to the phone app. | #254, #397 | |
| Key verification | Partial | Partial | partial | Self SAS: core `actions.rs:810-940`, one screen for it in `ui/lib/src/features/verification/presentation/verification_page.dart` with `verify_sheet.dart` | No verifying other users. | #48, #49, #415 (closed); #257, #414 | Device verification now has one screen (#415). |
| Cross-signing / key backup / recovery | Partial | Partial | partial | core `lib.rs:1619` `recover`, UI `verification_page.dart:39` and `ui/lib/src/features/verification/presentation/onboarding.dart:133`; status core `lib.rs:1664` `e2ee_status` | `auto_enable_cross_signing: false`, `auto_enable_backups: false` (core `lib.rs:538-540`); no setup of a new recovery key or cross-signing. | #48 (closed); #257 | |
| Authenticated media (v1.11) | Yes | Yes | full | core `actions.rs:602` `media_bytes` through SDK `get_media_content`, which uses `/v1/media` when the server supports it | Path inherited from the SDK; not runtime-verified here. | | |
| Thumbnails | Partial | No | partial | Server thumbnail (crop) for plain sources only (core `actions.rs:610-619`); sender `thumbnail_source` used in `media_info` | Encrypted media always downloads the full file; `send_media` sets no thumbnail, so sent videos show a black play tile elsewhere. | #258 | |
| Encrypted files (`EncryptedFile`) | Yes | Yes | full | Decrypt in `media_bytes`; encrypt through `send_attachment` and the send queue in `send_media` | | | |
| Sync (v3 vs sliding) | Yes | n/a | full | v3 `sync_once` loop, core `lib.rs:805` `start_sync` and `lib.rs:366` | Sliding sync is not used: Beeper's sliding sync omits bridged rooms (comment at `lib.rs:801`). | #13 (open, perf); #14, #16 (closed) | The unused sliding-sync setup is gone. |
| Login: password | Yes | n/a | full | core `lib.rs:559` `discover_login`, `lib.rs:734` `login_password`; UI `ui/lib/src/features/auth/presentation/login_page.dart` | Beeper email code signs in with a JWT (core `lib.rs:712` `login_jwt`). | | |
| Login: SSO | Yes | n/a | partial | core `signin.rs` `begin` and `finish`; `discover_login` reports `browser` and the identity providers; buttons in `ui/lib/src/features/auth/presentation/login_page.dart` | The page opens in the browser and returns to `signin.html`. Not offered on Android: its login token has no PKCE, and any app can claim Loom's URL scheme. Never used on a server that advertises OAuth. | #255 | Was missing. |
| Login: `m.login.token` | Yes | n/a | full | core `signin.rs` `finish` ends an SSO sign-in with `login_token` | No QR sign-in. | #255 | Was missing. |
| Login: OAuth 2.0 (MSC3861) | Yes | n/a | full | core `signin.rs`: authorization code with PKCE, dynamic client registration, refresh tokens kept in the session record (`TokenKeeper`) | The only browser sign-in for a server that has it, with no fallback to SSO. Not over plain `http`. Account management links and QR sign-in are not offered. | #255 | New row. |
| Room creation | n/a | Yes | full | core `rooms.rs`: `start_direct_chat`, `create_group`, `find_people`; `ui/lib/src/features/people/presentation/directory_page.dart`, `new_group_page.dart` | New chat starts a direct chat with a typed Matrix ID, a homeserver directory result or a Matrix contact, reusing the chat that already exists (listed in `m.direct`, with them in it and nobody else), and has New group (name, optional photo, people). Both are end-to-end encrypted. IDs are taken only strictly written; a group photo is uploaded without its metadata (core `photo.rs`). | #243 | |
| Search | Partial | n/a | partial | `core/src/search.rs` `search_messages` sends `POST /search` only for joined rooms known not to be encrypted (one whose encryption is unknown is kept from the server) and drops results from other rooms, redacted or hidden messages, ignored people and edits not by the message's author; `ui/lib/src/features/people/presentation/contact_search_page.dart` searches one contact's chats from their page and opens the chat on a hit | Encrypted rooms are searched only over what is loaded on the device, and the page says so. Inbox search is still client-side over names and previews; there is no search across every chat's messages. | #256 | Server search and a per-contact message search were added. |
| Notifications / push | Yes | n/a | full | Pusher (UnifiedPush) core `actions.rs:546` `set_pusher`; resolve `actions.rs:631` `notification`; Android conversation notifications with avatars, pictures and inline reply, and web notifications, in `ui/lib/src/features/push/application/push.dart` | | #123, #95 (closed) | Was partial: bare Android notifications, no web. |
| Live location (MSC3489 beacons) | No | No | missing | `MsgLikeKind::LiveLocation` falls to `"(unsupported message)"` (core `lib.rs:1906`) | | #262 | |
| Unread counts | Yes | n/a | full | `num_unread_messages` core `lib.rs:3092` | | | |
| Back-pagination (`/messages`) | Yes | n/a | full | core `lib.rs:1571` `paginate_back`, UI `matrix_chat.dart:61` `older` | | #19 (closed); #100 (open, perf) | |
| Send queue / txn IDs / local echo | Yes | Yes | full | core `lib.rs:2158` `send_label`, upload progress `lib.rs:2177`; retry and cancel in `item_action` (`actions.rs:123`) | | #20 (closed) | |
| Logout / device management | Yes | Yes | full | core `account.rs:77` `account_devices`, `:92` `rename_session`, `:105` `revoke_session`, `:142` `logout_here`; UI `account_devices.dart` ("Sign out here" with a confirmation, "Sign out another device?") | | #259 (closed); #411, #412 (open, redesign) | Was missing. |
| Own profile (displayname/avatar) | Yes | Yes | full | core `account.rs:40` `account_profile`, `:47` `update_display_name`, `:57` `update_avatar`; UI `account_devices.dart:232` and `:280` | | #259 (closed) | Was missing. |
| URL previews | Yes | n/a | partial | Loom's own preview service, `ui/lib/src/features/media/data/link_preview_service.dart` | Doesn't use the spec's `/preview_url`; this is deliberate. | #172 (closed) | |
| Draft sync | No | No | missing | Drafts are kept on the device only (`matrix_chat.dart:66` `save`); `draft` in `core/src` is only a comment | Sign out has to warn that unsent drafts are lost (`account_devices.dart:374`). | #413 | New row, from the 23 December review. |

Non-spec extensions the code also handles (not counted): Beeper
`com.beeper.message_send_status` (`core/src/bridged.rs`), `m.bridge` /
`uk.half-shot.bridge` (core `lib.rs:2404` `bridge_info`), `com.beeper.inbox.done`
archive (core `actions.rs:316` `set_archived`), `com.beeper.room_features`, and
Loom's "Delete for me" account data `dev.petalnet.loom.hidden_events` (core
`actions.rs:483` `hide_for_me`).

## Child issues, checked against the code

Finished, and closed on GitHub:

- #234 edited marker
- #249 sending typing
- #259 logout, device list and profile editing
- #415 one place for device verification

Open on GitHub, but the code shows the original request is met:

- #235 audio player and voice flag. The player, the duration and the
  `org.matrix.msc3245.voice` flag are in, and a sent voice note carries the
  recorder's waveform. What is left is opening a Loom voice note in Element.
- #250 private read receipts and fully-read marker. The private receipt setting
  works, the marker is sent, and a chat draws the "New" line from it.

Open, with only the plumbing done:

- #233 emotes and notices. `Event.kind` reaches the UI; nothing draws it.

Not on main yet: #236 (threads) and #262 (live location).

## Rules from the 23 December review that apply to these rows

- If something does not work, do not show it. No placeholder or greyed-out
  controls for the missing rows.
- Encryption and verification status should be much more prominent (#414).
  Not knowing whether a chat is encrypted was named as a main reason to want
  Loom.
- Do not notify on every name change. Name-change notices, if they exist at
  all, are opt-in (#241).
- Sign out belongs at the top with the account information, as one full log
  out, and still asks for confirmation (#411, #412).
- Profile photo and display name are edited in the top profile header, like
  the contact screen (#411).
- Loom should detect what each bridge can and cannot do and apply those limits
  everywhere, not only for reactions (#402).
- Matrix calls are a later feature, not a forgotten one (#254).
- One onboarding mode should let people use Loom as a plain chat app; toggles
  decide how much of the Matrix and encryption surface is shown (#446).

## Unverified, and how to check

- **Thread replies:** whether `send_reply` inside a thread keeps the `m.thread`
  relation. Reply in Loom to a message inside a thread and inspect the event
  in Element.
- **Authenticated media:** marked full because the SDK picks the `/v1/media`
  path; not tested against a live server.
- **Voice notes in Element:** the voice flag is covered by a unit test on the
  sent content, not by opening a Loom voice note in Element.
