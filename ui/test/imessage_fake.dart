import "dart:async";
import "dart:convert";

import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/composer/application/room_drafts.dart";
import "package:loom_ui_shell/src/features/media/data/media_drafts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/contacts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/openbubbles/data/store.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";

const Direct robin = (
  sender: "mailto:me@example.org",
  peer: "tel:+14155550123",
);
const Direct lena = (sender: "mailto:me@example.org", peer: "tel:+14155550188");
final String login = "a" * 32;

/// The room the core makes for [route], as its list has it.
RoomSummary appleRoom(
  Direct route, {
  String? id,
  String? scope,
  String name = "",
  String? last,
  DateTime? time,
  int unread = 0,
  bool muted = false,
  bool readOnly = false,
}) => RoomSummary(
  id: id ?? localRoomId(route, scope ?? login),
  name: name.isEmpty ? appleHandleLabel(route.peer) : name,
  network: "imessage",
  bridgeHost: "local",
  bridgeAccount: jsonEncode(["imessage", route.sender]),
  dmIdentifiers: [route.peer],
  isDirect: true,
  lastSender: last == null ? null : route.peer,
  lastMessage: last,
  lastTs: time == null ? null : BigInt.from(time.millisecondsSinceEpoch),
  previewSettled: true,
  lastRead: false,
  unread: BigInt.from(unread),
  encrypted: true,
  markedUnread: false,
  invite: false,
  isSpace: false,
  isChannel: false,
  isBridgeBot: false,
  favourite: false,
  lowPriority: false,
  muted: muted,
  readOnly: readOnly,
  archived: false,
  faces: const [],
  reactions: true,
  formatting: false,
  threads: false,
  polls: false,
);

/// The room the core makes for an imported chat.
RoomSummary archiveRoom(
  String id,
  String name, {
  String? last,
  DateTime? time,
}) => RoomSummary(
  id: id,
  name: name,
  network: "imessage",
  bridgeHost: "local",
  dmIdentifiers: const [],
  isDirect: false,
  lastMessage: last,
  lastTs: time == null ? null : BigInt.from(time.millisecondsSinceEpoch),
  previewSettled: true,
  lastRead: false,
  unread: BigInt.zero,
  encrypted: true,
  markedUnread: false,
  invite: false,
  isSpace: false,
  isChannel: false,
  isBridgeBot: false,
  favourite: false,
  lowPriority: false,
  muted: false,
  archived: false,
  readOnly: true,
  faces: const [],
  reactions: false,
  replies: false,
  edits: false,
  deletes: false,
  threads: false,
  polls: false,
);

/// A login whose core holds this phone's iMessage chats. It has no others,
/// and notes what is asked of it.
class DeviceLoom extends MockLoom implements DeviceChats {
  new({super.now});

  /// Everything asked, in order.
  final asked = <String>[];
  final news = <Wire>[];
  Uint8List? key;
  Future<({String answer, Uint8List file})?> Function(String, Uint8List)?
  engine;

  /// While set, opening the chats waits for it.
  Future<void>? opening;

  /// Whether the core turns news away.
  bool deaf = false;

  /// Whether it can't make a room.
  bool full = false;

  /// The rooms whose settings can't be changed.
  final refusing = <String>{};

  List<RoomSummary> list = [];
  final _changes = StreamController<void>.broadcast();
  void show(List<RoomSummary> rooms) {
    list = rooms;
    _changes.add(null);
  }

  @override
  Stream<List<RoomSummary>> rooms() async* {
    yield list;
    yield* _changes.stream.map((_) => list);
  }

  @override
  Future<void> openImessage({
    required Uint8List key,
    required Future<({String answer, Uint8List file})?> Function(
      String question,
      Uint8List file,
    )
    engine,
  }) async {
    asked.add("open");
    await opening;
    this.key = key;
    this.engine = engine;
  }

  @override
  Future<void> imessageNews(String news) async {
    asked.add("news");
    if (deaf) throw StateError("The store is full");
    this.news.add(jsonDecode(news) as Wire);
  }

  @override
  Future<String> imessageChat({
    required String login,
    required String me,
    required String peer,
  }) async {
    asked.add("chat $peer");
    if (full) throw StateError("The store is full");
    final Direct route = (sender: me, peer: peer);
    final String id = localRoomId(route, login);
    if (!list.any((room) => room.id == id)) {
      show([...list, appleRoom(route, scope: login)]);
    }
    return id;
  }

  @override
  Future<void> hideImessages(String roomId, List<String> messages) async =>
      asked.add("hide $roomId ${messages.join(",")}");

