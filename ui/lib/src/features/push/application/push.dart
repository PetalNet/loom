// Android push through UnifiedPush (Android-only; the web build skips it).
// The distributor (ntfy) hands out an endpoint URL; the homeserver pushes
// `event_id_only` notifications to the distributor's Matrix gateway, and the
// Rust core fetches and decrypts the event for the notification text.
import "dart:async";
import "dart:convert";
import "dart:io";
import "dart:ui";

import "package:flutter/foundation.dart";
import "package:flutter/services.dart" show MethodChannel;
import "package:flutter_local_notifications/flutter_local_notifications.dart";
import "package:loom_conversations/loom_conversations.dart";
// The FRB types live under the bridge package src; live.dart does the same.
// ignore: implementation_imports
import "package:loom_spike/src/rust/api/loom.dart" as rust;
import "package:path_provider/path_provider.dart";
import "package:shared_preferences/shared_preferences.dart";
import "package:unifiedpush/unifiedpush.dart";

import "../../../../debug.dart";
import "../../../../live.dart";
import "../../session/domain/session.dart" show LoomSession;
import "../data/web_notify.dart" show closeAllNotices, closeNotices;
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
  void Function(NotificationResponse) onAction,
) async {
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
    final all = await UnifiedPush.getDistributors();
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

const _endpointKey = "push.endpoint";

// Persist a monotonically increasing local generation across logout. Neither
// an old action nor a worker still fetching media may target a later login.
const _generationKey = "alerts.generation";

Future<int> _generation() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  return prefs.getInt(_generationKey) ?? 0;
}

String? roomForNotice(String? payload, int generation) {
  if (payload == null || payload.isEmpty) return null;
  // Only the original installation can accept legacy room-only payloads.
  if (payload.startsWith("!")) return generation == 0 ? payload : null;
  final prefix = "$generation:";
  if (!payload.startsWith(prefix)) return null;
  final room = payload.substring(prefix.length);
  return room.isEmpty ? null : room;
}

