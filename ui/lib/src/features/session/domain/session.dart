import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:freezed_annotation/freezed_annotation.dart";
import "package:http/http.dart" as http;

import "../data/dto.dart";

export "../data/dto.dart";

part "session.freezed.dart";

/// A poll as it is written (#237): how many of its answers one person may
/// choose, and whether everyone's votes show before it ends.
typedef PollDraft = ({
  String question,
  List<String> answers,
  int maxSelections,
  bool disclosed,
});

/// What a linked page says about itself (#172). `url` is where the link
/// ends up, after redirects and without trackers, `removed` names the
/// trackers taken out, and `image` is downloaded. `lookalike` names the
/// site a lookalike link imitates; such a preview has no title or image.
@Freezed(makeCollectionsUnmodifiable: false)
abstract class LinkPreview with _$LinkPreview {
  const factory({
    required Uri url,
    required List<String> removed,
    String? lookalike,
    String? title,
    String? siteName,
    Uint8List? image,

    /// The site's icon, for the card's source row.
    Uint8List? icon,
  }) = _LinkPreview;
}

/// The device from the account record, available before sync resumes.
abstract interface class RestoringDevice {
  String? get restoringDeviceId;
}

/// The server could not be reached, or could not answer.
class ServerUnreachable implements Exception {
  const new();
}

/// A chat now leads to another room than the one the user agreed to join.
/// Nothing was joined; [to] is where it leads now.
class SuccessorChanged implements Exception {
  const new(this.to);
  final RoomMove to;
}

/// What a Matrix account can do to a room from its details page (#244). A
/// session that is not one has no such controls, so the page shows none.
abstract interface class RoomControl {
  /// The room's topic, as plain text that is safe to draw, and which of the
  /// changes below this account's power level allows.
  Future<RoomDetails> roomDetails({required String roomId});

  /// Renames the room for everyone in it. [was] is the name it was typed
  /// over: when the server has another by now, nothing is sent and that one
  /// is returned.
  Future<String?> setRoomName({
    required String roomId,
    required String name,
    required String was,
  });

  /// Sets the room's photo for everyone in it; [bytes] is a PNG or JPEG.
  Future<void> setRoomAvatar({
    required String roomId,
    required List<int> bytes,
  });

  /// Emits when who is in the room, who asks to join it, its power levels,
  /// its topic or its encryption change: [roomDetails] and
  /// [RoomModerator.moderatedPeople] may answer differently. Also emits
  /// once as soon as it is listening.
  Stream<void> roomChanges({required String roomId});

  /// Sets the room's topic for everyone in it, or takes it away with an
  /// empty one. [was] is the topic it was typed over: when the server has
  /// another by now, nothing is sent and that one is returned, empty when it
  /// was taken away.
  Future<String?> setRoomTopic({
    required String roomId,
    required String topic,
    required String was,
  });

  /// Turns on end-to-end encryption in the room, for everyone and for good:
  /// only ever for the user's own yes. The room is encrypted once its row
  /// says so, which can be a little after this completes.
  Future<void> enableEncryption({required String roomId});

  /// Invites the Matrix account [userId] to the room.
  Future<void> inviteToRoom({required String roomId, required String userId});

  /// Leaves the room. It is gone from the room list when this completes,
  /// or soon after on a slow connection.
  Future<void> leaveRoom({required String roomId});

  /// The room's pinned messages (`m.room.pinned_events`, #247), oldest
  /// message first, and whether this account may pin: now and whenever
  /// either changes. Each message is one line that is safe to draw.
  Stream<RoomPins> pins({required String roomId});

  /// Pins the message [eventId] for everyone in the room, or unpins it.
  Future<void> setPinned({
    required String roomId,
    required String eventId,
    required bool on,
  });

  /// Where this chat went when its room was upgraded (#246), or null while
  /// it has not moved: now and whenever that changes. Only an upgrade made
  /// by someone allowed to make it counts.
  Stream<RoomMove?> roomMove({required String roomId});

  /// Joins the room that replaced [roomId] and completes with its ID. Only
  /// ever for the user's own tap: nothing joins an upgraded room unasked.
  /// [confirmed] is the ID of the room the user agreed to. Where the chat
  /// leads is read again, and when that is another room this joins nothing
  /// and throws [SuccessorChanged].
  Future<String> joinSuccessor({
    required String roomId,
    required String confirmed,
  });
}

/// A session that can say whether another Matrix account is online (#251).
abstract interface class PresenceSource {
  /// What [userId]'s server says of them: once it has answered, and on
  /// every change. Null when there is nothing to show: the server keeps no
  /// presence or would not say, or this account ignores them. It is their
  /// server's claim, so it never carries more than online and a time.
  Stream<PersonPresence?> presence({required String userId});
}

/// The sync status once the server keeps refusing this device's encryption
/// keys: its key store has fallen behind the server (a restored backup, a
/// copied browser profile) and nothing on the device can catch it up. Sync
/// has stopped for good, and only signing in again starts it (#333).
const staleKeys = "stale-keys";

/// The sync status once the server has refused this session for good: it was
/// signed out from another device, or the server let it run out (#255). Sync
/// has stopped here too.
const signedOut = "signed-out";

/// The sync status while the core asks the server again after a failed sync.
/// Between such tries the status is the failure, which also starts with
/// "error": there is no connection in either.
const reconnecting = "error: reconnecting";

/// Whether sync stopped with [status] for good, until someone signs in again.
bool syncEnded(String? status) => status == staleKeys || status == signedOut;

