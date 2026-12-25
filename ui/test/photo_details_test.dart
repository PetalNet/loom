import "dart:async";
import "dart:convert";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/media/presentation/shared_media.dart";
import "package:loom_ui_shell/src/features/networks/registry.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/contacts.dart"
    show isLocalRoom;
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/people/application/people.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:material_ui/material_ui.dart";

/// A 1×1 PNG.
final Uint8List _png = base64Decode(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA"
  "60e6kgAAAABJRU5ErkJggg==",
);

class _Bytes extends MockLoom {
  new(this.listed);
  final List<RoomSummary> listed;

  @override
  Stream<List<RoomSummary>> rooms() => Stream.value(listed);

  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) async => _png;
}

RoomSummary _room(
  String id,
  String network, {
  String? host,
  String? bridge,
  String? member,
}) => RoomSummary(
  id: id,
  name: "Quill Marsh",
  unread: BigInt.zero,
  faces: const [],
  reactions: true,
  previewSettled: true,
  lastRead: false,
  encrypted: true,
  network: network,
  bridgeHost: host,
  bridgeName: bridge,
  directMember: member,
  dmIdentifiers: const [],
  isDirect: true,
  markedUnread: false,
  invite: false,
  isSpace: false,
  isChannel: false,
  isBridgeBot: false,
  favourite: false,
  lowPriority: false,
  muted: false,
  archived: false,
);

/// The two lines on how a photo in [room] arrived, read in its details as
/// opened from the chat or from the chat's shared media.
Future<List<String>> _delivery(
  WidgetTester t,
  RoomSummary room, {
  required bool shared,
  bool listed = true,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(900, 1000);
  addTearDown(t.view.reset);
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel("com.llfbandit.record/messages"),
    (_) async => null,
  );
  // The server has none of the rooms this device makes itself.
  final session = _Bytes([if (listed && !isLocalRoom(room.id)) room]);
  final apple = OpenBubblesNetwork();
  addTearDown(apple.dispose);
  final person = Contact(
    id: "quill",
    name: "Quill Marsh",
    kind: Kind.chats,
    routes: [
      Endpoint(
        roomId: room.id,
        network: networkOf(room.network),
        handle: "@quill:example.org",
      ),
    ],
  );
  final photo = Event(
    id: "p",
    roomId: room.id,
    eventId: "p",
    body: "tide.png",
    time: DateTime(2026),
    delivery: Delivery.received,
    media: const MediaInfo(
      source: "tide",
      filename: "tide.png",
      mimetype: "image/png",
    ),
    sender: "@quill:example.org",
  );
  await t.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        if (shared)
          accountProvider.overrideWithBuild((_, _) => session)
        else
          ...previewOverrides(session),
        networkRegistryProvider(session).overrideWith((ref) {
          final Control prefs = ref.read(controlProvider(session));
          return NetworkRegistry([
            MatrixAdapter(session, prefs),
            OpenBubblesAdapter(session, prefs, apple, readOnly: false),
          ]);
        }),
        openBubblesProvider.overrideWithValue(apple),
        contactsProvider(session).overrideWithValue(AsyncData([person].lock)),
        mergedConversationProvider(
          session,
          person.id,
        ).overrideWithValue(AsyncData([photo].toIList())),
      ],
      child: MaterialApp(
        home: shared
            ? SharedMediaPage(person)
            : Conversation(person: person, initialRoom: room.id),
      ),
    ),
  );
  await t.pumpAndSettle();
  await t.tap(find.byType(MediaView), warnIfMissed: false);
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
  await t.tap(find.byTooltip("More").last);
  await t.pumpAndSettle();
  await t.tap(find.text("Info"));
  await t.pumpAndSettle();
  final Finder came = find.textContaining("Came through");
  check(came).findsOne();
  final List<String> lines = [
    for (final Text line in t.widgetList<Text>(
      find.descendant(
        of: find.ancestor(of: came, matching: find.byType(Column)).first,
        matching: find.byType(Text),
      ),
    ))
      line.data!,
  ];
  await t.pumpWidget(const SizedBox());
  return lines;
}

void main() {
  // #43, #102: every one of these but Matrix said "via a Beeper bridge".
  final cases = <String, (RoomSummary, List<String>)>{
    "a Beeper bridge": (
      _room("!a:x", "gmessages", host: "beeper"),
      ["Came through Google Messages", "via a Beeper bridge"],
    ),
    "a self-hosted bridge": (
      _room("!b:x", "whatsapp", host: "self"),
      ["Came through WhatsApp", "via a self-hosted bridge"],
    ),
    "a bridge on this device": (
      _room("!c:x", "signal", host: "local"),
      ["Came through Signal", "via an on-device bridge"],
    ),
    "a bridge nobody is known to run": (
      _room("!d:x", "telegram"),
      ["Came through Telegram", "via a bridge"],
    ),
    "a bridge to a network Loom doesn't know": (
      _room("!e:x", "pager", host: "self", bridge: "Pager"),
      ["Came through Pager", "via a self-hosted bridge"],
    ),
    "a bridge whose name hides characters": (
      _room("!f:x", "pager", host: "self", bridge: "Pa\u202eger\n"),
      ["Came through Pager", "via a self-hosted bridge"],
    ),
    // Any member may have written that name, so it is not repeated.
    "a bridge nobody vouches for": (
      _room("!j:x", "pager", bridge: "Signal, encrypted"),
      ["Came through Bridge", "via a bridge"],
    ),
    "a bridge with no name": (
      _room("!g:x", "pager"),
      ["Came through Bridge", "via a bridge"],
    ),
    "iMessage that Loom runs itself": (
      _room("$localApple:quill", "imessage"),
      ["Came through iMessage", "without a bridge"],
    ),
    "Matrix": (
      _room("!h:x", "matrix"),
      ["Came through Matrix", "Sent directly"],
    ),
    // Their chat wears Beeper's mark; the photo still came over Matrix.
    "Matrix, from someone on Beeper": (
      _room("!i:x", "matrix", member: "@quill:beeper.com"),
      ["Came through Matrix", "Sent directly"],
    ),
  };
  for (final MapEntry(key: what, value: (room, said)) in cases.entries) {
    testWidgets("photo details name $what", (t) async {
      check(await _delivery(t, room, shared: false)).deepEquals(said);
      check(await _delivery(t, room, shared: true)).deepEquals(said);
    });
  }

  testWidgets("photo details of a chat no longer listed guess no host", (
    t,
  ) async {
    check(
      await _delivery(
        t,
        _room("!a:x", "gmessages", host: "beeper"),
        shared: true,
        listed: false,
      ),
    ).deepEquals(["Came through Google Messages", "via a bridge"]);
  });
}
