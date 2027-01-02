import "dart:async";

import "package:checks/checks.dart";
import "package:flutter/gestures.dart";
import "package:flutter_test/flutter_test.dart" hide setUp, test, testWidgets;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/inbox/application/warm_chats.dart";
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
  final live = <String>{};

  /// What the account was told or sent.
  final said = <String>[];

  @override
  Future<void> markRead({
    required String roomId,
    bool private = false,
    String? upTo,
  }) async => said.add("read $roomId");

  @override
  Future<void> sendText({required String roomId, required String body}) async =>
      said.add("text $roomId");

  @override
  Future<void> sendTyping({
    required String roomId,
    required bool typing,
  }) async => said.add("typing $roomId");

  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) {
    asked.add(roomId);
    final Stream<List<TimelineEntry>> inner = super.timeline(roomId: roomId);
    Timer? coming;
    StreamSubscription<List<TimelineEntry>>? sub;
    late final StreamController<List<TimelineEntry>> out;
    out = StreamController(
      onListen: () {
        live.add(roomId);
        coming = Timer(wait, () => sub = inner.listen(out.add));
      },
      onCancel: () {
        live.remove(roomId);
        coming?.cancel();
        return sub?.cancel();
      },
    );
    return out.stream;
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
    await t.pump(const Duration(seconds: 3));
    check(session.asked)
      ..contains("!ines-chat:example.org")
      // Both networks of a merged chat.
      ..contains("!ines-discord:example.org");
    check(session.asked.length).isLessOrEqual(12);
  });

  testWidgets("chats are loaded one after another, not all at once", (t) async {
    final _Session session = await inbox(t);
    await t.pump(const Duration(milliseconds: 1010));
    check(session.asked.length).isLessOrEqual(2);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 2));
    check(session.asked.length).isGreaterThan(4);
  });

  testWidgets("a scroll that starts on a chat loads nothing", (t) async {
    final _Session session = await inbox(t);
    final TestGesture finger = await t.startGesture(
      t.getCenter(find.text("Inés").first),
    );
    await t.pump(const Duration(milliseconds: 16));
    await finger.moveBy(const Offset(0, -80));
    await t.pump(const Duration(milliseconds: 200));
    check(session.asked).isEmpty();
    await finger.up();
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets("a session restored while hidden defers speculative loads", (
    t,
  ) async {
    await t.pumpWidget(const SizedBox());
    final session = _Session();
    final container = ProviderContainer.test(
      overrides: previewOverrides(session),
    );
    void change(AppLifecycleState state) =>
        t.binding.handleAppLifecycleStateChanged(state);
    change(AppLifecycleState.inactive);
    change(AppLifecycleState.hidden);
    addTearDown(() {
      if (t.binding.lifecycleState == AppLifecycleState.hidden) {
        change(AppLifecycleState.inactive);
      }
      change(AppLifecycleState.resumed);
    });
    container.listen(warmChatsProvider(session), (_, _) {});
    await t.pump();
    await t.pump(const Duration(seconds: 3));
    check(session.asked).isEmpty();
    change(AppLifecycleState.inactive);
    await t.pump();
    await t.pump(const Duration(seconds: 3));
    check(session.asked).contains("!ines-chat:example.org");
  });

  testWidgets("an app out of sight keeps no chats loaded", (t) async {
    final _Session session = await inbox(t);
    await t.pump(const Duration(seconds: 2));
    await t.pump(const Duration(seconds: 2));
    check(session.live).isNotEmpty();
    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
    ].forEach(t.binding.handleAppLifecycleStateChanged);
    // Past the time a closed chat keeps its streams.
    await t.pump(const Duration(seconds: 31));
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 1));
    }
    check(session.live).isEmpty();
    [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(t.binding.handleAppLifecycleStateChanged);
    await t.pump(const Duration(seconds: 3));
    check(session.live).contains("!ines-chat:example.org");
  });

  testWidgets("a chat starts loading as the finger lands on it", (t) async {
    final _Session session = await inbox(t);
    final TestGesture finger = await t.startGesture(
      t.getCenter(find.text("Inés").first),
    );
    // A moment, to tell a press from the start of a scroll.
    await t.pump(kPressTimeout);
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

  testWidgets("loading ahead marks nothing read and sends nothing", (t) async {
    final _Session session = await inbox(t);
    await t.pump(const Duration(seconds: 3));
    final TestGesture finger = await t.startGesture(
      t.getCenter(find.text("Inés").first),
    );
    await t.pump(kPressTimeout);
    await finger.cancel();
    await t.pump(const Duration(seconds: 3));
    check(session.said).isEmpty();
  });

  testWidgets("a warm chat opens with its messages up", (t) async {
    await inbox(t);
    await t.pump(const Duration(seconds: 2));
    check(await opening(t)).isLessThan(100);
  });
}
