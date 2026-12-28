import "dart:async";
import "dart:convert";
import "dart:math" as math;

import "package:crypto/crypto.dart";
import "package:flutter/foundation.dart";
import "package:flutter/widgets.dart" show AppLifecycleListener;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:shared_preferences/shared_preferences.dart";

import "../../../shared/storage.dart";
import "../data/speech_platform.dart";
import "../domain/speech.dart";
import "../domain/transcript.dart";

/// Null where the device can't do it: nothing about transcripts is shown.
final Provider<Transcripts?> transcriptsProvider = Provider<Transcripts?>((
  ref,
) {
  final SpeechPlatform? platform = speechPlatform();
  if (platform == null) return null;
  final transcripts = Transcripts(platform, ref.watch(deviceSettingsProvider));
  ref.onDispose(transcripts.dispose);
  return transcripts;
});

enum NotePhase {
  /// Looking for a saved transcript.
  loading,

  /// Nobody asked yet; a button starts it.
  idle,
  queued,
  running,
  done,
  failed,
}

/// One voice note's text, for as long as something shows it.
class NoteTranscript extends ChangeNotifier {
  new _(this.key, this._load, this.durationMs);

  /// A hash, so neither an address nor a decryption key is ever stored.
  final String key;
  final int? durationMs;
  Future<Uint8List> Function() _load;
  final List<Word> _words = [];
  Uint8List? _levels;
  NotePhase _phase = NotePhase.loading;
  int _viewers = 0;
  bool _asked = false;

  /// Only ever grows, so shown text never changes.
  List<Word> get words => _words;
  NotePhase get phase => _phase;

  /// How loud each tenth of a second is, once all of it has been heard.
  Uint8List? get levels => _phase == NotePhase.done ? _levels : null;

  void _hear(Levels heard) {
    // Resuming a note saved before levels were kept: the start is unknown,
    // and must not look like silence.
    if (_levels == null && heard.from > 0) return;
    final Uint8List before = _levels ?? Uint8List(0);
    final int end = heard.from + heard.values.length;
    // A resumed run hears a few seconds again.
    _levels = Uint8List(end > before.length ? end : before.length)
      ..setAll(0, before)
      ..setAll(heard.from, heard.values);
  }

  void _set(NotePhase phase) {
    _phase = phase;
    notifyListeners();
  }

  void _tell() => notifyListeners();
}

/// Turns the voice notes on screen into text, one at a time. Until someone
/// turns it on it reads one setting and does nothing else.
class Transcripts extends ChangeNotifier {
  new(this._platform, this._prefs)
    : _on = _prefs?.getBool(_onKey) ?? false,
      _auto = _prefs?.getBool(_autoKey) ?? true,
      _hint = !(_prefs?.getBool(_hintKey) ?? false) {
    _lifecycle = AppLifecycleListener(
      onHide: () {
        _hidden = true;
        _stop();
      },
      onShow: () {
        _hidden = false;
        _next();
      },
    );
    if (_on) unawaited(_checkModel());
    // The last run was asked to, and couldn't.
    if (leftover) clear().ignore();
  }

  static const _onKey = "transcripts.on";
  static const _autoKey = "transcripts.auto";
  static const _hintKey = "transcripts.hintDismissed";
  static const _riskKey = "transcripts.unfinished";
  static const _leftKey = "transcripts.leftover";

  /// Longer notes wait to be asked for.
  static const int _autoLimitMs = 15 * 60 * 1000;

  /// Finished notes kept in memory after they scroll away.
  static const _atHand = 30;

  final SpeechPlatform _platform;
  final SharedPreferences? _prefs;
  late final AppLifecycleListener _lifecycle;
  final _notes = <String, NoteTranscript>{};
  bool _on;
  bool _auto;
  bool _hint;
  bool _hidden = false;
  bool _disposed = false;
  ModelState _model = ModelState.absent;
  int _received = 0;
  SpeechTiming? _timing;
  StreamSubscription<int>? _download;

  NoteTranscript? _current;
  Completer<bool>? _cancel;
  Timer? _later;
  Timer? _unload;

  bool get on => _on;
  bool get auto => _auto;
  ModelState get model => _model;
  int get modelBytes => _platform.model.totalBytes;
  int get receivedBytes => _received;