/// What the SDK holds about the people in a chat, for its lock (#414). A
/// session without it cannot check anyone, and its chats say so.
abstract interface class RoomTrustSource {
  /// Everyone else who has joined or been invited to [roomId] and whether
  /// the SDK's identity for each is verified, with this device's own keys.
  Future<RoomTrust> roomTrust({required String roomId});

  /// Emits when anyone's identity or sessions change, when someone joins,
  /// leaves or is invited, and when the answer stops or starts being about
  /// now: [roomTrust] may answer differently. A live session also emits
  /// once as soon as it is listening.
  Stream<void> trustChanges();
}

/// Starting chats on Matrix (#243): a direct chat with one person, or a new
/// group. Both are end-to-end encrypted from the start.
abstract interface class RoomStarter {
  /// The people [term] finds: the owner of a Matrix ID typed in full first,
  /// then the homeserver's user directory. `name` is the user ID for someone
  /// without a display name. Never lists this account.
  Future<List<Typer>> findPeople({required String term});

  /// The room of the direct chat with [userId]: the one this account
  /// already has with them, or a new one they are invited to.
  Future<String> startDirectChat({required String userId});

  /// Creates a private group named [name], with [avatar] (a PNG or JPEG) as
  /// its photo, and invites [invite]. Returns its room.
  Future<String> createGroup({
    required String name,
    required List<String> invite,
    Uint8List? avatar,
  });
}

/// The Matrix bots that bridges are managed by messaging (#437).
///
/// What a bot or anyone else says of itself decides nothing here. A bot is
/// known by its Matrix ID, and that comes from this account's own bridge
/// state or from the person.
abstract interface class BridgeBots {
  /// The bots of this account's own bridges, whether or not it has a chat
  /// with them yet.
  Future<List<OwnBridgeBot>> ownBridgeBots();

  /// The networks whose bridge is down, by this account's own bridge state.
  Future<List<BridgeDown>> bridgesDown();

  /// Whether the server says [roomId] holds nobody but this account and
  /// [userId], invited people included. Throws when it can't be asked.
  Future<bool> onlyBotIn({required String roomId, required String userId});

  /// The room of the chat with [userId] alone: the one this account already
  /// has, an encrypted one first, or a new encrypted one. An unencrypted one
  /// that outsiders could come to read is passed over.
  Future<String> botChat({required String userId});

  /// Sends [command], one line, to the bot [userId] exactly as it stands. The
  /// server is asked first who is in the chat, and nothing is sent when
  /// someone else is, when the chat was shown as [encrypted] and is not, when
  /// it is unencrypted and outsiders could read it, or when the server does
  /// not answer soon.
  Future<BotCommand> sendBotCommand({
    required String roomId,
    required String userId,
    required String command,
    required bool encrypted,
  });
}

/// Running a Matrix room (#245): who may join it and read its history, its
/// address, people's roles, answering requests to join, and removing or
/// banning someone. What this account may do comes from the room's power
/// levels, and the core checks them again before every change.
abstract interface class RoomModerator {
  /// What this account may do in [roomId], and the room's access settings.
  Future<RoomPowers> roomPowers({required String roomId});

  /// Everyone joined, invited, asking to join or banned in a Matrix room,
  /// highest role first. Fails for a bridged room.
  Future<List<RoomPerson>> moderatedPeople({required String roomId});

  /// [rule] is "public", "invite", "knock" or "restricted". For
  /// "restricted", [spaces] are the room IDs of the spaces the person was
  /// shown and agreed to let in, from [RoomPowers.restrictedSpaces]; the
  /// core sends the rule only for spaces it still verifies.
  Future<void> setJoinRule({
    required String roomId,
    required String rule,
    List<String> spaces = const [],
  });

  /// [visibility] is "shared", "invited", "joined" or "world_readable".
  Future<void> setHistoryVisibility({
    required String roomId,
    required String visibility,
  });

  /// Sets the room's main address (`#name:server`, or just the name), or
  /// with null removes it. Returns the address now set.
  Future<String?> setRoomAlias({required String roomId, String? alias});

  /// [role] is "member", "moderator" or "admin".
  Future<void> setRole({
    required String roomId,
    required String userId,
    required String role,
  });

  /// Lets in someone who asks to join, by inviting them. False, with
  /// nothing sent, when they no longer ask.
  Future<bool> acceptKnock({required String roomId, required String userId});

  /// Turns down someone who asks to join; they may ask again. False, with
  /// nothing sent, when they no longer ask.
  Future<bool> declineKnock({
    required String roomId,
    required String userId,
    String? reason,
  });
  Future<void> kick({
    required String roomId,
    required String userId,
    String? reason,
  });
  Future<void> ban({
    required String roomId,
    required String userId,
    String? reason,
  });
  Future<void> unban({required String roomId, required String userId});
}

/// A message's thread: its room, and the event ID of the thread's root (#236).
typedef ThreadRef = ({String room, String root});

/// Device-local widget storage, available to verified sessions.
abstract interface class PieceStorage {
  Future<String?> pieceState(String fingerprint, {String? update});
}

/// Encrypted structured messages with a readable Matrix fallback.
abstract interface class AgentMessages {
  Future<void> sendAgentMessage({
    required String roomId,
    required String body,
    required String field,
    required String data,
    String? replyTo,
  });
}

/// Reading, sending and acting on messages, in the chat of each room or in one
/// thread of it. An item ID holds only for the view its timeline came from.
abstract interface class RoomMessages {
  /// A chat's timeline has each thread's summary on its root and no replies
  /// in threads. A thread's has the root, once history reaches back to it,
  /// and the replies.
  Stream<List<TimelineEntry>> timeline({required String roomId});

