// Android push through UnifiedPush (Android-only; the web build skips it).
// The distributor (ntfy) hands out an endpoint URL; the homeserver pushes
// `event_id_only` notifications to the distributor's Matrix gateway, and the
// Rust core fetches and decrypts the event for the notification text.
import "dart:async";
import "dart:convert";
import "dart:io";
import "dart:ui";

import "package:clock/clock.dart";
import "package:crypto/crypto.dart" show sha256;
import "package:flutter/foundation.dart";
import "package:flutter/services.dart" show MethodChannel;
import "package:flutter_local_notifications/flutter_local_notifications.dart";
import "package:loom_contacts/loom_contacts.dart";
import "package:loom_conversations/loom_conversations.dart";
// The FRB types live under the bridge package src; live_session.dart does the same.
// ignore: implementation_imports
import "package:loom_spike/src/rust/api/loom.dart" as rust;
import "package:path_provider/path_provider.dart";
import "package:shared_preferences/shared_preferences.dart";
import "package:unifiedpush/unifiedpush.dart";

import "../../../app/theme.dart" show nameHue;
import "../../../components/avatar.dart" show initials;
import "../../../components/small_image.dart";
import "../../../shared/debug.dart";
import "../../../shared/storage.dart";
import "../../openbubbles/application/alert_people.dart";
import "../../openbubbles/application/contacts.dart" show isLocalRoom;
import "../../people/application/address_book.dart"
    show addressKey, profilesKey;
import "../../people/domain/app_profile.dart";
import "../../session/data/live_session.dart";
import "../../session/domain/session.dart"
    show LoomSession, RoomMessages, RoomSummary, Threads;
import "../../settings/application/control.dart";
import "../data/web_notify.dart" show closeAllNotices, closeNotices;
import "agent_notice.dart";
import "notice_policy.dart";

export "notice_policy.dart";

bool get pushSupported =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

final _notes = FlutterLocalNotificationsPlugin();

/// Reply inline, Mark as read and Mute (#123). They run without opening the
/// app; the system may add smart replies to the inline reply.
const messageActions = [
  AndroidNotificationAction(
    "reply",
    "Reply",
    inputs: [AndroidNotificationActionInput(label: "Message")],
    allowGeneratedReplies: true,
    cancelNotification: false,
    semanticAction: SemanticAction.reply,
  ),
  AndroidNotificationAction(
    "read",
    "Mark as read",
    cancelNotification: false,
    semanticAction: SemanticAction.markAsRead,
  ),
  AndroidNotificationAction(
    "mute",
    "Mute",
    cancelNotification: false,
    semanticAction: SemanticAction.mute,
  ),
];

/// Called from `main` in both the app and UnifiedPush's background start.
/// [onAction] runs a notification action; see [notificationAction].
Future<void> initPush(
  void Function(NotificationResponse) onAction, {
  bool distributor = true,
}) async {
  if (!pushSupported) return;
  _ready =
      (await _notes.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings("@drawable/loom_icon"),
        ),
        onDidReceiveNotificationResponse: onAction,
        onDidReceiveBackgroundNotificationResponse: onAction,
      )) ??
      false;
  if (_ready) unawaited(_resumePending());
  if (!distributor) return;
  await UnifiedPush.initialize(
    onNewEndpoint: (endpoint, _) => unawaited(
      _register(endpoint.url).catchError((Object _) => _registration("Failed")),
    ),
    onRegistrationFailed: (reason, _) => unawaited(_registration("Failed")),
    onUnregistered: (_) => unawaited(_unregister()),
    onMessage: (message, _) => unawaited(_onMessage(message.content)),
  );
}

/// After sign-in: asks for notification permission and registers with the
/// user's distributor. Returns false when no distributor (ntfy) is installed.
Future<bool> startPush() async {
  if (!pushSupported) return false;
  await _notes
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >()
      ?.requestNotificationsPermission();
  if (!await UnifiedPush.tryUseCurrentOrDefaultDistributor()) {
    final List<String> all = await UnifiedPush.getDistributors();
    if (all.isEmpty) {
      await _registration("No UnifiedPush distributor installed");
      return false;
    }
    await UnifiedPush.saveDistributor(all.first);
  }
  await _registration("Requested");
  await UnifiedPush.register();
  return true;
}

final pushRouteChanged = ValueNotifier<int>(0);

const _endpointKey = "push.endpoint";

// Persist a monotonically increasing local generation across logout. Neither
// an old action nor a worker still fetching media may target a later login.
const _generationKey = "alerts.generation";

Future<int> _generation({bool reload = true}) async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  if (reload) await reloadPrefs(prefs);
  return prefs.getInt(_generationKey) ?? 0;
}

/// The room of a notification, as its [payload] has it.
String? roomForNotice(String? payload, int generation) =>
    _noticed(payload, generation)?.room;

/// The message a notification is about, or null for one that doesn't say:
/// from an older build, or about more than one.
String? eventForNotice(String? payload, int generation) =>
    _noticed(payload, generation)?.event;

/// The payload is "generation:room event". Neither ID can hold a space.
TappedNotice? _noticed(String? payload, int generation) {
  if (payload == null || payload.isEmpty) return null;
  // Only the original installation can accept legacy room-only payloads.
  if (payload.startsWith("!")) {
    return generation == 0 ? (room: payload, event: null) : null;
  }
  final prefix = "$generation:";
  if (!payload.startsWith(prefix)) return null;
  final [String room, ...List<String> rest] = payload
      .substring(prefix.length)
      .split(" ");
  return room.isEmpty ? null : (room: room, event: rest.firstOrNull);
}

