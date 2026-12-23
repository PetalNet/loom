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

  testWidgets("a screen still downloading appears when it arrives", (t) async {
    final arrived = Completer<void>();
    final library = DeferredLibrary(() => arrived.future);
    await t.pumpWidget(
      MaterialApp(
        home: Deferred(library: library, builder: (_) => const Text("Tide")),
      ),
    );
    check(find.text("Tide").evaluate()).isEmpty();
    check(find.text("Try again").evaluate()).isEmpty();
    arrived.complete();
    await t.pump();
    check(find.text("Tide").evaluate()).isNotEmpty();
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

  test("warming fetches the settings and photo viewer screens", () async {
    warmScreens();
    await (settingsLibrary.load(), lightboxLibrary.load()).wait;
    check(settingsLibrary.ready).isTrue();
    check(lightboxLibrary.ready).isTrue();
  });
}