  /// Loads older messages. True once there are none, which a thread can take
  /// back when a sync leaves some of its replies out.
  Future<bool> paginateBack({required String roomId, required int count});
  Future<void> sendText({required String roomId, required String body});

  /// Shares a location as m.location; [geoUri] is an RFC 5870 `geo:` URI
  /// and [body] the plain-text fallback other clients show.
  Future<void> sendLocation({
    required String roomId,
    required String body,
    required String geoUri,
  });
  Future<void> react({
    required String roomId,
    required String itemId,
    required String key,
  });
  Future<void> edit({
    required String roomId,
    required String itemId,
    required String body,
  });

  /// Votes in a poll for the answers with these IDs, replacing this
  /// account's earlier vote; none takes the vote back (#237).
  Future<void> vote({
    required String roomId,
    required String itemId,
    required List<String> answers,
  });

  /// Starts a poll in the room (#237).
  Future<void> sendPoll({required String roomId, required PollDraft poll});

  /// Ends a poll this account started or, as someone who may delete other
  /// people's messages there, anyone's.
  Future<void> endPoll({required String roomId, required String itemId});

  /// Marks the view read up to the event [upTo], or its newest, with a read
  /// receipt, private when [private] (#250). For a chat that also moves the
  /// fully-read marker and clears its unread count. Throws
  /// [ServerUnreachable] when it is worth sending again later.
  Future<void> markRead({
    required String roomId,
    bool private = false,
    String? upTo,
  });

  /// [itemId] is the original's item ID or, when it has one, its event ID.
  Future<void> reply({
    required String roomId,
    required String itemId,
    required String body,
  });

  /// "Delete for me": hides a message on this account's devices only; the
  /// list lives in account data and nothing is sent to the room.
  Future<void> hideForMe({required String roomId, required String itemId});

  /// Removes a sent message (redaction) for everyone.
  Future<void> redact({required String roomId, required String itemId});

  /// Re-sends a failed message with its original transaction ID, so a send
  /// that actually reached the server is never duplicated.
  Future<void> retry({required String roomId, required String itemId});

  /// Re-sends this account's failed tapback [key] on the item.
  Future<void> retryReaction({
    required String roomId,
    required String itemId,
    required String key,
  });

  Future<void> sendMedia({
    required String roomId,
    required List<int> bytes,
    required String filename,
    required String mimetype,
    String? caption,
    int? width,
    int? height,

    /// A video's length, sent as `info.duration`.
    int? durationMs,

    /// A recorded voice note's loudness over time, each level from 0 to 1.
    List<double>? waveform,

    /// A video's poster frame or a downscaled photo, sent beside the file
    /// so other clients show it without downloading everything.
    MediaThumbnail? thumbnail,

    /// The message it answers: its item ID or, when it has one, its event ID.
    String? replyTo,
  });
}

/// Messages that can be sent on to another chat.
abstract interface class Forwarding {
  /// Sends the message [itemId] of [roomId] to the chat [toRoom] as a new
  /// message: no reply or thread, nobody mentioned, and its file uploaded
  /// again, so it is encrypted exactly when [toRoom] is.
  Future<void> forward({
    required String roomId,
    required String itemId,
    required String toRoom,
  });
}

/// An account whose rooms can have threads (#236).
abstract interface class Threads {
  /// The messages of the thread under [root], in the room each call names.
  RoomMessages inThread(String root);

  /// The root of the thread a message is in, or null when it is in none.
  /// Asks the server for a message this device lacks.
  Future<String?> threadOf({required String roomId, required String eventId});
}

abstract interface class LoomSession implements RoomMessages {
  String userId();
  Stream<String> startSync();
  Stream<List<RoomSummary>> rooms();

  /// Asks the homeserver for messages containing [term] in [rooms], newest
  /// first (#256); [nextBatch] is the last page's, for older hits. A server
  /// can only read rooms that are not encrypted, so only those are asked
  /// about, and the page names them: the rest are searched from what is
  /// loaded on this device.
  Future<MessageSearchPage> searchMessages({
    required List<String> rooms,
    required String term,
    String? nextBatch,
  });

  /// Fetches the newest events of every room the inbox has no preview or
  /// time for yet, so its row fills in without being opened. A call during
  /// a fill makes it go round again for rooms that arrived since.
  Future<void> fillPreviews();
  Future<void> recover({required String recoveryKey});

  /// Turns encryption on for an account no client has set it up for and
  /// returns the new recovery key (#257). [password] answers a server that
  /// asks for the account password first; [approved] says the person has
  /// approved the new keys on the page an earlier call named.
  Future<RecoverySetup> setupRecovery({
    String? password,
    bool approved = false,
  });
  Future<E2eeStatus> e2EeStatus();

  /// Has the message keys uploaded that are not in the key backup yet, for a
  /// limited time while this is listened to, and emits how that stands.
  Stream<KeyUpload> keyUpload();

  /// Verifying this device against the account's other devices, or null
  /// when the session has no devices to verify against (the offline
  /// preview).
  DeviceVerification? get verification;

  /// Starting new Matrix chats and groups, or null when the session has no
  /// homeserver to create them on (the offline preview).
  RoomStarter? get roomStarter;

  /// The bots of the bridges this account manages.
  BridgeBots get bridgeBots;

  /// Room settings and moderation, or null when the session has no
  /// homeserver to change them on (the offline preview).
  RoomModerator? get moderator;

  /// Whether this account can be woken by pushes, so signing in to it
  /// registers this device for them. False for the offline preview.
  bool get receivesPushes;

  /// Whether this account keeps anything on this device (its cache, keys
  /// and unsent attachments) that sign-out has to review and clear. False
  /// for the offline preview.
  bool get storesOnDevice;