/// The distributor serves the Matrix push gateway on its own host
/// (ntfy: `/_matrix/push/v1/notify`). A new endpoint replaces the old one's
/// pusher: left on the homeserver, it pushed every message a second time.
Future<void> _register(String endpoint) async {
  final LiveSession? session = await LiveSession.restore();
  if (session == null) return;
  if (await _recall() case final old? when old != endpoint) {
    await (await SharedPreferences.getInstance()).remove(_proofKey);
    try {
      await session.setPusher(pushkey: old);
    } on Object catch (e) {
      trace("remove old pusher: $e");
    }
  }
  final gateway = Uri.parse(endpoint)
      .replace(path: "/_matrix/push/v1/notify", query: "")
      .toString();
  await session.setPusher(
    pushkey: endpoint,
    gateway: gateway.endsWith("?")
        ? gateway.substring(0, gateway.length - 1)
        : gateway,
  );
  await _remember(endpoint);
  await _registration("Accepted by Matrix");
}

Future<void> _unregister() async {
  await _registration("Unregistered");
  final LiveSession? session = await LiveSession.restore();
  final String? endpoint = await _recall();
  if (session == null || endpoint == null) return;
  await session.setPusher(pushkey: endpoint);
  await (await SharedPreferences.getInstance()).remove(_endpointKey);
}

Future<void> _onMessage(Uint8List content) async {
  try {
    if (content.length > 65536) return;
    final body = jsonDecode(utf8.decode(content)) as Map<String, Object?>;
    final Object notification = body["notification"] ?? body;
    if (notification case {
      "room_id": final String room,
      "event_id": final String event,
    }) {
      if (!room.startsWith("!") ||
          !event.startsWith(r"$") ||
          room.length > 1024 ||
          event.length > 1024) {
        return;
      }
      final int generation = await _generation();
      await _deliver(room, event, generation);
      await recordRemotePush(event, generation);
    }
  } on Object {
    trace("Push could not be handled");
  }
}

/// Only defer to an actively subscribed service. A missing platform channel
/// must not suppress the UI engine's fallback on older installations.
Future<bool> androidNoticeFallback({
  required bool Function() background,
  required Future<bool> Function() ready,
}) async {
  if (!background()) return false;
  try {
    if (await ready().timeout(const Duration(seconds: 1))) return false;
  } on Object {
    trace("Direct service unavailable");
  }
  return background();
}

/// The live SDK handler already enforces Matrix push rules and excludes
/// our own events and backfill. Listen once per session.
StreamSubscription<rust.InAppNotice> listenAndroidNotices(
  LiveSession session, {
  required FutureOr<bool> Function() active,
}) {
  final Future<int> generation = _generation();
  return session.notices.listen((notice) async {
    try {
      // One of this phone's own chats only adds to a notification that
      // shows (see [showRoomNotice]), which is safe in front of the app too.
      final bool local = isLocalRoom(notice.roomId);
      if (!_ready ||
          notice.preview is! rust.PushPreview_Message ||
          (!local && !await active())) {
        return;
      }
      await _deliver(
        notice.roomId,
        notice.eventId,
        await generation,
        live: session,
        preview: notice.preview,
        active: local ? null : active,
      );
    } on Object {
      trace("Live notification unavailable");
    }
  }, onError: (Object _) => trace("Live notifications unavailable"));
}

const _pendingPrefix = "push.pending.";
const _maxPending = 32;
const _retention = Duration(minutes: 2);

/// Retry incoming event references only. A notification action (particularly
/// inline reply) must never enter the queue. Never persist preview contents.
Future<void> _resumePending() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final int generation = await _generation();
    final int now = clock.now().millisecondsSinceEpoch;
    for (final String key in prefs.getKeys().where(
      (k) => k.startsWith(_pendingPrefix),
    )) {
      final List<String>? saved = prefs.getStringList(key);
      if (saved case [final stamp, final room, final event]) {
        final int age = now - (int.tryParse(stamp) ?? 0);
        if (key == "$_pendingPrefix$generation:$event" &&
            age >= 0 &&
            age < _retention.inMilliseconds) {
          unawaited(
            _deliver(room, event, generation, resuming: true).catchError((
              Object _,
            ) {
              trace("Pending push unavailable");
            }),
          );
          continue;
        }
      }
      await prefs.remove(key);
    }
  } on Object {
    trace("Push recovery unavailable");
  }
}

final _fetching = <String>{};

