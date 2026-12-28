import "dart:async";
import "dart:math" as math;

import "package:flutter/foundation.dart";
import "package:freezed_annotation/freezed_annotation.dart";
import "package:image_picker/image_picker.dart" show XFile;
import "package:record/record.dart";

import "../../../shared/serial_queue.dart";
import "voice_source_io.dart"
    if (dart.library.js_interop) "voice_source_web.dart"
    as source;

part "voice_recorder.freezed.dart";

@Freezed(makeCollectionsUnmodifiable: false)
abstract class VoiceDraft with _$VoiceDraft {
  const factory({
    required XFile file,
    required int durationMs,

    /// How loud it was over time, from 0 to 1: the waveform the recorder drew.
    /// Null for one recorded in silence, or restored from a draft saved before
    /// waveforms were kept.
    List<double>? bars,
  }) = _VoiceDraft;
}

/// How loud the microphone is while recording: one level from 0 to 1 every
/// [interval], oldest first.
class VoiceLevels extends ChangeNotifier {
  static const interval = Duration(milliseconds: 100);

  final _values = <double>[];
  List<double> get values => _values;

  /// A reading in dBFS (0 is the loudest). Speech sits around -35 to -5.
  void addDb(double db) => add(db.isFinite ? (db + 45) / 40 : 0);

  void add(double level) {
    _values.add(level.clamp(0, 1).toDouble());
    notifyListeners();
  }

  void clear() {
    if (_values.isEmpty) return;
    _values.clear();
    notifyListeners();
  }

  /// The whole recording against its loudest moment, or null for silence.
  List<double>? get bars {
    if (_values.isEmpty) return null;
    final double loudest = _values.reduce(math.max);
    if (loudest <= 0) return null;
    return [for (final v in _values) v / loudest];
  }
}

/// Operations are serialized so closing the chat while a permission prompt
/// is open cannot leave the microphone running or a stale file behind.
class VoiceRecorder {
  final _timer = Stopwatch();

  /// What the recording bar draws while the microphone is on.
  final levels = VoiceLevels();
  StreamSubscription<Amplitude>? _heard;
  AudioRecorder? _recorder;
  final _queue = SerialQueue();
  String? _path;
  bool _closed = false;

  StreamSubscription<Uint8List>? _live;
  StreamController<Uint8List>? _listening;

  /// The microphone as mono 16-bit samples, [rate] a second, for dictation.
  /// Nothing is written anywhere. Null without the permission. The stream
  /// ends at [stopListening].
  Future<Stream<Uint8List>?> listen(int rate) => _queue.run(() async {
    if (_closed || _path != null || _listening != null) return null;
    final AudioRecorder mic = _recorder ??= AudioRecorder();
    if (!await mic.hasPermission() || _closed) return null;
    final Stream<Uint8List> samples = await mic.startStream(
      RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: rate,
        numChannels: 1,
      ),
    );
    final StreamController<Uint8List> out = _listening =
        StreamController<Uint8List>();
    _live = samples.listen(
      out.add,
      onError: out.addError,
      onDone: () => unawaited(out.close()),
    );
    return out.stream;
  });

  Future<void> stopListening() => _queue.run(_stopListening);

  Future<void> _stopListening() async {
    final StreamController<Uint8List>? out = _listening;
    if (out == null) return;
    _listening = null;
    try {
      await _recorder!.stop();
    } finally {
      // Neither is awaited: nobody may be listening any more.
      unawaited(_live?.cancel());
      _live = null;
      unawaited(out.close());
    }
  }

  Future<bool> start() => _queue.run(() async {
    if (_closed || _path != null || _listening != null) return false;
    final AudioRecorder mic = _recorder ??= AudioRecorder();
    if (!await mic.hasPermission() || _closed) return false;
    final String path = _path = await source.voicePath();
    try {
      await mic.start(source.voiceConfig, path: path);
      _timer
        ..reset()
        ..start();
      levels.clear();
      // Levels are decoration: a platform without them still records.
      _heard = mic
          .onAmplitudeChanged(VoiceLevels.interval)
          .listen((a) => levels.addDb(a.current), onError: (Object _) {});
      return !_closed;
    } on Object {
      await _cancel();
      rethrow;
    }
  });

  Future<VoiceDraft> stop() => _queue.run(() async {
    if (_closed || _path == null) throw StateError("No recording");
    _timer.stop();
    final int duration = _timer.elapsedMilliseconds;
    await _deafen();
    final List<double>? bars = levels.bars;
    final String? result;
    try {
      result = await _recorder!.stop();
    } on Object {
      await _cancel();
      rethrow;
    }
    final String path = _path!;
    _path = null;
    try {
      if (result == null || result.isEmpty || duration < 1) {
        throw const FormatException("Empty recording");
      }
      final XFile file = await source.voiceFile(result);
      if (await file.length() == 0) {
        throw const FormatException("Empty recording");
      }
      return VoiceDraft(file: file, durationMs: duration, bars: bars);
    } finally {
      await source.releaseVoice(path, result);
    }
  });

  Future<void> cancel() => _queue.run(_cancel);

  Future<void> _deafen() async {
    await _heard?.cancel();
    _heard = null;
  }

  Future<void> _cancel() async {
    final String? path = _path;
    if (path == null) return;
    _timer.stop();
    await _deafen();
    _path = null;
    try {
      await _recorder!.cancel();
    } finally {
      await source.releaseVoice(path, null);
    }
  }

  Future<void> dispose() {
    _closed = true;
    return _queue.run(() async {
      try {
        await _stopListening();
        await _cancel();
      } finally {
        await _recorder?.dispose();
        _recorder = null;
        levels.dispose();
      }
    });
  }
}