  /// Chats decrypted so far while history recovers, as `[done, total]`, or
  /// null when nothing is recovering.
  Future<List<int>?> historyProgress();

  /// A restored session holds its sync back until the first frame is
  /// painted (#287); this lets it go. Does nothing once it runs.
  void resumeAfterPaint();

  /// Messages to notify about while the app is open (#95).
  Stream<InAppNotice> get notices;

  /// This account's avatar, a source for [mediaBytes].
  Future<String?> ownAvatar();

  /// The newest event the server has given the room.
  Future<String?> newestEvent({required String roomId});

  /// Starts or stops this account's typing notice in the room (#249).
  Future<void> sendTyping({required String roomId, required bool typing});

  /// Chat-row long-press (stock1, 4). Low is `m.lowpriority`, Mute is the
  /// room's push rule, and Mark unread sets `m.marked_unread`, so each follows
  /// the account to other clients.
  Future<void> setLowPriority({required String roomId, required bool on});

  /// Beeper's Archive (`com.beeper.inbox.done`); new activity brings the
  /// chat back to the inbox, as in Beeper.
  Future<void> setArchived({required String roomId, required bool on});

  /// Has every room name the members who may be agents: those that match one
  /// of [rules] or are one of [users] ([RoomSummary.agentMembers]).
  Future<void> watchAgents({
    required List<String> rules,
    required List<String> users,
  });

  /// The account's contacts combined or split by hand, as JSON (#111).
  Future<String> peopleLinks();

  /// The room's unsent draft as it travels with the account, sealed so only
  /// this account's verified devices can read it (#413); null when the
  /// account holds none. The JSON is `RoomDrafts`'s.
  Future<String?> readDraft({required String roomId});
  Future<void> writeDraft({required String roomId, required String data});

  /// The same as [readDraft], asked of the server, which can have one that no
  /// sync has brought here yet.
  Future<String?> fetchDraft({required String roomId});

  /// Whether the account still has the identity this device was verified for,
  /// asked of the server. Its other devices can't read what is written under
  /// one it had before.
  Future<bool> identityIsPublished();

  /// Who wrote the message a draft replies to and what it says, for a draft
  /// that only names it; null where it can't be shown.
  Future<ReplyQuote?> quotedMessage({
    required String roomId,
    required String eventId,
  });

  /// A room whenever a sync brings a new draft for it, and null when any
  /// room's may be new, or readable only now that this device is verified.
  Stream<String?> draftChanges();

  /// The people typing in the room right now, never this account; a new
  /// list on every change.
  Stream<List<Typer>> typing({required String roomId});

  /// The people who can be @mentioned in the room, sorted by name: its
  /// members other than this account and the bridge's bots (#140).
  Future<List<Typer>> mentionCandidates({required String roomId});

  /// Everyone joined to the room by their own name in it, this account and
  /// bots included, or their Matrix ID: who a mention names (#239).
  Future<List<Typer>> roomPeople({required String roomId});

  /// Whether "@room" can be offered in the room (#239): a Matrix group
  /// where this account's power level lets it notify everyone.
  Future<bool> canMentionRoom({required String roomId});
  Future<void> setMuted({required String roomId, required bool on});
  Future<void> markUnread({required String roomId});

  /// The Matrix users this account ignores (`m.ignored_user_list`), sorted;
  /// a new list on every change, from this device or another (#252).
  Stream<List<String>> ignoredUsers();

  /// Ignores a Matrix user or stops ignoring them. The list follows the
  /// account, and their messages leave every chat while they are on it.
  Future<void> setIgnored({required String userId, required bool on});

  /// The preview service's card for a web link (the device never fetches
  /// the page), or null when it has none or no service is configured.
  /// [shown] is the domain the message's link text displays, if any.
  /// [client] is the app's shared HTTP client (`httpClientProvider`).
  Future<LinkPreview?> linkPreview({
    required http.Client client,
    required String url,
    String? shown,
  });

  /// Downloaded and decrypted bytes for `MediaInfo.source` or `.thumbnail`.
  /// With a size, a homeserver may send a thumbnail: cropped for a square,
  /// else the whole image scaled to fit.
  /// Complete [cancellation] to abort a load that is no longer needed.
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  });
}

enum Network {
  matrix("Matrix", "matrix.svg", darkBadge: "matrix-dark.svg"),
  chat("Google Chat", "google-chat.svg"),
  discord("Discord", "discord.svg"),
  instagram("Instagram", "instagram.svg"),
  voice("Google Voice", "google-voice.svg"),
  messages("Google Messages", "google-messages.svg"),
  messenger("Messenger", "messenger.svg"),
  signal("Signal", "signal.svg"),
  slack("Slack", "slack.svg"),
  telegram("Telegram", "telegram.svg"),
  whatsapp("WhatsApp", "whatsapp.svg"),
  linkedin("LinkedIn", "linkedin.svg"),
  twitter("X", "x.svg"),
  bluesky("Bluesky", "bluesky.svg", tile: 0xffffffff),
  // Messages icon from https://support.apple.com/messages (Apple).
  imessage("iMessage", "imessage.png", bleed: 1.1),
  irc("IRC", "irc.svg"),
  teams("Microsoft Teams", "teams.svg", tile: 0xffffffff, inset: .12),
  groupme("GroupMe", "groupme.svg"),
  tumblr("Tumblr", "tumblr.svg"),
  line("LINE", "line.svg"),
  wechat("WeChat", "wechat.svg"),
  viber("Viber", "viber.svg"),