Future<void> _deliver(
  String room,
  String event,
  int generation, {
  LiveSession? live,
  rust.PushPreview? preview,
  FutureOr<bool> Function()? active,
  bool resuming = false,
}) async {
  final key = "$_pendingPrefix$generation:$event";
  // A live preview may overtake a network fetch. Let both reach the shared
  // delivery gate, but do not restore the same event twice in one isolate.
  if (live == null && !_fetching.add(key)) return;
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    if (await _generation() != generation ||
        (prefs.getStringList(_seenKey) ?? []).contains(event)) {
      return;
    }
    if (live == null && !resuming) {
      final List<String> keys =
          prefs.getKeys().where((k) => k.startsWith(_pendingPrefix)).toList()
            ..sort(
              (a, b) => (prefs.getStringList(a)?.firstOrNull ?? "").compareTo(
                prefs.getStringList(b)?.firstOrNull ?? "",
              ),
            );
      for (final String old in keys.take(
        keys.length >= _maxPending ? keys.length - _maxPending + 1 : 0,
      )) {
        await prefs.remove(old);
      }
      await prefs.setStringList(key, [
        "${clock.now().millisecondsSinceEpoch}",
        room,
        event,
      ]);
    }
    var session = live;
    var firstTry = preview;
    final bool handled = await retryPush(
      current: () async =>
          await _generation() == generation && (await active?.call() ?? true),
      resolve: () async {
        if ((prefs.getStringList(_seenKey) ?? []).contains(event)) {
          return const rust.PushPreview.filtered();
        }
        // A live message may arrive before its key; fetch that one again.
        if (firstTry case final message?) {
          if (message case rust.PushPreview_Message(body: null)) {
            firstTry = null;
          }
          return message;
        }
        session ??= await LiveSession.restore();
        return await session?.resolveNotification(
              roomId: room,
              eventId: event,
            ) ??
            const rust.PushPreview.notFound();
      },
      handle: (result) => postPushOnce(event, generation, () async {
        if (!(await active?.call() ?? true)) {
          throw StateError("Listener closed");
        }
        if (result case final rust.PushPreview_Message message) {
          await showRoomNotice(
            session!,
            room,
            event,
            message,
            generation,
            active,
          );
        }
      }),
    );
    if (handled || await _generation() != generation) await prefs.remove(key);
  } finally {
    if (live == null) _fetching.remove(key);
  }
}

/// Per-attempt timeout for resolving and decrypting a push notification.
/// Kept above Rust's 15s `PUSH_DEADLINE` (with 5s headroom for fetching and
/// decrypting the event) so Dart does not give up while `catch_up()` is still
/// running.
const pushResolveTimeout = Duration(seconds: 20);

@visibleForTesting
Future<bool> retryPush({
  required Future<bool> Function() current,
  required Future<rust.PushPreview> Function() resolve,
  required Future<void> Function(rust.PushPreview) handle,
  List<Duration> waits = const [
    Duration.zero,
    Duration(seconds: 1),
    Duration(seconds: 3),
    Duration(seconds: 6),
  ],
  Duration resolveTimeout = pushResolveTimeout,
}) async {
  // Not decrypted yet; its key usually follows. Post it without its text only
  // when the last try finds nothing better.
  rust.PushPreview? locked;
  for (final (i, delay) in waits.indexed) {
    if (delay != Duration.zero) await Future<void>.delayed(delay);
    if (!await current()) return false;
    var result = const rust.PushPreview.notFound();
    try {
      result = await resolve().timeout(resolveTimeout);
    } on Object {
      trace("Notification attempt unavailable");
    }
    if (result case rust.PushPreview_Message(body: null)) {
      locked = result;
      result = const rust.PushPreview.notFound();
    }
    if (result is rust.PushPreview_NotFound) {
      if (locked == null || i < waits.length - 1) continue;
      result = locked;
    }
    if (!await current()) return false;
    try {
      await handle(result);
      return true;
    } on Object {
      trace("Notification attempt unavailable");
    }
  }
  return false;
}

// In-process FIFO queue prevents concurrent messages in the same isolate from
// spin-polling the cross-process lock file every 50ms.
Future<void> _inProcessGate = Future<void>.value();

// SharedPreferences.reload is not an atomic claim. Android can run the UI
// and UnifiedPush callback in different engines. Serialize only posting and
// the seen-list update, leaving SDK catch-up and retry delays concurrent.
@visibleForTesting
Future<void> postPushOnce(
  String event,
  int generation,
  Future<void> Function() post, {
  Directory? cache,
}) {
  final done = Completer<void>();
  final Future<void> previous = _inProcessGate;
  _inProcessGate = done.future.catchError((Object _) {});
  return () async {
    try {
      await previous;
      final Directory directory = cache ?? await getTemporaryDirectory();
      final lock = File("${directory.path}/push-$generation.lock");
      for (var i = 0; ; i++) {
        try {
          await lock.create(exclusive: true);
          break;
        } on PathExistsException {
          if (i >= 100) throw StateError("Notification gate busy");
          if (i == 0 &&
              clock.now().difference(lock.lastModifiedSync()) >
                  const Duration(minutes: 1)) {
            await lock.delete();
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
      try {
        await commitPush(event, generation, post);
      } finally {
        await lock.delete();
      }
    } finally {
      done.complete();
    }
  }();
}

@visibleForTesting
Future<void> commitPush(
  String event,
  int generation,
  Future<void> Function() post,
) async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  await reloadPrefs(prefs);
  if ((prefs.getInt(_generationKey) ?? 0) != generation) return;
  final List<String>? seen = notified(
    prefs.getStringList(_seenKey) ?? [],
    event,
  );
  if (seen == null) return;
  await post();
  if (await _generation() != generation) return;
  await prefs.setStringList(_seenKey, seen);
}

// Only the distributor callback supplies evidence. The shared notification
// gate also receives direct sync events, often before the same push arrives.
const _proofKey = "push.remoteProof";
String _route(String endpoint, int generation) =>
    "$generation:${sha256.convert(utf8.encode(endpoint))}";

Future<void> recordRemotePush(String event, int generation) async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  await reloadPrefs(prefs);
  final String? endpoint = prefs.getString(_endpointKey);
  if (endpoint == null ||
      prefs.getString("push.registration") != "Accepted by Matrix" ||
      (prefs.getInt(_generationKey) ?? 0) != generation ||
      !(prefs.getStringList(_seenKey) ?? []).contains(event)) {
    return;
  }
  final first = remotePushStamp(prefs) == null;
  await prefs.setStringList(_proofKey, [
    _route(endpoint, generation),
    clock.now().millisecondsSinceEpoch.toString(),
  ]);
  if (first) pushRouteChanged.value++;
}

int? remotePushStamp(SharedPreferences prefs) {
  final String? endpoint = prefs.getString(_endpointKey);
  if (endpoint == null) return null;
  if (prefs.getStringList(_proofKey) case [final route, final stamp]
      when route == _route(endpoint, prefs.getInt(_generationKey) ?? 0)) {
    return int.tryParse(stamp);
  }
  return null;
}

Future<bool> recentRemotePush() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await reloadPrefs(prefs);
    return hasRecentRemotePush(prefs);
  } on Object {
    return false;
  }
}

