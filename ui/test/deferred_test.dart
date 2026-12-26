import "dart:async";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/app/screens.dart";
import "package:loom_ui_shell/src/components/deferred.dart";
import "package:material_ui/material_ui.dart";

void main() {
  testWidgets("a loaded screen is there on the first frame", (t) async {
    final library = DeferredLibrary(() async {});
    await library.load();
    await t.pumpWidget(
      MaterialApp(
        home: Deferred(library: library, builder: (_) => const Text("Tide")),
      ),
    );
    check(find.text("Tide").evaluate()).isNotEmpty();
  });

  testWidgets("a screen still downloading shows a way back and a spinner, "
      "then fades in", (t) async {
    final arrived = Completer<void>();
    final library = DeferredLibrary(() => arrived.future);
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () => Navigator.of(c).push(
              MaterialPageRoute<void>(
                builder: (_) => Deferred(
                  library: library,
                  builder: (_) => const Text("Tide"),
                ),
              ),
            ),
            child: const Text("Open"),
          ),
        ),
      ),
    );
    await t.tap(find.text("Open"));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    check(find.text("Tide").evaluate()).isEmpty();
    check(find.text("Try again").evaluate()).isEmpty();
    // Never a page with nothing to tap: the way back is there at once.
    check(find.byType(BackButton).evaluate()).isNotEmpty();
    // A short wait shows no spinner; a long one fades it in.
    final Finder spinner = find.byType(CircularProgressIndicator);
    check(spinner.evaluate()).isEmpty();
    await t.pump(const Duration(milliseconds: 250));
    double shown() => t
        .widget<Opacity>(
          find.ancestor(of: spinner, matching: find.byType(Opacity)).first,
        )
        .opacity;
    check(shown()).equals(0);
    await t.pump(const Duration(milliseconds: 400));
    check(shown()).equals(1);
    arrived.complete();
    await t.pump();
    await t.pump();
    // The screen fades in over the wait instead of replacing it in a frame.
    check(find.text("Tide").evaluate()).isNotEmpty();
    check(find.byType(BackButton).evaluate()).isNotEmpty();
    final FadeTransition fade = t.widget<FadeTransition>(
      find
          .ancestor(
            of: find.text("Tide"),
            matching: find.byType(FadeTransition),
          )
          .first,
    );
    check(fade.opacity.value).isLessThan(1);
    await t.pumpAndSettle();
    check(find.text("Tide").evaluate()).isNotEmpty();
    check(find.byType(CircularProgressIndicator).evaluate()).isEmpty();
  });

  testWidgets("a screen that arrives with reduced motion is there at once", (
    t,
  ) async {
    final arrived = Completer<void>();
    final library = DeferredLibrary(() => arrived.future);
    await t.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Deferred(library: library, builder: (_) => const Text("Tide")),
        ),
      ),
    );
    arrived.complete();
    await t.pump();
    await t.pump();
    check(find.text("Tide").evaluate()).isNotEmpty();
    check(find.byType(CircularProgressIndicator).evaluate()).isEmpty();
  });

  testWidgets("a back from the wait leaves it", (t) async {
    final library = DeferredLibrary(() => Completer<void>().future);
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () => Navigator.of(c).push(
              MaterialPageRoute<void>(
                builder: (_) => Deferred(
                  library: library,
                  builder: (_) => const Text("Tide"),
                ),
              ),
            ),
            child: const Text("Open"),
          ),
        ),
      ),
    );
    await t.tap(find.text("Open"));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.byType(BackButton));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    check(find.text("Open").evaluate()).isNotEmpty();
    check(find.byType(Deferred).evaluate()).isEmpty();
  });

  testWidgets("a failed download offers another try, which loads it", (
    t,
  ) async {
    var tries = 0;
    final library = DeferredLibrary(() async {
      if (tries++ == 0) throw StateError("offline");
    });
    await t.pumpWidget(
      MaterialApp(
        home: Deferred(library: library, builder: (_) => const Text("Tide")),
      ),
    );
    await t.pump();
    check(find.text("Couldn't load this screen").evaluate()).isNotEmpty();
    check(find.text("Tide").evaluate()).isEmpty();
    await t.tap(find.text("Try again"));
    await t.pump();
    check(find.text("Tide").evaluate()).isNotEmpty();
    check(tries).equals(2);
  });

  test("one download serves every caller", () async {
    var fetches = 0;
    final library = DeferredLibrary(() async => fetches++);
    await (library.load(), library.load()).wait;
    await library.load();
    check(fetches).equals(1);
    check(library.ready).isTrue();
  });

  test("warming fetches every deferred screen", () async {
    final List<DeferredLibrary> all = [
      settingsLibrary,
      lightboxLibrary,
      chatSettingsLibrary,
      peopleLibrary,
    ];
    final fetched = <DeferredLibrary>[];
    for (final library in all) {
      addTearDown(library.replace(() async => fetched.add(library)));
    }
    await warmScreens();
    check(fetched).deepEquals(all);
  });
}