  zulip("Zulip", "zulip.svg"),
  kakaotalk("KakaoTalk", "kakaotalk.svg"),
  steam("Steam", "steam.svg"),
  reddit("Reddit", "reddit.svg"),
  mattermost("Mattermost", "mattermost.svg"),
  xmpp("XMPP", "xmpp.svg"),
  simplex("SimpleX", "simplex.svg"),
  zalo("Zalo", "zalo.svg"),
  tiktok("TikTok", "tiktok.svg"),
  qq("QQ", "qq.svg"),
  rocketchat("Rocket.Chat", "rocketchat.svg"),

  tox("Tox", "tox.svg"),

  // Named, but with no art of their own: these show the generic bridge mark
  // (#99). Twilio has refused others leave to publish its logo, and Skype is
  // retired. assets/SOURCES.md has the source of every mark.
  twilio("Twilio", "generic-matrix-bridge.svg"),
  skype("Skype", "generic-matrix-bridge.svg"),

  /// A bridge Loom has no mark for yet.
  bridge("Bridge", "generic-matrix-bridge.svg"),
  snapchat("Snapchat", "snapchat.svg");

  new(
    this.label,
    this.badge, {
    this.darkBadge,
    this.tile,
    this.inset = .16,
    this.bleed = 1,
  });

  final String label;
  final String badge;

  /// The dark theme's variant, for marks that are black on white.
  final String? darkBadge;

  /// The ARGB colour of the square behind art that is only a glyph, which
  /// sits [inset] of the mark's width in from each edge. Null for art that
  /// brings its own square.
  final int? tile;
  final double inset;

  /// How far to enlarge art whose own square stops short of its edges, so
  /// it fills the mark like the rest.
  final double bleed;

  /// Loom has no logo for it, so a bridge's own icon is better.
  bool get generic => badge == "generic-matrix-bridge.svg";
}

enum Kind { chats, channels, agents }

/// [bridges] holds bridge bots' management chats: out of Chats, but one
/// filter away in search (Parker: Beeper hiding them "drives me bananas").
/// [invites] holds the rooms this account was invited to and has not
/// answered (#242): never a chat until accepted.
enum Folder { inbox, archive, low, bridges, invites }

enum Delivery { received, sent, delivered, read, queued, failed, system }

@Freezed(makeCollectionsUnmodifiable: false)
abstract class Endpoint with _$Endpoint {
  const factory({
    required String roomId,
    required Network network,
    required String handle,
  }) = _Endpoint;
}

@Freezed(makeCollectionsUnmodifiable: false)
abstract class Contact with _$Contact {
  const factory({
    required String id,
    required String name,
    required List<Endpoint> routes,
    required Kind kind,

    /// Whether this is an agent, by the user's mark or a rule (#439).
    @Default(false) bool agent,
  }) = _Contact;
}

@Freezed(makeCollectionsUnmodifiable: false)
abstract class Event with _$Event {
  const factory({
    required String id,
    required String roomId,
    required String body,

    /// The server's time, which orders the timeline.
    required DateTime time,
    required Delivery delivery,

    /// When it was written, if it waited for a connection before it was sent
    /// (#461).
    DateTime? written,

    /// Transient SDK upload progress for an outgoing local echo. Even at 100
    /// the server may still be processing the message.
    int? uploadPercent,
    DateTime? readAt,

    /// Who reacted with each key, oldest first.
    @Default(<String, List<String>>{}) Map<String, List<String>> reactions,
    MediaInfo? media,
    ReplyQuote? reply,

    /// Readers whose read receipt sits on this event (their latest read).
    @Default(<ReadReceipt>[]) List<ReadReceipt> readers,

    /// Set when the bridge rejected this message for good (FAIL_PERMANENT):
    /// its reason, shown instead of "Tap to retry".
    String? rejected,

    /// This account's reactions by key: sending, sent, delivered, failed or
    /// failed_permanent.
    @Default(<String, String>{}) Map<String, String> myReactions,

    /// This account's tapbacks by key with their receipt step (#5).
    @Default(<String, Tapback>{}) Map<String, Tapback> tapbacks,

    /// The Matrix event ID once the server has it; replies point at it.
    String? eventId,

    /// A shared location: its RFC 5870 `geo:` URI.
    String? geo,

    /// The sanitized HTML `formatted_body` of a text, notice or emote, drawn
    /// instead of [body] when present (#29).
    String? html,

    /// Who sent it (a Matrix user ID), their display name and avatar (a media
    /// source for `mediaBytes`); groups show the name and avatar.
    String? sender,
    String? senderName,
    String? senderAvatar,

    /// The core's kind: "text", "notice", "emote", "image", "file", "state",
    /// "redacted", "utd" and so on; emotes and notices draw differently (#233).
    /// A call is "call_voice", "call_video" or "call", and its body is the
    /// whole line to show (#254). A room change is "state_join",
    /// "state_leave", "state_profile", "state_room" or "state_lock", also with
    /// its whole line as the body; it is here only when the user turned room
    /// changes on (#241).
    @Default("text") String kind,

    /// Whether the sender edited it since sending (#234).
    @Default(false) bool edited,

    /// Someone else's message that calls on this account: it mentions the
    /// account or the whole room, or the account's push rules highlight it
    /// (#239).
    @Default(false) bool mentionsMe,

    String? agentJson,
    String? agentParts,

    /// A poll's answers and votes; [body] is its question (#237).
    Poll? poll,

    /// The event ID of the root of the thread this is a reply in (#236).
    String? threadRoot,

    /// The thread under this message, when it has replies: how many, who
    /// wrote them and the latest. Only a chat's messages have it.
    ThreadSummary? thread,

    /// A shared reel, post or story, drawn as a card in place of [media].
    SharedPost? share,
  }) = _Event;
}