bool hasRecentRemotePush(SharedPreferences prefs) {
  final int? stamp = remotePushStamp(prefs);
  if (stamp == null ||
      prefs.getString("push.registration") != "Accepted by Matrix") {
    return false;
  }
  final int age = clock.now().millisecondsSinceEpoch - stamp;
  return age >= 0 && age < const Duration(days: 7).inMilliseconds;
}

const _seenKey = "push.seen";

/// The event IDs notified so far with [eventId] added, or null when it was
/// already among them: a pusher left behind by an old endpoint, or a
/// redelivery, pushes the same event again. Keeps the newest 50.
List<String>? notified(List<String> seen, String eventId) =>
    seen.contains(eventId)
    ? null
    : [...seen.skip(seen.length >= 50 ? seen.length - 49 : 0), eventId];

/// A notification's title and text, on Android and the web: a DM is titled
/// by its sender, a group by the room with the sender before the message.
/// A notification's title and body. [room] and [direct] are the inbox's
/// name and DM flag for the room when the app has them (roomNameProvider);
/// the core's own guesses are only a fallback for headless pushes.
(String, String) noticeText(
  rust.PushPreview_Message m, {
  String? room,
  bool? direct,
  NoticePreview preview = NoticePreview.full,
}) {
  if (preview == NoticePreview.private) return ("Loom", "New message");
  if (preview == NoticePreview.sender) return (m.sender, "New message");
  final String body = m.body ?? "New message";
  if (direct ?? m.isDirect) return (room ?? m.sender, body);
  return (room ?? m.room, "${m.sender}: $body");
}

// The same room must resolve to the same tray entry after a restart or
// in a background isolate. Reserve the test notification's 0x7fffffff.
int notificationId(String roomId) {
  final List<int> bytes = sha256.convert(utf8.encode(roomId)).bytes;
  final int id =
      ((bytes[0] & 0x7f) << 24) | (bytes[1] << 16) | (bytes[2] << 8) | bytes[3];
  return id == 0x7fffffff ? 0x7ffffffe : id;
}

AndroidNotificationDetails _details({
  StyleInformation? style,
  AndroidBitmap<Object>? largeIcon,
  List<AndroidNotificationAction>? actions,
  String? shortcutId,
  String? label,
  bool onlyAlertOnce = false,
}) => AndroidNotificationDetails(
  "messages",
  "Messages",
  importance: Importance.high,
  priority: Priority.high,
  category: AndroidNotificationCategory.message,
  styleInformation: style,
  largeIcon: largeIcon,
  actions: actions,
  shortcutId: shortcutId,
  subText: label,
  onlyAlertOnce: onlyAlertOnce,
);

final _publishedShortcuts = <String, String>{};
final _lastRoomAlertMs = <String, int>{};
const _burstQuietMs = 1500;

/// [m] from a contact, under their name and photo in the app instead of the
/// room's. A DM's title and picture are its sender's, so they follow.
rust.PushPreview_Message asContact(
  rust.PushPreview_Message m,
  Profiles profiles, {
  String? roomId,
}) {
  final AppProfile? p = profiles[m.senderId];
  final String? title = roomId == null ? null : profiles.chatTitle(roomId);
  if (p == null && title == null) return m;
  return rust.PushPreview_Message(
    room: title ?? m.room,
    sender: (m.isDirect ? title : null) ?? p?.name ?? m.sender,
    senderId: m.senderId,
    senderAvatar: p?.avatar ?? m.senderAvatar,
    roomAvatar: m.isDirect ? p?.avatar ?? m.roomAvatar : m.roomAvatar,
    body: m.body,
    image: m.image,
    isDirect: m.isDirect,
    ts: m.ts,
    agent: m.agent,
  );
}

/// The profiles the app last saved: a push can arrive while it isn't running.
Profiles savedProfiles(SharedPreferences prefs, String user) {
  try {
    final String? raw = PrefsStorage(prefs).read(profilesKey(user))?.data;
    return raw == null ? Profiles.none : Profiles(decodeProfiles(raw));
  } on Object {
    return Profiles.none;
  }
}

/// The photo saved in the address book under [field] ([contactPhoto]).
Uint8List? savedPhoto(SharedPreferences prefs, String user, String field) {
  try {
    final String? raw = PrefsStorage(prefs).read(addressKey(user))?.data;
    if (raw == null) return null;
    final store = ContactStore()
      ..merge((jsonDecode(raw) as Map<String, dynamic>)["store"] as String);
    final Object? photo = store.get(field);
    return photo is String && photo.isNotEmpty ? base64Decode(photo) : null;
  } on Object {
    return null;
  }
}

