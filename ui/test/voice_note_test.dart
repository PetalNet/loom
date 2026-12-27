import "dart:async";
import "dart:io";

import "package:checks/checks.dart";
import "package:flutter/rendering.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/theme.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/media/presentation/audio_player.dart";
import "package:loom_ui_shell/src/features/media/presentation/waveform.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/transcripts/application/transcripts.dart";
import "package:material_ui/material_ui.dart";

import "player_fake.dart";
import "transcripts_fake.dart";

final String _long = List.generate(120, (i) => "word$i").join(" ");

Widget _tile({
  bool still = false,
  double scale = 1,
  double width = 300,
  String? waveform = "13579bdfdb97531",
  FakeSpeech? speech,
}) => ProviderScope(
  overrides: [
    ...previewOverrides(Quiet()),
    transcriptsProvider.overrideWithValue(speech?.transcripts),
  ],
  child: MaterialApp(
    theme: theme(night: true),
    home: MediaQuery(
      data: MediaQueryData(
        size: const Size(800, 600),
        disableAnimations: still,
        textScaler: TextScaler.linear(scale),
      ),
      child: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: MediaView(
              audio: true,
              media: MediaInfo(
                source: "note",
                filename: "note.ogg",
                mimetype: "audio/ogg",
                durationMs: BigInt.from(60000),
                waveform: waveform,
              ),
            ),
          ),
        ),
      ),
    ),
  ),
);

Future<void> _press(WidgetTester t, String label) async {
  // The bytes go through a real file.
  await t.runAsync(() async {
    await t.tap(find.byTooltip(label));
    await Future<void>.delayed(const Duration(milliseconds: 100));
  });
  await t.pump();
  await t.pump();
}

/// Lets the player, which polls in real time, notice where it is.
Future<void> _report(WidgetTester t) async {
  await t.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 250)),
  );
  await t.pump();
}

/// The player's files go to [getSystemTempDirectory], the test's own.
final class _Temp extends IOOverrides {
  final Directory _folder = Directory.systemTemp.createTempSync("loom-voice");

  @override
  Directory getSystemTempDirectory() => _folder;
}

const _note = "The voice note";

/// Turns the message saying [_note] into one.
class Quiet extends MockLoom {
  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) => someAudio();

  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) => super
      .timeline(roomId: roomId)
      .map(
        (all) => [
          for (final e in all)
            if (e.body == _note)
              TimelineEntry(
                id: e.id,
                sender: e.sender,
                body: "",
                ts: e.ts,
                delivery: e.delivery,
                readReceipts: e.readReceipts,
                reactionStates: e.reactionStates,
                reactionBridge: e.reactionBridge,
                tapbacks: e.tapbacks,
                isOwn: e.isOwn,
                kind: "audio",
                edited: false,
                readBy: e.readBy,
                reactions: e.reactions,
                myReactions: e.myReactions,
                sendState: e.sendState,
                media: MediaInfo(
                  source: "note",
                  filename: "note.ogg",
                  mimetype: "audio/ogg",
                  durationMs: BigInt.from(60000),
                ),
              )
            else
              e,
        ],
      );
}