@Freezed(makeCollectionsUnmodifiable: false)
abstract class ThreadRow with _$ThreadRow {
  const factory({
    required Contact contact,
    required Event latest,
    required int unread,
    required bool pinned,
    required Folder folder,

    /// Every room of this row is muted.
    required bool muted,
  }) = _ThreadRow;
}

/// Maps the core's bridge protocol ID to a Network: the one mapping for
/// every platform (#102). The IDs are the ones the bridges declare (bridgev2's
/// BeeperBridgeType, else its NetworkID, or a legacy bridge's protocol ID).
/// A community bridge often uses its Go module path, so an ID that isn't
/// listed is tried again by its last path segment without the bridge
/// project's affixes ("github.com/duo/matrix-qq" is QQ).
Network networkOf(String protocol) {
  final String id = protocol.trim().toLowerCase();
  return _network(id) ?? _network(_bare(id)) ?? Network.bridge;
}

final _affix = RegExp(
  r"^(mautrix|matrix-appservice|matrix|mx-puppet|sh|local)-|-(matrix-bridge|bridge)$",
);

String _bare(String id) {
  String name = id.substring(id.lastIndexOf("/") + 1);
  for (var next = name; ; name = next) {
    next = name.replaceFirst(_affix, "");
    if (next == name) return name;
  }
}

Network? _network(String id) => switch (id) {
  "matrix" => Network.matrix,
  "googlechat" || "gchat" || "hangouts" => Network.chat,
  "gvoice" || "googlevoice" => Network.voice,
  "gmessages" ||
  "gmessages-sms" ||
  "gmessages-rcs" ||
  "googlemessages" ||
  "rcs" ||
  "sms" ||
  "androidsms" ||
  "android-sms" => Network.messages,
  "instagram" || "instagramgo" => Network.instagram,
  "discord" || "discordgo" => Network.discord,
  "facebook" || "facebookgo" || "meta" || "messenger" => Network.messenger,
  "signal" || "signalgo" => Network.signal,
  "slack" || "slackgo" => Network.slack,
  "telegram" || "telegramgo" => Network.telegram,
  "whatsapp" || "whatsapp-cloud" => Network.whatsapp,
  "linkedin" => Network.linkedin,
  "twitter" || "twittergo" || "x" => Network.twitter,
  "bluesky" || "bsky" => Network.bluesky,
  "imessage" ||
  "imessagego" ||
  "imessagecloud" ||
  "imsgbus" ||
  "bluebubbles" ||
  "openbubbles" ||
  "imessage-ios" ||
  "imessage-nosip" ||
  "imessage-sms" => Network.imessage,
  "snapchat" || "snapchatgo" || "snap" => Network.snapchat,
  "irc" || "heisenbridge" => Network.irc,
  "msteams" || "teams" || "teamswork" => Network.teams,
  "groupme" => Network.groupme,
  "tumblr" || "tumblrdms" => Network.tumblr,
  "line" || "line-messenger" => Network.line,
  "wechat" || "honeycomb-wechat" => Network.wechat,
  "viber" => Network.viber,
  "zulip" => Network.zulip,
  "kakaotalk" || "cc.libhwang.kakaobridge" => Network.kakaotalk,
  "steam" => Network.steam,
  "reddit" || "redditchat" => Network.reddit,
  "mattermost" => Network.mattermost,
  "xmpp" || "jabber" => Network.xmpp,
  "simplex" => Network.simplex,
  "zalo" => Network.zalo,
  "tiktok" => Network.tiktok,
  "qq" => Network.qq,
  "rocketchat" => Network.rocketchat,
  "twilio" => Network.twilio,
  "skype" => Network.skype,
  "tox" => Network.tox,
  _ => null,
};

/// Who runs a bridge, from the core's `bridgeHost`.
String? hostLabel(String? host) => switch (host) {
  "beeper" => "Beeper",
  "self" => "Self-hosted",
  "local" => "On-device",
  _ => null,
};

/// How a bridged message arrived, by who runs the bridge ([hostLabel]). An
/// unknown host is not guessed at.
String bridgeLine(String? host) => switch (host) {
  "beeper" => "via a Beeper bridge",
  "self" => "via a self-hosted bridge",
  "local" => "via an on-device bridge",
  _ => "via a bridge",
};

/// [label] with who runs the bridge, for a network this account reaches
/// through more than one bridge (#43).
String hostedLabel(String label, String? host) => switch (hostLabel(host)) {
  final String by? => "$label · $by",
  null => label,
};

/// Whether [r] is the management chat of one of this account's own bridges:
/// the only bot chats Settings > Bridges offers and the mautrix mark is put
/// on (#437). A member calls itself a bridge bot (`isBridgeBot`) in its own
/// membership event, so anyone can; `bridgeHost` is set only where the core
/// matched the bot to a bridge this account has.
bool ownBridgeBot(RoomSummary r) => r.isBridgeBot && r.bridgeHost != null;

/// The Matrix ID of the bridge bot whose chat [r] is, when Loom manages it:
/// the bot of one of this account's own bridges ([ownBridgeBot], or one of
/// [own], from [BridgeBots.ownBridgeBots]), or [added], the one the person
/// added for this chat. Null as soon as anyone else is in the chat, or
/// invited to it.
String? managedBot(RoomSummary r, {String? added, Set<String> own = const {}}) {
  final String? bot = r.loneMember;
  if (bot == null || r.invite) return null;
  return ownBridgeBot(r) || bot == added || own.contains(bot) ? bot : null;
}