/// One message as the room's notification shows it.
typedef Stacked = ({
  String sender,
  String senderId,
  String? avatar,
  String text,
  int ts,
  String? image,
});

/// The room's notification lists its newest [stackLimit] unread messages,
/// like Beeper's; later pushes add to it instead of replacing it.
const stackLimit = 6;

List<Stacked> stack(List<Stacked> before, Stacked next) =>
    [
          ...before.where(
            (m) => m.ts != next.ts || m.senderId != next.senderId,
          ),
          next,
        ]
        .skip(
          before.length + 1 > stackLimit ? before.length + 1 - stackLimit : 0,
        )
        .toList();

String _stackKey(String roomId) => "push.stack.$roomId";

Future<List<Stacked>> _recallStack(String roomId) async {
  final String? raw = (await SharedPreferences.getInstance()).getString(
    _stackKey(roomId),
  );
  if (raw == null) return [];
  return [
    for (final m in jsonDecode(raw) as List<Object?>)
      if (m case {
        "sender": final String sender,
        "senderId": final String senderId,
        "text": final String text,
        "ts": final int ts,
      })
        (
          sender: sender,
          senderId: senderId,
          avatar: (m as Map)["avatar"] as String?,
          text: text,
          ts: ts,
          image: m["image"] as String?,
        ),
  ];
}

Future<void> _saveStack(String roomId, List<Stacked> messages) async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  if (messages.isEmpty) {
    await prefs.remove(_stackKey(roomId));
    return;
  }
  final int postedAt = clock.now().millisecondsSinceEpoch;
  await prefs.setString(
    _stackKey(roomId),
    jsonEncode([
      for (final m in messages)
        {
          "sender": m.sender,
          "senderId": m.senderId,
          "avatar": m.avatar,
          "text": m.text,
          "ts": m.ts,
          "postedAt": postedAt,
          "image": m.image,
        },
    ]),
  );
}

/// Media for the shade goes in the app cache's `notify/` folder, which the
/// FileProvider in AndroidManifest.xml serves to the system UI.
///
/// A contact's own photo comes from the saved address book instead.
Future<({String? path, bool fetched})> _cache(
  LiveSession session,
  String? source, {
  required int size,
  Uint8List? Function(String field)? photoField,
}) async {
  if (source == null) return (path: null, fetched: false);
  try {
    final dir = Directory("${(await getTemporaryDirectory()).path}/notify");
    if (!dir.existsSync()) await dir.create(recursive: true);
    final name = "${sha256.convert(utf8.encode(source))}_$size";
    final file = File("${dir.path}/$name");
    var fetched = false;
    if (!file.existsSync()) {
      final String? field = contactPhotoField(source);
      final List<int>? bytes = field != null && photoField != null
          ? photoField(field)
          : field != null
          ? savedPhoto(
              await SharedPreferences.getInstance(),
              session.userId(),
              field,
            )
          : await session
                .mediaBytes(source: source, width: size, height: size)
                .timeout(const Duration(seconds: 2));
      if (bytes == null) return (path: null, fetched: false);
      // Android decodes the file whole, wherever it shows it.
      await checkPicture(bytes);
      await file.writeAsBytes(bytes);
      fetched = true;
    }
    return (path: file.path, fetched: fetched);
  } on Object catch (e) {
    trace("notification media: $e");
    return (path: null, fetched: false);
  }
}

/// A round avatar for the shade: the photo at [source], else [name]'s
/// initials in the colour Loom gives [id]. Without one, Android shows the
/// app's icon as if Loom were the sender.
Future<({String? path, bool fetched})> _face(
  LiveSession session,
  String? source, {
  required String id,
  required String name,
  Uint8List? Function(String field)? photoField,
}) async {
  final ({bool fetched, String? path}) photo = await _cache(
    session,
    source,
    size: 96,
    photoField: photoField,
  );
  try {
    final int color = nameHue(id).toARGB32();
    final String? letters = initials(name, 2);
    final String key =
        photo.path?.split("/").last ??
        "${sha256.convert(utf8.encode("$color|$letters"))}";
    final dir = Directory("${(await getTemporaryDirectory()).path}/notify");
    if (!dir.existsSync()) await dir.create(recursive: true);
    final path = "${dir.path}/${key}_face.png";
    if (!File(path).existsSync()) {
      await drawFace(path, color: color, photo: photo.path, initials: letters);
    }
    return (path: path, fetched: photo.fetched);
  } on Object catch (e) {
    trace("notification face: $e");
    return photo;
  }
}

/// The file with [profile]'s round avatar, for a notification another process
/// posts. [photoField] reads the open address book, so that drawing many does
/// not decode the saved copy for each.
Future<String?> contactFace(
  LiveSession session,
  AppProfile profile, {
  required String id,
  required Uint8List? Function(String field) photoField,
}) async => (await _face(
  session,
  profile.avatar,
  id: id,
  name: profile.name,
  photoField: photoField,
)).path;

// "Loom Test" (tool/build_apk.dart --test-app) has its own ID, and so its own
// provider.
const _appId = bool.fromEnvironment("LOOM_TEST_APP")
    ? "dev.petalnet.loom_ui_shell.test"
    : "dev.petalnet.loom_ui_shell";

String _contentUri(String path) =>
    "content://$_appId.notify/notify/${path.split("/").last}";

