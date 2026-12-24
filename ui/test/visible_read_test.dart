import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

class _Session extends MockLoom {
  final attempts = <String, int>{};
  @override
  Future<void> markRead({
    required String roomId,
    bool private = false,
    String? upTo,
  }) async {
    final int count = attempts.update(roomId, (n) => n + 1, ifAbsent: () => 1);
    if (count == 1) throw StateError("not synced yet");
  }

  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) =>
      Stream.value([
        TimelineEntry(
          id: roomId,
          sender: "@alex:example.org",
          body: "The revised message",
          ts: BigInt.from(1700000000000),
          isOwn: false,
          kind: "text",
          edited: true,
          reactions: {},
          myReactions: [],
          reactionStates: {},
          reactionBridge: {},
          tapbacks: {},
          readBy: [],
          readReceipts: [],
        ),
      ]);
}

void main() {
  testWidgets("same cached message retries after sync and waits while hidden", (
    t,
  ) async {
    final session = _Session();
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
    final String room = person.routes.first.roomId;
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(
          home: Conversation(
            session: session,
            person: person,
            initialRoom: room,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    check(session.attempts[room]).equals(1);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump(const Duration(seconds: 2));
    await t.pump();
    check(session.attempts[room]).equals(1);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    check(session.attempts[room]).equals(2);
    await t.pump(const Duration(seconds: 8));
    check(session.attempts[room]).equals(2);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
