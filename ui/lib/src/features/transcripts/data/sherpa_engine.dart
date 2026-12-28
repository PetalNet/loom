import "dart:async";
import "dart:io" show ProcessInfo;
import "dart:isolate";

import "package:flutter/services.dart";

import "../domain/speech.dart";
import "../domain/transcript.dart";
import "pcm_source.dart";
import "sherpa_bindings.dart";

/// A resumed note is heard again from this long before its last word, so the
/// model has some context when new words start.
const _runUp = 3000;

typedef _Setup = ({
  SendPort port,
  String folder,
  String library,
  PcmSource Function() source,
  RootIsolateToken? token,
});

/// sherpa-onnx's streaming recognizer on an isolate of its own, one note at a
/// time. The model loads with the first note and leaves with [unload].
class SherpaEngine implements SpeechEngine {
  new({
    required this.folder,
    required this.library,
    required this.source,
    this.token,
  });
  final Future<String> Function() folder;
  final String library;
  final PcmSource Function() source;
  final RootIsolateToken? token;

  ({SendPort commands, ReceivePort events, Stream<Object?> stream})? _worker;
  Future<void> _tail = Future.value();
  int _job = 0;

  Future<({SendPort commands, ReceivePort events, Stream<Object?> stream})>
  _start() async {
    if (_worker case final worker?) return worker;
    final events = ReceivePort();
    final Stream<dynamic> stream = events.asBroadcastStream();
    final Future<dynamic> ready = stream.first;
    await Isolate.spawn(
      _work,
      (
        port: events.sendPort,
        folder: await folder(),
        library: library,
        source: source,
        token: token,
      ),
      onExit: events.sendPort,
      debugName: "voice transcripts",
    );
    final Object? commands = await ready;
    if (commands is! SendPort) {
      events.close();
      throw StateError("Speech engine did not start");
    }
    return _worker = (commands: commands, events: events, stream: stream);
  }

  @override
  Stream<SpeechPart> run(Uint8List audio, {int fromMs = 0}) {
    final int job = ++_job;
    final finished = Completer<void>();
    final Future<void> before = _tail;
    _tail = finished.future;
    StreamSubscription<Object?>? events;
    var cancelled = false;
    late final StreamController<SpeechPart> out;
    void finish() {
      unawaited(events?.cancel());
      if (!finished.isCompleted) finished.complete();
      if (!out.isClosed) unawaited(out.close());
    }

    out = StreamController<SpeechPart>(
      onListen: () async {
        await before;
        if (cancelled) return finish();
        try {
          final ({
            SendPort commands,
            ReceivePort events,
            Stream<Object?> stream,
          })
          worker = await _start();
          events = worker.stream.listen((event) {
            switch (event) {
              case (final int id, final SpeechPart part) when id == job:
                if (!cancelled) out.add(part);
              // The run is over: true went well, false could not be read.
              case (final int id, final bool ok) when id == job:
                if (!ok && !cancelled) {
                  out.addError(const FormatException("Cannot read this audio"));
                }
                finish();
              case null:
                _worker = null;
                if (!cancelled) out.addError(StateError("Speech engine quit"));
                finish();
            }
          });
          worker.commands.send((
            job,
            TransferableTypedData.fromList([audio]),
            fromMs,
          ));
          if (cancelled) worker.commands.send(job);
        } on Object catch (e, stack) {
          if (!cancelled) out.addError(e, stack);
          finish();
        }
      },
      onCancel: () {
        cancelled = true;
        // Wait for the worker to let go, so the next run starts clean.
        _worker?.commands.send(job);
      },
    );
    return out.stream;
  }

