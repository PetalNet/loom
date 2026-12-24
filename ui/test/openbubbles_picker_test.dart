import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/openbubbles/data/backup.dart";
import "package:loom_ui_shell/src/features/openbubbles/presentation/backup_section.dart";
import "package:material_ui/material_ui.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const picker = MethodChannel("dev.petalnet.loom/openbubbles_backup");
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(picker, null));

  test("streams a document and closes the picker after EOF", () async {
    const chat = "iMessage;-;sam@example.test";
    final Uint8List json = utf8.encode(
      jsonEncode({
        "chats": [
          {"guid": chat},
        ],
        "messages": [
          {
            "guid": "a",
            "chat": chat,
            "text": "hello",
            "isFromMe": true,
            "dateCreated": 1,
          },
        ],
        "atts": <Object?>[],
      }),
    );
    final Iterator<Uint8List> chunks = [
      (ByteData(4)..setUint32(0, json.length)).buffer.asUint8List(),
      json,
    ].iterator;
    var releases = 0;
    messenger.setMockMethodCallHandler(picker, (call) async {
      switch (call.method) {
        case "pick":
          return true;
        case "read":
          return chunks.moveNext() ? chunks.current : null;
        case "release":
          releases++;
          return null;
        default:
          throw StateError(call.method);
      }
    });
    final Backup? backup = await pickOpenBubblesBackup(active: () => true);
    check(backup!.chats.single.messages.single.text).equals("hello");
    check(releases).equals(1);
  });

  test("all skipped messages are distinguished from an empty export", () async {
    const chat = "iMessage;-;sam@example.test";
    final Uint8List json = utf8.encode(
      jsonEncode({
        "chats": [
          {"guid": chat},
        ],
        "messages": [
          {"guid": "invalid", "chat": chat, "dateCreated": -1},
        ],
        "atts": <Object?>[],
      }),
    );
    final Iterator<Uint8List> chunks = [
      (ByteData(4)..setUint32(0, json.length)).buffer.asUint8List(),
      json,
    ].iterator;
    var released = false;
    messenger.setMockMethodCallHandler(picker, (call) async {
      if (call.method == "pick") return true;
      if (call.method == "read" && chunks.moveNext()) return chunks.current;
      if (call.method == "release") released = true;
      return null;
    });
    await check(pickOpenBubblesBackup(active: () => true))
        .throws<FormatException>(
          (failure) => failure
              .has((e) => e.message, "message")
              .contains("1 message was skipped"),
        );
    check(released).isTrue();
  });

  test(
    "closing settings while picking releases the document without reading",
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(picker, (call) async {
        calls.add(call.method);
        return call.method == "pick" ? true : null;
      });
      check(await pickOpenBubblesBackup(active: () => false)).isNull();
      check(calls).deepEquals(["pick", "release"]);
    },
  );

  test("truncated archives release the picker on failure", () async {
    var released = false;
    messenger.setMockMethodCallHandler(picker, (call) async {
      if (call.method == "release") released = true;
      return call.method == "pick" ? true : null;
    });
    await check(pickOpenBubblesBackup(active: () => true))
        .throws<FormatException>();
    check(released).isTrue();
  });

  testWidgets("a cancelled import leaves the archive empty", (t) async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(picker, (call) async {
      calls.add(call.method);
      return false;
    });
    await t.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: Scaffold(body: BackupSection())),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text("Import chat backup"));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    check(calls).deepEquals(["pick"]);
    check(find.byType(LinearProgressIndicator)).findsNothing();
    check(find.text("View history")).findsNothing();
  });
}
