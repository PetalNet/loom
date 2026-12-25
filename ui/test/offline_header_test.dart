import "dart:async";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart" show LoomApp;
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
        child: MaterialApp(home: Conversation(person: person)),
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
      final bool offline = find.text("Offline").evaluate().isNotEmpty;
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

    // It says "Reconnecting…" only while a try is under way, and not for one
    // that fails at once.
    final Finder trying = find.text("Reconnecting…");
    check(trying.evaluate()).isEmpty();
    session.status.add(reconnecting);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    check(trying.evaluate()).isEmpty();
    check(await after(const Duration(seconds: 1), ["error: c"])).isTrue();
    check(trying.evaluate()).isEmpty();
    session.status.add(reconnecting);
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    check(trying.evaluate()).length.equals(1);
    check(find.text("Offline").evaluate()).isEmpty();
    check(find.text("Waiting for connection").evaluate()).isNotEmpty();
    check(await after(Duration.zero, ["error: d"])).isTrue();
    session.status.add(reconnecting);
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    check(await after(Duration.zero, ["synced"])).isFalse();
    check(trying.evaluate()).isEmpty();
    await session.status.close();
  });

  testWidgets("a try after a single failure does not count as another", (
    t,
  ) async {
    final session = _Flaky();
    addTearDown(session.status.close);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(
          home: Conversation(
            person: session.book.contacts.firstWhere((p) => p.id == "ines"),
          ),
        ),
      ),
    );
    await t.pump(const Duration(seconds: 1));
    session.status
      ..add("running")
      ..add("error: paused")
      ..add(reconnecting);
    await t.pump();
    await t.pump(const Duration(seconds: 5));
    check(find.text("Offline").evaluate()).isEmpty();
    check(find.text("Reconnecting…").evaluate()).isEmpty();
    session.status.add("synced");
    await t.pump();
    await t.pump(const Duration(seconds: 10));
    check(find.text("Offline").evaluate()).isEmpty();
  });

  testWidgets("a chat opened, or opened again, while offline says so at once", (
    t,
  ) async {
    final session = _Flaky();
    addTearDown(session.status.close);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: const LoomApp(),
      ),
    );
    session.status.add("synced");
    await t.pump(const Duration(milliseconds: 300));
    await t.pumpAndSettle();
    // The connection is lost with no chat open.
    session.status.add("error: gone");
    await t.pump();
    await t.pump(const Duration(seconds: 11));

    for (var i = 0; i < 2; i++) {
      await t.tap(find.text("Inés").first);
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      check(find.byType(Conversation).evaluate()).length.equals(1);
      check(find.text("Offline").evaluate()).length.equals(1);
      check(find.text("Waiting for connection").evaluate()).isNotEmpty();
      check(find.text("Sending…").evaluate()).isEmpty();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      check(find.byType(Conversation).evaluate()).isEmpty();
    }
  });
}
