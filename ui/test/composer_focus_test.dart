import "dart:async";

import "package:checks/checks.dart";
import "package:flutter/foundation.dart";
import "package:flutter/semantics.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/composer/presentation/attach_panel.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

/// Holds each send open until the test releases it.
class _SlowSend extends MockLoom {
  final pending = <Completer<void>>[];
  final bodies = <String>[];
  @override
  Future<void> sendText({required String roomId, required String body}) {
    bodies.add(body);
    final done = Completer<void>();
    pending.add(done);
    return done.future.then((_) => super.sendText(roomId: roomId, body: body));
  }
}

void main() {
  testWidgets("the attachment tray replaces the outgoing Android keyboard", (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(400, 640);
    addTearDown(t.view.reset);
    await t.runAsync(
      () =>
          (FontLoader("Schibsted Grotesk")..addFont(
                rootBundle.load("assets/SchibstedGrotesk-Regular.ttf"),
              ))
              .load(),
    );
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.fluttercandies/photo_manager"),
      (_) async => 0,
    );
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    final session = MockLoom();
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(
          theme: ThemeData(fontFamily: "Schibsted Grotesk"),
          home: Conversation(
            person: person,
            initialRoom: person.routes.first.roomId,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final Finder open = find.byTooltip("Attachments");
    final Finder close = find.byTooltip("Keyboard");
    final Offset restingPosition = t.getCenter(open);
    await t.tap(open);
    // The tray opens over a moment (#390).
    await t.pumpAndSettle();
    final Offset trayPosition = t.getCenter(close);
    // Android delivers its final IME inset after the focus change. Switch
    // back to attachments before the keyboard has finished hiding.
    for (var i = 0; i < 3; i++) {
      await t.tap(close);
      await t.pump();
      check(t.getCenter(open)).equals(trayPosition);
      t.view.viewInsets = const FakeViewPadding(bottom: 265);
      await t.pump();
      check(t.testTextInput.isVisible).isTrue();
      await t.tapAt(trayPosition);
      await t.pump();
      check(t.getCenter(close)).equals(trayPosition);
      t.view.viewInsets = FakeViewPadding.zero;
      await t.pump();
      check(find.text("Browse").hitTestable()).findsOne();
    }
    // With a hardware keyboard there may never be an inset to take over.
    await t.tap(close);
    await t.pumpAndSettle(const Duration(seconds: 1));
    check(t.getCenter(open)).equals(restingPosition);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  // Android closes the keyboard whenever the field goes read-only (web and
  // macOS keep it), so a send must never make the composer read-only.
  // Desktops drop the field's focus on a tap outside it, which the send
  // button beside it must not count as.
  testWidgets(
    "the keyboard stays open through a send",
    (t) async {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel("com.llfbandit.record/messages"),
        (_) async => null,
      );
      final session = _SlowSend();
      final Contact person = session.book.contacts.firstWhere(
        (p) => p.id == "ines",
      );
      await t.pumpWidget(
        ProviderScope(
          overrides: [...previewOverrides(session)],
          child: MaterialApp(
            home: Conversation(
              person: person,
              initialRoom: person.routes.first.roomId,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final Finder field = find.byType(TextField);
      await t.showKeyboard(field);
      await t.enterText(field, "on my way");
      await t.pump();
      t.testTextInput.log.clear();
      List<String> hides() => [
        for (final call in t.testTextInput.log)
          if (call.method == "TextInput.hide" ||
              call.method == "TextInput.clearClient")
            call.method,
      ];

      await t.tap(find.byTooltip("Send message"));
      await t.pump();
      check(session.pending).length.equals(1);
      check(hides(), because: "closed while the send was pending").isEmpty();

      session.pending.single.complete();
      await t.pumpAndSettle();
      check(hides(), because: "closed after the send").isEmpty();
      check(t.widget<TextField>(field).focusNode!.hasFocus).isTrue();
      check(t.widget<TextField>(field).controller!.text).isEmpty();
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.linux,
    }),
  );

  testWidgets("text typed during a send becomes the next message alone", (
    t,
  ) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    final session = _SlowSend();
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(
          home: Conversation(
            person: person,
            initialRoom: person.routes.first.roomId,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final Finder field = find.byType(TextField);
    await t.enterText(field, "on my way");
    await t.pump();
    await t.tap(find.byTooltip("Send message"));
    await t.pump();
    check(t.widget<TextField>(field).controller!.text).isEmpty();
    await t.enterText(field, "ETA 5m");
    await t.pump();
    session.pending.single.complete();
    await t.pumpAndSettle();
    check(t.widget<TextField>(field).controller!.text).equals("ETA 5m");
    await t.tap(find.byTooltip("Send message"));
    await t.pump();
    session.pending.last.complete();
    await t.pumpAndSettle();
    check(session.bodies).deepEquals(["on my way", "ETA 5m"]);
  });

  testWidgets("a second message goes out while the first is still on its way", (
    t,
  ) async {
    final session = _SlowSend();
    await _openWide(t, session);
    final Finder field = find.byType(TextField);
    await t.enterText(field, "on my way");
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    await t.enterText(field, "ETA 5m");
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    check(session.bodies).deepEquals(["on my way", "ETA 5m"]);
    check(t.widget<TextField>(field).controller!.text).isEmpty();
    check(find.textContaining("Send not confirmed")).findsNothing();
    for (final Completer<void> send in session.pending) {
      send.complete();
    }
    await t.pumpAndSettle();
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets("Send stays on while the last message is on its way", (t) async {
    final session = _SlowSend();
    await _openWide(t, session);
    final Finder field = find.byType(TextField);
    await t.enterText(field, "on my way");
    await t.pump();
    await t.tap(find.byTooltip("Send message"));
    await t.pump();
    await t.enterText(field, "ETA 5m");
    await t.pump();
    await t.tap(find.byTooltip("Send message"));
    await t.pump();
    check(session.bodies).deepEquals(["on my way", "ETA 5m"]);
    for (final Completer<void> send in session.pending) {
      send.complete();
    }
    await t.pumpAndSettle();
  });

  testWidgets("a refused message comes back though a later one went", (
    t,
  ) async {
    final session = _SlowSend();
    await _openWide(t, session);
    final Finder field = find.byType(TextField);
    for (final body in ["on my way", "ETA 5m"]) {
      await t.enterText(field, body);
      await t.pump();
      await t.tap(find.byTooltip("Send message"));
      await t.pump();
    }
    session.pending.first.completeError(StateError("refused"));
    session.pending.last.complete();
    await t.pumpAndSettle();
    check(t.widget<TextField>(field).controller!.text).equals("on my way");
    check(find.textContaining("Send not confirmed")).findsOne();
  });

  testWidgets(
    "trackers are stripped as a link is typed, and Undo restores it",
    (t) async {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel("com.llfbandit.record/messages"),
        (_) async => null,
      );
      final session = _SlowSend();
      final Contact person = session.book.contacts.firstWhere(
        (p) => p.id == "ines",
      );
      await t.pumpWidget(
        ProviderScope(
          overrides: [...previewOverrides(session)],
          child: MaterialApp(
            home: Conversation(
              person: person,
              initialRoom: person.routes.first.roomId,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final Finder field = find.byType(TextField);
      const tracked = "https://news.example/a?utm_source=x&id=2&fbclid=y";
      await t.enterText(field, "look $tracked");
      // The line opens and closes over a moment (#390).
      await t.pumpAndSettle();
      String text() => t.widget<TextField>(field).controller!.text;
      check(text()).equals("look https://news.example/a?id=2");
      check(find.text("2 trackers removed")).findsOne();

      await t.tap(find.text("Undo"));
      await t.pumpAndSettle();
      check(text()).equals("look $tracked");
      check(find.text("2 trackers removed")).findsNothing();
      // Typing on does not strip the restored link again.
      await t.enterText(field, "look $tracked ok");
      await t.pump();
      check(text()).equals("look $tracked ok");
    },
  );

  testWidgets(
    "phones get a camera button where desktops get emoji",
    (t) async {
      await _openWide(t, MockLoom());
      final desktop = defaultTargetPlatform == TargetPlatform.linux;
      Finder button(String tip) => find.descendant(
        of: find.byType(TextField),
        matching: find.byTooltip(tip),
      );
      check(button("Attachments")).findsOne();
      check(button("Emoji").evaluate()).length.equals(desktop ? 1 : 0);
      check(button("Camera").evaluate()).length.equals(desktop ? 0 : 1);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.linux,
    }),
  );

  testWidgets("Enter on the add button opens attachments and keeps the draft", (
    t,
  ) async {
    final session = _SlowSend();
    await _openWide(t, session);
    await t.enterText(find.byType(TextField), "on my way");
    await t.pump();
    Focus.of(t.element(find.byIcon(Symbols.add_circle_rounded))).requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    check(find.byType(AttachPanel)).findsOne();
    check(session.bodies).isEmpty();
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets("send stays beside the field's last line as it grows", (t) async {
    await _openWide(t, MockLoom());
    final Finder field = find.byType(TextField);
    await t.enterText(field, "one line");
    await t.pumpAndSettle();
    final Rect send = t.getRect(find.byTooltip("Send message"));
    final Rect line = t.getRect(field);
    check(send.height).equals(line.height);
    check(send.left).isGreaterThan(line.right);
    check(1280 - send.right).equals(line.left);

    await t.enterText(field, "one\ntwo\nthree\nfour");
    await t.pumpAndSettle();
    check(t.getRect(field).height).isGreaterThan(line.height);
    check(t.getRect(field).bottom).equals(line.bottom);
    check(t.getRect(find.byTooltip("Send message"))).equals(send);
  });

  // On the web, a field that changes place among its buttons for screen
  // readers loses focus, and with it whatever is typed next.
  testWidgets(
    "a screen reader finds the composer in the same order once it wraps",
    (t) async {
      final SemanticsHandle handle = t.ensureSemantics();
      await _openWide(t, MockLoom());
      final Finder field = find.byType(TextField);
      List<String> order() => [
        for (final SemanticsNode node
            in t.semantics.simulatedAccessibilityTraversal())
          if (node.flagsCollection.isTextField)
            "field"
          else if (const {
            "Attachments",
            "Emoji",
            "Camera",
          }.contains(node.tooltip))
            node.tooltip,
      ];
      final last = defaultTargetPlatform == TargetPlatform.linux
          ? "Emoji"
          : "Camera";
      await t.enterText(field, "one");
      await t.pumpAndSettle();
      check(order()).deepEquals(["Attachments", "field", last]);
      await t.enterText(field, "one\ntwo\nthree");
      await t.pumpAndSettle();
      check(order()).deepEquals(["Attachments", "field", last]);
      handle.dispose();
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.linux,
    }),
  );

  testWidgets("the gap under the composer equals its side gap", (t) async {
    await _openWide(t, MockLoom());
    addTearDown(t.view.reset);
    Rect bar() => t.getRect(find.byType(TextField));
    check(bar().left).equals(12);
    check(800 - bar().bottom).equals(12);
    // A system inset already keeps the bar off the edge (physical pixels).
    final double ratio = t.view.devicePixelRatio;
    t.view.padding = FakeViewPadding(bottom: 6 * ratio);
    await t.pump();
    check(800 - bar().bottom).equals(12);
    t.view.padding = FakeViewPadding(bottom: 24 * ratio);
    await t.pump();
    check(800 - bar().bottom).equals(28);
  });
}

Future<void> _openWide(WidgetTester t, MockLoom session) async {
  await t.binding.setSurfaceSize(const Size(1280, 800));
  addTearDown(() => t.binding.setSurfaceSize(null));
  // The attach panel overflows in the wider test font.
  await t.runAsync(
    () => (FontLoader(
      "Schibsted Grotesk",
    )..addFont(rootBundle.load("assets/SchibstedGrotesk-Regular.ttf"))).load(),
  );
  t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel("com.llfbandit.record/messages"),
    (_) async => null,
  );
  final Contact person = session.book.contacts.firstWhere(
    (p) => p.id == "ines",
  );
  await t.pumpWidget(
    ProviderScope(
      overrides: [...previewOverrides(session)],
      child: MaterialApp(
        theme: ThemeData(fontFamily: "Schibsted Grotesk"),
        home: Conversation(
          person: person,
          initialRoom: person.routes.first.roomId,
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}