  @override
  Stream<String> listen(Stream<Uint8List> audio) {
    final int job = ++_job;
    // The microphone is heard from now, also while the model loads.
    final heard = StreamController<Uint8List>();
    final StreamSubscription<Uint8List> mic = audio.listen(
      heard.add,
      onError: heard.addError,
      onDone: heard.close,
    );
    final finished = Completer<void>();
    final Future<void> before = _tail;
    _tail = finished.future;
    StreamSubscription<Object?>? events;
    StreamSubscription<Uint8List>? feed;
    SendPort? commands;
    var cancelled = false;
    late final StreamController<String> out;
    void finish() {
      unawaited(events?.cancel());
      unawaited(mic.cancel());
      unawaited(feed?.cancel());
      if (!finished.isCompleted) finished.complete();
      if (!out.isClosed) unawaited(out.close());
    }

    void failed(Object e, [StackTrace? stack]) {
      if (!cancelled) out.addError(e, stack);
    }

    out = StreamController<String>(
      onListen: () async {
        await before;
        if (cancelled) return finish();
        try {
          final ({
            SendPort commands,
            ReceivePort events,
            Stream<Object?> stream,
          })
          worker = await _start();
          if (cancelled) return finish();
          final SendPort to = commands = worker.commands;
          events = worker.stream.listen((event) {
            switch (event) {
              case (final int id, final String text) when id == job:
                if (!cancelled) out.add(text);
              case (final int id, final bool ok) when id == job:
                if (!ok) failed(StateError("Could not listen"));
                finish();
              case null:
                _worker = null;
                failed(StateError("Speech engine quit"));
                finish();
            }
          });
          to.send(("listen", job));
          feed = heard.stream.listen(
            (bytes) => to.send((job, TransferableTypedData.fromList([bytes]))),
            // A broken microphone ends the run like a finished one.
            onError: failed,
            onDone: () => to.send(("end", job)),
          );
        } on Object catch (e, stack) {
          failed(e, stack);
          finish();
        }
      },
      onCancel: () {
        cancelled = true;
        unawaited(mic.cancel());
        commands?.send(job);
      },
    );
    return out.stream;
  }

  @override
  Future<void> unload() async {
    await _tail;
    final ({SendPort commands, ReceivePort events, Stream<Object?> stream})?
    worker = _worker;
    if (worker == null) return;
    _worker = null;
    final Future<Object?> gone = worker.stream.firstWhere((e) => e == null);
    worker.commands.send(null);
    await gone;
    worker.events.close();
  }
}

Future<void> _work(_Setup setup) async {
  if (setup.token case final token?) {
    BackgroundIsolateBinaryMessenger.ensureInitialized(token);
  }
  final commands = ReceivePort();
  final stopped = <int>{};
  // What the microphone heard for each live job, until it is worked through.
  final live = <int, StreamController<Uint8List>>{};
  // A note to read, or with no audio a microphone to follow.
  final jobs = StreamController<(int, TransferableTypedData?, int)>();
  commands.listen((command) {
    switch (command) {
      case final int job:
        stopped.add(job);
        unawaited(live[job]?.close());
      case ("listen", final int job):
        live[job] = StreamController<Uint8List>();
        jobs.add((job, null, 0));
      case ("end", final int job):
        unawaited(live[job]?.close());
      case (final int job, final TransferableTypedData bytes):
        final StreamController<Uint8List>? to = live[job];
        if (to != null && !to.isClosed) {
          to.add(bytes.materialize().asUint8List());
        }
      case (final int job, final TransferableTypedData audio, final int from):
        jobs.add((job, audio, from));
      case null:
        unawaited(jobs.close());
    }
  });
  setup.port.send(commands.sendPort);
  Recognizer? model;
  await for (final (job, audio, from) in jobs.stream) {
    var ok = true;
    try {
      final clock = Stopwatch()..start();
      model ??= Recognizer(setup.library, setup.folder);
      if (audio == null) {
        await _follow(
          model,
          live[job]!.stream,
          () => stopped.contains(job),
          (text) => setup.port.send((job, text)),
        );
      } else {
        await _transcribe(
          model,
          setup.source(),
          audio.materialize().asUint8List(),
          from,
          clock,
          () => stopped.contains(job),
          (part) => setup.port.send((job, part)),
        );
      }
    } on Object {
      // Not logged: a decoder's message could carry a file name.
      ok = false;
    }
    live.remove(job);
    stopped.remove(job);
    setup.port.send((job, ok));
  }
  model?.close();
  commands.close();
}

