import "dart:convert";
import "dart:io";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/components/settings_rows.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/openbubbles/data/backup.dart";
import "package:loom_ui_shell/src/features/openbubbles/data/store.dart";
import "package:loom_ui_shell/src/features/openbubbles/presentation/backup_section.dart";
import "package:loom_ui_shell/src/features/openbubbles/presentation/cloud_page.dart";
import "package:loom_ui_shell/src/features/openbubbles/presentation/local_page.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:material_ui/material_ui.dart";

const _engine = MethodChannel("dev.petalnet.loom/engine_file");
const _apple = MethodChannel("dev.petalnet.loom/local_imessage");
const _picker = MethodChannel("dev.petalnet.loom/openbubbles_backup");
const _history = MethodChannel("dev.petalnet.loom/openbubbles_history");
const _delivery = MethodChannel("dev.petalnet.loom/imessage_alerts");

/// What Android says of iMessage's background delivery.
Future<Object?> _off(MethodCall _) async => {
  "background": false,
  "enabled": true,
  "permission": false,
  "preview": "private",
};

/// The colour of the button [label] of the dialog on show.
Color? _fill(WidgetTester t, String label) => t
    .widget<Material>(
      find
          .ancestor(
            of: find.descendant(
              of: find.byType(Dialog),
              matching: find.text(label),
            ),
            matching: find.byType(Material),
          )
          .first,
    )
    .color;

ColorScheme _colors(WidgetTester t) =>
    Theme.of(t.element(find.byType(Dialog))).colorScheme;

