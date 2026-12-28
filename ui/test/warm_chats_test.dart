import "dart:async";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart" hide setUp, test, testWidgets;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

import "fixed_clock.dart";

/// A session whose timelines take a while to come, as the core's do.
class _Session extends MockLoom {
  new() : super(now: start);

  static const wait = Duration(milliseconds: 500);
  final asked = <String>{};

  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) async* {
    asked.add(roomId);
    await Future<void>.delayed(wait);
    yield* super.timeline(roomId: roomId);
  }
}

void main() {
  Future<_Session> inbox(WidgetTester t) async {
    await t.binding.setSurfaceSize(const Size(440, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final session = _Session();
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: const MaterialApp(home: Inbox()),
      ),
    );
    await t.pump();
    return session;
  }

  testWidgets("the newest chats are loaded before one is tapped", (t) async {
    final _Session session = await inbox(t);
    check(session.asked).isEmpty();
    await t.pump(const Duration(seconds: 2));
    check(session.asked)
      ..contains("!ines-chat:example.org")
      // Both networks of a merged chat.
      ..contains("!ines-discord:example.org");
    check(session.asked.length).isLessOrEqual(12);
  });

  testWidgets("a chat starts loading as the finger lands on it", (t) async {
    final _Session session = await inbox(t);
    final TestGesture finger = await t.startGesture(
      t.getCenter(find.text("Inés").first),
    );
    check(session.asked)
      ..contains("!ines-chat:example.org")
      ..contains("!ines-discord:example.org");
    await finger.cancel();
    await t.pump(const Duration(seconds: 3));
  });

  /// App time from tapping Inés until her newest message is up in the chat.
  Future<int> opening(WidgetTester t) async {
    await t.tap(find.text("Inés").first);
    final Finder message = find.descendant(
      of: find.byType(Conversation),
      matching: find.text("See you by the west doors.", findRichText: true),
    );
    var waited = 0;
    while (message.evaluate().isEmpty && waited < 2000) {
      await t.pump(const Duration(milliseconds: 16));
      waited += 16;
    }
    await t.pumpAndSettle();
    return waited;
  }

  testWidgets("a warm chat opens with its messages up", (t) async {
    await inbox(t);
    await t.pump(const Duration(seconds: 2));
    check(await opening(t)).isLessThan(100);
  });
}
