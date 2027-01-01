import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart" hide setUp, test, testWidgets;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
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

  Future<void> open(WidgetTester t, String initial) async {
    account = _Account();
    room = account.book.contacts
        .firstWhere((p) => p.id == "theo")
        .routes
        .first
        .roomId;
    queue = [
      {"text": initial, "files": []},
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
