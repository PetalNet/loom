import "dart:async";

import "package:checks/checks.dart";
import "package:flutter/gestures.dart" show PointerDeviceKind;
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:flutter_test/flutter_test.dart" hide testWidgets;
import "package:go_router/go_router.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart" show LoomApp;
import "package:loom_ui_shell/src/app/leave_swipe.dart";
import "package:loom_ui_shell/src/components/loom_dialog.dart";
import "package:loom_ui_shell/src/features/conversation/application/composer.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/chat_controls.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/network_swipe.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/open_chat.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/time_reveal.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";
import "package:shared_preferences/shared_preferences.dart";

import "chat_scope.dart";
import "fixed_clock.dart" show testWidgets;

/// #466: on a phone, a drag towards the end of the line slides a channel away
/// and shows the inbox under it. A chat never does this, and its own swipes
/// are as they were.
@Dependencies([Composer, chatControls])
void main() {
  const screen = Size(400, 800);
  const server = "darkroom";
  const chat = "ines";
  final Finder page = find.byType(Conversation);
  final Finder inbox = find.byType(Inbox);

  Contact named(MockLoom s, String id) =>
      s.book.contacts.firstWhere((p) => p.id == id);

  /// Opens [id] from the Channels tab, or from Chats when [tab] says so.
  Future<MockLoom> open(
    WidgetTester t,
    String id, {
    bool link = false,
    String tab = "Channels",
    Size size = screen,
    int messages = 24,
  }) async {
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    // Drafts are kept on the device, so there must be one to keep them on.
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences store = await SharedPreferences.getInstance();
    final session = MockLoom();
    final String room = named(session, id).routes.first.roomId;
    for (var i = 0; i < messages; i++) {
      await session.sendText(roomId: room, body: "note $i");
    }
    if (link) {
      t.platformDispatcher.defaultRouteNameTestValue = "/room/$room";
      addTearDown(t.platformDispatcher.clearDefaultRouteNameTestValue);
    }
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(session),
          deviceSettingsProvider.overrideWithValue(store),
        ],
        child: const LoomApp(),
      ),
    );
    await t.pump(const Duration(milliseconds: 300));
    await t.pumpAndSettle();
    if (!link) {
      if (size == screen && tab != "Chats") {
        await t.tap(find.byTooltip(tab));
        await t.pumpAndSettle();
      }
      openChat(t.element(inbox), named(session, id));
      await t.pumpAndSettle();
    }
    check(page).findsOne();
    return session;
  }

  double slid(WidgetTester t) => t.getTopLeft(page).dx;

  /// Drags in finger-sized steps, [ms] apart, and does not let go.
  Future<TestGesture> pull(
    WidgetTester t,
    Offset from,
    Offset by, {
    int steps = 10,
    int ms = 16,
    PointerDeviceKind kind = PointerDeviceKind.touch,
  }) async {
    final TestGesture g = await t.startGesture(from, kind: kind);
    await move(t, g, by, steps: steps, ms: ms);
    return g;
  }

  Future<void> back(WidgetTester t) async {
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
  }

  Offset header(WidgetTester t) => t.getCenter(find.byType(AppBar).last);

  /// A bubble of someone else's, or one of yours.
  Offset bubble(WidgetTester t, {required bool own}) => t.getCenter(
    find
        .byWidgetPredicate((w) => w is SwipeToReply && w.own == own)
        .hitTestable()
        .last,
  );

  group("what a drag does", () {
    // Which gesture took the drag, seen while the finger is still down.
    @Dependencies([chatControls])
    String winner(WidgetTester t, double scrolledFrom, double? labelFrom) {
      final ScrollController scroll = chatContainer(t)
          .read(chatControlsProvider)
          .scroll;
      final double times = TimeReveal.of(
        t.element(find.byType(TimeShift).first),
      ).value;
      final Finder label = find.byType(NetworkSwipeLabel);
      return [
        if (slid(t) != 0) "leave",
        if (find
            .descendant(
              of: find.byType(SwipeToReply),
              matching: find.byIcon(Icons.reply_rounded),
            )
            .evaluate()
            .isNotEmpty)
          "reply",
        if (times != 0) "times",
        if (scroll.offset != scrolledFrom) "scroll",
        // The label leans even where there is no network that way.
        if (label.evaluate().isNotEmpty &&
            t
                    .getTopLeft(
                      find
                          .descendant(of: label, matching: find.byType(Text))
                          .first,
                    )
                    .dx !=
                labelFrom)
          "network",
      ].join("+");
    }

    const right = Offset(120, 0);
    const left = Offset(-120, 0);
    const flatRight = Offset(120, 50);
    const steepRight = Offset(100, 90);
    const down = Offset(20, 120);

    for (final (id, tab, starts) in [
      (
        server,
        "Channels",
        <String, Map<Offset, String>>{
          "theirs": {
            right: "leave",
            left: "reply",
            flatRight: "leave",
            steepRight: "scroll",
            down: "scroll",
          },
          "yours": {
            right: "leave",
            left: "reply",
            flatRight: "leave",
            steepRight: "scroll",
            down: "scroll",
          },
          "blank": {
            right: "leave",
            left: "times",
            flatRight: "leave",
            steepRight: "scroll",
            down: "scroll",
          },
          "header": {right: "leave", left: "", steepRight: "", down: ""},
          "a bar button": {right: "leave", left: ""},
          "the message field": {right: "leave", left: "", steepRight: ""},
          "a field with text": {right: "", left: ""},
        },
      ),
      (
        chat,
        "Chats",
        <String, Map<Offset, String>>{
          "theirs": {right: "reply", left: "times", down: "scroll"},
          "yours": {right: "", left: "reply", down: "scroll"},
          "blank": {right: "", left: "times", down: "scroll"},
          "header": {right: "", left: "", down: ""},
          "a bar button": {right: "network", left: "network"},
          "the message field": {right: "network", left: "network"},
        },
      ),
    ]) {
      for (final MapEntry(key: start, value: drags) in starts.entries) {
        for (final MapEntry(key: by, value: wins) in drags.entries) {
          testWidgets("$tab: $start, dragged $by: "
              "${wins.isEmpty ? "nothing" : wins}", (t) async {
            await open(t, id, tab: tab, messages: start == "theirs" ? 1 : 24);
            final ScrollController scroll = chatContainer(t)
                .read(chatControlsProvider)
                .scroll;
            if (start == "a field with text") {
              await t.enterText(find.byType(TextField), "half a thought");
              await t.pumpAndSettle();
            }
            // Room to scroll either way.
            if (start != "theirs") {
              scroll.jumpTo(scroll.position.minScrollExtent + 200);
              await t.pump();
            }
            final Offset at = switch (start) {
              "theirs" => bubble(t, own: false),
              "yours" => bubble(t, own: true),
              "blank" => Offset(30, bubble(t, own: true).dy),
              "header" => header(t),
              "a bar button" => t.getCenter(find.byTooltip("Attachments")),
              _ => t.getCenter(find.byType(TextField)),
            };
            final double offset = scroll.offset;
            final Finder name = find.descendant(
              of: find.byType(NetworkSwipeLabel),
              matching: find.byType(Text),
            );
            final double? label = name.evaluate().isEmpty
                ? null
                : t.getTopLeft(name.first).dx;
            final TestGesture g = await pull(t, at, by);
            check(winner(t, offset, label)).equals(wins);
            await g.cancel();
            await t.pumpAndSettle();
            check(slid(t)).equals(0);
            check(page).findsOne();
          });
        }
      }
    }

    testWidgets("a decided scroll stays a scroll", (t) async {
      await open(t, server);
      final ScrollController scroll = chatContainer(t)
          .read(chatControlsProvider)
          .scroll;
      final double rest = scroll.offset;
      final TestGesture g = await pull(
        t,
        bubble(t, own: true),
        const Offset(0, 60),
      );
      await move(t, g, const Offset(200, 0));
      check(slid(t)).equals(0);
      check(scroll.offset).not((o) => o.equals(rest));
      await g.up();
      await t.pumpAndSettle();
      check(page).findsOne();
    });

    testWidgets("a drag down the header never turns into a leave", (t) async {
      await open(t, server);
      final TestGesture g = await pull(t, header(t), const Offset(0, 60));
      await move(t, g, const Offset(250, 0));
      check(slid(t)).equals(0);
      await g.up();
      await t.pumpAndSettle();
      check(page).findsOne();
    });

    testWidgets("a mouse never drags a channel away", (t) async {
      await open(t, server);
      final TestGesture g = await pull(
        t,
        header(t),
        const Offset(250, 0),
        kind: PointerDeviceKind.mouse,
      );
      check(slid(t)).equals(0);
      await g.up();
      await t.pumpAndSettle();
    });

    testWidgets("a reply pulled left on someone else's message replies", (
      t,
    ) async {
      await open(t, server, messages: 1);
      final TestGesture g = await pull(
        t,
        bubble(t, own: false),
        const Offset(-120, 0),
      );
      await g.up();
      await t.pumpAndSettle();
      check(chatContainer(t).read(composerProvider).reply?.delivery)
          .equals(Delivery.received);
    });
  });

  group("the slide", () {
    testWidgets("follows the finger with the live inbox under it", (t) async {
      await open(t, server);
      check(inbox).findsNothing();
      final TestGesture g = await pull(t, header(t), const Offset(100, 0));
      final double first = slid(t);
      check(first).isGreaterThan(50);
      check(inbox).findsOne();
      final double under = t.getTopLeft(inbox).dx;
      check(under).isLessThan(0);
      await move(t, g, const Offset(50, 0));
      check(slid(t)).isCloseTo(first + 50, .01);
      // The inbox moves with it, on its way back into place.
      check(t.getTopLeft(inbox).dx).isGreaterThan(under);
      check(t.getTopLeft(inbox).dx).isLessThan(0);
      await g.up();
      await t.pumpAndSettle();
    });

    testWidgets("let go short of half way, it springs back", (t) async {
      await open(t, server);
      final TestGesture g = await pull(
        t,
        header(t),
        const Offset(150, 0),
        ms: 60,
      );
      final double at = slid(t);
      await t.pump(const Duration(milliseconds: 300));
      await g.up();
      await t.pump();
      await t.pump(const Duration(milliseconds: 40));
      check(slid(t)).isLessThan(at);
      check(slid(t)).isGreaterThan(0);
      await t.pumpAndSettle();
      check(slid(t)).equals(0);
      check(page).findsOne();
      check(inbox).findsNothing();
    });

    testWidgets("let go past half way, it leaves", (t) async {
      await open(t, server);
      final TestGesture g = await pull(
        t,
        header(t) - const Offset(100, 0),
        const Offset(280, 0),
        ms: 60,
      );
      final double at = slid(t);
      await t.pump(const Duration(milliseconds: 300));
      await g.up();
      await t.pump();
      await t.pump(const Duration(milliseconds: 40));
      check(slid(t)).isGreaterThan(at);
      await t.pumpAndSettle();
      check(page).findsNothing();
      check(t.getTopLeft(inbox)).equals(Offset.zero);
    });

    testWidgets("a short flick leaves, and a flick back stays", (t) async {
      await open(t, server);
      await t.flingFrom(header(t), const Offset(90, 0), 1200);
      await t.pumpAndSettle();
      check(page).findsNothing();

      openChat(t.element(inbox), named(MockLoom(), server));
      await t.pumpAndSettle();
      final TestGesture g = await pull(
        t,
        header(t) - const Offset(150, 0),
        const Offset(320, 0),
      );
      await move(t, g, const Offset(-90, 0), steps: 8);
      check(slid(t)).isGreaterThan(190);
      await g.up();
      await t.pumpAndSettle();
      check(page).findsOne();
      check(slid(t)).equals(0);
    });

    for (final leaving in [true, false]) {
      testWidgets("it can be caught again while "
          "${leaving ? "leaving" : "springing back"}", (t) async {
        await open(t, server);
        final TestGesture g = await pull(
          t,
          header(t) - const Offset(100, 0),
          Offset(leaving ? 260 : 170, 0),
          ms: 60,
        );
        await t.pump(const Duration(milliseconds: 300));
        await g.up();
        await t.pump();
        await t.pump(const Duration(milliseconds: 60));
        final double at = slid(t);
        check(at).isGreaterThan(0);
        // On the inbox's side of the edge, where a tap must not open a row.
        final TestGesture again = await t.startGesture(const Offset(5, 400));
        await t.pump(const Duration(milliseconds: 200));
        check(slid(t)).equals(at);
        await move(t, again, Offset(leaving ? -200 : 250, 0), ms: 60);
        await t.pump(const Duration(milliseconds: 300));
        await again.up();
        await t.pumpAndSettle();
        check(page.evaluate().length).equals(leaving ? 1 : 0);
        if (leaving) check(slid(t)).equals(0);
      });
    }

    testWidgets("a caught slide let go without moving carries on", (t) async {
      await open(t, server);
      final TestGesture g = await pull(
        t,
        header(t) - const Offset(100, 0),
        const Offset(280, 0),
        ms: 60,
      );
      await t.pump(const Duration(milliseconds: 300));
      await g.up();
      await t.pump();
      await t.pump(const Duration(milliseconds: 40));
      await t.tapAt(const Offset(200, 300));
      await t.pumpAndSettle();
      check(page).findsNothing();
      check(inbox).findsOne();
    });

    testWidgets("the system taking the finger puts the channel back", (
      t,
    ) async {
      await open(t, server);
      final TestGesture g = await pull(t, header(t), const Offset(250, 0));
      check(slid(t)).isGreaterThan(200);
      await g.cancel();
      await t.pumpAndSettle();
      check(slid(t)).equals(0);
      check(page).findsOne();
    });

    testWidgets("Back during a slide leaves once", (t) async {
      await open(t, server);
      final TestGesture g = await pull(
        t,
        header(t) - const Offset(100, 0),
        const Offset(280, 0),
      );
      await t.binding.handlePopRoute();
      await t.pump();
      await g.up();
      await t.pumpAndSettle();
      check(page).findsNothing();
      check(inbox).findsOne();
    });

    testWidgets("reduced motion: no slide after the finger lifts", (t) async {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await open(t, server);
      TestGesture g = await pull(t, header(t), const Offset(120, 0), ms: 60);
      check(t.getTopLeft(inbox).dx).equals(0);
      await t.pump(const Duration(milliseconds: 300));
      await g.up();
      await t.pump();
      check(slid(t)).equals(0);
      g = await pull(
        t,
        header(t) - const Offset(100, 0),
        const Offset(280, 0),
        ms: 60,
      );
      await g.up();
      await t.pump();
      await t.pump();
      check(page).findsNothing();
    });
  });

  testWidgets("right to left, the drag goes left", (t) async {
    t.view
      ..physicalSize = screen
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    var open = true;
    await t.pumpWidget(
      MaterialApp(
        builder: (_, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: StatefulBuilder(
          builder: (_, set) => Navigator(
            pages: [
              const MaterialPage<void>(child: Text("inbox")),
              if (open)
                LeaveSwipePage(
                  child: HookBuilder(
                    builder: (c) {
                      useLeaveSwipe(c, enabled: true, when: () => true);
                      return const Scaffold(body: Text("channel"));
                    },
                  ),
                ),
            ],
            onDidRemovePage: (_) => set(() => open = false),
          ),
        ),
      ),
    );
    final Finder channel = find.byType(Scaffold);
    TestGesture g = await pull(t, const Offset(200, 400), const Offset(150, 0));
    check(t.getTopLeft(channel).dx).equals(0);
    await g.up();
    g = await pull(t, const Offset(390, 400), const Offset(-300, 0));
    check(t.getTopLeft(channel).dx).isLessThan(-200);
    await g.up();
    await t.pumpAndSettle();
    check(channel).findsNothing();
    check(find.text("inbox")).findsOne();
  });

  group("where it is off", () {
    Future<void> stays(WidgetTester t, {Offset? from}) async {
      final TestGesture g = await pull(
        t,
        from ?? header(t) - const Offset(100, 0),
        const Offset(280, 0),
      );
      check(slid(t)).equals(0);
      await g.up();
      await t.pumpAndSettle();
      check(page).findsOne();
    }

    testWidgets("beside the inbox in a wide window", (t) async {
      await open(t, server, size: const Size(1200, 800));
      final double x = slid(t);
      final TestGesture g = await pull(t, header(t), const Offset(300, 0));
      check(slid(t)).equals(x);
      await g.up();
      await t.pumpAndSettle();
      check(page).findsOne();
    });

    testWidgets("a window that turns wide mid-slide shows both at rest", (
      t,
    ) async {
      await open(t, server);
      final TestGesture g = await pull(t, header(t), const Offset(150, 0));
      t.view.physicalSize = const Size(1200, 800);
      await t.pumpAndSettle();
      await g.up();
      await t.pumpAndSettle();
      check(page).findsOne();
      check(slid(t)).equals(1200 - t.getSize(page).width);
    });

    testWidgets("while a voice note records", (t) async {
      await open(t, server);
      final Composer composer = chatContainer(t).read(composerProvider.notifier)
        ..show(const ComposerState(recording: true));
      await t.pump();
      final TestGesture g = await pull(t, header(t), const Offset(250, 0));
      check(slid(t)).equals(0);
      await g.up();
      composer.show(const ComposerState());
      await t.pumpAndSettle();
      check(page).findsOne();
    });

    testWidgets("while text in the message field is selected", (t) async {
      await open(t, server);
      await t.enterText(find.byType(TextField), "half a thought");
      chatContainer(t)
          .read(chatControlsProvider)
          .text
          .draft
          .selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 4,
      );
      await t.pump();
      await stays(t);
    });

    testWidgets("under a dialog", (t) async {
      await open(t, server);
      unawaited(
        showLoomDialog<void>(
          context: t.element(page),
          builder: (_) => const SizedBox(width: 200, height: 200),
        ),
      );
      await t.pumpAndSettle();
      await stays(t, from: const Offset(120, 400));
    });

    testWidgets("from the system's own swipe edge", (t) async {
      t.view.systemGestureInsets = const FakeViewPadding(left: 24, right: 24);
      await open(t, server);
      await stays(t, from: const Offset(10, 300));
      final TestGesture g = await pull(
        t,
        const Offset(30, 300),
        const Offset(100, 0),
      );
      check(slid(t)).isGreaterThan(0);
      await g.up();
      await t.pumpAndSettle();
    });
  });

  group("a chat moved by hand while it is open", () {
    testWidgets("gains the leave drag and loses it again", (t) async {
      final MockLoom session = await open(t, chat, tab: "Chats");
      final ProviderContainer scope = ProviderScope.containerOf(
        t.element(find.byType(LoomApp)),
      );
      final AddressBook book = scope.read(addressBookProvider(session));
      Future<double> tryIt() async {
        final TestGesture g = await pull(t, header(t), const Offset(150, 0));
        final double x = slid(t);
        await g.cancel();
        await t.pumpAndSettle();
        return x;
      }

      check(await tryIt()).equals(0);
      await book.setChannel(chat, on: true);
      await t.pumpAndSettle();
      check(await tryIt()).isGreaterThan(100);
      // It still has two networks, whose swipe on the bar keeps its place.
      final TestGesture bar = await pull(
        t,
        t.getCenter(find.byType(TextField)),
        const Offset(150, 0),
      );
      check(slid(t)).equals(0);
      await bar.cancel();
      await t.pumpAndSettle();

      // Moved back mid-drag, it is a chat at rest.
      final TestGesture g = await pull(t, header(t), const Offset(300, 0));
      await book.setChannel(chat, on: false);
      await t.pumpAndSettle();
      check(slid(t)).equals(0);
      await g.up();
      await t.pumpAndSettle();
      check(page).findsOne();
      check(await tryIt()).equals(0);
    });
  });

  group("leaving is what Back does", () {
    Future<void> swipe(WidgetTester t) async {
      await t.flingFrom(header(t), const Offset(150, 0), 1500);
      await t.pumpAndSettle();
    }

    String address(WidgetTester t) =>
        GoRouter.of(t.element(inbox))
            .routerDelegate
            .currentConfiguration
            .uri
            .path;

    testWidgets("the same tab, scroll position, draft and unread marks", (
      t,
    ) async {
      final seen = <String, List<Object?>>{};
      for (final (name, leave) in [("Back", back), ("swipe", swipe)]) {
        await t.pumpWidget(const SizedBox());
        final MockLoom session = await open(t, server);
        await back(t);
        final Finder list = find
            .descendant(of: inbox, matching: find.byType(Scrollable))
            .hitTestable();
        await t.dragFrom(const Offset(200, 600), const Offset(0, -300));
        await t.pumpAndSettle();
        List<double> offsets() => [
          for (final s in t.stateList<ScrollableState>(list)) s.position.pixels,
        ];
        final List<double> before = offsets();
        check(before).any((x) => x.isGreaterThan(0));
        openChat(t.element(inbox), named(session, server));
        await t.pumpAndSettle();
        await t.enterText(find.byType(TextField), "half a thought");
        await t.pumpAndSettle();
        check(t.testTextInput.isVisible).isTrue();
        await leave(t);
        check(page).findsNothing();
        check(offsets()).deepEquals(before);
        check(address(t)).equals("/");
        check(t.testTextInput.isVisible).isFalse();
        // Every name, preview and unread count the tab shows.
        final List<String?> texts = [
          for (final w in t.widgetList<Text>(
            find.descendant(of: inbox, matching: find.byType(Text)),
          ))
            w.data ?? w.textSpan?.toPlainText(),
        ];
        openChat(t.element(inbox), named(session, server));
        await t.pumpAndSettle();
        final String draft = t
            .widget<TextField>(find.byType(TextField))
            .controller!
            .text;
        check(draft).equals("half a thought");
        seen[name] = texts;
      }
      check(seen["swipe"]!).deepEquals(seen["Back"]!);
    });

    testWidgets("the keyboard stays through a cancelled drag", (t) async {
      await open(t, server);
      await t.showKeyboard(find.byType(TextField));
      await t.pump();
      check(t.testTextInput.isVisible).isTrue();
      t.testTextInput.log.clear();
      final TestGesture g = await pull(
        t,
        header(t),
        const Offset(150, 0),
        ms: 60,
      );
      check(slid(t)).isGreaterThan(0);
      check(t.testTextInput.isVisible).isTrue();
      await t.pump(const Duration(milliseconds: 300));
      await g.up();
      await t.pumpAndSettle();
      check(slid(t)).equals(0);
      check(t.testTextInput.isVisible).isTrue();
      check(t.testTextInput.log.where((c) => c.method.contains("hide")))
          .isEmpty();
    });

    testWidgets("the keyboard closes as soon as leaving is certain", (t) async {
      await open(t, server);
      await t.showKeyboard(find.byType(TextField));
      await t.pump();
      final TestGesture g = await pull(
        t,
        header(t) - const Offset(100, 0),
        const Offset(280, 0),
      );
      check(t.testTextInput.isVisible).isTrue();
      await g.up();
      await t.pump();
      await t.pump(const Duration(milliseconds: 40));
      check(page).findsOne();
      check(t.testTextInput.isVisible).isFalse();
      await t.pumpAndSettle();
    });

    testWidgets("opened from a link, it shows the inbox", (t) async {
      await open(t, server, link: true);
      await swipe(t);
      check(page).findsNothing();
      check(inbox).findsOne();
      check(address(t)).equals("/");
    });

    testWidgets("over another chat, it shows that chat", (t) async {
      final MockLoom session = await open(t, chat, tab: "Chats");
      openChat(t.element(page), named(session, server));
      await t.pumpAndSettle();
      check(t.widget<Conversation>(page).person.id).equals(server);
      await swipe(t);
      check(t.widget<Conversation>(page).person.id).equals(chat);
      check(slid(t)).equals(0);
    });
  });
}

Future<void> move(
  WidgetTester t,
  TestGesture g,
  Offset by, {
  int steps = 10,
  int ms = 16,
}) async {
  for (var i = 0; i < steps; i++) {
    _clock += Duration(milliseconds: ms);
    await g.moveBy(by / steps.toDouble(), timeStamp: _clock);
    await t.pump(Duration(milliseconds: ms));
  }
}

Duration _clock = Duration.zero;