/// Beeper's device-local bridge placeholders refer to a different client.
/// Loom's native iMessage rooms have real timelines and sender identities
/// here, even though their synthetic room IDs also end in localhost.
extension BridgeLocation on RoomSummary {
  bool get onOtherDevice => localBridge;
}

/// Who a chat is with, for combining chats into one person.
extension ChatPartner on RoomSummary {
  /// Whether this is a chat with one person: a direct chat, or a Matrix room
  /// of two that nobody marked direct.
  bool get oneToOne => isDirect || !isBridgeBot && loneMember != null;

  /// The Matrix ID of that one person, when it is known.
  String? get partner => isDirect
      ? dmUser
      : oneToOne
      ? loneMember
      : null;
}

/// A Matrix app someone is known to use: their Matrix chat wears its mark and
/// name in place of Matrix's (#434).
enum MatrixApp {
  beeper("Beeper", "assets/badges/beeper.svg"),

  /// Drawn in the design preview only; nothing detects it.
  element("Element", "assets/element.svg");

  new(this.label, this.asset);

  final String label;
  final String asset;
}

/// The app the other person in a Matrix direct chat uses, when their address
/// proves it: an account on beeper.com is a Beeper account.
///
/// The address is `directMember`: the Matrix ID of the room's one other
/// member, joined or invited, as the membership event's state key gives it,
/// and only in a room this account has joined that its own list of direct
/// chats (`m.direct`) has under that same ID. Nobody joins under an address
/// on beeper.com except through beeper.com, and someone only invited counts
/// only where this account's own list already has the chat under their
/// address, so nobody else can put the badge on a chat. The server has to be
/// `beeper.com` to the letter.
///
/// `dmUser` is not that evidence: it is whoever the list names, who may have
/// left the room to someone else. Names, profiles, an invitation calling the
/// chat direct and room state are not evidence either: whoever sets them
/// could claim any app. Anyone in the chat can take the badge off by
/// bringing a third person in, since it is then no longer a chat with one
/// person.
MatrixApp? matrixAppOf(RoomSummary r) {
  if (!r.isDirect || r.isBridgeBot) return null;
  if (networkOf(r.network) != Network.matrix) return null;
  final String? user = r.directMember;
  if (user == null || !user.startsWith("@")) return null;
  final int colon = user.indexOf(":");
  if (colon < 0) return null;
  return user.substring(colon + 1) == "beeper.com" ? MatrixApp.beeper : null;
}

/// The bridge's own name in a room's `bridgeAccount`: "sh-gmessages" in
/// `["sh-gmessages","1"]`, or in the `["sh-gmessages"]` of its bot's chat.
String? bridgeOf(String? account) {
  if (account == null) return null;
  try {
    return (jsonDecode(account) as List).firstOrNull as String?;
  } on Object {
    return null;
  }
}

/// The names of the bridge bots' management chats in [rooms], by room: the
/// network each bridges, not the bot's own name. With more than one bridge to
/// a network each says who runs it, and with more than one of those run by
/// the same hand, the bridge's own name too (#102). A bridge Loom can't name
/// keeps its bot's own name.
Map<String, String> bridgeChatNames(Iterable<RoomSummary> rooms) {
  final Iterable<RoomSummary> bots = rooms.where((r) => r.isBridgeBot);
  // Per network, per host: the bridges there. Only a bridge that says who
  // runs it counts.
  final bridges = <Network, Map<String, Set<String>>>{};
  for (final r in bots) {
    if (r.bridgeHost case final host?) {
      final Set<String> names = (bridges[networkOf(r.network)] ??= {})[host] ??=
          {};
      if (bridgeOf(r.bridgeAccount) case final name?) names.add(name);
    }
  }
  String nameOf(RoomSummary r) {
    final Network net = networkOf(r.network);
    if (net == Network.matrix || net == Network.bridge) return r.name;
    final name = "${net.label} bridge";
    final Map<String, Set<String>> hosts = bridges[net] ?? const {};
    final bool named = (hosts[r.bridgeHost]?.length ?? 0) > 1;
    if (hosts.length < 2 && !named) return name;
    final String hosted = hostedLabel(name, r.bridgeHost);
    return switch (bridgeOf(r.bridgeAccount)) {
      final String own when named => "$hosted ($own)",
      _ => hosted,
    };
  }

  return {for (final r in bots) r.id: nameOf(r)};
}

/// [r]'s name. The server has nobody but this account in an on-device
/// bridge's room and no name for it, so it goes by its network (#146).
String chatName(RoomSummary r) => r.onOtherDevice && r.name.isEmpty
    ? namelessChat(networkOf(r.network))
    : r.name;

/// What a chat with no name is called.
String namelessChat(Network network) => "${network.label} chat";

/// A Beeper on-device bridge's room: the server has no timeline (#146).
String onAnotherDevice(String network) =>
    "${networkOf(network).label} messages are on another device";

/// Why that room is empty here, under [onAnotherDevice] on the chat page.
const localBridgeLine =
    "This chat uses a local bridge. Open it on the device that runs the "
    "bridge to read it.";

/// Some bridges put HTML-escaped text in the plain `body` (Google Chat sends
/// `&lt;name@x&gt;`). Decode the five XML entities once, `&amp;` last, so a
/// literal "&amp;lt;" stays "&lt;".
String plain(String body) => !body.contains("&")
    ? body
    : body
          .replaceAll("&lt;", "<")
          .replaceAll("&gt;", ">")
          .replaceAll("&quot;", '"')
          .replaceAll("&#39;", "'")
          .replaceAll("&#x27;", "'")
          .replaceAll("&amp;", "&");