/// The distributor serves the Matrix push gateway on its own host
/// (ntfy: `/_matrix/push/v1/notify`). A new endpoint replaces the old one's
/// pusher: left on the homeserver, it pushed every message a second time.
Future<void> _register(String endpoint) async {
  final session = await LiveSession.restore();
  if (session == null) return;
  if (await _recall() case final old? when old != endpoint) {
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
  final session = await LiveSession.restore();
  final endpoint = await _recall();
  if (session == null || endpoint == null) return;
  await session.setPusher(pushkey: endpoint);
  await (await SharedPreferences.getInstance()).remove(_endpointKey);
}

Future<void> _onMessage(Uint8List content) async {
  final Map<String, Object?> body;
  try {
    body = jsonDecode(utf8.decode(content)) as Map<String, Object?>;
  } on Object {
    return;
  }
  final n = body["notification"] ?? body;
  if (n is! Map<String, Object?>) return;
  final roomId = n["room_id"];
  final eventId = n["event_id"];
  if (roomId is! String ||
      roomId.isEmpty ||
      eventId is! String ||
      eventId.isEmpty) {
    return;
  }
  final prefs = await SharedPreferences.getInstance();
  // The app and the background start each keep their own copy.
  await prefs.reload();
  final generation = prefs.getInt(_generationKey) ?? 0;
  final seen = notified(prefs.getStringList(_seenKey) ?? [], eventId);
  if (seen == null) return;
  await prefs.setStringList(_seenKey, seen);
  final session = await LiveSession.restore();
  if (session == null || await _generation() != generation) return;
  // A push can beat the event to this device; one retry covers that.
  rust.PushPreview preview = const rust.PushPreview.notFound();
  for (final wait in const [Duration.zero, Duration(seconds: 3)]) {
    await Future<void>.delayed(wait);
    preview = await session
        .resolveNotification(roomId: roomId, eventId: eventId)
        .catchError((Object e) {
          trace("push $eventId: $e");
          return const rust.PushPreview.notFound();
        });
    if (preview is! rust.PushPreview_NotFound) break;
  }
  switch (preview) {
    // An undecryptable message is still a Message, titled by its room.
    case rust.PushPreview_Message():
      if (await _generation() != generation) return;
      await prefs.setInt(
        "push.received",
        DateTime.now().millisecondsSinceEpoch,
      );
      await _showMessage(session, roomId, preview, generation);
    // A bare "Loom: New message" named no room and replaced the room's
    // own notification, so an event that can't be fetched shows nothing.
    case rust.PushPreview_NotFound():
      trace("push $eventId: not found, not shown");
    case rust.PushPreview_Filtered() || rust.PushPreview_Redacted():
  }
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
  final body = m.body ?? "New message";
  if (direct ?? m.isDirect) return (room ?? m.sender, body);
  return (room ?? m.room, "${m.sender}: $body");
}

int _id(String roomId) => roomId.hashCode & 0x7fffffff;

AndroidNotificationDetails _details({
  StyleInformation? style,
  AndroidBitmap<Object>? largeIcon,
  List<AndroidNotificationAction>? actions,
  String? shortcutId,
  String? label,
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
);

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
  final raw = (await SharedPreferences.getInstance()).getString(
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
  final prefs = await SharedPreferences.getInstance();
  if (messages.isEmpty) {
    await prefs.remove(_stackKey(roomId));
    return;
  }
  final postedAt = DateTime.now().millisecondsSinceEpoch;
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
Future<String?> _cache(LiveSession session, String? source, {int? size}) async {
  if (source == null) return null;
  try {
    final dir = Directory("${(await getTemporaryDirectory()).path}/notify");
    await dir.create(recursive: true);
    final name =
        "${source.hashCode & 0x7fffffff}${size == null ? "" : "_$size"}";
    final file = File("${dir.path}/$name");
    if (!file.existsSync()) {
      final bytes = await session.mediaBytes(
        source: source,
        width: size,
        height: size,
      );
      await file.writeAsBytes(bytes, flush: true);
    }
    return file.path;
  } on Object catch (e) {
    trace("notification media: $e");
    return null;
  }
}

String _contentUri(String path) =>
    "content://dev.petalnet.loom_ui_shell.notify/notify/${path.split("/").last}";

/// A conversation notification (MessagingStyle): a Person with an avatar per
/// sender, the room as the title of a group, and a photo's preview with its
/// caption as the text (#123).
Future<void> _showMessage(
  LiveSession session,
  String roomId,
  rust.PushPreview_Message m,
  int generation,
) async {
  final policy = await NoticePolicy.load(session, roomId);
  if (await _generation() != generation) return;
  if (!policy.enabled) {
    await dismissRoom(roomId);
    return;
  }
  if (policy.preview != NoticePreview.full) {
    await _showRestricted(roomId, m, policy, generation);
    return;
  }
  // Stack onto the room's notification only while it is still showing: one
  // dismissed or opened is read.
  final showing = (await _notes.getActiveNotifications()).any(
    (n) => n.id == _id(roomId),
  );
  final messages = stack(showing ? await _recallStack(roomId) : [], (
    sender: m.sender,
    senderId: m.senderId,
    avatar: await _cache(session, m.senderAvatar, size: 96),
    text: m.body ?? "New message",
    ts: m.ts.toInt(),
    image: await _cache(session, m.image),
  ));

  final roomAvatar = m.isDirect
      ? null
      : await _cache(session, m.roomAvatar, size: 96);
  // Media downloads can outlive a change to the privacy or Ghost settings.
  final latest = await NoticePolicy.load(session, roomId);
  if (await _generation() != generation) return;
  if (!latest.enabled) {
    await dismissRoom(roomId);
    return;
  }
  if (latest.preview != NoticePreview.full) {
    await _showRestricted(roomId, m, latest, generation);
    return;
  }
  await _saveStack(roomId, messages);
  // A conversation shortcut puts the room in the Conversations section and
  // lets it bubble; the notification still shows without one.
  var conversation = true;
  try {
    await publishConversation(
      roomId,
      name: noticeText(m).$1,
      icon: m.isDirect ? messages.last.avatar : roomAvatar,
      group: !m.isDirect,
    );
  } on Object catch (e) {
    trace("conversation shortcut: $e");
    conversation = false;
  }
  if (await _generation() != generation) return;
  await _notes.show(
    id: _id(roomId),
    title: noticeText(m).$1,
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
      ),
    ),
    payload: "$generation:$roomId",
  );
  if (!conversation) return;
  try {
    await allowBubble(_id(roomId), roomId);
  } on Object catch (e) {
    trace("conversation bubble: $e");
  }
}

/// The room of the notification the user last tapped, for the app to open.
final tappedRoom = ValueNotifier<String?>(null);

/// Notifications are set up ([initPush] ran); tests never set them up.
var _ready = false;

/// Sets [tappedRoom] when a notification tap started the app.
Future<void> openLaunchNotification() async {
  if (!_ready) return;
  final launch = await _notes.getNotificationAppLaunchDetails();
  final r = launch?.notificationResponse;
  if (launch?.didNotificationLaunchApp ?? false) {
    if (r != null && r.actionId == null) {
      tappedRoom.value = roomForNotice(r.payload, await _generation());
    }
  }
}

/// A tap opens the notification's room. Reply, Mark as read or Mute run in
/// a background isolate when the app is closed, from an entry point in
/// main.dart.
Future<void> notificationAction(NotificationResponse r) async {
  if (r.actionId != null) DartPluginRegistrant.ensureInitialized();
  final generation = await _generation();
  final roomId = roomForNotice(r.payload, generation);
  if (roomId == null) return;
  if (r.actionId == null) {
    tappedRoom.value = roomId;
    return;
  }
  final startedAtMs = DateTime.now().millisecondsSinceEpoch;
  await performNotificationAction(
    roomId: roomId,
    action: r.actionId!,
    input: r.input,
    restore: () async {
      final session = await LiveSession.restore();
      return await _generation() == generation ? session : null;
    },
    dismiss: () => dismissRoom(roomId, startedAtMs: startedAtMs),
    policy: (s) async => await _generation() == generation
        ? await NoticePolicy.load(s, roomId, automatic: r.actionId == "reply")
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
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final key = _stackKey(roomId);
    final before = prefs.getString(key);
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
    await _notes.cancel(id: _id(roomId));
    // A headless push can update preferences while Android cancels.
    if (before != null) {
      await prefs.reload();
      if (prefs.getString(key) == before) await prefs.remove(key);
    }
  } on Object {
    // Notification cleanup must never turn an accepted action into a retry.
    trace("room notification cleanup failed");
  }
}

/// Leave the notification available if restoration or the action fails.
/// Once a reply is accepted, a failed receipt must not invite a second send.
Future<void> performNotificationAction({
  required String roomId,
  required String action,
  required String? input,
  required Future<LoomSession?> Function() restore,
  required Future<void> Function() dismiss,
  Future<NoticePolicy> Function(LoomSession session)? policy,
}) async {
  if (roomId.isEmpty || !const {"reply", "read", "mute"}.contains(action)) {
    return;
  }
  final text = input?.trim() ?? "";
  if (action == "reply" && text.isEmpty) return;
  try {
    final session = await restore();
    if (session == null) return;
    Future<bool> read() async {
      final current = await policy?.call(session);
      if (current != null && !current.allowRead) return false;
      await session.markRead(
        roomId: roomId,
        private: current?.privateReceipt ?? false,
      );
      return true;
    }

    switch (action) {
      case "reply":
        await session.sendText(roomId: roomId, body: text);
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
  rust.PushPreview_Message message,
  NoticePolicy policy,
  int generation,
) async {
  final (title, body) = noticeText(message, preview: policy.preview);
  final prefs = await SharedPreferences.getInstance();
  // Replace the rich stack with just a timestamp so concurrent dismissals
  // can still distinguish this notification from an older one.
  await prefs.setString(
    _stackKey(id),
    jsonEncode([
      {"postedAt": DateTime.now().millisecondsSinceEpoch},
    ]),
  );
  if (await _generation() != generation) return;
  await _notes.show(
    id: _id(id),
    title: title,
    body: body,
    notificationDetails: NotificationDetails(
      android: _details(
        actions: noticeActions(policy),
        label: policy.label,
        largeIcon: policy.artwork == null
            ? null
            : ByteArrayAndroidBitmap(policy.artwork!),
      ),
    ),
    payload: "$generation:$id",
  );
}

Future<void> _registration(String status) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString("push.registration", status);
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
  final prefs = await SharedPreferences.getInstance();
  final next = await _generation() + 1;
  if (!await prefs.setInt(_generationKey, next)) {
    throw StateError("Could not reset notification actions");
  }
  if (kIsWeb) closeAllNotices();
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
  await prefs.reload();
  for (final key
      in prefs.getKeys().where((k) => k.startsWith("push.")).toList()) {
    await prefs.remove(key);
  }
  tappedRoom.value = null;
  if (pushSupported) {
    final dir = Directory("${(await getTemporaryDirectory()).path}/notify");
    if (dir.existsSync()) await dir.delete(recursive: true);
  }
}