  /// The last finished run, to compare phones by.
  SpeechTiming? get timing => _timing;

  /// Whether voice notes may still mention that this exists.
  bool get hint => !_on && _hint;

  void dismissHint() {
    _hint = false;
    unawaited(_prefs?.setBool(_hintKey, true));
    notifyListeners();
  }

  /// Turning it on fetches the model if it isn't here yet. Turning it off
  /// stops all work and frees the memory, but keeps the files.
  Future<void> turn({required bool on}) async {
    _on = on;
    notifyListeners();
    await _prefs?.setBool(_onKey, on);
    if (on) {
      await _checkModel();
      if (_on && _model == ModelState.absent) startDownload();
    } else {
      cancelDownload();
      _stop();
      _later?.cancel();
      await _platform.engine.unload();
    }
  }

  void setAuto({required bool auto}) {
    _auto = auto;
    unawaited(_prefs?.setBool(_autoKey, auto));
    if (!auto && _current?._asked == false) _stop();
    for (final NoteTranscript note in _notes.values) {
      if (note._phase == NotePhase.idle || note._phase == NotePhase.queued) {
        note._set(_waiting(note));
      }
    }
    notifyListeners();
    _next();
  }

  Future<void> _checkModel() async {
    final bool ready = await _platform.model.present();
    if (_disposed || _model == ModelState.downloading) return;
    _model = ready ? ModelState.ready : ModelState.absent;
    notifyListeners();
    if (ready) _begin();
  }

  /// Whether the model is on this device, so dictation can start. It needs
  /// no switch of its own: asking for it is enough.
  Future<bool> checkModel() async {
    await _checkModel();
    return _model == ModelState.ready;
  }

  /// Live speech into text, ahead of any voice note. See
  /// [SpeechEngine.listen].
  Stream<String> dictate(Stream<Uint8List> audio) {
    _dictating++;
    _unload?.cancel();
    _unload = null;
    _stop();
    late final StreamController<String> out;
    StreamSubscription<String>? words;
    var over = false;
    void end() {
      if (over) return;
      over = true;
      _dictating--;
      if (_disposed) return;
      // Without voice notes to read, nothing else would free the model.
      if (!_ready) _restSoon();
      _next();
    }

    out = StreamController<String>(
      onCancel: () async {
        end();
        await words?.cancel();
      },
    );
    words = _platform.engine
        .listen(audio)
        .listen(
          out.add,
          onError: out.addError,
          onDone: () {
            end();
            unawaited(out.close());
          },
        );
    return out.stream;
  }

  int _dictating = 0;

  void _restSoon() {
    // A few seconds of peace gives the model's memory back.
    _unload ??= Timer(const Duration(seconds: 20), () {
      _unload = null;
      if (_current == null && _dictating == 0) {
        unawaited(_platform.engine.unload());
      }
    });
  }

  void startDownload() {
    if (_model == ModelState.downloading || _model == ModelState.ready) return;
    _model = ModelState.downloading;
    _received = 0;
    notifyListeners();
    _download = _platform.model.download().listen(
      (bytes) {
        _received = bytes;
        notifyListeners();
      },
      onError: (Object _) => _downloaded(ModelState.failed),
      onDone: () => _downloaded(ModelState.ready),
      cancelOnError: true,
    );
  }

  void _downloaded(ModelState state) {
    _download = null;
    if (_disposed) return;
    _model = state;
    notifyListeners();
    if (state == ModelState.ready) _begin();
  }

  /// What has arrived stays, so the next try carries on from there.
  void cancelDownload() {
    if (_model != ModelState.downloading) return;
    unawaited(_download?.cancel());
    _download = null;
    _model = ModelState.absent;
    notifyListeners();
  }

  /// Deletes the model and every saved transcript, and turns this off.
  Future<void> remove() async {
    await turn(on: false);
    _model = ModelState.absent;
    await _platform.model.remove();
    await clear();
    notifyListeners();
  }

  /// Whether there is any transcript on this device to forget, also while
  /// this is off. It says so if it can't tell.
  Future<bool> any() async {
    if (_current != null) return true;
    try {
      return await _platform.store.any();
    } on Object {
      return true;
    }
  }

  /// Whether [clear] was asked for and has yet to work. The next start tries
  /// it again.
  bool get leftover => _prefs?.getBool(_leftKey) ?? false;

