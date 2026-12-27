import "package:checks/checks.dart";
import "package:flutter/services.dart" show MethodChannel, SystemChannels;
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/theme.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/network_chips.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";

const Endpoint _matrix = Endpoint(
  roomId: "!one:example.test",
  network: Network.matrix,
  handle: "@ada:example.test",
);
const Endpoint _signal = Endpoint(
  roomId: "!two:example.test",
  network: Network.signal,
  handle: "+15550100",
);
const Endpoint _discord = Endpoint(
  roomId: "!three:example.test",
  network: Network.discord,
  handle: "ada#0001",
);
const Endpoint _slack = Endpoint(
  roomId: "!four:example.test",
  network: Network.slack,
  handle: "ada",
);
const Endpoint _telegram = Endpoint(
  roomId: "!five:example.test",
  network: Network.telegram,
  handle: "ada_t",
);

void main() {
  late List<Endpoint> picked;
  const ValueKey<String> row = ValueKey("row");

  Future<void> pump(
    WidgetTester t, {
    List<Endpoint> routes = const [_matrix, _signal, _discord],
    double width = 600,
    bool still = false,
    List<Endpoint> typing = const [],
    bool locked = false,
    double scale = 1,
    Set<String> unread = const {},
  }) async {
    picked = [];
    Endpoint current = routes.first;
    await t.pumpWidget(
      ProviderScope(
        overrides: [deviceSettingsProvider.overrideWithValue(null)],
        child: MaterialApp(
          theme: theme(night: true),
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(
              disableAnimations: still,
              textScaler: TextScaler.linear(scale),
            ),
            child: child!,
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: StatefulBuilder(
                  builder: (c, setState) => NetworkChips(
                    key: row,
                    names: const {},
                    // A new list on every build, as the chat hands over.
                    routes: [...routes],
                    current: current,
                    typing: typing,
                    unread: unread,
                    onPick: (r) {
                      picked.add(r);
                      if (!locked) setState(() => current = r);
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Finder chip(Endpoint r) => find.bySemanticsLabel(r.network.label);
  bool selected(WidgetTester t, Endpoint r) =>
      t.getSemantics(chip(r)).flagsCollection.isSelected.toBoolOrNull() ??
      false;

  /// Where the marker is, and the whole switcher.
  Rect marker(WidgetTester t) => t.getRect(
    find
        .descendant(of: find.byKey(row), matching: find.byType(DecoratedBox))
        .first,
  );
  Rect pill(WidgetTester t) => t.getRect(
    find.descendant(of: find.byKey(row), matching: find.byType(Material)).first,
  );

  /// Moves [by] dp in steps of a frame, so it is a pull and not a flick.
  Future<void> pull(WidgetTester t, TestGesture g, double by) async {
    final int n = (by.abs() / 4).ceil();
    for (var i = 0; i < n; i++) {
      await g.moveBy(Offset(by / n, 0));
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  testWidgets("only the network in use shows its name", (t) async {
    await pump(t);
    check(find.text(_matrix.network.label)).findsOne();
    check(find.text(_signal.network.label)).findsNothing();
    await t.tap(chip(_signal));
    await t.pumpAndSettle();
    check(picked).deepEquals([_signal]);
    check(find.text(_matrix.network.label)).findsNothing();
    check(find.text(_signal.network.label)).findsOne();
  });

  testWidgets("networks that come after the chat are there at once", (t) async {
    final list = ValueNotifier<List<Endpoint>>(const []);
    addTearDown(list.dispose);
    await t.pumpWidget(
      ProviderScope(
        overrides: [deviceSettingsProvider.overrideWithValue(null)],
        child: MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: list,
              builder: (c, routes, _) => NetworkChips(
                key: row,
                names: const {},
                routes: routes,
                current: _discord,
                typing: const [],
                unread: const {},
                onPick: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    check(chip(_discord)).findsNothing();
    list.value = const [_matrix, _signal, _discord];
    await t.pump();
    check(find.text(_discord.network.label)).findsOne();
    final Rect there = marker(t);
    await t.pump(const Duration(milliseconds: 80));
    check(marker(t)).equals(there);
    // Without any again, the chat still stands.
    list.value = const [];
    await t.pump();
    check(t.takeException()).isNull();
  });

  testWidgets("a pull holds on, then leaps to the next network, and switches "
      "once let go", (t) async {
    final SemanticsHandle handle = t.ensureSemantics();
    await pump(t);
    final double at = marker(t).left;
    final TestGesture g = await t.startGesture(t.getCenter(chip(_matrix)));
    // The first 18 dp are the drag's slop.
    await pull(t, g, 18 + 24);
    await t.pumpAndSettle();
    final double gave = marker(t).left - at;
    check(gave).isGreaterThan(1);
    check(gave).isLessThan(20);
    check(picked).isEmpty();
    await pull(t, g, 24);
    await t.pumpAndSettle();
    check(marker(t).left - at).isGreaterThan(30);
    check(find.text(_signal.network.label)).findsOne();
    check(picked).isEmpty();
    await g.up();
    await t.pumpAndSettle();
    check(picked).deepEquals([_signal]);
    check(selected(t, _signal)).isTrue();
    handle.dispose();
  });

  testWidgets("let go before it leaps, it springs back", (t) async {
    await pump(t);
    final Rect was = marker(t);
    final TestGesture g = await t.startGesture(t.getCenter(chip(_matrix)));
    await pull(t, g, 18 + 20);
    await t.pump(const Duration(milliseconds: 200));
    await g.up();
    await t.pumpAndSettle(const Duration(milliseconds: 16));
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    check(picked).isEmpty();
    check(marker(t).left).isCloseTo(was.left, .1);
    check(marker(t).width).isCloseTo(was.width, .1);
  });

  testWidgets("one pull goes across every network, and past the last one it "
      "only stretches", (t) async {
    await pump(t);
    final TestGesture g = await t.startGesture(t.getCenter(chip(_matrix)));
    await pull(t, g, 18 + 54 * 2);
    await t.pumpAndSettle();
    final Rect there = pill(t);
    await pull(t, g, 400);
    await t.pumpAndSettle();
    check(pill(t).left - there.left).isGreaterThan(2);
    check(pill(t).left - there.left).isLessThan(14);
    await g.up();
    await t.pumpAndSettle();
    check(picked).deepEquals([_discord]);
  });

  testWidgets("a flick goes one further", (t) async {
    await pump(t);
    // As a thumb does it: 36 dp past the slop in 50 ms, and gone.
    final TestGesture g = await t.startGesture(t.getCenter(chip(_matrix)));
    for (var i = 1; i <= 6; i++) {
      await g.moveBy(
        const Offset(8, 0),
        timeStamp: Duration(milliseconds: 8 * i),
      );
      await t.pump(const Duration(milliseconds: 8));
    }
    check(picked).isEmpty();
    await g.up(timeStamp: const Duration(milliseconds: 49));
    await t.pumpAndSettle();
    check(picked).deepEquals([_signal]);
  });

  testWidgets("a chat that keeps its network brings the marker back", (
    t,
  ) async {
    await pump(t, locked: true);
    final Rect was = marker(t);
    await t.tap(chip(_discord));
    await t.pumpAndSettle();
    check(picked).deepEquals([_discord]);
    check(marker(t).left).isCloseTo(was.left, .1);
    check(find.text(_matrix.network.label)).findsOne();
  });

  testWidgets("no frame jumps", (t) async {
    await pump(t);
    await t.tap(chip(_discord));
    await t.pump();
    Rect a = marker(t);
    Rect all = pill(t);
    for (var i = 0; i < 120; i++) {
      await t.pump(const Duration(milliseconds: 8));
      final Rect b = marker(t);
      check(because: "frame $i", (b.left - a.left).abs()).isLessThan(24);
      check(because: "frame $i", (b.width - a.width).abs()).isLessThan(24);
      check(
        because: "frame $i",
        (pill(t).width - all.width).abs(),
      ).isLessThan(24);
      a = b;
      all = pill(t);
    }
    await t.pumpAndSettle();
    check(marker(t)).equals(a);
  });

  testWidgets("many networks fit a narrow phone, with large text too", (
    t,
  ) async {
    for (final double size in [1, 2]) {
      await pump(
        t,
        routes: const [_matrix, _signal, _discord, _slack, _telegram],
        width: 320,
        scale: size,
      );
      check(pill(t).width).isLessThan(320);
      final TestGesture g = await t.startGesture(t.getCenter(chip(_matrix)));
      await pull(t, g, 18 + 54 * 2);
      await t.pumpAndSettle();
      check(pill(t).width).isLessThan(321);
      await g.up();
      await t.pumpAndSettle();
      check(t.takeException()).isNull();
    }
  });

  testWidgets("typing and unread stay on their marks, and a mouse gets the "
      "name", (t) async {
    final SemanticsHandle handle = t.ensureSemantics();
    await pump(t, typing: const [_signal], unread: {_discord.roomId});
    check(find.text("•••")).findsOne();
    check(t.getSemantics(chip(_signal)).value).equals("Typing");
    check(t.getSemantics(chip(_discord)).value).equals("Unread");
    final TestGesture mouse = await t.createGesture(kind: .mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(t.getCenter(chip(_signal)));
    await t.pumpAndSettle();
    check(find.text(_signal.network.label)).findsOne();
    handle.dispose();
  });

  testWidgets("it is felt as it is taken up, crosses and lands", (t) async {
    const motor = MethodChannel("dev.petalnet.loom/haptics");
    final felt = <Object?>[];
    // A phone that has these shapes, then one that does not.
    var able = true;
    t.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(motor, (call) async {
        if (able) {
          felt.add([for (final s in call.arguments as List) (s as List).first]);
        }
        return able;
      })
      ..setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == "HapticFeedback.vibrate") felt.add(call.arguments);
        return null;
      });
    addTearDown(
      () => t.binding.defaultBinaryMessenger
        ..setMockMethodCallHandler(motor, null)
        ..setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await pump(t);
    await t.tap(chip(_signal));
    await t.pumpAndSettle();
    check(felt).deepEquals([
      [1],
      [7, 8],
    ]);
    felt.clear();
    able = false;
    await t.tap(chip(_discord));
    await t.pumpAndSettle();
    check(felt).deepEquals([
      "HapticFeedbackType.mediumImpact",
      "HapticFeedbackType.selectionClick",
    ]);
  });

  testWidgets("with reduced motion the change is immediate", (t) async {
    await pump(t, still: true);
    await t.tap(chip(_signal));
    await t.pump();
    await t.pump();
    final Rect there = marker(t);
    await t.pumpAndSettle();
    check(marker(t)).equals(there);
    check(find.text(_signal.network.label)).findsOne();
  });
}
