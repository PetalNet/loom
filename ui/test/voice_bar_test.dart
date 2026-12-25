import "dart:typed_data";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:image_picker/image_picker.dart" show XFile;
import "package:loom_ui_shell/src/features/conversation/presentation/chat_visuals.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/voice_bar.dart";
import "package:loom_ui_shell/src/features/media/data/voice_recorder.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

/// #398: recording a voice note takes over the message field. While recording
/// there is the waveform and the time; after stop the field is the recorded
/// note, with the X to discard it. The button beside it is the message bar's
/// (voice_compose_test.dart).
void main() {
  final note = VoiceDraft(
    file: XFile.fromData(
      Uint8List.fromList([1, 2, 3]),
      path: "voice.m4a",
      mimeType: "audio/mp4",
    ),
    durationMs: 7000,
    bars: const [.2, 1, .5],
  );

  late VoiceLevels levels;
  late List<String> calls;
  late TextEditingController text;

  setUp(() {
    levels = VoiceLevels();
    calls = [];
    text = TextEditingController();
    addTearDown(levels.dispose);
    addTearDown(text.dispose);
  });

  // The field as the chat builds it, with its attach and camera buttons.
  Widget bar({
    bool recording = false,
    VoiceDraft? draft,
    bool still = false,
    bool busy = false,
  }) => MaterialApp(
    home: Scaffold(
      body: Builder(
        builder: (c) => MediaQuery(
          data: MediaQuery.of(c).copyWith(disableAnimations: still),
          child: Align(
            alignment: Alignment.bottomCenter,
            child: composerSurface(
              c,
              button: const SizedBox.square(dimension: 48),
              child: Builder(
                builder: (c) => composerField(
                  c,
                  controller: text,
                  readOnly: recording || draft != null,
                  covered: recording || draft != null,
                  cover: (field) => VoiceBar(
                    recording: recording,
                    draft: draft,
                    levels: levels,
                    onDiscard: busy ? null : () => calls.add("discard"),
                    child: field,
                  ),
                  leading: IconButton(
                    tooltip: "Attachments",
                    onPressed: () => calls.add("attach"),
                    icon: const Icon(Symbols.add_circle_rounded),
                  ),
                  actions: IconButton(
                    tooltip: "Camera",
                    onPressed: () => calls.add("camera"),
                    icon: const Icon(Symbols.photo_camera_rounded),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Finder shown(Finder f) => f.hitTestable();

  testWidgets("the field is untouched until a recording starts", (t) async {
    await t.pumpWidget(bar());
    check(find.byTooltip("Discard voice note").evaluate()).isEmpty();
    await t.tap(find.byTooltip("Attachments"));
    await t.tap(find.byTooltip("Camera"));
    check(calls).deepEquals(["attach", "camera"]);
  });

  testWidgets("recording shows the time, the wave and no buttons", (t) async {
    await t.pumpWidget(bar());
    final Size size = t.getSize(find.byType(VoiceBar));
    await t.pumpWidget(bar(recording: true));
    await t.pump(const Duration(milliseconds: 400));
    check(t.getSize(find.byType(VoiceBar))).equals(size);
    check(find.text("0:00").evaluate()).isNotEmpty();
    for (var i = 0; i < 20; i++) {
      levels.add(i.isEven ? .9 : .3);
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.pump(const Duration(seconds: 61));
    check(find.text("1:03").evaluate()).isNotEmpty();

    // The one control, stop, is beside the field. No X, no attach here.
    check(find.byTooltip("Discard voice note").evaluate()).isEmpty();
    check(shown(find.byTooltip("Attachments")).evaluate()).isEmpty();
    check(shown(find.byTooltip("Camera")).evaluate()).isEmpty();
    check(find.bySemanticsLabel("Attachments").evaluate()).isEmpty();
  });

  testWidgets("after stop the bar is the note, with discard", (t) async {
    await t.pumpWidget(bar(recording: true));
    await t.pump(const Duration(seconds: 2));
    final Size size = t.getSize(find.byType(VoiceBar));
    await t.pumpWidget(bar(draft: note));
    await t.pumpAndSettle();
    check(t.getSize(find.byType(VoiceBar))).equals(size);
    check(shown(find.byTooltip("Play audio")).evaluate()).isNotEmpty();
    check(find.text("0:07").evaluate()).isNotEmpty();
    check(shown(find.byTooltip("Attachments")).evaluate()).isEmpty();
    await t.tap(find.byTooltip("Discard voice note"));
    check(calls).deepEquals(["discard"]);
  });

  testWidgets("discarding gives the field back", (t) async {
    await t.pumpWidget(bar(draft: note));
    await t.pumpAndSettle();
    await t.pumpWidget(bar());
    // Mid-fade the note can no longer be pressed.
    await t.pump(const Duration(milliseconds: 60));
    check(shown(find.byTooltip("Discard voice note")).evaluate()).isEmpty();
    await t.pumpAndSettle();
    check(find.byTooltip("Discard voice note").evaluate()).isEmpty();
    await t.tap(find.byTooltip("Camera"));
    check(calls).deepEquals(["camera"]);
  });

  testWidgets("a recording that fails gives the field back", (t) async {
    await t.pumpWidget(bar(recording: true));
    await t.pump(const Duration(seconds: 1));
    await t.pumpWidget(bar());
    await t.pump(const Duration(milliseconds: 60));
    // Never a note on the way out.
    check(find.byTooltip("Discard voice note").evaluate()).isEmpty();
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Camera"));
    check(calls).deepEquals(["camera"]);
  });

  testWidgets("a note on its way out can't be discarded", (t) async {
    await t.pumpWidget(bar(draft: note));
    await t.pumpAndSettle();
    await t.pumpWidget(bar(draft: note, busy: true));
    await t.pump();
    await t.tap(find.byTooltip("Discard voice note"), warnIfMissed: false);
    check(calls).isEmpty();
    // The note itself stays where it was.
    check(shown(find.byTooltip("Play audio")).evaluate()).isNotEmpty();
  });

  // #392: history shows through the top of the message bar. A note keeps
  // that glass: it paints no fill of its own over the bar, and the field's
  // hint and buttons fade away under it rather than being covered.
  testWidgets("a note leaves the bar's glass as it is", (t) async {
    double field() => t
        .widget<FadeTransition>(
          find
              .ancestor(
                of: find.byType(TextField),
                matching: find.descendant(
                  of: find.byType(VoiceBar),
                  matching: find.byType(FadeTransition),
                ),
              )
              .first,
        )
        .opacity
        .value;
    final Finder fills = find.descendant(
      of: find.byType(VoiceBar),
      matching: find.byType(ColoredBox),
    );
    await t.pumpWidget(bar());
    check(field()).equals(1);
    await t.pumpWidget(bar(recording: true));
    await t.pump(const Duration(milliseconds: 60));
    check(field()).isGreaterThan(0);
    check(field()).isLessThan(1);
    check(fills.evaluate()).isEmpty();
    await t.pump(const Duration(seconds: 1));
    check(field()).equals(0);
    check(fills.evaluate()).isEmpty();
    await t.pumpWidget(bar(draft: note));
    await t.pumpAndSettle();
    check(field()).equals(0);
    check(fills.evaluate()).isEmpty();
    await t.pumpWidget(bar());
    await t.pumpAndSettle();
    check(field()).equals(1);
  });

  testWidgets("with reduced motion the bar changes at once", (t) async {
    await t.pumpWidget(bar(still: true));
    await t.pumpWidget(bar(recording: true, still: true));
    levels
      ..add(.5)
      ..add(.8);
    await t.pump();
    check(shown(find.text("0:00")).evaluate()).isNotEmpty();
    check(t.binding.hasScheduledFrame).isTrue(); // The clock still counts.
    await t.pumpWidget(bar(draft: note, still: true));
    await t.pump();
    check(find.text("0:00").evaluate()).isEmpty();
    check(shown(find.byTooltip("Discard voice note")).evaluate()).isNotEmpty();
    await t.pumpWidget(bar(still: true));
    await t.pump();
    check(find.byTooltip("Discard voice note").evaluate()).isEmpty();
    check(t.binding.hasScheduledFrame).isFalse();
  });

  test("levels become the note's waveform", () {
    final heard = VoiceLevels();
    addTearDown(heard.dispose);
    check(heard.bars).isNull();
    heard
      ..addDb(-160)
      ..addDb(double.negativeInfinity);
    check(heard.bars).isNull(); // Silence has no wave.
    heard
      ..addDb(-25)
      ..addDb(-35)
      ..addDb(3);
    check(heard.values).deepEquals([0, 0, .5, .25, 1]);
    heard
      ..clear()
      ..add(.2)
      ..add(.4);
    check(heard.bars).isNotNull().deepEquals([.5, 1]);
  });
}