  /// Forgets every transcript, as on sign-out.
  Future<void> clear() async {
    await _prefs?.setBool(_leftKey, true);
    _stop();
    await _idle;
    for (final NoteTranscript note in _notes.values) {
      note
        .._words.clear()
        .._levels = null
        .._asked = false
        .._set(NotePhase.idle);
    }
    await _prefs?.remove(_riskKey);
    await _platform.store.clear();
    await _prefs?.remove(_leftKey);
  }

  /// Call [leave] when the note goes off screen.
  NoteTranscript view(
    String id, {
    required Future<Uint8List> Function() load,
    int? durationMs,
  }) {
    final key = "${sha256.convert(utf8.encode(id))}";
    final NoteTranscript note = (_notes[key] ??= NoteTranscript._(
      key,
      load,
      durationMs,
    )).._load = load;
    if (note._viewers++ == 0 && _ready && note._phase != NotePhase.done) {
      unawaited(_restore(note));
    }
    return note;
  }

  void leave(NoteTranscript note) {
    if (--note._viewers > 0) return;
    note._asked = false;
    // Work already started finishes unless another note wants the engine.
    if (note != _current) _put(note);
  }

  /// Puts away a note nothing shows. Finished ones stay at hand, so scrolling
  /// back shows their text from the first frame.
  void _put(NoteTranscript note) {
    _notes.remove(note.key);
    if (note._phase != NotePhase.done) return;
    _notes[note.key] = note;
    final List<String> spare = [
      for (final other in _notes.values)
        if (other._viewers == 0 && other._phase == NotePhase.done) other.key,
    ];
    spare.take(math.max(0, spare.length - _atHand)).forEach(_notes.remove);
  }

  /// Someone wants this one now: it goes ahead of the others.
  void ask(NoteTranscript note) {
    if (note._phase == NotePhase.done || note == _current) return;
    note._asked = true;
    if (_risk == (note.key, 2)) unawaited(_prefs?.remove(_riskKey));
    if (note._phase != NotePhase.loading) note._set(NotePhase.queued);
    if (_current != null && !_current!._asked) _stop();
    _next();
  }

  bool get _ready => _on && _model == ModelState.ready;

  void _begin() {
    for (final NoteTranscript note in _notes.values) {
      if (note._phase != NotePhase.done) unawaited(_restore(note));
    }
  }

  Future<void> _restore(NoteTranscript note) async {
    if (note._phase == NotePhase.running) return;
    SavedTranscript? saved;
    try {
      final String? json = await _platform.store.load(note.key);
      if (json != null) saved = decodeTranscript(json);
    } on Object {
      // Worked out again instead.
    }
    if (_disposed || note._phase == NotePhase.running) return;
    if (saved != null) {
      note._words
        ..clear()
        ..addAll(saved.words);
      note._levels = saved.levels;
    }
    note._set(
      saved != null && saved.complete ? NotePhase.done : _waiting(note),
    );
    _next();
  }

  NotePhase _waiting(NoteTranscript note) =>
      note._asked ||
          _auto &&
              (note.durationMs ?? 0) <= _autoLimitMs &&
              _risk != (note.key, 2)
      ? NotePhase.queued
      : NotePhase.idle;

  /// The note being worked on and how many times that was cut short without
  /// a word, so audio that crashes the decoder is not tried forever.
  (String, int)? get _risk {
    final List<String>? parts = _prefs?.getString(_riskKey)?.split(" ");
    return parts == null ? null : (parts.first, int.parse(parts.last));
  }

  NoteTranscript? _pick() {
    NoteTranscript? first;
    for (final NoteTranscript note in _notes.values) {
      if (note._phase != NotePhase.queued || note._viewers == 0) continue;
      if (note._asked) return note;
      first ??= note;
    }
    return first;
  }

  Future<void> _idle = Future.value();
  bool _choosing = false;

  void _next() {
    if (_disposed || !_ready || _hidden || _choosing || _dictating > 0) return;
    if (_current case final current?) {
      if (current._viewers == 0 && _pick() != null) _stop();
      return;
    }
    if (_pick() == null) {
      _restSoon();
      return;
    }
    _choosing = true;
    unawaited(_start());
  }