/// A conversation notification (MessagingStyle): a Person with an avatar per
/// sender, the room as the title of a group, and a photo's preview with its
/// caption as the text (#123).
///
/// This phone's iMessage chats are announced by the iMessage process, which
/// runs with the app swiped away (`IMessageAlerts.kt`). Its notification has
/// the room's ID ([notificationId]); the app only fills in one that shows,
/// with the unread messages and the buttons, and never alerts again (#510).
@visibleForTesting
Future<void> showRoomNotice(
  LiveSession session,
  String roomId,
  String event,
  rust.PushPreview_Message message,
  int generation,
  FutureOr<bool> Function()? active,
) async {
  if (!_ready) throw StateError("Notifications unavailable");
  // Refresh preferences and the login generation together. Reuse only
  // discovered room metadata across media fetches, never the privacy policy.
  RoomSummary? observed;
  Future<NoticePolicy?> currentPolicy({bool reload = true}) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    if (reload) await reloadPrefs(prefs);
    if ((prefs.getInt(_generationKey) ?? 0) != generation) return null;
    final snapshot = Control(session.userId(), prefs);
    final bool unknown = !snapshot.knows(roomId) && observed == null;
    final NoticePolicy policy = await NoticePolicy.load(
      session,
      roomId,
      snapshot: snapshot,
      room: snapshot.knows(roomId) ? null : observed,
      onObserved: (room) => observed = room,
    );
    // Looking up a new room can cross a logout boundary.
    if (unknown && await _generation() != generation) return null;
    return policy;
  }

  final SharedPreferences saved = await SharedPreferences.getInstance();
  final String login = session.userId();
  if (!AgentNotices.of(session).allows(message, roomId, event, (sender) {
    try {
      final String? raw = PrefsStorage(saved).read(addressKey(login))?.data;
      if (raw == null) return false;
      final store = ContactStore()
        ..merge((jsonDecode(raw) as Map<String, dynamic>)["store"] as String);
      return savedAgent(store, login, sender);
    } on Object {
      return false;
    }
  })) {
    return;
  }
  final rust.PushPreview_Message m = asContact(
    message,
    savedProfiles(saved, login),
    roomId: roomId,
  );
  // commitPush already reloaded SharedPreferences right before calling us.
  final NoticePolicy? policy = await currentPolicy(reload: false);
  if (policy == null) return;
  if (!policy.enabled) {
    await dismissRoom(roomId);
    return;
  }
  if (!(await active?.call() ?? true)) throw StateError("Listener closed");
  // Stack onto the room's notification only while it is still showing: one
  // dismissed or opened is read.
  final bool showing = (await _notes.getActiveNotifications()).any(
    (n) => n.id == notificationId(roomId),
  );
  final bool local = isLocalRoom(roomId);
  if (local && !showing) return;
  if (policy.preview != NoticePreview.full) {
    await _showRestricted(roomId, event, m, policy, generation);
    return;
  }
  final Future<({bool fetched, String? path})> senderFace = _face(
    session,
    m.senderAvatar,
    id: m.senderId,
    name: m.sender,
  );
  // Some bridges give a DM's photo to the room, not the person. When both
  // have the same one, fetch it once: two writers could cut its file short.
  final String? roomPhoto =
      m.roomAvatar ?? (m.isDirect ? m.senderAvatar : null);
  final (
    ({bool fetched, String? path}) avatarRes,
    ({bool fetched, String? path}) imageRes,
    ({bool fetched, String? path}) roomAvatarRes,
  ) = await (
    senderFace,
    // Downscale notification image previews so SystemUI never decodes raw
    // multi-megabyte originals on the main thread.
    _cache(session, m.image, size: 512),
    roomPhoto == m.senderAvatar && (m.isDirect || roomPhoto != null)
        ? senderFace
        : _face(
            session,
            roomPhoto,
            id: m.isDirect ? m.senderId : roomId,
            name: noticeText(m).$1,
          ),
  ).wait;
  final String? avatar = avatarRes.path;
  final String? image = imageRes.path;
  final String? roomAvatar = roomAvatarRes.path;
  final bool fetchedMedia =
      avatarRes.fetched || imageRes.fetched || roomAvatarRes.fetched;
  final List<Stacked> messages = stack(
    showing ? await _recallStack(roomId) : [],
    (
      sender: m.sender,
      senderId: m.senderId,
      avatar: avatar,
      text: m.body ?? "New message",
      ts: m.ts.toInt(),
      image: image,
    ),
  );

  // Media downloads over the network can outlive a change to privacy/Ghost.
  // Skip re-reading SharedPreferences when every asset was already cached.
  final NoticePolicy? latest = fetchedMedia ? await currentPolicy() : policy;
  if (latest == null) return;
  if (fetchedMedia) {
    if (!latest.enabled) {
      await dismissRoom(roomId);
      return;
    }
    if (!(await active?.call() ?? true)) throw StateError("Listener closed");
    if (latest.preview != NoticePreview.full) {
      await _showRestricted(roomId, event, m, latest, generation);
      return;
    }
  }
  await _saveStack(roomId, messages);
  // A conversation shortcut puts the room in the Conversations section and
  // lets it bubble; skip redundant ShortcutManager IPC when unchanged.
  var conversation = true;
  final String title = noticeText(m).$1;
  final shortcutStamp = "$title|${roomAvatar ?? ""}|${!m.isDirect}";
  if (_publishedShortcuts[roomId] != shortcutStamp) {
    try {
      await publishConversation(
        roomId,
        name: title,
        icon: roomAvatar,
        group: !m.isDirect,
      );
      if (_publishedShortcuts.length >= 128) _publishedShortcuts.clear();
      _publishedShortcuts[roomId] = shortcutStamp;
    } on Object catch (e) {
      trace("conversation shortcut: $e");
      conversation = false;
    }
  }
  if (fetchedMedia && await _generation() != generation) return;
  if (fetchedMedia && !(await active?.call() ?? true)) {
    throw StateError("Listener closed");
  }
  final int nowMs = clock.now().millisecondsSinceEpoch;
  final bool rapidBurst =
      showing &&
      _lastRoomAlertMs[roomId] != null &&
      nowMs - _lastRoomAlertMs[roomId]! < _burstQuietMs;
  _lastRoomAlertMs[roomId] = nowMs;
  await _notes.show(
    id: notificationId(roomId),
    title: title,
    body: noticeText(m).$2,
    notificationDetails: NotificationDetails(
      android: _details(
        style: MessagingStyleInformation(
          const Person(name: "You", key: "me"),
          conversationTitle: m.isDirect ? null : m.room,
          groupConversation: !m.isDirect,
          messages: [
            for (final s in messages)
              Message(
                s.text,
                DateTime.fromMillisecondsSinceEpoch(s.ts),
                Person(
                  key: s.senderId,
                  name: s.sender,
                  icon: s.avatar == null
                      ? null
                      : BitmapFilePathAndroidIcon(s.avatar!),
                ),
                dataMimeType: s.image == null ? null : "image/jpeg",
                dataUri: s.image == null ? null : _contentUri(s.image!),
              ),
          ],
        ),
        label: latest.label,
        largeIcon: latest.artwork != null
            ? ByteArrayAndroidBitmap(latest.artwork!)
            : roomAvatar == null
            ? null
            : FilePathAndroidBitmap(roomAvatar),
        actions: noticeActions(latest),
        shortcutId: conversation ? roomId : null,
        onlyAlertOnce: local || rapidBurst,
      ),
    ),
    payload: "$generation:$roomId $event",
  );
  if (!conversation) return;
  try {
    await allowBubble(notificationId(roomId), roomId);
  } on Object catch (e) {
    trace("conversation bubble: $e");
  }
}

