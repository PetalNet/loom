import "dart:async";
import "dart:convert";
import "dart:io";
import "dart:typed_data";

import "package:checks/checks.dart";
import "package:crypto/crypto.dart";
import "package:flutter/widgets.dart" show AppLifecycleState;
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/transcripts/application/transcripts.dart";
import "package:loom_ui_shell/src/features/transcripts/data/model_files.dart";
import "package:loom_ui_shell/src/features/transcripts/domain/speech.dart";
import "package:loom_ui_shell/src/features/transcripts/domain/transcript.dart";
import "package:shared_preferences/shared_preferences.dart";

import "transcripts_fake.dart";

Future<Uint8List> _audio() async => Uint8List(4);

void main() {
  final TestWidgetsFlutterBinding binding =
      TestWidgetsFlutterBinding.ensureInitialized();

  test("word pieces join into words that never change", () {
    final b = WordBuilder();
    final List<Word> first = b.add([
      (piece: " Hel", at: 100),
      (piece: "lo", at: 200),
    ]);
    check(first).isEmpty();
    final List<Word> next = b.add([
      (piece: ",", at: 300),
      (piece: " you", at: 900),
    ]);
    check(next).deepEquals([(text: "Hello,", start: 100, end: 700)]);
    check(b.flush()).deepEquals([(text: "you", start: 900, end: 1300)]);
    check(b.flush()).isEmpty();
  });

  test("the word at a time is the last one that started", () {
    final List<Word> w = said("one two three");
    check(wordAt(w, -1)).equals(-1);
    check(wordAt(w, 0)).equals(0);
    check(wordAt(w, 499)).equals(0);
    check(wordAt(w, 500)).equals(1);
    check(wordAt(w, 9999)).equals(2);
    check(wordAt(const [], 5)).equals(-1);
  });

  test("a saved transcript reads back, and a broken one is ignored", () {
    final SavedTranscript saved = decodeTranscript(
      encodeTranscript(said("hi there"), complete: false),
    )!;
    check(saved.words).deepEquals(said("hi there"));
    check(saved.complete).isFalse();
    check(saved.levels).isNull();
    final levels = Uint8List.fromList([0, 9, 255]);
    check(
      decodeTranscript(
        encodeTranscript(said("hi"), complete: true, levels: levels),
      )!.levels,
    ).isNotNull().deepEquals(levels);
    check(decodeTranscript("{")).isNull();
    check(decodeTranscript('{"v":9}')).isNull();
  });

  test("the meter gives one level for each tenth of a second", () {
    // A quarter of a second of silence, then as much at full volume.
    final meter = LevelMeter(3000)..add(Int16List(4000), 16000);
    final ({int from, Uint8List values}) quiet = meter.take()!;
    check(quiet.from).equals(30);
    check(quiet.values).deepEquals([0, 0]);
    meter.add(Int16List(4000)..fillRange(0, 4000, 32767), 16000);
    final ({int from, Uint8List values}) loud = meter.take(last: true)!;
    check(loud.from).equals(32);
    check(loud.values).length.equals(3);
    check(loud.values.last).equals(255);
    check(meter.take(last: true)).isNull();
  });

  testWidgets("levels come out once a note is done, resumed or not", (t) async {
    final FakeSpeech f = await FakeSpeech.create();
    final NoteTranscript note = f.transcripts.view("a", load: _audio);
    await t.pump();
    await t.pump();
    f.runs.single.say(
      "one",
      levels: (from: 0, values: Uint8List.fromList([1, 2, 3])),
    );
    await t.pump(const Duration(seconds: 3));
    check(note.levels).isNull();
    final FakeSpeech again = await FakeSpeech.create(saved: f.saved);
    final NoteTranscript resumed = again.transcripts.view("a", load: _audio);
    await t.pump();
    await t.pump();
    // It hears the end of what it had once more.
    again.runs.single.finish("two", (
      from: 2,
      values: Uint8List.fromList([4, 5]),
    ));
    await t.pump();
    await t.pump();
    check(resumed.levels).isNotNull().deepEquals([1, 2, 4, 5]);
    f.transcripts.dispose();
    again.transcripts.dispose();
  });

  testWidgets("a start nobody measured is not drawn as silence", (t) async {
    final FakeSpeech f = await FakeSpeech.create();
    final NoteTranscript note = f.transcripts.view("a", load: _audio);
    await t.pump();
    await t.pump();
    f.runs.single.finish("two", (from: 5, values: Uint8List.fromList([4, 5])));
    await t.pump();
    await t.pump();
    check(note.words).isNotEmpty();
    check(note.levels).isNull();
    f.transcripts.dispose();
  });

  testWidgets("off means no work at all, even with notes on screen", (t) async {
    final FakeSpeech f = await FakeSpeech.create(on: false);
    final Transcripts q = f.transcripts..view("a", load: _audio);
    await t.pump(const Duration(minutes: 5));
    check(f.calls).isEmpty();
    q.dispose();
  });

  testWidgets("one note at a time, and an asked one goes first", (t) async {
    final FakeSpeech f = await FakeSpeech.create();
    final Transcripts q = f.transcripts;
    final NoteTranscript a = q.view("a", load: _audio);
    final NoteTranscript b = q.view("b", load: _audio);
    final NoteTranscript c = q.view("c", load: _audio);
    await t.pump();
    await t.pump();
    check(f.runs.length).equals(1);
    check(a.phase).equals(NotePhase.running);
    f.runs[0].say("half");
    q.ask(c);
    await t.pump();
    await t.pump();
    // The first is put back with what it had, and c runs.
    check(f.runs[0].stopped).isTrue();
    check(a.phase).equals(NotePhase.queued);
    check(c.phase).equals(NotePhase.running);
    f.runs[1].finish("all of c");
    await t.pump();
    await t.pump();
    check(c.phase).equals(NotePhase.done);
    check(f.runs.length).equals(3);
    check(f.runs[2].from).equals(said("half").last.end);
    f.runs[2].finish();
    await t.pump();
    await t.pump();
    f.runs[3].finish("b");
    await t.pump();
    check(b.phase).equals(NotePhase.done);
    check(joinedText(a.words)).equals("half");
    q.dispose();
  });

  testWidgets("a killed app resumes from the last words saved", (t) async {
    final FakeSpeech f = await FakeSpeech.create();
    f.transcripts.view("a", load: _audio);
    await t.pump();
    await t.pump();
    f.runs.single.say("one two");
    await t.pump(const Duration(seconds: 3));
    // A new process with the same storage.
    final FakeSpeech again = await FakeSpeech.create(saved: f.saved);
    final NoteTranscript note = again.transcripts.view("a", load: _audio);
    await t.pump();
    await t.pump();
    check(joinedText(note.words)).equals("one two");
    check(again.runs.single.from).equals(said("one two").last.end);
    f.transcripts.dispose();
    again.transcripts.dispose();
  });

  testWidgets("a finished note is never worked out twice", (t) async {
    final FakeSpeech f = await FakeSpeech.create();
    final Transcripts q = f.transcripts;
    final NoteTranscript a = q.view("a", load: _audio);
    await t.pump();
    await t.pump();
    f.runs.single.finish("done");
    await t.pump();
    q.leave(a);
    final NoteTranscript again = q.view("a", load: _audio);
    await t.pump();
    await t.pump();
    check(again.phase).equals(NotePhase.done);
    check(joinedText(again.words)).equals("done");
    check(f.runs.length).equals(1);
    // Neither the id nor the words are in the storage key.
    check(f.saved.keys.single).equals("${sha256.convert(utf8.encode("a"))}");
    q.dispose();
  });

  testWidgets("notes that scrolled away are dropped from the queue", (t) async {
    final FakeSpeech f = await FakeSpeech.create();
    final Transcripts q = f.transcripts;
    final NoteTranscript a = q.view("a", load: _audio);
    final List<NoteTranscript> gone = [
      for (var i = 0; i < 50; i++) q.view("n$i", load: _audio),
    ];
    await t.pump();
    await t.pump();
    [...gone, a].forEach(q.leave);
    // The one that had started may finish, as nothing else wants the engine.
    check(f.runs.single.stopped).isFalse();
    f.runs.single.finish("a");
    await t.pump();
    await t.pump();
    check(f.runs.length).equals(1);
    q.dispose();
  });

  testWidgets("leaving the app stops the work; coming back resumes it", (
    t,
  ) async {
    final FakeSpeech f = await FakeSpeech.create();
    final Transcripts q = f.transcripts..view("a", load: _audio);
    await t.pump();
    await t.pump();
    f.runs[0].say("so far");
    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ].forEach(binding.handleAppLifecycleStateChanged);
    await t.pump();
    await t.pump();
    check(f.runs[0].stopped).isTrue();
    check(f.runs.length).equals(1);
    [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(binding.handleAppLifecycleStateChanged);
    await t.pump();
    await t.pump();
    check(f.runs[1].from).equals(said("so far").last.end);
    q.dispose();
  });

  testWidgets("a warm or low phone waits, unless someone asks", (t) async {
    final FakeSpeech f = await FakeSpeech.create();
    final Transcripts q = f.transcripts;
    f.state = (heat: 0, battery: 15, charging: false, saver: false);
    final NoteTranscript a = q.view("a", load: _audio);
    await t.pump();
    await t.pump();
    check(a.phase).equals(NotePhase.idle);
    check(f.runs).isEmpty();
    q.ask(a);
    await t.pump();
    await t.pump();
    check(f.runs.length).equals(1);
    // Severe heat stops even that.
    f.state = (heat: 3, battery: 90, charging: true, saver: false);
    await t.pump(const Duration(seconds: 11));
    await t.pump();
    check(f.runs[0].stopped).isTrue();
    f.state = (heat: 0, battery: 90, charging: true, saver: false);
    await t.pump(const Duration(minutes: 1));
    await t.pump();
    check(f.runs.length).equals(2);
    q.dispose();
  });

  testWidgets("unreadable audio fails once and can be retried", (t) async {
    final FakeSpeech f = await FakeSpeech.create();
    final Transcripts q = f.transcripts;
    final NoteTranscript a = q.view("a", load: _audio);
    await t.pump();
    await t.pump();
    f.runs[0].fail();
    await t.pump();
    await t.pump(const Duration(minutes: 2));
    check(a.phase).equals(NotePhase.failed);
    check(f.runs.length).equals(1);
    q.ask(a);
    await t.pump();
    await t.pump();
    check(f.runs.length).equals(2);
    q.dispose();
  });

  testWidgets("a note that keeps killing the app waits to be asked", (t) async {
    final FakeSpeech f = await FakeSpeech.create(
      prefs: {
        "transcripts.unfinished": "${sha256.convert(utf8.encode("a"))} 2",
      },
    );
    final Transcripts q = f.transcripts;
    final NoteTranscript a = q.view("a", load: _audio);
    await t.pump();
    await t.pump();
    check(a.phase).equals(NotePhase.idle);
    q.ask(a);
    await t.pump();
    await t.pump();
    check(a.phase).equals(NotePhase.running);
    q.dispose();
  });

  testWidgets("very long notes and manual mode wait to be asked", (t) async {
    final FakeSpeech f = await FakeSpeech.create();
    final Transcripts q = f.transcripts;
    final NoteTranscript long = q.view(
      "long",
      load: _audio,
      durationMs: 40 * 60000,
    );
    await t.pump();
    await t.pump();
    check(long.phase).equals(NotePhase.idle);
    q.setAuto(auto: false);
    final NoteTranscript short = q.view(
      "short",
      load: _audio,
      durationMs: 5000,
    );
    await t.pump();
    await t.pump();
    check(short.phase).equals(NotePhase.idle);
    check(f.runs).isEmpty();
    q.dispose();
  });

  testWidgets("the model leaves memory when nothing needs it", (t) async {
    final FakeSpeech f = await FakeSpeech.create();
    f.transcripts.view("a", load: _audio);
    await t.pump();
    await t.pump();
    f.runs.single.finish("a");
    await t.pump();
    check(f.calls).not((c) => c.contains("unload"));
    await t.pump(const Duration(seconds: 21));
    check(f.calls).contains("unload");
    f.transcripts.dispose();
  });

  testWidgets("turning on downloads once; cancel, retry and remove", (t) async {
    final FakeSpeech f = await FakeSpeech.create(on: false, present: false);
    final Transcripts q = f.transcripts;
    await q.turn(on: true);
    check(q.model).equals(ModelState.downloading);
    f.fetch.add(40);
    await t.pump();
    check(q.receivedBytes).equals(40);
    q.cancelDownload();
    check(q.model).equals(ModelState.absent);
    q.startDownload();
    f.fetch.addError(const HttpException("x"));
    await t.pump();
    check(q.model).equals(ModelState.failed);
    q.startDownload();
    unawaited(f.fetch.close());
    await t.pump();
    check(q.model).equals(ModelState.ready);
    f.saved["k"] = "v";
    await q.remove();
    check(q.on).isFalse();
    check(q.model).equals(ModelState.absent);
    check(f.saved).isEmpty();
    q.dispose();
  });

  testWidgets("signing out forgets everything", (t) async {
    final FakeSpeech f = await FakeSpeech.create();
    final Transcripts q = f.transcripts;
    final NoteTranscript a = q.view("a", load: _audio);
    await t.pump();
    await t.pump();
    f.runs.single.say("private words");
    final Future<void> cleared = q.clear();
    await t.pump();
    await cleared;
    check(a.words).isEmpty();
    check(f.saved).isEmpty();
    check((await SharedPreferences.getInstance()).getKeys())
        .not((k) => k.contains("transcripts.unfinished"));
    q.dispose();
  });

  group("the model download", () {
    // Flutter's test binding blocks real HTTP; the worker isolate doesn't
    // inherit that, and only this local server is used.
    late HttpServer server;
    late Directory dir;
    late List<String?> ranges;
    var broken = false;
    final body = Uint8List.fromList(
      List.generate(600000, (i) => (i * 7) % 251),
    );
    late SpeechModel model;

    setUp(() async {
      ranges = [];
      broken = false;
      dir = await Directory.systemTemp.createTemp("model");
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
        ..listen((r) async {
          final String? range = r.headers.value("range");
          ranges.add(range);
          final int from = range == null
              ? 0
              : int.parse(range.substring(6, range.length - 1));
          r.response.statusCode = range == null ? 200 : 206;
          final Uint8List data = body.sublist(from);
          r.response.add(broken ? Uint8List(data.length) : data);
          await r.response.close();
        });
      model = (
        id: "m",
        base: "http://127.0.0.1:${server.port}",
        files: [
          (name: "a", bytes: body.length, sha256: "${sha256.convert(body)}"),
        ],
      );
    });
    tearDown(() async {
      await server.close(force: true);
      await dir.delete(recursive: true);
    });

    test("carries on from what it has and checks the hash", () async {
      final files = DownloadedModel(model, () async => dir.path);
      check(await files.present()).isFalse();
      File("${dir.path}/a.part").writeAsBytesSync(body.sublist(0, 250000));
      final List<int> seen = await files.download().toList();
      check(ranges).deepEquals(["bytes=250000-"]);
      check(seen.last).equals(body.length);
      check(await files.present()).isTrue();
      check(File("${dir.path}/a").readAsBytesSync()).deepEquals(body);
      await files.remove();
      check(await files.present()).isFalse();
      dir.createSync();
    });

    test("never keeps a file whose hash is wrong", () async {
      broken = true;
      final files = DownloadedModel(model, () async => dir.path);
      await check(files.download().drain<void>()).throws<HttpException>();
      check(await files.present()).isFalse();
      check(dir.listSync()).isEmpty();
      broken = false;
      await files.download().drain<void>();
      check(await files.present()).isTrue();
    });
  });
}
