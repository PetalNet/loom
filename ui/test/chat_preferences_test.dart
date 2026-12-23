import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/composer/presentation/emoji_panel.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_menu.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/reaction_people.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/swipe_row.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/features/settings/presentation/chat_preferences.dart";
import "package:material_ui/material_ui.dart";

class _Session extends MockLoom {
  final sent = <String>[];
  @override
  Future<void> react({
    required String roomId,
    required String itemId,
    required String key,
  }) async {
    sent.add(key);
  }

  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) =>
      Stream.value([
        TimelineEntry(
          id: roomId,
          sender: "@alex:example.org",
          body: "Tap this message",
          ts: BigInt.from(1700000000000),
          isOwn: false,
          kind: "text",
          edited: false,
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
  testWidgets("reset restores a gear instead of disabling the direction", (
    t,
  ) async {
    final session = MockLoom();
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(home: SwipeSettings(session: session)),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text("Swipe right"));
    await t.pumpAndSettle();
    await t.tap(find.text("None"));
    await t.pumpAndSettle();
    check(find.text("None")).findsOne();
    await t.tap(find.byTooltip("Reset swipe right"));
    await t.pumpAndSettle();
    check(find.text("Set up")).findsExactly(2);
  });
  testWidgets("the emoji picker rises from the bottom edge, square-topped", (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    final session = MockLoom();
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(home: ReactionSettings(session: session)),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.textContaining("Favorite"));
    await t.pumpAndSettle();
    final panel = find.byType(EmojiPanel);
    check(panel).findsOne();
    check(find.byType(Dialog)).findsNothing();
    final sheet = t.widget<BottomSheet>(find.byType(BottomSheet));
    check(sheet.shape).equals(const RoundedRectangleBorder());
    check(t.getRect(panel).bottom).equals(844);
    check(t.getRect(panel).width).equals(390);
  });
  testWidgets(
    "account shortcut order is independent and reset resumes inheritance",
    (t) async {
      final session = MockLoom();
      final container = ProviderContainer.test(
        overrides: previewOverrides(session),
      );
      final prefs = container.read(controlProvider(session));
      const scope = "account:discord:work";
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: ReactionSettings(session: session, scope: scope),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byTooltip("Move ❤️ down"));
      await t.pumpAndSettle();
      check(prefs.local("reaction.quick", null)).isNull();
      check(
        decodeShortcuts(
          prefs.value("reaction.quick", "", scope: scope),
        ).first,
      ).equals("😂");
      check(find.text("Only this account")).findsOne();
      await t.tap(find.text("Use the app setting"));
      await t.pumpAndSettle();
      check(prefs.local("reaction.quick", scope)).isNull();
      await prefs.set("reaction.favorite", "👍");
      await t.pumpAndSettle();
      check(find.text("Favorite  👍")).findsOne();
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    "reaction viewer deduplicates IDs and shows matching names with identifiers",
    (t) async {
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (c) => TextButton(
                  onPressed: () => showReactionPeople(
                    c,
                    emoji: "❤️",
                    senders: const ["me", "@a", "@b", "@b", ""],
                    self: "me",
                    names: const {"@a": "Sam", "@b": "Sam"},
                  ),
                  child: const Text("View"),
                ),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text("View"));
      await t.pumpAndSettle();
      check(find.text("3 reactions")).findsOne();
      check(find.text("You")).findsOne();
      check(find.text("Sam")).findsExactly(2);
      check(find.text("@a")).findsOne();
      check(find.text("@b")).findsOne();
    },
  );
  test("local shortcuts only accept the six native reactions", () {
    check(decodeShortcuts("broken")).deepEquals(quickReactions);
    check(
      decodeShortcuts(jsonEncode(quickReactions), service: Network.imessage),
    ).deepEquals(["❤️", "👍", "👎", "😂", "‼️", "❓"]);
    final custom = quickReactions.reversed.toList();
    check(decodeShortcuts(jsonEncode(custom))).deepEquals(custom);
  });
  testWidgets("first swipe reveals the gear without invoking a chat action", (
    t,
  ) async {
    final calls = <SwipeChoice>[];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SwipeRow(
            left: SwipeChoice.setup,
            right: SwipeChoice.none,
            run: calls.add,
            child: const ListTile(title: Text("Test chat")),
          ),
        ),
      ),
    );
    await t.drag(find.text("Test chat"), const Offset(95, 0));
    await t.pumpAndSettle();
    check(find.byTooltip("Set up swipe actions")).findsNothing();
    await t.drag(find.text("Test chat"), const Offset(-95, 0));
    await t.pumpAndSettle();
    check(calls).isEmpty();
    await t.tap(find.byTooltip("Set up swipe actions"));
    await t.pumpAndSettle();
    check(calls).deepEquals([SwipeChoice.setup]);
  });
  testWidgets(
    "vertical scrolling stays inert and keyboard matches a configured swipe",
    (t) async {
      final calls = <SwipeChoice>[];
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SwipeRow(
              left: SwipeChoice.ghost,
              right: SwipeChoice.pin,
              run: calls.add,
              child: const Focus(
                autofocus: true,
                child: ListTile(title: Text("Test chat")),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.drag(find.text("Test chat"), const Offset(5, 90));
      await t.pumpAndSettle();
      check(calls).isEmpty();
      await t.drag(find.text("Test chat"), const Offset(95, 0));
      await t.pumpAndSettle();
      await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      check(calls).deepEquals([SwipeChoice.pin, SwipeChoice.ghost]);
    },
  );
  testWidgets("double-tap adds a favorite once while waiting for sync", (
    t,
  ) async {
    final session = _Session();
    final person = session.book.contacts.firstWhere((p) => p.id == "ines");
    final room = person.routes.first.roomId;
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(
          home: Conversation(
            session: session,
            person: person,
            initialRoom: room,
            tick: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    for (var i = 0; i < 4; i++) {
      await t.tap(find.text("Tap this message", findRichText: true).first);
      await t.pump(const Duration(milliseconds: 70));
    }
    check(session.sent).deepEquals(["❤️"]);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