/// What a notification is about.
typedef TappedNotice = ({String room, String? event});

/// The notification the user last tapped, for the app to open.
final tappedNotice = ValueNotifier<TappedNotice?>(null);

/// Notifications are set up ([initPush] ran); tests never set them up.
var _ready = false;

/// Sets [tappedNotice] when a notification tap started the app.
Future<void> openLaunchNotification() async {
  if (!_ready) return;
  final NotificationAppLaunchDetails? launch = await _notes
      .getNotificationAppLaunchDetails();
  final NotificationResponse? r = launch?.notificationResponse;
  if (launch?.didNotificationLaunchApp ?? false) {
    if (r != null && r.actionId == null) {
      tappedNotice.value = _noticed(r.payload, await _generation());
    }
  }
}

/// A tap opens the notification's room. Reply, Mark as read or Mute run in
/// a background isolate when the app is closed, from an entry point in
/// main.dart.
Future<void> notificationAction(NotificationResponse r) async {
  if (r.actionId != null) DartPluginRegistrant.ensureInitialized();
  final int generation = await _generation();
  final String? roomId = roomForNotice(r.payload, generation);
  if (roomId == null) return;
  if (r.actionId == null) {
    tappedNotice.value = _noticed(r.payload, generation);
    return;
  }
  final int startedAtMs = clock.now().millisecondsSinceEpoch;
  await performNotificationAction(
    roomId: roomId,
    event: eventForNotice(r.payload, generation),
    action: r.actionId!,
    input: r.input,
    restore: () async {
      final LiveSession? session = await LiveSession.restore();
      return await _generation() == generation ? session : null;
    },
    dismiss: () => dismissRoom(roomId, startedAtMs: startedAtMs),
    policy: (s) async => await _generation() == generation
        ? await NoticePolicy.load(s, roomId)
        : NoticePolicy.unknown,
  );
}

/// Clear alerts only after a confirmed read or action. Android groups a
/// room into one notification, so retain the whole stack if it was replaced
/// while the action was in flight. The action isolate does not run initPush.
Future<void> dismissRoom(String roomId, {int? startedAtMs}) async {
  if (roomId.isEmpty) return;
  try {
    if (kIsWeb) {
      closeNotices(roomId, startedAtMs: startedAtMs);
      return;
    }
    if (!pushSupported) return;
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await reloadPrefs(prefs);
    final String key = _stackKey(roomId);
    final String? before = prefs.getString(key);
    if (startedAtMs != null && before != null) {
      try {
        if (jsonDecode(before) case [..., {"postedAt": final int postedAt}]
            when postedAt > startedAtMs) {
          return;
        }
      } on FormatException {
        // A broken stack should not prevent dismissing its notification.
      }
    }
    await _notes.cancel(id: notificationId(roomId));
    // A headless push can update preferences while Android cancels.
    if (before != null) {
      await reloadPrefs(prefs);
      if (prefs.getString(key) == before) await prefs.remove(key);
    }
  } on Object {
    // Notification cleanup must never turn an accepted action into a retry.
    trace("room notification cleanup failed");
  }
}

