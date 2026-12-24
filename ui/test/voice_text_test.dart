import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/media/presentation/audio_player.dart";
import "package:loom_ui_shell/src/features/transcripts/application/transcripts.dart";
import "package:loom_ui_shell/src/features/transcripts/domain/transcript.dart";
import "package:loom_ui_shell/src/features/transcripts/presentation/lines.dart";
import "package:loom_ui_shell/src/features/transcripts/presentation/voice_note_settings.dart";
import "package:loom_ui_shell/src/features/transcripts/presentation/voice_text.dart";
import "package:material_ui/material_ui.dart";

import "player_fake.dart";
import "transcripts_fake.dart";

final String _long = List.generate(120, (i) => "word$i").join(" ");

final _position = ValueNotifier<int>(0);
AudioTextLink _link = AudioTextLink();

Widget _app(
  FakeSpeech f, {
  int position = 0,
  bool playing = false,
  ValueChanged<int>? onSeek,
  double scale = 1,
}) {
  _position.value = position;
  return ProviderScope(
    overrides: [transcriptsProvider.overrideWithValue(f.transcripts)],
    child: MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(800, 600),
          textScaler: TextScaler.linear(scale),
        ),
        child: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 280,
              child: VoiceText(
                id: "note",
                load: someAudio,
                durationMs: 60000,
                position: _position,
                link: _link,
                playing: playing,
                onSeek: onSeek ?? (_) {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUp(() => _link = AudioTextLink());

  double height(WidgetTester t) => t.getSize(find.byType(VoiceText)).height;

  testWidgets("one line until there is text, and playing never changes it", (
    t,
  ) async {
    for (final scale in [1.0, 2.0]) {
      final FakeSpeech f = await FakeSpeech.create();
      await t.pumpWidget(_app(f, scale: scale));
      final double status = height(t);
      await t.pump();
      await t.pump();
      check(find.text("Transcribing…").evaluate()).isNotEmpty();
      check(height(t)).equals(status);
      f.runs.single.finish(_long);
      await t.pumpAndSettle();
      final double text = height(t);
      check(text).isGreaterThan(status);
      await t.pumpWidget(_app(f, scale: scale, position: 20000, playing: true));
      for (var i = 0; i < 10; i++) {
        check(height(t)).equals(text);
        await t.pump(const Duration(milliseconds: 40));
      }
      await t.pumpWidget(_app(f, scale: scale, position: 59900, playing: true));
      await t.pumpAndSettle();
      // The last line has the one before it above, not a blank one below.
      final Finder last = find.textContaining("word119");
      check(t.getBottomLeft(last).dy)
          .equals(t.getBottomLeft(find.byType(ListView)).dy);
      check(t.takeException()).isNull();
      await t.pumpWidget(const SizedBox());
      f.transcripts.dispose();
    }
  });

  testWidgets("asking by pressing play keeps the height too", (t) async {
    final FakeSpeech f = await FakeSpeech.create(
      prefs: {"transcripts.auto": false},
    );
    await t.pumpWidget(_app(f));
    await t.pump();
    await t.pump();
    check(find.text("Show text").evaluate()).isNotEmpty();
    final double before = height(t);
    await t.pumpWidget(_app(f, playing: true));
    await t.pump();
    await t.pump();
    check(find.text("Transcribing…").evaluate()).isNotEmpty();
    check(height(t)).equals(before);
    await t.pumpWidget(const SizedBox());
    f.transcripts.dispose();
  });

  testWidgets("opened, it is as tall as its text up to eight lines", (t) async {
    final FakeSpeech f = await FakeSpeech.create();
    await t.pumpWidget(_app(f));
    await t.pump();
    await t.pump();
    f.runs.single.say(List.filled(20, "word").join(" "));
    await t.pump(const Duration(milliseconds: 200));
    _link.toggle();
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    final Finder list = find.byType(ListView);
    final Finder lines = find.descendant(of: list, matching: find.byType(Text));
    check(t.getSize(list).height)
        .equals(lines.evaluate().length * t.getSize(lines.first).height);
    f.runs.single.finish(_long);
    await t.pumpAndSettle();
    check(t.getSize(list).height).equals(8 * t.getSize(lines.first).height);
    _link.toggle();
    await t.pumpAndSettle();
    check(t.getSize(list).height).equals(2 * t.getSize(lines.first).height);
    await t.pumpWidget(const SizedBox());
    f.transcripts.dispose();
  });

  testWidgets("the line being said sits on top, and a tap seeks to a word", (
    t,
  ) async {
    final FakeSpeech f = await FakeSpeech.create();
    final seeks = <int>[];
    await t.pumpWidget(_app(f, onSeek: seeks.add));
    await t.pump();
    await t.pump();
    f.runs.single.finish(_long);
    await t.pump(const Duration(milliseconds: 200));
    await t.pumpWidget(
      _app(f, position: 30000, playing: true, onSeek: seeks.add),
    );
    await t.pumpAndSettle();
    // Word 60 starts at 30 s.
    final Finder line = find.textContaining("word60");
    final Offset list = t.getTopLeft(find.byType(ListView));
    check(t.getTopLeft(line).dy).equals(list.dy);
    await t.tapAt(t.getTopLeft(line) + const Offset(2, 4));
    final String shown = t.widget<Text>(line).data!;
    final int first = int.parse(shown.split(" ").first.substring(4));
    check(seeks).deepEquals([first * 500]);
    await t.pumpWidget(const SizedBox());
    f.transcripts.dispose();
  });

  testWidgets("opened, it follows until scrolled by hand, then on request", (
    t,
  ) async {
    final FakeSpeech f = await FakeSpeech.create();
    await t.pumpWidget(_app(f, position: 1, playing: true));
    await t.pump();
    await t.pump();
    f.runs.single.finish(_long);
    await t.pump(const Duration(milliseconds: 200));
    _link.toggle();
    await t.pumpAndSettle();
    await t.pumpWidget(_app(f, position: 30000, playing: true));
    await t.pumpAndSettle();
    check(find.textContaining("word60").evaluate()).isNotEmpty();
    await t.drag(find.byType(ListView), const Offset(0, 900));
    await t.pumpAndSettle();
    check(find.textContaining("word60").evaluate()).isEmpty();
    await t.pumpWidget(_app(f, position: 32000, playing: true));
    await t.pumpAndSettle();
    check(find.textContaining("word64").evaluate()).isEmpty();
    await t.tap(find.text("Follow along"));
    await t.pumpAndSettle();
    check(find.textContaining("word64").evaluate()).isNotEmpty();
    check(find.text("Follow along").evaluate()).isEmpty();
    await t.pumpWidget(const SizedBox());
    f.transcripts.dispose();
  });

  testWidgets("no speech, failure and a missing model each say so", (t) async {
    FakeSpeech f = await FakeSpeech.create();
    await t.pumpWidget(_app(f));
    await t.pump();
    await t.pump();
    f.runs.single.finish();
    await t.pump(const Duration(milliseconds: 200));
    check(find.text("No speech found").evaluate()).isNotEmpty();
    await t.pumpWidget(const SizedBox());
    f.transcripts.dispose();

    f = await FakeSpeech.create();
    await t.pumpWidget(_app(f));
    await t.pump();
    await t.pump();
    f.runs.single.fail();
    await t.pump();
    await t.pump();
    await t.tap(find.text("Couldn’t transcribe. Try again"));
    await t.pump();
    await t.pump();
    check(f.runs.length).equals(2);
    await t.pumpWidget(const SizedBox());
    f.transcripts.dispose();

    f = await FakeSpeech.create(present: false);
    await t.pumpWidget(_app(f));
    await t.pump();
    check(find.text("Speech model not downloaded").evaluate()).isNotEmpty();
    await t.pumpWidget(const SizedBox());
    f.transcripts.dispose();
  });

  testWidgets("while off it is mentioned once, until dismissed", (t) async {
    final FakeSpeech f = await FakeSpeech.create(on: false);
    Widget note(String id) => VoiceText(
      id: id,
      load: someAudio,
      position: _position,
      link: AudioTextLink(),
      playing: false,
      onSeek: (_) {},
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [transcriptsProvider.overrideWithValue(f.transcripts)],
        child: MaterialApp(
          home: Scaffold(body: Column(children: [note("a"), note("b")])),
        ),
      ),
    );
    check(find.text("Read voice notes as text").evaluate().length).equals(1);
    await t.tap(find.byTooltip("Don’t show this again"));
    await t.pump();
    check(find.text("Read voice notes as text").evaluate()).isEmpty();
    check(f.calls).isEmpty();
    await t.pumpWidget(const SizedBox());
    f.transcripts.dispose();
  });

  testWidgets("settings show the size, progress, timing and removal", (
    t,
  ) async {
    final FakeSpeech f = await FakeSpeech.create(on: false, present: false);
    await t.pumpWidget(
      ProviderScope(
        overrides: [transcriptsProvider.overrideWithValue(f.transcripts)],
        child: const MaterialApp(home: VoiceNoteSettings()),
      ),
    );
    check(find.textContaining("71 MB").evaluate()).isNotEmpty();
    await t.tap(find.byType(Switch));
    await t.pump();
    f.fetch.add(20000000);
    await t.pump();
    await t.pump();
    check(find.text("Downloading 20 MB of 71 MB").evaluate()).isNotEmpty();
    await t.tap(find.text("Cancel"));
    await t.pump();
    check(find.text("Download speech model").evaluate()).isNotEmpty();
    await t.pumpWidget(const SizedBox());
    f.transcripts.dispose();
  });

  testWidgets("lines are the same however the words arrive", (t) async {
    const style = TextStyle(fontSize: 14);
    final List<Word> words = said(
      List.generate(900, (i) => "w${i * i}").join(" "),
    );
    final once = LineBreaker(style, TextScaler.noScaling, 230)..update(words);
    final bits = LineBreaker(style, TextScaler.noScaling, 230);
    final grown = <Word>[];
    for (var i = 0; i < words.length; i += 7) {
      grown.addAll(words.skip(i).take(7));
      bits.update(grown);
    }
    check(bits.lines).deepEquals(once.lines);
    check(once.lines.first.from).equals(0);
    check(once.lines.last.to).equals(words.length);
    for (var i = 1; i < once.lines.length; i++) {
      check(once.lines[i].from).equals(once.lines[i - 1].to);
    }
    check(once.lineOf(once.lines[5].from)).equals(5);
  });
}