  Future<bool> _allowed(NoteTranscript note) async {
    try {
      final DeviceState device = await _platform.device();
      return note._asked ? device.cool : device.spare;
    } on Object {
      return note._asked;
    }
  }

  Future<void> _start() async {
    final NoteTranscript note = _pick()!;
    final bool allowed = await _allowed(note);
    _choosing = false;
    if (_disposed || !_ready || _hidden || _dictating > 0) return;
    // It may have scrolled away, or another may have been asked for.
    if (_pick() != note) return _next();
    if (!allowed) {
      // Offer the button meanwhile, and look again soon.
      for (final NoteTranscript other in _notes.values) {
        if (other._phase == NotePhase.queued && !other._asked) {
          other._set(NotePhase.idle);
        }
      }
      _later?.cancel();
      _later = Timer(const Duration(minutes: 1), () {
        for (final NoteTranscript other in _notes.values) {
          if (other._phase == NotePhase.idle) other._set(_waiting(other));
        }
        _next();
      });
      return;
    }
    _unload?.cancel();
    _unload = null;
    _current = note;
    final done = Completer<void>();
    _idle = done.future;
    try {
      await _run(note);
    } finally {
      _current = null;
      _cancel = null;
      if (note._viewers == 0) _put(note);
      done.complete();
      _next();
    }
  }

  void _stop() {
    if (_cancel case final cancel? when !cancel.isCompleted) {
      cancel.complete(false);
    }
  }

  Future<void> _run(NoteTranscript note) async {
    // Completes true at the end of the note, false when told to stop.
    final Completer<bool> over = _cancel = Completer<bool>();
    note._set(NotePhase.running);
    final (String, int)? before = _risk;
    final int tries = before != null && before.$1 == note.key
        ? before.$2 + 1
        : 1;
    await _prefs?.setString(_riskKey, "${note.key} $tries");
    StreamSubscription<SpeechPart>? parts;
    Timer? tell;
    final checks = Timer.periodic(const Duration(seconds: 10), (_) async {
      if (!await _allowed(note)) _stop();
    });
    int saved = note._words.length;
    final saves = Timer.periodic(const Duration(seconds: 2), (_) {
      if (note._words.length == saved) return;
      saved = note._words.length;
      unawaited(_save(note, complete: false));
      unawaited(_prefs?.setString(_riskKey, "${note.key} 0"));
    });
    var failed = false;
    var finished = false;
    try {
      final Object audio = await Future.any([note._load(), over.future]);
      if (audio is Uint8List && !over.isCompleted) {
        parts = _platform.engine
            .run(audio, fromMs: note._words.lastOrNull?.end ?? 0)
            .listen(
              (part) {
                if (part.timing case final timing?) {
                  _timing = timing;
                  notifyListeners();
                }
                if (part.levels case final heard?) note._hear(heard);
                if (part.words.isEmpty) return;
                note._words.addAll(part.words);
                // Several times a second is as fast as anyone reads.
                tell ??= Timer(const Duration(milliseconds: 150), () {
                  tell = null;
                  note._tell();
                });
              },
              onError: (Object e, StackTrace s) {
                if (!over.isCompleted) over.completeError(e, s);
              },
              onDone: () {
                if (!over.isCompleted) over.complete(true);
              },
            );
        finished = await over.future;
      }
    } on Object {
      // Not logged: the message could name the file.
      failed = true;
    } finally {
      checks.cancel();
      saves.cancel();
      tell?.cancel();
      // The engine itself finishes one run before it starts the next.
      unawaited(parts?.cancel());
    }
    await _prefs?.remove(_riskKey);
    if (_disposed) return;
    await _save(note, complete: finished);
    note
      .._asked = note._asked && !finished && !failed
      .._set(
        failed
            ? NotePhase.failed
            : finished
            ? NotePhase.done
            : _waiting(note),
      );
  }

  Future<void> _save(NoteTranscript note, {required bool complete}) async {
    if (note._words.isEmpty && !complete) return;
    try {
      await _platform.store.save(
        note.key,
        encodeTranscript(note._words, complete: complete, levels: note._levels),
      );
    } on Object {
      // Still on screen; worked out again next time.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _lifecycle.dispose();
    _later?.cancel();
    _unload?.cancel();
    unawaited(_download?.cancel());
    _stop();
    unawaited(_platform.engine.unload());
    super.dispose();
  }
}