/// Optional event relations not exposed by the spike DTO. Keys are room + event.
/// The emoji comparison with another device of this account (#48), or with
/// someone else in the direct chat with them (#257).
abstract interface class DeviceVerification {
  /// A request another device or another person sent, if one is waiting.
  Future<String?> incomingVerification();
  Future<String> requestSelfVerification();

  /// Asks [userId] to compare emoji; the request goes to the chat with them.
  Future<String> requestUserVerification({required String userId});

  /// Whether [userId] is verified, and whether this device can verify them.
  Future<UserTrust> trustOf({required String userId});
  Future<VerificationSnapshot> verificationState({required String flowId});

  /// ConfirmMatch must come from a person comparing all three numbers, never
  /// a timer.
  Future<void> verificationAction({
    required String flowId,
    required VerificationAction action,
  });
}

/// Answering a room invite (#242). Loom accepts one by itself only for the
/// accounts the user's agent rules say to, through [autoJoin].
abstract interface class RoomInvites {
  /// Joins the room.
  Future<void> acceptInvite({required String roomId});

  /// Leaves the room and forgets it.
  Future<void> declineInvite({required String roomId});

  /// Joins a room nobody tapped, if it is still an invite from [inviter].
  /// False when it was not joined because it may not be: the invite is gone or
  /// from someone else, the account is ignored or this account left the room.
  Future<bool> autoJoin({required String roomId, required String inviter});

  /// Every room this account is known to have left or declined, here or in
  /// another client: now and as it grows.
  Stream<List<String>> leftRooms();
}

/// Joining a room by its address (#260), and asking to join one that lets
/// people in on request (#242). Only ever for the person's own tap.
abstract interface class RoomJoiner {
  /// The room [address] leads to, as the person is asked about it. [via]
  /// are the servers a link to it named. Joins nothing. Throws
  /// [RoomRefused] when there is none.
  Future<FoundRoom> findRoom({
    required String address,
    required List<String> via,
  });

  /// Joins the room found. Throws [RoomRefused] when it does not let this
  /// account in.
  Future<void> joinRoom({required String roomId, required List<String> via});

  /// Asks to be let into the room found. Everyone in it can read [reason].
  /// Throws [RoomRefused] when it takes no such request.
  Future<void> askToJoin({
    required String roomId,
    required List<String> via,
    String? reason,
  });

  /// Takes back a request nobody has answered, and forgets the room.
  Future<void> withdrawRequest({required String roomId});

  /// Whether there is an invite to the room that the list leaves out, because
  /// someone this account ignores sent it: such as their answer to a request
  /// to join.
  Future<bool> hiddenInvite({required String roomId});
}

/// The server's word on why this account was not let into a room.
class RoomRefused implements Exception {
  const new(this.why);
  final JoinRefusal why;
}

/// The account's own notification rules, kept on its server so every
/// client of the account follows them (#253). Only a session whose account
/// has such rules implements this; a page shows the controls for those
/// sessions and leaves them out for the rest.
abstract interface class AccountAlerts {
  /// What alerts by default in chats of two people and in larger ones, and
  /// the words that alert like a mention.
  Future<AlertRules> alertRules();

  /// Each change answers with the rules as they now stand.
  Future<AlertRules> setDefaultAlerts({
    required bool direct,
    required AlertLevel level,
  });
  Future<AlertRules> addAlertKeyword(String word);
  Future<AlertRules> removeAlertKeyword(String word);

  /// The room's own alert level: true for mentions and keywords only, false
  /// for every message, null when it follows the account.
  Future<bool?> mentionsOnly({required String roomId});

  /// Gives the room its own level, or with null takes it away.
  Future<void> setMentionsOnly({required String roomId, required bool? on});

  /// Keeps these senders, and no others asked for before, to mentions and
  /// keywords in every chat without a level of its own. Each is a Matrix ID
  /// or a pattern of them with `*` (#537).
  Future<void> setQuietSenders(List<String> senders);
}

/// The event an account has read up to in a room, and when it was sent, if
/// this device holds it: the marker can sit on an event no chat draws (a
/// reaction, an edit), which only its time can place.
typedef ReadMarker = ({String eventId, DateTime? time});

/// A session whose server keeps where each chat was read up to, so that
/// follows the account to its other devices (#250).
abstract interface class ReadMarkers {
  /// The room's fully-read marker as the server holds it, or null when the
  /// room has none.
  Future<ReadMarker?> fullyRead({required String roomId});
}

/// Chats of a network that runs on this device, which the core keeps as
/// Matrix rooms (see `docs/local-networks.md`).
abstract interface class DeviceChats {
  /// Has this phone's own iMessage chats stand among the others, kept with
  /// [key]. [engine] does what is asked of iMessage and answers with what
  /// came of it, or with null when nobody knows.
  Future<void> openImessage({
    required Uint8List key,
    required Future<({String answer, Uint8List file})?> Function(
      String question,
      Uint8List file,
    )
    engine,
  });

  /// What iMessage's engine says.
  Future<void> imessageNews(String news);

  /// The room of a chat under [login] between [me] and [peer], made if there
  /// is none.
  Future<String> imessageChat({
    required String login,
    required String me,
    required String peer,
  });

  /// Hides messages of a chat here, by the IDs iMessage has for them.
  Future<void> hideImessages(String roomId, List<String> messages);

  /// Takes a chat from [imessageChat] away again if nothing was done in it.
  Future<void> dropUnusedImessageChat(String roomId);

  /// Takes all of iMessage's chats off this device.
  Future<void> eraseImessage();
}

abstract interface class EventAnnotations {
  DateTime? readTime(String room, String event);
}
