import "dart:async";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

/// Sync statuses come from the test, as the core reports each sync request.
class _Flaky extends MockLoom {
  final status = StreamController<String>();
  @override
  Stream<String> startSync() => status.stream;

  /// Each chat, with one more message still in the send queue.
  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) => super
      .timeline(roomId: roomId)
      .map(
        (entries) => [
          ...entries,
          TimelineEntry(
            id: "queued",
            sender: userId(),
            body: "On my way",
            // Mock times are today's, whatever the time is now.
            ts: (entries.lastOrNull?.ts ?? BigInt.zero) + BigInt.one,
            isOwn: true,
            kind: "text",
            edited: false,
            sendState: "sending",
            delivery: "sending",
            reactions: {},
            myReactions: [],
            reactionStates: {},
            reactionBridge: {},
            tapbacks: {},
            readBy: [],
            readReceipts: [],
          ),
        ],
      );
}

void main() {
  testWidgets("the header and queued messages say offline only once sync "
      "keeps failing", (t) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    final session = _Flaky();
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(
          home: Conversation(session: session, person: person),
        ),
      ),
    );
    await t.pump(const Duration(seconds: 1));
    Future<bool> after(
      Duration wait, [
      List<String> statuses = const [],
    ]) async {
      statuses.forEach(session.status.add);
      await t.pump();
      await t.pump(wait);
      final bool offline = find
          .text("Offline · reconnecting")
          .evaluate()
          .isNotEmpty;
      // A queued message is only "Sending…" while there is a connection.
      check(find.text("Waiting for connection").evaluate().isNotEmpty)
          .equals(offline);
      check(find.text("Sending…").evaluate().isNotEmpty).equals(!offline);
      return offline;
    }

    check(await after(Duration.zero, ["running"])).isFalse();
    // One failed request that the next one recovers from: no flash, and
    // the pending 10 s check is dropped with the success.
    check(await after(const Duration(seconds: 1), ["error: paused"])).isFalse();
    check(await after(const Duration(seconds: 15), ["running"])).isFalse();
    // Failing for 10 s straight shows it; the first success clears it.
    check(await after(const Duration(seconds: 9), ["error: gone"])).isFalse();
    check(await after(const Duration(seconds: 2))).isTrue();
    check(await after(Duration.zero, ["running"])).isFalse();
    // Two failures in a row show it at once.
    check(await after(Duration.zero, ["error: a", "error: b"])).isTrue();
    await session.status.close();
  });
}