/// Live speech. Unlike a note's words, the one being said shows at once.
Future<void> _follow(
  Recognizer model,
  Stream<Uint8List> audio,
  bool Function() stopped,
  void Function(String) send,
) async {
  RecognizerStream? stream;
  final done = <String>[];
  final now = StringBuffer();
  var sent = "";
  String current() => "$now".replaceAll("▁", " ").trim();
  void tell() {
    final String text = [...done, current()].join(" ").trim();
    if (text != sent) send(sent = text);
  }

  void take(RecognizerStream s) {
    for (final (:piece, at: _) in s.take()) {
      now.write(piece);
    }
  }

  // Someone paused: this stretch is settled, and the model starts afresh.
  void end() {
    final s = stream;
    if (s == null) return;
    s.finish();
    take(s);
    tell();
    if (current().isNotEmpty) done.add(current());
    now.clear();
    s.close();
    stream = null;
  }

  try {
    await for (final Uint8List bytes in audio) {
      if (stopped()) return;
      // The bytes may start anywhere in the message, so copy to align them.
      final RecognizerStream s = (stream ??= model.open(dictationRate, 0))
        ..add(
          Uint8List.fromList(bytes).buffer.asInt16List(0, bytes.length ~/ 2),
        );
      take(s);
      tell();
      if (s.paused) end();
    }
    if (!stopped()) end();
  } finally {
    stream?.close();
  }
}

Future<void> _transcribe(
  Recognizer model,
  PcmSource source,
  Uint8List audio,
  int from,
  Stopwatch clock,
  bool Function() stopped,
  void Function(SpeechPart) send,
) async {
  final int load = clock.elapsedMilliseconds;
  final int begin = from > _runUp ? from - _runUp : 0;
  int? first;
  var memory = 0;
  // Where this rate's samples start, to add up without rounding each chunk.
  var base = begin;
  var heardMs = begin;
  await source.open(audio, begin);
  try {
    // Speech is cut only where someone pauses, which also keeps the model's
    // state small however long the note is.
    RecognizerStream? stream;
    var rate = 0;
    var heard = 0;
    var words = WordBuilder();
    final meter = LevelMeter(begin);
    void emit(List<Word> found, {SpeechTiming? timing}) {
      // Words from the run-up are already there.
      final List<Word> fresh = [
        for (final w in found)
          if (from == 0 || (w.start + w.end) ~/ 2 > from) w,
      ];
      if (fresh.isNotEmpty) first ??= clock.elapsedMilliseconds;
      if (fresh.isNotEmpty || timing != null) {
        send((words: fresh, levels: meter.take(), timing: timing));
      }
    }

    void end() {
      final s = stream;
      if (s == null) return;
      s.finish();
      emit(words.add(s.take()));
      emit(words.flush());
      s.close();
      stream = null;
    }

    try {
      while (!stopped()) {
        final PcmChunk? chunk = await source.read();
        if (chunk == null) break;
        if (chunk.rate != rate) {
          end();
          rate = chunk.rate;
          base = heardMs;
          heard = 0;
        }
        final RecognizerStream s = stream ??= () {
          words = WordBuilder();
          return model.open(rate, heardMs);
        }();
        heard += chunk.samples.length;
        heardMs = base + heard * 1000 ~/ rate;
        meter.add(chunk.samples, rate);
        s.add(chunk.samples);
        emit(words.add(s.take()));
        if (s.paused) end();
        final int now = ProcessInfo.currentRss;
        if (now > memory) memory = now;
      }
      if (stopped()) return;
      if (heardMs == begin) throw const FormatException("No audio");
      end();
      send((
        words: const [],
        levels: meter.take(last: true),
        timing: (
          audioMs: heardMs - begin,
          wallMs: clock.elapsedMilliseconds,
          loadMs: load,
          firstWordsMs: first,
          peakMemoryMb: memory ~/ (1024 * 1024),
        ),
      ));
    } finally {
      stream?.close();
    }
  } finally {
    await source.close();
  }
}
