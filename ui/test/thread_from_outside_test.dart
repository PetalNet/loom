import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart" show LoomApp;
import "package:loom_ui_shell/src/features/conversation/application/chat.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/open_chat.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/thread_header.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/thread_summary.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/push/application/push.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";
import "package:shared_preferences/shared_preferences.dart";

// A notification or a link opens a chat while a thread of another, or of the
// same one, is in front (#236). The thread must not stay there: the answer
// would go to whoever it is with.
@Dependencies([currentChat, shownTimeline])
void main() {
  const theirs = "!theo-matrix:example.org";
  final Finder header = find.byType(ThreadHeader);
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  for (final wide in [false, true]) {
    final where = wide ? "a wide window" : "a phone";

    /// Theo's chat, with a thread of his in front, and somebody else's room.
    Future<(MockLoom, String root, Contact other)> open(WidgetTester t) async {
      t.view
        ..physicalSize = wide ? const Size(1280, 800) : const Size(390, 844)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final loom = MockLoom();
      final String root = loom.post(theirs, "Where do we eat?", own: false);
      loom.post(theirs, "Noodles", thread: root, own: false);
      t.platformDispatcher.defaultRouteNameTestValue = "/room/$theirs";
      addTearDown(t.platformDispatcher.clearDefaultRouteNameTestValue);
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            accountProvider.overrideWithBuild((_, _) => loom),
            deviceSettingsProvider.overrideWithValue(prefs),
          ],
          child: const LoomApp(),
        ),
      );
      await t.pump(const Duration(milliseconds: 300));
      await t.pumpAndSettle();
      await t.tap(
        find.descendant(
          of: find.byType(ThreadSummaryPill),
          matching: find.text("1 reply"),
        ),
      );
      await t.pumpAndSettle();
      check(header).findsOne();
      return (loom, root, loom.book.contacts.firstWhere((p) => p.id == "ines"));
    }

    /// Whose chat is in front, for what is sent from it.
    void inFront(WidgetTester t, String room) {
      check(header).findsNothing();
      check(find.byType(Conversation)).findsOne();
      final Conversation chat = t.widget(find.byType(Conversation));
      check(chat.person.routes.map((r) => r.roomId)).contains(room);
      check(chat.thread).isNull();
    }

    testWidgets("$where: a notification from somebody else closes the thread", (
      t,
    ) async {
      final (MockLoom loom, _, Contact other) = await open(t);
      final String room = other.routes.first.roomId;
      tappedNotice.value = (
        room: room,
        event: loom.post(room, "Are you there?", own: false),
      );
      await t.pumpAndSettle();
      inFront(t, room);
    });

    testWidgets("$where: so does one for the chat it is in", (t) async {
      final (MockLoom loom, _, _) = await open(t);
      tappedNotice.value = (
        room: theirs,
        event: loom.post(theirs, "Never mind", own: false),
      );
      await t.pumpAndSettle();
      inFront(t, theirs);
    });

    testWidgets("$where: what was being written in the thread is kept", (
      t,
    ) async {
      final (MockLoom loom, _, Contact other) = await open(t);
      await t.enterText(find.byType(EditableText).last, "Noodles, and");
      final String room = other.routes.first.roomId;
      for (final to in [room, theirs]) {
        tappedNotice.value = (
          room: to,
          event: loom.post(to, "Are you there?", own: false),
        );
        await t.pumpAndSettle();
        inFront(t, to);
        check(find.text("Noodles, and")).findsNothing();
      }
      await t.tap(find.text("1 reply"));
      await t.pumpAndSettle();
      check(header).findsOne();
      check(find.text("Noodles, and")).findsOne();
    });

    testWidgets("$where: one for a reply leads to its own thread", (t) async {
      final (MockLoom loom, _, _) = await open(t);
      final String second = loom.post(theirs, "Who drives?", own: false);
      tappedNotice.value = (
        room: theirs,
        event: loom.post(theirs, "Pell will", thread: second, own: false),
      );
      await t.pumpAndSettle();
      check(header).findsOne();
      check(find.textContaining("Pell will", findRichText: true)).findsOne();
      // The first thread is not under it.
      await t.pageBack();
      await t.pumpAndSettle();
      inFront(t, theirs);
    });

    testWidgets("$where: a link closes the thread", (t) async {
      final (_, _, Contact other) = await open(t);
      for (final String room in [theirs, other.routes.first.roomId]) {
        if (header.evaluate().isEmpty) {
          await t.tap(find.text("1 reply"));
          await t.pumpAndSettle();
        }
        await t.binding.defaultBinaryMessenger.handlePlatformMessage(
          "flutter/navigation",
          const JSONMethodCodec().encodeMethodCall(
            MethodCall("pushRouteInformation", {
              "location": Uri(pathSegments: ["", "room", room]).toString(),
              "state": null,
            }),
          ),
          (_) {},
        );
        await t.pumpAndSettle();
        inFront(t, room);
      }
    });

    if (!wide) {
      testWidgets("$where: a thread under another chat is closed as well", (
        t,
      ) async {
        final (MockLoom loom, _, Contact other) = await open(t);
        openChat(t.element(header), other);
        await t.pumpAndSettle();
        inFront(t, other.routes.first.roomId);
        tappedNotice.value = (
          room: theirs,
          event: loom.post(theirs, "Never mind", own: false),
        );
        await t.pumpAndSettle();
        inFront(t, theirs);
        check(find.byType(ThreadHeader, skipOffstage: false)).findsNothing();
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        check(header).findsNothing();
      });
    }

    testWidgets("$where: the thread says whose it is", (t) async {
      final (MockLoom loom, _, _) = await open(t);
      final String name = loom.book.contacts
          .firstWhere((p) => p.id == "theo")
          .name;
      check(find.descendant(of: header, matching: find.textContaining(name)))
          .findsOne();
    });
  }
}
