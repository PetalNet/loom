import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart" hide setUp, test, testWidgets;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/features/conversation/application/direct_share.dart";
import "package:loom_ui_shell/src/features/ghost/ghost_store.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

import "fixed_clock.dart";

const _share = MethodChannel("dev.petalnet.loom/incoming_share");

class _Account extends MockLoom {
  final sent = <(String, String)>[];
  bool refuse = true;
  @override
  Future<void> sendText({required String roomId, required String body}) async =>
      sent.add((roomId, body));

  @override
  Future<void> sendMedia({
    required String roomId,
    required List<int> bytes,
    required String filename,
    required String mimetype,
    String? caption,
    int? width,
    int? height,
    int? durationMs,
    List<double>? waveform,
    MediaThumbnail? thumbnail,
    String? replyTo,
  }) async {
    if (refuse && filename == "b.pdf") throw StateError("offline");
    sent.add((roomId, "$filename $mimetype ${bytes.single} ${caption ?? ""}"));
  }
}

void main() {
  late _Account account;
  late String room;
  late List<Map<String, Object>> queue;

  Future<void> open(WidgetTester t, String initial, {String? shortcut}) async {
    account = _Account();
    room = account.book.contacts
        .firstWhere((p) => p.id == "theo")
        .routes
        .first
        .roomId;
    queue = [
      {
        "text": initial,
        "files": [],
        if (shortcut != null) "room": shortcut == "theo" ? room : shortcut,
      },
    ];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_share, (
      call,
    ) async {
      check(call.method).equals("take");
      return queue.isEmpty ? null : queue.removeAt(0);
    });
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences settings = await SharedPreferences.getInstance();
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          deviceSettingsProvider.overrideWithValue(settings),
          ...previewOverrides(account),
        ],
        child: const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> select(WidgetTester t) async {
    await t.enterText(find.byType(TextField).last, "Theo");
    await t.pumpAndSettle();
    await t.tap(find.byKey(ValueKey("forward to $room")));
    await t.pumpAndSettle();
    check(account.sent).isEmpty();
    await t.tap(find.text("Send"));
    await t.pumpAndSettle();
  }

  for (final global in [false, true]) {
    testWidgets(
      "Direct Share keeps suggestions in ${global ? "global" : "per-chat"} Ghost Mode",
      (t) async {
        await open(t, "A link");
        final ProviderContainer scope = ProviderScope.containerOf(
          t.element(find.byType(LoomApp)),
          listen: false,
        );
        final ProviderSubscription<IList<ShareChat>?> suggestions = scope
            .listen(directShareProvider(account), (_, _) {});
        addTearDown(suggestions.close);
        final IList<ShareChat> before = suggestions.read()!;
        check(before).isNotEmpty();
        final GhostController ghost = scope.read(ghostProvider(account));
        final String id = before.first.id;
        if (global) {
          await ghost.setGlobal(ghostForever);
        } else {
          await ghost.setChat(id, ghostForever, rooms: [id]);
        }
        await t.pumpAndSettle();
        check(ghost.isRoomProtected(id)).isTrue();
        check(suggestions.read()).equals(before);
      },
    );
  }

  test("suggestions skip private and archived chats", () async {
    final session = MockLoom();
    final rooms = <String, RoomSummary>{
      for (final room in await session.rooms().first) room.id: room,
    };
    final List<Contact> contacts = session.book.contacts;
    final IList<ShareChat> before = recentShareChats(
      contacts,
      rooms,
      const {},
      (_) => true,
    );
    check(before.length).equals(4);
    final IList<ShareChat> after = recentShareChats(contacts, rooms, {
      before[1].id: (archived: true, low: null, muted: null, marked: null),
    }, (id) => id != before.first.id);
    check(after.first).equals(before[2]);
    check(after.contains(before.first)).isFalse();
    check(after.contains(before[1])).isFalse();
  });

  testWidgets(
    "a direct share preselects its visible destination and waits for Send",
    (t) async {
      await open(t, "Review this", shortcut: "theo");
      check(find.byKey(ValueKey("forward to $room"))).findsOne();
      check(account.sent).isEmpty();
      await t.tap(find.text("Send"));
      await t.pumpAndSettle();
      check(account.sent).deepEquals([(room, "Review this")]);
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
    },
  );

  testWidgets("an unknown shortcut leaves the ordinary picker unselected", (
    t,
  ) async {
    await open(t, "No such chat", shortcut: "!gone:example.org");
    check(find.text("Share to")).findsOne();
    check(find.text("Send")).findsNothing();
    await select(t);
    check(account.sent).deepEquals([(room, "No such chat")]);
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
  });

  testWidgets("cold share waits for a destination and explicit send", (
    t,
  ) async {
    const url = "https://example.org/article";
    await open(t, url);
    check(find.text(url)).findsOne();
    await select(t);
    check(account.sent).deepEquals([(room, url)]);
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    check(find.text("Share to")).findsNothing();
  });

  testWidgets("a new share wakes the idle picker after dismissal", (t) async {
    await open(t, "discard");
    await t.tap(find.byTooltip("Close").last);
    await t.pumpAndSettle();
    check(find.text("Share to")).findsNothing();
    queue.add({"text": "new share", "files": []});
    await t.binding.defaultBinaryMessenger.handlePlatformMessage(
      _share.name,
      _share.codec.encodeMethodCall(const MethodCall("available")),
      null,
    );
    await t.pumpAndSettle();
    check(find.text("new share")).findsOne();
    check(account.sent).isEmpty();
  });

  testWidgets(
    "warm files wait behind a cancelled share and retry only the failed file",
    (t) async {
      await open(t, "discard me");
      queue.add({
        "text": "Notes",
        "files": [
          for (final name in ["a.pdf", "b.pdf"])
            {
              "name": name,
              "mime": "application/pdf",
              "bytes": Uint8List.fromList([42]),
            },
        ],
      });
      await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        _share.name,
        _share.codec.encodeMethodCall(const MethodCall("available")),
        null,
      );
      await t.pumpAndSettle();
      check(find.text("discard me")).findsOne();
      await t.tap(find.byTooltip("Close").last);
      await t.pumpAndSettle();
      check(find.text("Notes\na.pdf\nb.pdf")).findsOne();
      await select(t);
      check(account.sent)
          .deepEquals([(room, "a.pdf application/pdf 42 Notes")]);
      account.refuse = false;
      await t.tap(find.text("Try again"));
      await t.pumpAndSettle();
      check(account.sent).deepEquals([
        (room, "a.pdf application/pdf 42 Notes"),
        (room, "b.pdf application/pdf 42 "),
      ]);
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
    },
  );
}
