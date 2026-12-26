import "dart:math" as math;

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, StringProperty;
import "package:flutter/gestures.dart" show PointerDeviceKind;
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:go_router/go_router.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:image_picker/image_picker.dart" show XFile;
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/app/pane_switch.dart";
import "package:loom_ui_shell/src/app/shell.dart";
import "package:loom_ui_shell/src/app/theme.dart";
import "package:loom_ui_shell/src/components/unfold.dart";
import "package:loom_ui_shell/src/features/composer/data/attachment_input.dart";
import "package:loom_ui_shell/src/features/composer/presentation/attach_panel.dart"
    show StagedPicks;
import "package:loom_ui_shell/src/features/composer/presentation/emoji_panel.dart";
import "package:loom_ui_shell/src/features/conversation/application/chat.dart";
import "package:loom_ui_shell/src/features/conversation/application/composer.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/bar_glass.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_menu.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/panel_slot.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/tapback.dart";
import "package:loom_ui_shell/src/features/ghost/ghost_ui.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";
import "package:shared_preferences/shared_preferences.dart";

import "chat_scope.dart";

/// Nothing in the inbox pops in or jumps (#390): what opens, closes or moves
/// is caught part of the way there.
@Dependencies([Composer, shownTimeline])
void main() {
  Future<void> app(
    WidgetTester t, {
    Size size = const Size(420, 900),
    bool still = false,
    MockLoom? session,
  }) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session ?? MockLoom())],
        child: still
            ? Builder(
                builder: (c) => MediaQuery(
                  data: MediaQueryData.fromView(View.of(c))
                      .copyWith(disableAnimations: true),
                  child: const LoomApp(),
                ),
              )
            : const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
  }

  Finder key(String name) => find.byKey(ValueKey(name));
  const part = Duration(milliseconds: 60);

  /// Opens and closes More in the menu that is open: its chevron goes half
  /// round on the frames its rows open on.
  Future<void> turnsWithMore(WidgetTester t) async {
    final Finder row = find.widgetWithText(MenuRow, "More");
    double turned() => t
        .widget<RotationTransition>(
          find.descendant(of: row, matching: find.byType(RotationTransition)),
        )
        .turns
        .value;
    check(t.widget<MenuRow>(row).trailing).equals(Symbols.expand_more_rounded);
    check(turned()).equals(0);
    for (final (double from, double to) in [(0, .5), (.5, 0)]) {
      await t.tap(row);
      await t.pump();
      final seen = <double>[];
      for (var i = 0; i < 40; i++) {
        await t.pump(const Duration(milliseconds: 8));
        seen.add(turned());
        final Iterable<Opacity> rows = t.widgetList(
          find.descendant(
            of: find.descendant(
              of: find.byType(HeldActions),
              matching: find.byType(Unfold),
            ),
            matching: find.byWidgetPredicate(
              (w) => w is Opacity && w.child is! GestureDetector,
            ),
          ),
        );
        check(rows.firstOrNull?.opacity ?? 0).isCloseTo(turned() * 2, 1e-6);
      }
      check(seen.where((v) => v > .01 && v < .49)).length.isGreaterThan(8);
      check(seen.last).equals(to);
      check((seen.first - from).abs()).isLessThan(.12);
    }
  }

  testWidgets("More in a chat's menu turns its chevron as it unfolds", (
    t,
  ) async {
    await app(t, size: const Size(420, 1000));
    await t.longPress(find.text("Remy Diaz").hitTestable().first);
    await t.pumpAndSettle();
    await turnsWithMore(t);
  });

  group("a reaction pill", () {
    TapbackEntry of(String key) => (
      key: key,
      count: 1,
      first: "@ines:example.org",
      senders: const IListConst(["@ines:example.org"]),
      mine: false,
      step: null,
    );
    Future<void> show(
      WidgetTester t,
      List<String> keys, {
      bool own = false,
      bool still = false,
    }) => t.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: still),
          child: Material(
            child: Column(
              crossAxisAlignment: own
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                Tapbacks(
                  entries: [for (final k in keys) of(k)],
                  own: own,
                  label: (k) => k,
                  onToggle: null,
                  onInspect: (_) {},
                ),
              ],
            ),
          ),
        ),
      ),
    );

    for (final own in [false, true]) {
      testWidgets("${own ? "of yours" : "of theirs"} grows in and out, and "
          "those beside it move over", (t) async {
        await show(t, ["a", "c"], own: own);
        double c() => t.getCenter(find.text("c")).dx;
        double a() => t.getCenter(find.text("a")).dx;
        double line() => t.getSize(find.byType(Tapbacks)).height;
        // The gap between two pills is as it was.
        final Rect first = t.getRect(find.byType(AnimatedContainer).first);
        final Rect second = t.getRect(find.byType(AnimatedContainer).last);
        check(second.left - first.right).isCloseTo(6, .01);
        for (final keys in [
          ["a", "b", "c"],
          ["a", "c"],
        ]) {
          await show(t, keys, own: own);
          final Finder moving = find.byType(AnimatedContainer).at(1);
          final List<double> places = [(own ? a : c)()];
          final sizes = <double>[];
          for (var i = 0; i < 60; i++) {
            await t.pump(const Duration(milliseconds: 8));
            places.add((own ? a : c)());
            check(line()).equals(32);
            if (find.text("b").evaluate().isNotEmpty) {
              sizes.add(t.getRect(moving).height);
            }
          }
          final double all = (places.last - places.first).abs();
          check(all).isGreaterThan(20);
          for (var i = 1; i < places.length; i++) {
            check((places[i] - places[i - 1]).abs()).isLessThan(all * .3);
          }
          if (keys.length == 3) {
            check(sizes.first).isLessThan(28 * .75);
            // Lively: only its size goes past the end.
            check(sizes.reduce(math.max)).isGreaterThan(28.2);
            check(sizes.last).isCloseTo(28, .01);
          } else {
            check(sizes).length.isGreaterThan(5);
            check(sizes.last).isLessThan(28 * .8);
          }
          check(t.hasRunningAnimations).isFalse();
        }
      });
    }

    testWidgets("comes back from where it was", (t) async {
      await show(t, ["a", "b"]);
      await show(t, ["a"]);
      await t.pump();
      await t.pump(const Duration(milliseconds: 64));
      final double wide = t.getSize(find.byType(Tapbacks)).width;
      await show(t, ["a", "b"]);
      await t.pump();
      check((t.getSize(find.byType(Tapbacks)).width - wide).abs())
          .isLessThan(1);
      await t.pumpAndSettle();
      check(find.text("b")).findsOne();
    });

    testWidgets("is at once with reduced motion", (t) async {
      await show(t, ["a"], still: true);
      await show(t, ["a", "b"], still: true);
      await t.pump();
      check(t.getRect(find.byType(AnimatedContainer).last).height).equals(28);
      await show(t, ["a"], still: true);
      await t.pump();
      check(find.text("b")).findsNothing();
      check(t.hasRunningAnimations).isFalse();
    });
  });

  for (final (String layout, Size size) in [
    ("beside the inbox", const Size(1280, 850)),
    ("beside the rail", const Size(800, 850)),
  ]) {
    group("the pane $layout", () {
      Finder chat(String name) => find.byWidgetPredicate(
        (w) => w is Conversation && w.person.name.startsWith(name),
        skipOffstage: false,
      );
      double shown(WidgetTester t, Finder pane) => t
          .widgetList<Opacity>(
            find.ancestor(of: pane, matching: find.byType(Opacity)),
          )
          .fold(1, (all, w) => all * w.opacity);

      Contact named(MockLoom loom, String name) =>
          loom.book.contacts.firstWhere((p) => p.name.startsWith(name));

      /// Goes to [to] the way a tap in the sidebar or rail does.
      void go(WidgetTester t, MockLoom loom, String? to) => GoRouter.of(
        t.element(find.byType(Shell).last),
      ).go(to == null ? "/" : "/room/${named(loom, to).routes.first.roomId}");

      testWidgets("crosses from one chat to the next", (t) async {
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel("com.llfbandit.record/messages"),
          (_) async => null,
        );
        final loom = MockLoom();
        await app(t, size: size, session: loom);
        final Finder none = find.text("No chat open", skipOffstage: false);
        check(none).findsOne();
        for (final (String? to, Finder out, Finder into) in [
          ("Remy", none, chat("Remy")),
          ("Theo", chat("Remy"), chat("Theo")),
          (null, chat("Theo"), none),
        ]) {
          go(t, loom, to);
          await t.pump();
          await t.pump();
          var both = 0;
          double before = 1;
          for (var i = 0; i < 40; i++) {
            check(because: "to $to", into).findsOne();
            final double comes = shown(t, into);
            final double goes = out.evaluate().isEmpty ? 0 : shown(t, out);
            // Never blank, and never going back.
            check(math.max(comes, goes)).isGreaterThan(.5);
            check(goes).isLessOrEqual(before);
            before = goes;
            if (goes > 0) {
              both++;
              check(out.hitTestable()).findsNothing();
              final Conversation? focused = primaryFocus?.context
                  ?.findAncestorWidgetOfExactType<Conversation>();
              if (focused != null) {
                check(focused.person.name).startsWith(to ?? "nobody");
              }
            }
            await t.pump(const Duration(milliseconds: 8));
          }
          check(both).isGreaterThan(15);
          await t.pumpAndSettle();
          check(out).findsNothing();
          check(shown(t, into)).equals(1);
          check(t.takeException()).isNull();
        }
      }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

      testWidgets("changes at once with reduced motion", (t) async {
        final loom = MockLoom();
        await app(t, size: size, session: loom, still: true);
        go(t, loom, "Remy");
        await t.pumpAndSettle();
        go(t, loom, "Theo");
        await t.pump();
        await t.pump();
        check(chat("Remy")).findsNothing();
        check(chat("Theo")).findsOne();
      }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
    });
  }

  for (final size in [const Size(1280, 800), const Size(900, 400)]) {
    testWidgets("two panes of $size know how far the keyboard reaches", (
      t,
    ) async {
      final loom = MockLoom();
      await app(t, size: size, session: loom);
      GoRouter.of(t.element(find.byType(Shell).last)).go(
        "/room/${loom.book.contacts.firstWhere((p) => p.id == "theo").routes.first.roomId}",
      );
      await t.pumpAndSettle();
      check(find.byType(Inbox).hitTestable()).findsOne();
      final Composer composer = chatContainer(t)
          .read(composerProvider.notifier);
      final Finder box = find.descendant(
        of: find.byType(BarGlass),
        matching: find.byType(TextField),
      );
      double field() => t.getTopLeft(box.first).dy;
      Future<List<double>> keyboard(double from, double to) async {
        final seen = <double>[];
        for (var i = 1; i <= 25; i++) {
          t.view.viewInsets = FakeViewPadding(
            bottom: from + (to - from) * i / 25,
          );
          await t.pump(const Duration(milliseconds: 10));
          check(t.takeException()).isNull();
          seen.add(field());
        }
        await t.pump(const Duration(milliseconds: 400));
        await t.pumpAndSettle();
        return seen;
      }

      final double rest = field();
      composer.openEmoji(null, popover: false);
      await t.pumpAndSettle();
      final double open = field();
      check(open).isLessThan(rest - 200);
      // The keyboard rises behind the panel, not under it.
      await t.tap(box.first);
      await t.pump();
      final List<double> rising = await keyboard(0, 220);
      for (final y in rising) {
        check(because: "$rising", y).isGreaterOrEqual(open - .01);
      }
      check(field()).isCloseTo(rest - 220, 9);

      // Searching, the panel stands on it as far as there is room.
      composer.openEmoji(null, popover: false);
      await keyboard(220, 0);
      await t.tap(find.widgetWithText(TextField, "Search emoji"));
      await t.pump();
      await keyboard(0, 220);
      check(t.getBottomLeft(find.byType(PanelSlot)).dy)
          .isCloseTo(size.height - 220, .01);
      check(field()).isGreaterThan(0);
      check(t.takeException()).isNull();
      t.view.viewInsets = FakeViewPadding.zero;
      await t.pumpAndSettle();
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  group("quickly from chat to chat", () {
    final linux = TargetPlatformVariant.only(TargetPlatform.linux);
    Future<ValueChanged<String>> open(WidgetTester t) async {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel("com.llfbandit.record/messages"),
        (_) async => null,
      );
      final loom = MockLoom();
      await app(t, size: const Size(1280, 850), session: loom);
      void go(String id) => GoRouter.of(t.element(find.byType(Shell).last)).go(
        "/room/${loom.book.contacts.firstWhere((p) => p.id == id).routes.first.roomId}",
      );
      return go;
    }

    List<String> mounted(WidgetTester t) => [
      for (final Conversation c in t.widgetList(
        find.byType(Conversation, skipOffstage: false),
      ))
        c.person.id,
    ];

    testWidgets("only the last two are there", (t) async {
      final ValueChanged<String> go = await open(t);
      go("remy");
      await t.pumpAndSettle();
      for (final (String id, String before) in [
        ("theo", "remy"),
        ("ines", "theo"),
        ("remy", "ines"),
      ]) {
        go(id);
        await t.pump();
        await t.pump(const Duration(milliseconds: 40));
        check(mounted(t)..sort()).deepEquals([before, id]..sort());
      }
      await t.pumpAndSettle();
      check(mounted(t)).deepEquals(["remy"]);
      check(t.takeException()).isNull();
    }, variant: linux);

    testWidgets("and back, the message box has the focus", (t) async {
      final ValueChanged<String> go = await open(t);
      String? focused() =>
          primaryFocus?.context
                  ?.findAncestorWidgetOfExactType<EditableText>() ==
              null
          ? null
          : primaryFocus!.context!
                .findAncestorWidgetOfExactType<Conversation>()
                ?.person
                .id;
      go("remy");
      await t.pumpAndSettle();
      check(focused()).equals("remy");
      go("theo");
      await t.pump();
      await t.pump(const Duration(milliseconds: 40));
      check(focused()).equals("theo");
      go("remy");
      await t.pump();
      await t.pump(const Duration(milliseconds: 40));
      check(mounted(t)).length.equals(2);
      check(focused()).equals("remy");
      await t.pumpAndSettle();
      check(focused()).equals("remy");
    }, variant: linux);

    testWidgets("a dropped file goes to the one in front", (t) async {
      final ValueChanged<String> go = await open(t);
      go("remy");
      await t.pumpAndSettle();
      go("theo");
      await t.pump();
      await t.pump(const Duration(milliseconds: 40));
      check(attachmentListeners).length.equals(2);
      final Offset over = t.getCenter(find.byType(BarGlass).last);
      final List<AttachmentListener> taking = [
        for (final l in attachmentListeners)
          if (l.accepts(over)) l,
      ];
      check(taking).length.equals(1);
      taking.single.onFiles([
        XFile.fromData(Uint8List(8), name: "menu.pdf", path: "menu.pdf"),
      ]);
      await t.pumpAndSettle();
      check(mounted(t)).deepEquals(["theo"]);
      check(chatContainer(t).read(composerProvider).picks).length.equals(1);
    }, variant: linux);
  });

  testWidgets("a pane that comes back while it goes is the same one", (
    t,
  ) async {
    Future<void> show(String name, {String text = ""}) => t.pumpWidget(
      MaterialApp(
        home: PaneSwitch(
          child: _Counted(key: ValueKey(name), text: "$name$text"),
        ),
      ),
    );
    _CountedState of(String text) =>
        t.state(find.widgetWithText(_Counted, text));
    await show("a");
    final _CountedState a = of("a");
    // The same pane with something new in it does not cross.
    await show("a", text: "2");
    await t.pump(part);
    check(identical(of("a2"), a)).isTrue();
    check(t.hasRunningAnimations).isFalse();

    await show("b");
    await t.pump(part);
    await show("a");
    await t.pump(part);
    check(identical(of("a"), a)).isTrue();
    await show("c");
    await t.pump(part);
    check(find.text("c")).findsOne();
    await t.pumpAndSettle();
    check(find.byType(_Counted)).findsOne();
    check(t.takeException()).isNull();
  });

  group("Unfold", () {
    Future<void> show(
      WidgetTester t, {
      required bool open,
      bool still = false,
    }) => t.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: still),
          child: Column(
            children: [
              Unfold(
                open: open,
                child: const SizedBox(key: ValueKey("content"), height: 100),
              ),
              const SizedBox(key: ValueKey("after"), height: 10),
            ],
          ),
        ),
      ),
    );
    double after(WidgetTester t) => t.getTopLeft(key("after")).dy;
    double seen(WidgetTester t) => t
        .widget<Opacity>(
          find.ancestor(of: key("content"), matching: find.byType(Opacity)),
        )
        .opacity;

    testWidgets("opens and closes with what follows it, content and all", (
      t,
    ) async {
      await show(t, open: false);
      check(key("content")).findsNothing();
      check(after(t)).equals(0);

      await show(t, open: true);
      await t.pump(part);
      check(after(t))
        ..isGreaterThan(0)
        ..isLessThan(100);
      // One value: as much of it shows as has opened.
      check(seen(t)).isCloseTo(after(t) / 100, 1e-9);
      await t.pumpAndSettle();
      check(after(t)).equals(100);

      // Closing, the content is still there over the shrinking gap.
      await show(t, open: false);
      await t.pump(part);
      check(key("content")).findsOne();
      check(after(t))
        ..isGreaterThan(0)
        ..isLessThan(100);
      check(seen(t)).isCloseTo(after(t) / 100, 1e-9);
      await t.pumpAndSettle();
      check(key("content")).findsNothing();
      check(after(t)).equals(0);
    });

    testWidgets("is at once with reduced motion", (t) async {
      await show(t, open: false, still: true);
      await show(t, open: true, still: true);
      await t.pump();
      check(after(t)).equals(100);
      await show(t, open: false, still: true);
      await t.pump();
      check(key("content")).findsNothing();
      check(t.hasRunningAnimations).isFalse();
    });
  });

  testWidgets("a folding server card keeps its channels while it closes", (
    t,
  ) async {
    await app(t, size: const Size(420, 2400));
    await t.tap(find.byTooltip("Channels"));
    await t.pumpAndSettle();
    final Finder header = find.descendant(
      of: key("server Cutting Room"),
      matching: find.text("Cutting Room"),
    );
    final double open = t.getSize(key("server Cutting Room")).height;
    await t.tap(header);
    await t.pump();
    await t.pump(part);
    check(key("card edits")).findsOne();
    check(t.getSize(key("server Cutting Room")).height).isLessThan(open);
    await t.pumpAndSettle();
    check(key("card edits")).findsNothing();
  });

  testWidgets("More unfolds inside the chat menu", (t) async {
    await app(t, size: const Size(420, 1000));
    await t.longPress(find.text("Remy Diaz"));
    await t.pumpAndSettle();
    final Finder menu = find
        .ancestor(of: find.text("More"), matching: find.byType(Container))
        .first;
    final double closed = t.getSize(menu).height;
    await t.tap(find.text("More"));
    await t.pump();
    await t.pump(part);
    final double partly = t.getSize(menu).height;
    check(find.text("Move to Low")).findsOne();
    await t.pumpAndSettle();
    final double open = t.getSize(menu).height;
    check(partly)
      ..isGreaterThan(closed)
      ..isLessThan(open);

    // And folds away the same way.
    await t.tap(find.text("More"));
    await t.pump();
    await t.pump(part);
    check(find.text("Move to Low")).findsOne();
    check(t.getSize(menu).height)
      ..isGreaterThan(closed)
      ..isLessThan(open);
    await t.pumpAndSettle();
    check(find.text("Move to Low")).findsNothing();
    check(t.getSize(menu).height).equals(closed);
  });

  testWidgets("a row's hover actions fade over its time", (t) async {
    final session = MockLoom();
    await app(t, size: const Size(1280, 800), session: session);
    // The swipe actions are what a row offers a mouse.
    await ProviderScope.containerOf(t.element(find.byType(LoomApp)))
        .read(controlProvider(session))
        .set("swipe.left", "archive");
    await t.pumpAndSettle();
    final TestGesture mouse = await t.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(find.text("Remy Diaz")));
    await t.pump();
    await t.pump(part);
    double fade() => t
        .widget<FadeTransition>(
          find
              .ancestor(
                of: key("hover actions"),
                matching: find.byType(FadeTransition),
              )
              .first,
        )
        .opacity
        .value;
    check(fade())
      ..isGreaterThan(0)
      ..isLessThan(1);
    await t.pumpAndSettle();
    check(fade()).equals(1);

    // Leaving, they fade out rather than vanish.
    await mouse.moveTo(Offset.zero);
    await t.pump();
    await t.pump(part);
    check(key("hover actions")).findsOne();
    check(fade()).isLessThan(1);
    await t.pumpAndSettle();
    check(key("hover actions")).findsNothing();
  });

  group("the tab you are on", () {
    Future<ScrollPosition> scrolled(WidgetTester t) async {
      final Finder list = find.byType(CustomScrollView);
      final ScrollPosition at = t
          .state<ScrollableState>(
            find.descendant(of: list, matching: find.byType(Scrollable)).first,
          )
          .position;
      at.jumpTo(at.maxScrollExtent);
      await t.pumpAndSettle();
      check(at.pixels).isGreaterThan(0);
      return at;
    }

    testWidgets("rolls back to the top", (t) async {
      await app(t, size: const Size(420, 500));
      final ScrollPosition at = await scrolled(t);
      final double from = at.pixels;
      await t.tap(find.byTooltip("Chats"));
      await t.pump();
      await t.pump(part);
      check(at.pixels)
        ..isGreaterThan(0)
        ..isLessThan(from);
      await t.pumpAndSettle();
      check(at.pixels).equals(0);
    });

    testWidgets("goes to the top at once with reduced motion", (t) async {
      await app(t, size: const Size(420, 500), still: true);
      final ScrollPosition at = await scrolled(t);
      await t.tap(find.byTooltip("Chats"));
      await t.pump();
      check(at.pixels).equals(0);
    });
  });

  for (final still in [false, true]) {
    final how = still ? "at once with reduced motion" : "part by part";

    testWidgets("the Ghost Mode pill comes and goes $how", (t) async {
      final session = MockLoom();
      await t.pumpWidget(
        ProviderScope(
          overrides: [...previewOverrides(session)],
          child: MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: still),
              child: const Scaffold(
                body: Row(
                  children: [
                    GhostHeaderPill(target: "ines", rooms: []),
                    SizedBox(key: ValueKey("after"), width: 1, height: 1),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final GhostController ghost = ProviderScope.containerOf(
        t.element(find.byType(GhostHeaderPill)),
      ).read(ghostProvider(session));
      double after() => t.getTopLeft(key("after")).dx;
      check(after()).equals(0);

      await ghost.setChat("ines", ghostForever);
      await t.pump();
      final double first = after();
      await t.pump(part);
      final double partly = after();
      await t.pumpAndSettle();
      final double full = after();
      check(full).isGreaterThan(60);
      check(key("ghost pill")).findsOne();
      if (still) {
        check(first).equals(full);
      } else {
        check(partly)
          ..isGreaterThan(0)
          ..isLessThan(full);
      }

      await ghost.setChat("ines", null);
      await t.pump();
      if (still) {
        check(key("ghost pill")).findsNothing();
        check(after()).equals(0);
      } else {
        await t.pump(part);
        check(key("ghost pill")).findsOne();
        check(after())
          ..isGreaterThan(0)
          ..isLessThan(full);
      }
      await t.pumpAndSettle();
      check(key("ghost pill")).findsNothing();
      check(after()).equals(0);
    });

    testWidgets("the pull's droplet swells and lights up $how", (t) async {
      await app(t, still: still);
      final Finder droplet = key("pull droplet");
      double scale() => t
          .widget<ScaleTransition>(
            find
                .descendant(of: droplet, matching: find.byType(ScaleTransition))
                .first,
          )
          .scale
          .value;
      Color? fill() =>
          (t
                      .widget<Container>(
                        find
                            .descendant(
                              of: droplet,
                              matching: find.byType(Container),
                            )
                            .first,
                      )
                      .decoration!
                  as BoxDecoration)
              .color;
      final ColorScheme cs = Theme.of(t.element(find.byType(CustomScrollView)))
          .colorScheme;
      final TestGesture finger = await t.startGesture(const Offset(200, 300));
      await finger.moveBy(const Offset(0, 140));
      await t.pump();
      // It follows the finger either way.
      check(droplet).findsOne();
      check(scale()).equals(1);
      check(fill()).equals(cs.surfaceContainerHigh);
      // Now letting go would open Search.
      await finger.moveBy(const Offset(0, 20));
      await t.pump();
      if (still) {
        check(scale()).equals(1.14);
        check(fill()).equals(cs.primary);
        check(t.hasRunningAnimations).isFalse();
      } else {
        check(scale()).equals(1);
        await t.pump(part);
        check(scale()).isGreaterThan(1);
        check(fill()!)
          ..not((f) => f.equals(cs.primary))
          ..not((f) => f.equals(cs.surfaceContainerHigh));
        await t.pump(const Duration(milliseconds: 300));
        check(scale()).equals(1.14);
        check(fill()).equals(cs.primary);
      }
      // Pushed back up and let go, it is gone and the list is all there.
      await finger.moveBy(const Offset(0, -60));
      await finger.up();
      await t.pump();
      if (!still) await t.pumpAndSettle();
      check(droplet).findsNothing();
      check(find.text("Remy Diaz").hitTestable()).findsOne();
    });
  }

  for (final inThread in [false, true]) {
    group("in ${inThread ? "a thread" : "a chat"}, the message bar", () {
      const room = "!theo-matrix:example.org";
      const frame = Duration(milliseconds: 8);
      late MockLoom loom;
      late String newest;

      /// Theo's chat, or a thread of it, with more in it than fits.
      Future<void> open(
        WidgetTester t, {
        bool still = false,
        bool reacted = false,
      }) async {
        t.view
          ..physicalSize = const Size(420, 900)
          ..devicePixelRatio = 1;
        addTearDown(t.view.reset);
        for (final name in [
          "com.llfbandit.record/messages",
          "com.fluttercandies/photo_manager",
          "dev.petalnet.loom/media_drafts",
        ]) {
          t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            MethodChannel(name),
            (_) async => name.contains("photo") ? 0 : null,
          );
        }
        // The attach panel overflows in the wider test font.
        await t.runAsync(
          () =>
              (FontLoader(textFamily)..addFont(
                    rootBundle.load("assets/SchibstedGrotesk-Regular.ttf"),
                  ))
                  .load(),
        );
        loom = MockLoom();
        final String root = loom.post(room, "Where do we eat?", own: false);
        final String? thread = inThread ? root : null;
        for (var i = 0; i < 40; i++) {
          final String id = loom.post(
            room,
            "Line $i",
            own: false,
            thread: thread,
          );
          if (reacted && i == 39) {
            await loom.react(roomId: room, itemId: id, key: "❤️");
          }
        }
        newest = "Line 39";
        await t.pumpWidget(
          ProviderScope(
            overrides: previewOverrides(loom),
            child: MaterialApp(
              theme: theme(night: true),
              builder: (c, child) => MediaQuery(
                data: MediaQuery.of(c).copyWith(disableAnimations: still),
                child: child!,
              ),
              home: Conversation(
                person: loom.book.contacts.firstWhere((p) => p.id == "theo"),
                initialRoom: room,
                thread: inThread ? (room: room, root: root) : null,
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      @Dependencies([Composer])
      Composer composer(WidgetTester t) =>
          chatContainer(t).read(composerProvider.notifier);
      double bar(WidgetTester t) => t.getTopLeft(find.byType(BarGlass)).dy;
      // The emoji panel has a field of its own.
      double field(WidgetTester t) =>
          t.getTopLeft(find.byType(TextField).first).dy;
      double last(WidgetTester t) =>
          t.getBottomLeft(find.text(newest, findRichText: true).first).dy;
      @Dependencies([shownTimeline])
      Event said(WidgetTester t) =>
          chatContainer(t).read(shownTimelineProvider).events.last;

      /// Each frame from now until all is still.
      Future<List<double>> frames(
        WidgetTester t,
        double Function(WidgetTester t) of, {
        void Function()? each,
      }) async {
        final seen = <double>[of(t)];
        for (var i = 0; i < 60; i++) {
          await t.pump(i == 0 ? Duration.zero : frame);
          each?.call();
          seen.add(of(t));
        }
        await t.pumpAndSettle();
        seen.add(of(t));
        return seen;
      }

      /// It went one way, over many frames and in no big step.
      void smooth(List<double> seen) {
        final double all = (seen.last - seen.first).abs();
        check(all).isGreaterThan(5);
        final double way = (seen.last - seen.first).sign;
        for (var i = 1; i < seen.length; i++) {
          final double step = (seen[i] - seen[i - 1]) * way;
          check(because: "$seen", step)
            ..isGreaterOrEqual(-.01)
            ..isLessThan(all * .2 + .01);
        }
      }

      final changes =
          <
            String,
            (void Function(WidgetTester), void Function(WidgetTester), Finder)
          >{
            "a reply": (
              (t) => composer(t).startReply(said(t)),
              (t) => composer(t).cancelReply(),
              find.byTooltip("Cancel reply"),
            ),
            "the first file": (
              (t) => composer(t).addPhotos([
                XFile.fromData(
                  Uint8List(8),
                  path: "menu.pdf",
                  name: "menu.pdf",
                  mimeType: "application/pdf",
                ),
              ]),
              (t) => composer(
                t,
              ).removePick(chatContainer(t).read(composerProvider).picks.first),
              find.byType(StagedPicks),
            ),
          };
      for (final MapEntry(key: name, value: (start, end, shown))
          in changes.entries) {
        testWidgets("opens and closes for $name with the newest message", (
          t,
        ) async {
          await open(t);
          await t.enterText(find.byType(TextField), "Noodles, and");
          await t.pumpAndSettle();
          final double gap = bar(t) - last(t);
          void together() => check(bar(t) - last(t)).isCloseTo(gap, .01);

          start(t);
          smooth(await frames(t, bar, each: together));
          check(shown).findsOne();
          end(t);
          var held = 0;
          smooth(
            await frames(
              t,
              bar,
              each: () {
                together();
                if (shown.evaluate().isNotEmpty) held++;
              },
            ),
          );
          // What it shows is there until it has closed.
          check(held).isGreaterThan(10);
          check(shown).findsNothing();
          final TextField box = t.widget(find.byType(TextField));
          check(box.controller!.text).equals("Noodles, and");
          check(box.focusNode!.hasFocus).isTrue();
        });
      }

      testWidgets("moves nobody who reads further up", (t) async {
        await open(t);
        await t.drag(find.byType(CustomScrollView), const Offset(0, 500));
        await t.pumpAndSettle();
        final Finder read = find.text("Line 22", findRichText: true);
        final double at = t.getTopLeft(read).dy;
        void stays() => check(t.getTopLeft(read).dy).isCloseTo(at, .01);
        composer(t).startReply(said(t));
        smooth(await frames(t, bar, each: stays));
        composer(t).cancelReply();
        await frames(t, bar, each: stays);
        composer(t).attach();
        smooth(await frames(t, field, each: stays));
        composer(t).closePanels();
        smooth(await frames(t, field, each: stays));
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));

      testWidgets("rides the panels, and the newest message with it", (
        t,
      ) async {
        await open(t);
        final double rest = field(t);
        final double gap = bar(t) - last(t);
        void together() => check(bar(t) - last(t)).isCloseTo(gap, .01);
        for (final void Function() panel in [
          () => composer(t).attach(),
          () => composer(t).openEmoji(null, popover: false),
        ]) {
          panel();
          smooth(await frames(t, field, each: together));
          composer(t).closePanels();
          smooth(await frames(t, field, each: together));
          check(field(t)).equals(rest);
        }
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));

      for (final double high in [240, 400]) {
        testWidgets("holds still while a panel takes over from a keyboard of "
            "$high, and back", (t) async {
          await open(t);
          final double gap = bar(t) - last(t);
          Future<List<double>> keyboard(double from, double to) async {
            final seen = <double>[field(t)];
            for (var i = 1; i <= 25; i++) {
              t.view.viewInsets = FakeViewPadding(
                bottom: from + (to - from) * i / 25,
              );
              await t.pump(const Duration(milliseconds: 10));
              check(bar(t) - last(t)).isCloseTo(gap, .01);
              seen.add(field(t));
            }
            // The last of a rising keyboard is waited out.
            await t.pump(const Duration(milliseconds: 200));
            await t.pumpAndSettle();
            return seen..add(field(t));
          }

          await t.tap(find.byType(TextField));
          await keyboard(0, high);
          final double typing = field(t);
          composer(t).attach();
          final List<double> over = await keyboard(high, 0);
          final double panel = field(t);
          final (double top, double bottom) = typing < panel
              ? (typing, panel)
              : (panel, typing);
          for (final y in over) {
            check(because: "$over", y)
              ..isGreaterOrEqual(top - .01)
              ..isLessOrEqual(bottom + .01);
          }
          // A tap on the field brings the keyboard back.
          await t.tap(find.byType(TextField));
          await t.pump(const Duration(milliseconds: 100));
          final List<double> back = await keyboard(0, high);
          for (final y in back) {
            check(because: "$back", y)
              ..isGreaterOrEqual(top - .01)
              ..isLessOrEqual(bottom + .01);
          }
          check(field(t)).isCloseTo(typing, .01);
          check(find.text("Browse")).findsNothing();
        }, variant: TargetPlatformVariant.only(TargetPlatform.android));
      }

      testWidgets(
        "a reader further up stays put as a panel takes over from the "
        "keyboard, and back",
        (t) async {
          await open(t);
          final Finder read = find.text("Line 22", findRichText: true);
          Future<void> keyboard(double from, double to, {double? at}) async {
            for (var i = 1; i <= 25; i++) {
              t.view.viewInsets = FakeViewPadding(
                bottom: from + (to - from) * i / 25,
              );
              await t.pump(const Duration(milliseconds: 10));
              if (at != null) check(t.getTopLeft(read).dy).isCloseTo(at, .01);
            }
            await t.pump(const Duration(milliseconds: 200));
            await t.pumpAndSettle();
          }

          await t.tap(find.byType(TextField));
          await keyboard(0, 240);
          await t.drag(find.byType(CustomScrollView), const Offset(0, 500));
          await t.pumpAndSettle();
          final double at = t.getTopLeft(read).dy;
          composer(t).attach();
          await keyboard(240, 0, at: at);
          check(t.getTopLeft(read).dy).isCloseTo(at, .01);
          await t.tap(find.byType(TextField));
          await t.pump(const Duration(milliseconds: 100));
          await keyboard(0, 240, at: at);
          check(t.getTopLeft(read).dy).isCloseTo(at, .01);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.android),
      );

      for (final reacting in [false, true]) {
        testWidgets("stands with the emoji on the keyboard of a search for one "
            "to ${reacting ? "react with" : "write"}", (t) async {
          await open(t);
          final Finder search = find.widgetWithText(TextField, "Search emoji");
          const high = 300.0;
          // On the keyboard, all of it: the search, its results and the bar.
          void stands(double keyboard) {
            final Rect panel = t.getRect(find.byType(EmojiPanel));
            check(panel.bottom).isCloseTo(900 - keyboard, .01);
            check(search.hitTestable()).findsOne();
            check(t.getBottomLeft(find.byType(BarGlass)).dy)
                .isLessOrEqual(panel.top + .01);
          }

          Future<void> keyboard(
            double from,
            double to, {
            void Function(double)? each,
          }) async {
            for (var i = 1; i <= 25; i++) {
              final double at = from + (to - from) * i / 25;
              t.view.viewInsets = FakeViewPadding(bottom: at);
              await t.pump(const Duration(milliseconds: 10));
              each?.call(at);
            }
          }

          @Dependencies([Composer, shownTimeline])
          Future<void> searching() async {
            composer(t).openEmoji(reacting ? said(t) : null, popover: false);
            await t.pumpAndSettle();
            await t.tap(search);
            await t.pump();
            await keyboard(0, high, each: stands);
            await t.enterText(search, "taco");
            await t.pump();
            stands(high);
            check(find.text("🌮").hitTestable()).findsOne();
          }

          final double rest = field(t);
          await searching();
          // Back puts the keyboard away, and the panel comes down with it.
          await keyboard(high, 0, each: stands);
          await keyboard(0, high, each: stands);

          // The message field takes the keyboard over: the panel folds away
          // above it.
          await t.tap(find.byType(TextField).first);
          final List<double> down = await frames(t, field);
          smooth(down);
          check(down.last).isCloseTo(rest - high, 9);
          check(find.byType(EmojiPanel)).findsNothing();
          await keyboard(high, 0);
          await t.pumpAndSettle();
          check(field(t)).isCloseTo(rest, .01);

          // Closed, it goes down with the keyboard and leaves nothing behind.
          await searching();
          if (reacting) {
            await t.tap(find.text("🌮"));
          } else {
            composer(t).closePanels();
          }
          await t.pump();
          double before = field(t);
          await keyboard(
            high,
            0,
            each: (_) {
              check(field(t)).isGreaterOrEqual(before - .01);
              before = field(t);
            },
          );
          await t.pumpAndSettle();
          check(field(t)).isCloseTo(rest, reacting ? 40 : .01);
          check(find.byType(EmojiPanel)).findsNothing();
          check(t.takeException()).isNull();
        }, variant: TargetPlatformVariant.only(TargetPlatform.android));
      }

      testWidgets("a reaction opens its line, and closes it again", (t) async {
        await open(t);
        final Finder pill = find.byType(Tapbacks);
        final String before = newest.replaceFirst("39", "38");
        double up(WidgetTester t) =>
            t.getBottomLeft(find.text(before, findRichText: true).first).dy;
        final String id = said(t).id;
        // The newest message goes up by as much as the one above it.
        final double gap = last(t) - up(t);
        Future<void> react() => loom.react(roomId: room, itemId: id, key: "❤️");
        check(pill).findsNothing();
        await react();
        final double rest = up(t);
        smooth(
          await frames(
            t,
            up,
            each: () => check(last(t) - up(t)).isCloseTo(gap, .01),
          ),
        );
        check(up(t)).isCloseTo(rest - 32, .5);
        check(pill).findsOne();
        await react();
        var held = 0;
        final List<double> back = await frames(
          t,
          up,
          each: () {
            check(last(t) - up(t)).isCloseTo(gap, .01);
            if (pill.evaluate().isNotEmpty) held++;
          },
        );
        check(back.last).isCloseTo(rest, .01);
        check(held).isGreaterThan(5);
        check(pill).findsNothing();
      });

      testWidgets("reactions there from the start do not come in", (t) async {
        await open(t, reacted: true);
        // Out of view and back is no arrival either.
        await t.drag(find.byType(CustomScrollView), const Offset(0, 1500));
        await t.pumpAndSettle();
        check(find.byType(Tapbacks)).findsNothing();
        final ScrollableState list = t.state(
          find
              .descendant(
                of: find.byType(CustomScrollView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        list.position.jumpTo(list.position.minScrollExtent);
        await t.pump();
        final Size size = t.getSize(find.byType(Tapbacks));
        check(size.height).equals(32);
        await t.pumpAndSettle();
        check(t.getSize(find.byType(Tapbacks))).equals(size);
      });

      testWidgets("More turns its chevron as it unfolds", (t) async {
        await open(t);
        await t.longPress(find.text(newest, findRichText: true).first);
        await t.pumpAndSettle();
        await turnsWithMore(t);
      });

      testWidgets("changes at once with reduced motion", (t) async {
        await open(t, still: true);
        final double rest = field(t);
        for (final (void Function() start, void Function() end) in [
          (
            () => composer(t).startReply(said(t)),
            () => composer(t).cancelReply(),
          ),
          (() => composer(t).attach(), () => composer(t).closePanels()),
        ]) {
          start();
          await t.pump();
          final double top = bar(t);
          check(top).isLessThan(rest - 5);
          await t.pump(const Duration(milliseconds: 100));
          check(bar(t)).equals(top);
          end();
          await t.pump();
          check(field(t)).equals(rest);
        }
      }, variant: TargetPlatformVariant.only(TargetPlatform.android));
    });
  }
}

class _Counted extends StatefulWidget {
  const new({required this.text, super.key});
  final String text;

  @override
  State<_Counted> createState() => _CountedState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("text", text));
  }
}

class _CountedState extends State<_Counted> {
  @override
  Widget build(BuildContext context) => Text(widget.text);
}