void main() {
  test("a yes or no is asked with the shared dialog", () {
    // Dialogs that hold something to do or read, not a question: naming a
    // bridge account, assigning chats, the copied routes, a device's name.
    const own = {
      "lib/src/features/settings/presentation/chat_accounts.dart",
      "lib/src/features/settings/presentation/route_settings_page.dart",
      "lib/src/features/settings/presentation/account_sessions.dart",
      "lib/src/components/identity.dart",
    };
    final Set<String> found = {
      for (final FileSystemEntity f in Directory(
        "lib",
      ).listSync(recursive: true))
        if (f is File &&
            f.path.endsWith(".dart") &&
            f.readAsStringSync().contains("AlertDialog("))
          f.path,
    };
    check(found).deepEquals(own);
    // One question, wherever it is asked from.
    final List<Match> asking = [
      for (final FileSystemEntity f in Directory(
        "lib",
      ).listSync(recursive: true))
        if (f is File && f.path.endsWith(".dart"))
          ..."Remove from Loom?".allMatches(f.readAsStringSync()),
    ];
    check(asking).length.equals(1);
  });

  testWidgets("clearing the connection's history asks first, and fits a small "
      "phone with large text", (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 480);
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final commands = <String>[];
    final TestDefaultBinaryMessenger messenger =
        t.binding.defaultBinaryMessenger
          ..setMockMethodCallHandler(_delivery, _off)
          ..setMockMethodCallHandler(_engine, (_) async => "ready")
          ..setMockMethodCallHandler(_apple, (call) async {
            final args = jsonDecode(call.arguments! as String) as Wire;
            commands.add(args["type"]! as String);
            return jsonEncode({
              "historyScope": "test",
              "stage": "registered",
              "connected": true,
              "handles": ["tel:+14155550123"],
            });
          });
    final network = OpenBubblesNetwork();
    addTearDown(() {
      network.dispose();
      messenger
        ..setMockMethodCallHandler(_delivery, null)
        ..setMockMethodCallHandler(_engine, null)
        ..setMockMethodCallHandler(_apple, null);
    });
    await network.request("restore");
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(MockLoom()),
          openBubblesProvider.overrideWithValue(network),
        ],
        child: const MaterialApp(home: LocalIMessagePage()),
      ),
    );
    await t.pumpAndSettle();
    final Finder row = find.text("Clear connection history");
    await t.scrollUntilVisible(
      row,
      120,
      scrollable: find.byType(Scrollable).first,
    );
    Future<void> ask() async {
      await t.ensureVisible(row);
      await t.pumpAndSettle();
      await t.tap(row);
      await t.pumpAndSettle();
      check(t.takeException()).isNull();
      check(find.text("Clear connection history?")).findsOne();
      check(
        find.text(
          "Remove live messages and imported iCloud messages for this connection from this phone. File backups, iCloud previews and other devices are unaffected.",
        ),
      ).findsOne();
      check(_fill(t, "Clear history")).equals(_colors(t).error);
    }

    await ask();
    await t.tap(find.text("Cancel"));
    await t.pumpAndSettle();
    await ask();
    await t.tapAt(const Offset(2, 2));
    await t.pumpAndSettle();
    check(find.byType(Dialog)).findsNothing();
    await ask();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    check(find.byType(Dialog)).findsNothing();
    check(find.byType(LocalIMessagePage)).findsOne();
    check(commands).not((it) => it.contains("clearHistory"));
    await ask();
    await t.tap(find.text("Clear history"));
    await t.pumpAndSettle();
    check(commands.where((c) => c == "clearHistory")).length.equals(1);
  });

  testWidgets("saved history is removed only after a yes", (t) async {
    const backup = Backup(
      skipped: 0,
      chats: [BackupChat(id: "1", title: "Weekend", messages: [])],
    );
    HistoryStore.reset();
    final saved = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_history, (
      call,
    ) async {
      saved.add(call.method);
      return null;
    });
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _history,
        null,
      ),
    );
    final network = OpenBubblesNetwork()..backup = backup;
    addTearDown(network.dispose);
    await t.pumpWidget(
      ProviderScope(
        overrides: [openBubblesProvider.overrideWithValue(network)],
        child: MaterialApp(
          home: Scaffold(body: ListView(children: const [BackupSection()])),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text("Remove from Loom"));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    check(find.text("Remove saved history?")).findsOne();
    check(
      find.text(
        "Loom will remove the imported chats from this device. The original backup stays intact.",
      ),
    ).findsOne();
    check(_fill(t, "Remove")).equals(_colors(t).error);
    await t.tap(find.text("Cancel"));
    await t.pumpAndSettle();
    check(network.backup).equals(backup);
    check(find.text("View history")).findsOne();
    check(saved).not((it) => it.contains("clear"));
    await t.tap(find.text("Remove from Loom"));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text("Remove"));
    await t.pumpAndSettle();
    check(saved.where((m) => m == "clear")).length.equals(1);
    check(network.backup).isNull();
    check(find.text("View history")).findsNothing();
    check(find.text("Import chat backup")).findsOne();
  });

  testWidgets("a preview is discarded only after a yes", (t) async {
    final commands = <String>[];
    final TestDefaultBinaryMessenger messenger =
        t.binding.defaultBinaryMessenger
          ..setMockMethodCallHandler(_delivery, _off)
          ..setMockMethodCallHandler(_apple, (call) async {
            final args = jsonDecode(call.arguments! as String) as Wire;
            commands.add(args["type"]! as String);
            return jsonEncode({
              "historyScope": "test",
              "connected": true,
              "handles": ["tel:+14155550123"],
              "cloudResult": {
                "scope": "test",
                "trusted": true,
                "complete": true,
                "messages": 2,
                "chats": 1,
                "attachments": 0,
                "skipped": 0,
              },
            });
          });
    final network = OpenBubblesNetwork();
    addTearDown(() {
      network.dispose();
      messenger
        ..setMockMethodCallHandler(_delivery, null)
        ..setMockMethodCallHandler(_apple, null);
    });
    await network.request("restore");
    await t.pumpWidget(
      ProviderScope(
        overrides: [openBubblesProvider.overrideWithValue(network)],
        child: const MaterialApp(home: CloudHistoryPage()),
      ),
    );
    await t.pumpAndSettle();
    // What was found is in the tiles every settings page has.
    final List<SettingsSurface> counts = t
        .widgetList<SettingsSurface>(find.byType(SettingsSurface))
        .toList();
    check([for (final s in counts) (s.above, s.below)])
        .deepEquals([(0, 1), (1, 1), (1, 1), (1, 0)]);
    for (final (label, count) in [
      ("Chats", "1"),
      ("Messages", "2"),
      ("Skipped records", "0"),
    ]) {
      check(
        find.descendant(
          of: find.ancestor(
            of: find.text(label),
            matching: find.byType(SettingsSurface),
          ),
          matching: find.text(count),
        ),
      ).findsOne();
    }
    for (final (String answer, int times) in [("Cancel", 0), ("Discard", 1)]) {
      final Finder button = find.text("Discard preview");
      await t.ensureVisible(button);
      await t.tap(button);
      await t.pumpAndSettle();
      check(find.text("Discard preview?")).findsOne();
      check(_fill(t, "Discard")).equals(_colors(t).error);
      await t.tap(find.text(answer));
      await t.pumpAndSettle();
      check(commands.where((c) => c == "cloud.discard")).length.equals(times);
    }
  });

  testWidgets("saved history is replaced only after a yes", (t) async {
    const old = Backup(
      skipped: 0,
      chats: [BackupChat(id: "1", title: "Weekend", messages: [])],
    );
    final List<int> archive = utf8.encode(
      jsonEncode({
        "chats": [
          {
            "guid": "iMessage;-;sam@example.test",
            "participants": [
              {"address": "sam@example.test"},
            ],
          },
        ],
        "messages": [
          {
            "guid": "a",
            "chat": "iMessage;-;sam@example.test",
            "dateCreated": 1000,
            "isFromMe": false,
            "handle": {"address": "sam@example.test"},
            "text": "Hi",
          },
        ],
        "atts": <Object?>[],
      }),
    );
    final file = Uint8List.fromList([
      ...(ByteData(4)..setUint32(0, archive.length)).buffer.asUint8List(),
      ...archive,
    ]);
    HistoryStore.reset();
    var read = false;
    final saved = <String>[];
    final TestDefaultBinaryMessenger messenger =
        t.binding.defaultBinaryMessenger
          ..setMockMethodCallHandler(_picker, (call) async {
            switch (call.method) {
              case "pick":
                read = false;
                return true;
              case "read" when !read:
                read = true;
                return file;
            }
            return null;
          })
          ..setMockMethodCallHandler(_history, (call) async {
            saved.add(call.method);
            return null;
          });
    final network = OpenBubblesNetwork()..backup = old;
    addTearDown(() {
      network.dispose();
      messenger
        ..setMockMethodCallHandler(_picker, null)
        ..setMockMethodCallHandler(_history, null);
    });
    await t.pumpWidget(
      ProviderScope(
        overrides: [openBubblesProvider.overrideWithValue(network)],
        child: MaterialApp(
          home: Scaffold(body: ListView(children: const [BackupSection()])),
        ),
      ),
    );
    await t.pumpAndSettle();
    // Reading and saving the file is work outside the test's clock.
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await t.pump(const Duration(milliseconds: 20));
      }
      check(done()).isTrue();
      await t.pump(const Duration(seconds: 1));
    }

    Future<void> ask() async {
      await t.tap(find.text("Replace backup"));
      await until(
        () => find.text("Replace saved history?").evaluate().isNotEmpty,
      );
      check(
        find.text(
          "Loom will replace the imported chats on this device with the selected backup. Both original files stay intact.",
        ),
      ).findsOne();
      check(_fill(t, "Replace")).equals(_colors(t).error);
    }

    await ask();
    await t.tap(find.text("Cancel"));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    check(find.byType(Dialog)).findsNothing();
    check(network.backup).equals(old);
    check(saved).not((it) => it.contains("save"));
    await ask();
    await t.tap(find.text("Replace"));
    await until(() => network.backup != old);
    check(network.backup!.chats.single.id)
        .equals("iMessage;-;sam@example.test");
    check(saved.where((m) => m == "save")).length.equals(1);
  });

  testWidgets("a pinned person with no chat is unpinned only after a yes", (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(420, 860);
    addTearDown(t.view.reset);
    final session = MockLoom();
    final container = ProviderContainer.test(
      overrides: previewOverrides(session),
    );
    await t.pumpWidget(
      UncontrolledProviderScope(container: container, child: const LoomApp()),
    );
    await t.pumpAndSettle();
    final AddressBook book = container.read(addressBookProvider(session));
    book.store.phone("dana", "Dana Reyes", const ["tel:+15550001111"]);
    await book.commit();
    final String id = book.store.root("dana");
    await book.pin(id, true);
    // First, so it is on screen.
    await book.move(id, 0);
    await t.pumpAndSettle();
    final Finder tile = find.descendant(
      of: find.byType(SliverGrid),
      matching: find.textContaining("Dana"),
    );
    Future<void> ask() async {
      await t.longPress(tile);
      await t.pumpAndSettle();
      check(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.text("Dana Reyes"),
        ),
      ).findsOne();
      // Nothing is lost by it, so it is not in the colour of a removal.
      check(_fill(t, "Unpin")).not((it) => it.equals(_colors(t).error));
    }

    await ask();
    await t.tap(find.text("Cancel"));
    await t.pumpAndSettle();
    check(book.store.pinned(id)).isTrue();
    await ask();
    await t.tap(find.text("Unpin"));
    await t.pumpAndSettle();
    check(book.store.pinned(id)).isFalse();
    check(tile).findsNothing();
  });
}