  @override
  Future<void> dropUnusedImessageChat(String roomId) async {
    asked.add("drop $roomId");
    show([
      for (final room in list)
        if (room.id != roomId || room.lastMessage != null) room,
    ]);
  }

  @override
  Future<void> eraseImessage() async => asked.add("erase");

  @override
  Future<void> setMuted({required String roomId, required bool on}) async {
    if (refusing.contains(roomId)) throw StateError("Unknown room");
    asked.add("muted $roomId $on");
  }

  @override
  Future<void> setLowPriority({
    required String roomId,
    required bool on,
  }) async => asked.add("low $roomId $on");
  @override
  Future<void> setArchived({required String roomId, required bool on}) async =>
      asked.add("archived $roomId $on");
  @override
  Future<void> markUnread({required String roomId}) async =>
      asked.add("unread $roomId");
}

/// The phone under the app: its iMessage worker, and its encrypted stores.
class ApplePhone {
  new() {
    MediaDrafts.reset();
    RoomDrafts.reset();
    HistoryStore.reset();
    final handlers = <String, Future<Object?> Function(MethodCall)>{
      "local_imessage": _bridge,
      "imessage_alerts": (_) async => {"background": false},
      "openbubbles_history": (_) async => null,
      "media_drafts": _drafts,
    };
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final MapEntry(:key, :value) in handlers.entries) {
      final channel = MethodChannel("dev.petalnet.loom/$key");
      messenger.setMockMethodCallHandler(channel, value);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }
  }

  /// Whether a login was saved by an earlier run.
  bool saved = false;
  bool connected = true;
  late String scope = login;
  List<String> handles = [robin.sender];
  List<Wire> rows = [];
  List<Wire> typing = [];

  /// Whether the next answer has all messages there are, not the latest.
  bool all = false;

  /// Whether some of them can't be read.
  bool torn = false;

  /// What the worker is asked to do, and each other call by its name.
  final asked = <String>[];

  /// The requests themselves, but for polls.
  final requests = <Wire>[];

  /// What it answers with: an error, or nothing at all.
  String? code;
  bool gone = false;

  /// While set, the answer to all but a poll waits for it.
  Future<void>? hold;

  /// Whether files can't be copied to it.
  bool stuck = false;

  /// The drafts, by owner, room and use.
  final drafts = <String, Uint8List>{};

  /// Whether a draft can't be written.
  bool Function(String key) refuses = (_) => false;

  Future<Object?> _bridge(MethodCall call) async {
    if (call.method != "request") {
      if (call.method case "repeat" || "signOut") asked.add(call.method);
      if (call.method == "repeat") all = true;
      return switch (call.method) {
        "hasData" => saved,
        "chatKey" => Uint8List.fromList(List.filled(32, 7)),
        "signOut" => true,
        "repeat" => null,
        _ => false,
      };
    }
    final request = jsonDecode(call.arguments! as String) as Wire;
    final type = request["type"]! as String;
    asked.add(request["op"] as String? ?? type);
    if (type != "poll") requests.add(request);
    if (request["op"] == "stage") {
      if (stuck) throw PlatformException(code: "no_room");
      final int length = base64Decode(request["data"]! as String).length;
      return jsonEncode({"offset": (request["offset"]! as int) + length});
    }
    if (type != "poll") await hold;
    if (gone && type != "poll") throw PlatformException(code: "worker_gone");
    final bool whole = connected && (all || type == "restore");
    if (connected) all = false;
    return jsonEncode({
      "stage": connected ? "registered" : "stopped",
      "connected": connected,
      if (connected) "historyScope": scope,
      if (connected) "handles": handles,
      "messages": rows,
      if (whole) "historyRestored": true,
      if (torn) "historyUnavailable": true,
      if (typing.isNotEmpty) "typing": typing,
      if (type != "poll" && type != "restore") "errorCode": ?code,
    });
  }

  Future<Object?> _drafts(MethodCall call) async {
    if (call.method == "load") return drafts[call.arguments];
    final [Object? key, Object? value] = call.arguments as List<Object?>;
    if (refuses(key! as String)) throw PlatformException(code: "full");
    value == null
        ? drafts.remove(key)
        : drafts[key as String] = value as Uint8List;
    return null;
  }
}

/// A message as the worker has it.
Wire appleRow(
  String id,
  String text, {
  Direct route = robin,
  bool mine = false,
  int time = 1000,
  String? replyTo,
}) => {
  "id": id,
  "sender": mine ? route.sender : route.peer,
  "recipient": mine ? route.peer : route.sender,
  "mine": mine,
  "time": time,
  "text": text,
  "status": mine ? "submitted" : "received",
  "replyTo": ?replyTo,
};