void main() {
  setUp(() {
    final temp = _Temp();
    IOOverrides.global = temp;
    addTearDown(() {
      IOOverrides.global = null;
      temp.getSystemTempDirectory().deleteSync(recursive: true);
    });
  });
  test("bars fit any width and keep the loudest", () {
    check(barsFromHex("0f")).isNotNull().deepEquals([0, 1]);
    check(barsFromHex("")).isNull();
    check(barsFromLevels(Uint8List(5))).isNull();
    final List<double> many = List.filled(100, .1)..[50] = 1;
    check(fitBars(many, 20)).length.equals(20);
    check(fitBars(many, 20)[10]).equals(1);
    check(fitBars([0, 1], 3)).deepEquals([0, .5, 1]);
    check(fitBars([.5], 2)).deepEquals([.5, .5]);
  });

  testWidgets("plays, drags and pauses at the same size", (t) async {
    final player = FakePlayer();
    await t.pumpWidget(_tile());
    final Size size = t.getSize(find.byType(AudioPlayerTile));
    await _press(t, "Play audio");
    check(player.calls).contains("play");
    player.at = const Duration(seconds: 20);
    await _report(t);
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 50));
      check(t.getSize(find.byType(AudioPlayerTile))).equals(size);
    }
    check(find.text("0:20").evaluate()).isNotEmpty();
    final Rect wave = t.getRect(find.byType(WaveformSlider));
    await t.dragFrom(
      wave.centerLeft + const Offset(4, 0),
      Offset(wave.width / 2, 0),
    );
    await t.pump();
    // One seek for the whole drag.
    final Iterable<String> seeks = player.calls.where(
      (c) => c.startsWith("seek"),
    );
    check(seeks.length).equals(1);
    check(int.parse(seeks.single.split(" ").last)).isCloseTo(31500, 4000);
    await _press(t, "Pause audio");
    await t.pumpAndSettle();
    check(t.binding.hasScheduledFrame).isFalse();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets("a plain bar until the note has been heard", (t) async {
    final FakeSpeech f = await FakeSpeech.create();
    await t.pumpWidget(_tile(speech: f, waveform: null));
    await t.pump();
    await t.pump();
    List<double>? bars() =>
        t.widget<WaveformSlider>(find.byType(WaveformSlider)).bars;
    f.runs.single.say(
      "one",
      levels: (from: 0, values: Uint8List.fromList([10, 20])),
    );
    await t.pump(const Duration(milliseconds: 200));
    check(bars()).isNull();
    f.runs.single.finish("two");
    await t.pumpAndSettle();
    check(bars()).isNotNull().deepEquals([.5, 1]);
    await t.pumpWidget(const SizedBox());
    f.transcripts.dispose();
  });

  testWidgets("a place picked first is where playing starts", (t) async {
    final player = FakePlayer();
    await t.pumpWidget(_tile());
    await t.tapAt(t.getCenter(find.byType(WaveformSlider)));
    await t.pumpAndSettle();
    check(find.text("0:30").evaluate()).isNotEmpty();
    check(player.calls).isEmpty();
    await _press(t, "Play audio");
    // The last test's player may still be closing.
    check(player.calls.where((c) => c != "dispose" && c != "pause"))
        .deepEquals(["seek 30000", "play"]);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets("works by screen reader and by key", (t) async {
    final SemanticsHandle handle = t.ensureSemantics();
    FakePlayer();
    await t.pumpWidget(_tile());
    final SemanticsNode node = t.getSemantics(find.byType(Slider));
    final SemanticsData data = node.getSemanticsData();
    check(data.label).equals("Audio position");
    check(data.value).equals("0:00");
    check(data.hasAction(SemanticsAction.increase)).isTrue();
    check(node.rect.height).isGreaterOrEqual(48);
    t.binding.performSemanticsAction(
      SemanticsActionEvent(
        type: SemanticsAction.increase,
        nodeId: node.id,
        viewId: t.view.viewId,
      ),
    );
    await t.pump();
    check(t.getSemantics(find.byType(Slider)).getSemanticsData().value)
        .not((v) => v.equals("0:00"));
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    final double before = t.widget<Slider>(find.byType(Slider)).value;
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pump();
    check(t.widget<Slider>(find.byType(Slider)).value).isGreaterThan(before);
    handle.dispose();
  });

  testWidgets("with animations off nothing ticks while it plays", (t) async {
    FakePlayer();
    await t.pumpWidget(_tile(still: true));
    await _press(t, "Play audio");
    // Only the ripple under the finger.
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(milliseconds: 1));
    check(find.byTooltip("Pause audio").evaluate()).isNotEmpty();
    check(t.binding.hasScheduledFrame).isFalse();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets("nothing spills over with large text in a narrow bubble", (
    t,
  ) async {
    for (final scale in [1.0, 2.0, 3.0]) {
      final FakeSpeech f = await FakeSpeech.create();
      await t.pumpWidget(_tile(scale: scale, width: 190, speech: f));
      await t.pump();
      await t.pump();
      check(t.takeException()).isNull();
      f.runs.single.finish(_long);
      await t.pumpAndSettle();
      await t.tap(find.byTooltip("Show full transcript"));
      await t.pumpAndSettle();
      check(find.byTooltip("Show less").evaluate()).isNotEmpty();
      check(t.takeException()).isNull();
      await t.pumpWidget(const SizedBox());
      f.transcripts.dispose();
    }
  });

  group("in a chat", () {
    late Quiet session;
    late FakeSpeech speech;
    const words = "Read me while the note above fills in";

    /// A chat with a voice note some way up, and [words] just above it.
    Future<ScrollController> open(WidgetTester t) async {
      await t.binding.setSurfaceSize(const Size(440, 700));
      addTearDown(() => t.binding.setSurfaceSize(null));
      session = Quiet();
      speech = await FakeSpeech.create(prefs: {"transcripts.auto": false});
      final Contact person = session.book.contacts.firstWhere(
        (p) => p.id == "ines",
      );
      final String room = person.routes.first.roomId;
      await session.sendText(roomId: room, body: words);
      await session.sendText(roomId: room, body: _note);
      for (var i = 0; i < 25; i++) {
        await session.sendText(roomId: room, body: "Newer message $i");
      }
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            ...previewOverrides(session),
            transcriptsProvider.overrideWithValue(speech.transcripts),
          ],
          child: MaterialApp(
            home: Conversation(person: person, initialRoom: room),
          ),
        ),
      );
      await t.pumpAndSettle();
      final Finder list = find.byWidgetPredicate(
        (w) => w is ScrollView && w.reverse,
      );
      final ScrollController scroll = t.widget<ScrollView>(list).controller!;
      while (find.text("Show text").evaluate().isEmpty) {
        scroll.jumpTo(scroll.position.pixels + 100);
        await t.pumpAndSettle();
      }
      scroll.jumpTo(scroll.position.pixels + 250);
      await t.pumpAndSettle();
      return scroll;
    }

    testWidgets("text filling in never moves what you are reading", (t) async {
      final ScrollController scroll = await open(t);
      final Finder anchor = find.text(words, findRichText: true).first;
      final Finder play = find.byTooltip("Play audio");
      final double top = t.getTopLeft(anchor).dy;
      final double button = t.getTopLeft(play).dy;
      final double note = t.getSize(find.byType(AudioPlayerTile)).height;
      Future<void> still(int frames) async {
        for (var i = 0; i < frames; i++) {
          await t.pump(const Duration(milliseconds: 16));
          check((t.getTopLeft(anchor).dy - top).abs()).isLessThan(.01);
          check((t.getTopLeft(play).dy - button).abs()).isLessThan(.01);
        }
      }

      await t.tap(find.text("Show text"));
      await still(5);
      speech.runs.single.say(_long.substring(0, 300));
      await still(40);
      await t.tap(find.byTooltip("Show full transcript"));
      await still(40);
      speech.runs.single.finish(_long);
      await still(40);
      check(t.getSize(find.byType(AudioPlayerTile)).height)
          .isGreaterThan(note + 100);
      await t.tap(find.byTooltip("Show less"));
      await still(40);
      check(scroll.position.pixels).isGreaterThan(0);
      await t.pumpWidget(const SizedBox());
      speech.transcripts.dispose();
    });

    testWidgets("a finger on the chat keeps hold of it", (t) async {
      await open(t);
      final Finder anchor = find.text(words, findRichText: true).first;
      await t.tap(find.text("Show text"));
      await t.pump();
      await t.pump();
      final TestGesture drag = await t.startGesture(t.getCenter(anchor));
      // The first move only makes it a drag.
      await drag.moveBy(const Offset(0, -30));
      await drag.moveBy(const Offset(0, -10));
      await t.pump();
      final double held = t.getTopLeft(anchor).dy;
      speech.runs.single.finish(_long);
      for (var i = 0; i < 30; i++) {
        await t.pump(const Duration(milliseconds: 16));
        check((t.getTopLeft(anchor).dy - held).abs()).isLessThan(.01);
      }
      await drag.moveBy(const Offset(0, -20));
      await t.pump();
      check((t.getTopLeft(anchor).dy - held + 20).abs()).isLessThan(.01);
      await drag.up();
      await t.pumpAndSettle();
      await t.pumpWidget(const SizedBox());
      speech.transcripts.dispose();
    });

    testWidgets("the long-press menu saves the audio", (t) async {
      // Tall enough for the menu to show Save audio outside More.
      t.view.physicalSize = const Size(800, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await open(t);
      await t.longPress(find.text("Show text"));
      await t.pumpAndSettle();
      check(find.text("Save audio").evaluate()).isNotEmpty();
      await t.tapAt(const Offset(5, 5));
      await t.pumpAndSettle();
      await t.longPress(find.text(words, findRichText: true).first);
      await t.pumpAndSettle();
      check(find.text("Save audio").evaluate()).isEmpty();
      await t.pumpWidget(const SizedBox());
      speech.transcripts.dispose();
    });
  });
}