/// Runs a notification's button. A reply to [event] goes to the thread that is
/// in, if any, and reads only that.
///
/// Leave the notification available if restoration or the action fails.
/// Once a reply is accepted, a failed receipt must not invite a second send.
Future<void> performNotificationAction({
  required String roomId,
  required String action,
  required String? input,
  required Future<LoomSession?> Function() restore,
  required Future<void> Function() dismiss,
  Future<NoticePolicy> Function(LoomSession session)? policy,
  String? event,
}) async {
  if (roomId.isEmpty || !const {"reply", "read", "mute"}.contains(action)) {
    return;
  }
  final String text = input?.trim() ?? "";
  if (action == "reply" && text.isEmpty) return;
  try {
    final LoomSession? session = await restore();
    if (session == null) return;
    // An answer goes where the message is (#236). When that can't be told,
    // it goes to the chat, which is better than nowhere.
    RoomMessages? thread;
    if ((action, event, session) case (
      "reply",
      final event?,
      final Threads t,
    )) {
      try {
        final String? root = await t
            .threadOf(roomId: roomId, eventId: event)
            .timeout(const Duration(seconds: 5));
        if (root != null) thread = t.inThread(root);
      } on Object {
        trace("notification reply: thread unknown");
      }
    }
    final RoomMessages to = thread ?? session;
    Future<bool> read() async {
      final NoticePolicy? current = await policy?.call(session);
      if (current != null && !current.allowRead) return false;
      await to.markRead(
        roomId: roomId,
        private: current?.privateReceipt ?? false,
      );
      return true;
    }

    switch (action) {
      case "reply":
        await to.sendText(roomId: roomId, body: text);
        try {
          await read();
        } on Object {
          trace("notification reply: read marker failed");
        }
      case "read":
        if (!await read()) return;
      case "mute":
        await session.setMuted(roomId: roomId, on: true);
    }
    await dismiss();
  } on Object {
    trace("notification action $action failed");
  }
}

/// The endpoint is needed to remove the pusher later.
Future<void> _remember(String endpoint) async {
  await (await SharedPreferences.getInstance()).setString(
    _endpointKey,
    endpoint,
  );
}

Future<String?> _recall() async =>
    (await SharedPreferences.getInstance()).getString(_endpointKey);

List<AndroidNotificationAction> noticeActions(NoticePolicy policy) => [
  if (policy.preview != NoticePreview.private)
    for (final action in messageActions)
      if ((action.id != "read" || policy.allowRead) &&
          (action.id != "reply" || policy.preview == NoticePreview.full))
        action,
];

Future<void> _showRestricted(
  String id,
  String event,
  rust.PushPreview_Message message,
  NoticePolicy policy,
  int generation,
) async {
  final (String title, String body) = noticeText(
    message,
    preview: policy.preview,
  );
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  // Replace the rich stack with just a timestamp so concurrent dismissals
  // can still distinguish this notification from an older one.
  await prefs.setString(
    _stackKey(id),
    jsonEncode([
      {"postedAt": clock.now().millisecondsSinceEpoch},
    ]),
  );
  if (await _generation() != generation) return;
  await _notes.show(
    id: notificationId(id),
    title: title,
    body: body,
    notificationDetails: NotificationDetails(
      android: _details(
        onlyAlertOnce: isLocalRoom(id),
        actions: noticeActions(policy),
        label: policy.label,
        largeIcon: policy.artwork == null
            ? null
            : ByteArrayAndroidBitmap(policy.artwork!),
      ),
    ),
    payload: "$generation:$id $event",
  );
}

Future<void> _registration(String status) async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  if (status != "Accepted by Matrix" && status != "Requested") {
    await prefs.remove(_proofKey);
  }
  await prefs.setString("push.registration", status);
  pushRouteChanged.value++;
}

Future<void> sendLocalTest() async {
  if (!_ready || !pushSupported) throw StateError("Notifications unavailable");
  await _notes.show(
    id: 0x7fffffff,
    title: "Loom",
    body: "Local test notification",
    notificationDetails: NotificationDetails(android: _details()),
  );
}

Future<void> clearAccountPush() async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  final int next = await _generation() + 1;
  if (!await prefs.setInt(_generationKey, next)) {
    throw StateError("Could not reset notification actions");
  }
  await prefs.remove(_proofKey);
  if (kIsWeb) closeAllNotices();
  if (pushSupported) {
    try {
      // Whoever signs in next has their own contacts.
      await sendIMessagePeople(const []);
    } on Object {
      trace("Could not clear iMessage contacts");
    }
  }
  if (pushSupported && _ready) {
    try {
      await _notes.cancelAll();
      await const MethodChannel("dev.petalnet.loom/alerts")
          .invokeMethod<bool>("clearConversations");
    } on Object {
      trace("Could not dismiss notifications");
    }
  }
  if (pushSupported && _ready) {
    try {
      await UnifiedPush.unregister().timeout(const Duration(seconds: 3));
    } on Object {
      trace("No distributor available for unregistration");
    }
  }
  await reloadPrefs(prefs);
  for (final String key
      in prefs.getKeys().where((k) => k.startsWith("push.")).toList()) {
    await prefs.remove(key);
  }
  tappedNotice.value = null;
  _publishedShortcuts.clear();
  _lastRoomAlertMs.clear();
  if (pushSupported) {
    final dir = Directory("${(await getTemporaryDirectory()).path}/notify");
    if (dir.existsSync()) await dir.delete(recursive: true);
  }
}
