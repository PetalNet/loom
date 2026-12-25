import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/openbubbles/data/backup.dart";
import "package:loom_ui_shell/src/features/openbubbles/data/store.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel("dev.petalnet.loom/openbubbles_history");
  const store = HistoryStore();
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final time = DateTime.utc(2026, 12, 9, 21, 44);
  final backup = Backup(
    skipped: 3,
    chats: [
      BackupChat(
        id: "iMessage;-;a",
        title: "A",
        messages: [
          BackupMessage(
            id: "id",
            sender: "a",
            text: "hello 👋",
            mine: false,
            time: time,
            hasAttachments: true,
          ),
          BackupMessage(
            id: "answer",
            sender: "a",
            text: "yes",
            mine: false,
            time: time,
            hasAttachments: false,
            replyTo: "id",
          ),
        ],
      ),
    ],
  );

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    "round trips the projected history and clears across instances",
    () async {
      Uint8List? bytes;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case "save":
            bytes = call.arguments as Uint8List;
          case "clear":
            bytes = null;
          case "load":
            return bytes;
          default:
            fail("Unknown history operation");
        }
        return null;
      });
      check(await store.load()).isNull();
      await store.save(backup);
      final Backup saved = (await const HistoryStore().load())!;
      check(saved.skipped).equals(3);
      final BackupChat chat = saved.chats.single;
      check(chat.id).equals("iMessage;-;a");
      check(chat.title).equals("A");
      final BackupMessage message = chat.messages.first;
      check(message.id).equals("id");
      check(message.sender).equals("a");
      check(message.text).equals("hello 👋");
      check(message.time.isAtSameMomentAs(time)).isTrue();
      check(message.mine).isFalse();
      check(message.hasAttachments).isTrue();
      check(message.replyTo).isNull();
      check(chat.messages.last.replyTo).equals("id");
      await Future.wait([store.save(backup), const HistoryStore().save(null)]);
      check(await store.load()).isNull();
    },
  );

  test(
    "failed storage does not block explicit clear or accept corrupt data",
    () async {
      final methods = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        methods.add(call.method);
        if (call.method == "save") {
          throw PlatformException(code: "history_unavailable");
        }
        if (call.method == "load") return Uint8List.fromList([255]);
        return null;
      });
      await check(store.save(backup)).throws<PlatformException>();
      await check(store.load()).throws<FormatException>();
      await store.save(null);
      check(methods).deepEquals(["save", "load", "clear"]);
    },
  );
}
