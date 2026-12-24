import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/outgoing_typing.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/networks/registry.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

class _Session extends MockLoom {
  final noticesSent = <(String, bool)>[];
  @override
  Future<void> sendTyping({
    required String roomId,
    required bool typing,
  }) async {
    noticesSent.add((roomId, typing));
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
  testWidgets(
    "the selected route alone receives activity until idle, clear or exit",
    (t) async {
      final s = _Session();
      final prefs = Control(s.userId(), null);
      addTearDown(prefs.dispose);
      final adapter = MatrixAdapter(s, prefs);
      final typing = OutgoingTyping()
        ..input(adapter, "a")
        ..input(adapter, "a");
      await t.pump(const Duration(seconds: 1));
      typing.input(adapter, "b");
      check(s.noticesSent).deepEquals([("a", true), ("a", false), ("b", true)]);
      await t.pump(const Duration(seconds: 3));
      check(s.noticesSent).length.equals(3);
      await t.pump(const Duration(seconds: 1));
      check(s.noticesSent.last).equals(("b", false));
      typing
        ..input(adapter, "a")
        ..stop()
        ..stop();
      check(s.noticesSent).length.equals(6);
      check(s.noticesSent.last).equals(("a", false));
    },
  );

  testWidgets("edited is always visible and only user input announces typing", (
    t,
  ) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    final session = _Session();
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
    final String room = person.routes.first.roomId;
    final container = ProviderContainer.test(
      overrides: [...previewOverrides(session)],
    );
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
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
    check(find.text("Edited")).findsAny();
    final Finder field = find.byType(TextField);
    t.widget<TextField>(field).controller!.text = "Restored";
    await t.pump();
    check(session.noticesSent).isEmpty();
    await t.enterText(field, "Hi");
    await t.enterText(field, "Hi there");
    check(session.noticesSent.single).equals((room, true));
    await t.enterText(field, "");
    check(session.noticesSent.last).equals((room, false));
    await t.enterText(field, "New");
    await container
        .read(typingPreferenceProvider.notifier)
        .change(enabled: false);
    await t.pump();
    check(session.noticesSent.last).equals((room, false));
    await t.enterText(field, "Private");
    check(session.noticesSent).length.equals(4);
    await container
        .read(typingPreferenceProvider.notifier)
        .change(enabled: true);
    await t.enterText(field, "Send");
    await t.pump();
    await t.tap(find.byTooltip("Send message"));
    await t.pump();
    check(session.noticesSent.last).equals((room, false));
    await t.enterText(field, "Exit");
    await t.pumpWidget(const SizedBox.shrink());
    check(session.noticesSent.last).equals((room, false));
  });

  test("typing preference defaults on and persists an opt out", () async {
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    ProviderContainer open() => ProviderContainer.test(
      overrides: [
        deviceSettingsProvider.overrideWithValue(prefs),
        ...previewOverrides(_Session()),
      ],
    );
    final ProviderContainer first = open();
    check(first.read(typingPreferenceProvider)).isTrue();
    await first.read(typingPreferenceProvider.notifier).change(enabled: false);
    check(open().read(typingPreferenceProvider)).isFalse();
  });
}
