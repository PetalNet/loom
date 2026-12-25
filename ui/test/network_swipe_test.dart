import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:image_picker/image_picker.dart" show XFile;
import "package:loom_ui_shell/src/features/conversation/application/composer.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/network_swipe.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/voice_bar.dart";
import "package:loom_ui_shell/src/features/media/data/voice_recorder.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";
import "package:shared_preferences/shared_preferences.dart";

import "chat_scope.dart";

@Dependencies([Composer])
void main() {
  Future<void> open(
    WidgetTester t, {
    bool still = false,
    bool haptics = true,
  }) async {
    SharedPreferences.setMockInitialValues({"preferences.haptics": haptics});
    final SharedPreferences store = await SharedPreferences.getInstance();
    final session = MockLoom();
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(session),
          deviceSettingsProvider.overrideWithValue(store),
        ],
        child: MaterialApp(
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(disableAnimations: still),
            child: child!,
          ),
          home: Conversation(
            person: person,
            initialRoom: person.routes.first.roomId,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  final Finder label = find.byType(NetworkSwipeLabel);
  final Finder box = find.byType(TextField);
  NetworkSwipeLabel state(WidgetTester t) => t.widget<NetworkSwipeLabel>(label);
  Endpoint current(WidgetTester t) => state(t).current;

  /// The other network, and the sideways direction a finger moves to reach
  /// it: left for the next one in the row, right for the one before.
  (Endpoint, double) other(WidgetTester t) {
    final NetworkSwipeLabel s = state(t);
    final int i = s.routes.indexWhere((r) => r.roomId == s.current.roomId);
    return i + 1 < s.routes.length
        ? (s.routes[i + 1], -1)
        : (s.routes[i - 1], 1);
  }

  /// The labels the strip is drawing, and how visible each is.
  List<double> shown(WidgetTester t) => t
      .widgetList<Opacity>(
        find.descendant(of: label, matching: find.byType(Opacity)),
      )
      .map((o) => o.opacity)
      .toList();

  testWidgets("a swipe that starts on the far side of an empty message bar "
      "switches network, and shows where it is going on the way", (t) async {
    await open(t);
    final (Endpoint target, double dir) = other(t);
    final Endpoint before = current(t);
    final Rect bar = t.getRect(box);
    final Rect strip = t.getRect(label);

    // Start well away from the label, at the other end of the bar.
    final TestGesture g = await t.startGesture(
      bar.centerRight - const Offset(90, 0),
    );
    await g.moveBy(Offset(dir * 20, 0));
    await g.moveBy(Offset(dir * 30, 0));
    await t.pump();

    // Mid-swipe: both networks are drawn, the old one fading as the new one
    // comes up, and nothing has switched yet.
    final List<double> mid = shown(t);
    check(mid.length).equals(2);
    check(mid.first).isLessThan(1);
    check(mid.last).isGreaterThan(0);
    check((mid.first + mid.last - 1).abs()).isLessThan(1e-9);
    check(current(t)).equals(before);
    // The bar and the label's box have not grown or moved.
    check(t.getRect(box)).equals(bar);
    check(t.getRect(label).top).equals(strip.top);
    check(t.getRect(label).height).equals(strip.height);

    await g.moveBy(Offset(dir * 120, 0));
    await t.pump();
    check(t.getRect(box)).equals(bar);
    await g.up();
    await t.pumpAndSettle();
    check(current(t)).equals(target);
    check(shown(t)).deepEquals([1.0]);
    check(t.getRect(box)).equals(bar);
    check(find.byTooltip("Send via ${target.network.label}").evaluate().length)
        .equals(1);
  });

  testWidgets("the new label settles exactly where it then rests", (t) async {
    await open(t);
    final (_, double dir) = other(t);
    // The neighbour's label is laid out unseen before the swipe.
    final String? seen = t
        .widget<Text>(find.descendant(of: label, matching: find.byType(Text)))
        .data;
    final String waiting = t
        .widgetList<Text>(
          find.descendant(
            of: label,
            matching: find.byType(Text, skipOffstage: false),
            skipOffstage: false,
          ),
        )
        .map((w) => w.data!)
        .singleWhere((name) => name != seen);
    final Finder name = find.descendant(
      of: label,
      matching: find.text(waiting),
    );
    final TestGesture g = await t.startGesture(t.getCenter(box));
    await g.moveBy(Offset(dir * 20, 0));
    await g.moveBy(Offset(dir * 110, 0));
    await t.pump();
    final Offset mid = t.getTopLeft(name);
    await g.up();
    await t.pump();
    // One frame short of the end of the settle.
    await t.pump(const Duration(milliseconds: 268));
    final Offset late = t.getTopLeft(name);
    check(shown(t).length).equals(2);
    await t.pumpAndSettle();
    check(shown(t)).deepEquals([1.0]);
    final Offset rest = t.getTopLeft(name);
    check((late.dx - rest.dx).abs()).isLessThan(.5);
    check(late.dy).equals(rest.dy);
    // It came the way the finger went, and never past its resting place.
    check((mid.dx - rest.dx).sign).equals(-dir);
  });

  // One inside the field and the one beside it.
  for (final button in ["Attachments", "Record voice"]) {
    testWidgets("a swipe starting on $button switches network without "
        "pressing the button", (t) async {
      await open(t);
      final (Endpoint target, double dir) = other(t);
      final TestGesture g = await t.startGesture(
        t.getCenter(find.byTooltip(button)),
      );
      await g.moveBy(Offset(dir * 20, 0));
      await g.moveBy(Offset(dir * 160, 0));
      await g.up();
      await t.pumpAndSettle();
      check(current(t)).equals(target);
      check(find.byTooltip("Keyboard").evaluate()).isEmpty();
      check(find.byTooltip("Record voice").evaluate()).isNotEmpty();
    });
  }

  for (final haptics in [true, false]) {
    testWidgets("the half-way tick follows the haptics setting ($haptics)", (
      t,
    ) async {
      var ticks = 0;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == "HapticFeedback.vibrate") ticks++;
          return null;
        },
      );
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await open(t, haptics: haptics);
      final (_, double dir) = other(t);
      final Endpoint before = current(t);
      ticks = 0;
      final TestGesture g = await t.startGesture(t.getCenter(box));
      await g.moveBy(Offset(dir * 20, 0));
      // Past half way, then back short of it.
      await g.moveBy(Offset(dir * 200, 0));
      await t.pump();
      check(ticks).equals(haptics ? 1 : 0);
      await g.moveBy(Offset(-dir * 200, 0));
      await t.pump();
      check(ticks).equals(haptics ? 2 : 0);
      await g.up();
      await t.pumpAndSettle();
      check(current(t)).equals(before);
    });
  }

  testWidgets("letting go early springs back and keeps the network", (t) async {
    await open(t);
    final (_, double dir) = other(t);
    final Endpoint before = current(t);
    final TestGesture g = await t.startGesture(t.getCenter(box));
    await g.moveBy(Offset(dir * 20, 0));
    await g.moveBy(Offset(dir * 20, 0));
    await t.pump();
    check(shown(t).length).equals(2);
    // Held still for a moment, so letting go is not a flick.
    await t.pump(const Duration(milliseconds: 300));
    await g.up();
    await t.pumpAndSettle();
    check(current(t)).equals(before);
    check(shown(t)).deepEquals([1.0]);
  });

  testWidgets("at the end of the row there is nothing to land on", (t) async {
    await open(t);
    final (_, double dir) = other(t);
    final Endpoint before = current(t);
    final TestGesture g = await t.startGesture(t.getCenter(box));
    // Away from the only other network.
    await g.moveBy(Offset(-dir * 20, 0));
    await g.moveBy(Offset(-dir * 160, 0));
    await t.pump();
    check(shown(t)).deepEquals([1.0]);
    await g.up();
    await t.pumpAndSettle();
    check(current(t)).equals(before);
  });

  testWidgets("with text in the box the bar does not swipe, but the label "
      "still does", (t) async {
    await open(t);
    final (Endpoint target, double dir) = other(t);
    final Endpoint before = current(t);
    await t.enterText(box, "On my way");
    await t.pump(typingPause * 2);

    await t.drag(box, Offset(dir * 200, 0));
    await t.pumpAndSettle();
    check(current(t)).equals(before);

    final TestGesture g = await t.startGesture(t.getCenter(label));
    await g.moveBy(Offset(dir * 20, 0));
    await g.moveBy(Offset(dir * 200, 0));
    await g.up();
    await t.pumpAndSettle();
    check(current(t)).equals(target);
  });

  testWidgets("the bar does not swipe while someone is typing, even at the "
      "moment the box is empty", (t) async {
    await open(t);
    final (Endpoint target, double dir) = other(t);
    final Endpoint before = current(t);
    await t.enterText(box, "O");
    await t.pump();
    await t.enterText(box, "");
    await t.pump();

    await t.drag(box, Offset(dir * 200, 0));
    await t.pump(const Duration(milliseconds: 400));
    check(current(t)).equals(before);

    // Once the typing has stopped, the empty bar swipes again.
    await t.pump(typingPause);
    await t.drag(box, Offset(dir * 200, 0));
    await t.pumpAndSettle();
    check(current(t)).equals(target);
  });

  // #389 with #398: a voice note takes over the bar, and a switch would
  // drop it, so the bar does not swipe while one is recording or staged.
  for (final (name, taken) in [
    ("being recorded", const ComposerState(recording: true)),
    (
      "waiting to be sent",
      ComposerState(
        voice: VoiceDraft(
          file: XFile.fromData(
            Uint8List.fromList([1, 2, 3]),
            path: "voice.m4a",
            name: "voice.m4a",
            mimeType: "audio/mp4",
          ),
          durationMs: 4000,
          bars: const [.3, 1, .6],
        ),
      ),
    ),
  ]) {
    testWidgets("the bar does not swipe while a voice note is $name", (
      t,
    ) async {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel("com.llfbandit.record/messages"),
        (_) async => null,
      );
      await open(t);
      final (Endpoint target, double dir) = other(t);
      final Endpoint before = current(t);
      final Finder bar = find.byType(VoiceBar);
      final Composer composer = chatContainer(t).read(composerProvider.notifier)
        ..show(taken);
      await t.pump(const Duration(milliseconds: 500));

      final TestGesture g = await t.startGesture(t.getCenter(bar));
      await g.moveBy(Offset(dir * 20, 0));
      await g.moveBy(Offset(dir * 30, 0));
      await t.pump();
      // No second network slides in under the finger.
      check(shown(t)).deepEquals([1.0]);
      await g.moveBy(Offset(dir * 150, 0));
      await g.up();
      await t.pump(const Duration(milliseconds: 500));
      check(current(t)).equals(before);

      // With the note gone the same swipe switches again.
      composer.show(const ComposerState());
      await t.pumpAndSettle();
      await t.drag(bar, Offset(dir * 200, 0));
      await t.pumpAndSettle();
      check(current(t)).equals(target);
    });
  }

  testWidgets("reduced motion swaps the label instead of sliding it", (
    t,
  ) async {
    await open(t, still: true);
    final (Endpoint target, double dir) = other(t);
    final TestGesture g = await t.startGesture(t.getCenter(box));
    await g.moveBy(Offset(dir * 20, 0));
    await g.moveBy(Offset(dir * 20, 0));
    await t.pump();
    check(shown(t)).deepEquals([1.0, 0.0]);
    await g.moveBy(Offset(dir * 150, 0));
    await t.pump();
    check(shown(t)).deepEquals([0.0, 1.0]);
    await g.up();
    await t.pump();
    check(current(t)).equals(target);
    check(shown(t)).deepEquals([1.0]);
  });
}
