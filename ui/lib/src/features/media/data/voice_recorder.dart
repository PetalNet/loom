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

/// What happens to the microphone by itself while it is on.
enum MicEvent {
  /// The Bluetooth microphone, such as a car's, gave nothing, so capture
  /// started again on the phone's. What was said until now is gone.
  phone,

  /// Capture ended or paused without being asked to.
  lost,
}

/// A recording in which the microphone gave nothing at all.
class SilentMicrophone implements Exception {
  const new();
}

/// Peaks at or under this, in dBFS, are no signal: a working microphone picks
/// up more than that from a quiet room.
const _deadDb = -70.0;

/// How long a Bluetooth microphone has to give something. Its link can take a
/// second or two to open.
const bluetoothMicWait = Duration(milliseconds: 2500);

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
///
/// Each take has its own platform recorder, disposed when the take ends:
/// Android's otherwise keeps a Bluetooth headset or car in its call profile
/// until the chat closes.
class VoiceRecorder {
  /// Bluetooth microphones that gave nothing, not tried again while Loom runs.
  static final _deaf = <String>{};

  @visibleForTesting
  static void forgetDeafMicrophones() => _deaf.clear();

  final _timer = Stopwatch();

  /// What the recording bar draws while the microphone is on.
  final levels = VoiceLevels();
  StreamSubscription<Amplitude>? _heard;
  StreamSubscription<RecordState>? _state;
  Timer? _probe;
  AudioRecorder? _recorder;
  final _queue = SerialQueue();
  String? _path;
  bool _closed = false;

  StreamSubscription<Uint8List>? _live;
  StreamController<Uint8List>? _listening;

  /// The loudest peak of this take in dBFS, or null before any reading.
  double? _loudest;

  /// Whether the last take's microphone gave nothing at all.
  bool get silent => (_loudest ?? 0) <= _deadDb;

  void _hear(double db) {
    if (!db.isNaN) _loudest = math.max(_loudest ?? db, db);
  }

  /// The microphone as mono 16-bit samples, [rate] a second, for dictation.
  /// Nothing is written anywhere. Null without the permission. The stream
  /// ends at [stopListening].
  Future<Stream<Uint8List>?> listen(
    int rate, {
    void Function(MicEvent)? onEvent,
  }) => _queue.run(() async {
    if (_closed || _path != null || _listening != null) return null;
    final AudioRecorder mic = _recorder ??= AudioRecorder();
    if (!await mic.hasPermission() || _closed) {
      await _release();
      return null;
    }
    final config = RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: rate,
      numChannels: 1,
      // Loom has no paused microphone: see [_watch].
      audioInterruption: AudioInterruptionMode.none,
      audioRouteChange: AudioRouteChangeMode.follow,
    );
    final out = StreamController<Uint8List>();
    _listening = out;
    _loudest = null;
    try {
      await _stream(out, await _usable(mic, config), onEvent);
    } on Object {
      _listening = null;
      await _release();
      unawaited(out.close());
      rethrow;
    }
    return out.stream;
  });

  /// Feeds [out] from a capture with [config].
  Future<void> _stream(
    StreamController<Uint8List> out,
    RecordConfig config,
    void Function(MicEvent)? onEvent,
  ) async {
    final AudioRecorder mic = _recorder ??= AudioRecorder();
    final Stream<Uint8List> samples = await mic.startStream(config);
    _live = samples.listen(
      (chunk) {
        _hear(_peakDb(chunk));
        out.add(chunk);
      },
      onError: out.addError,
      onDone: () {
        if (_listening == out) onEvent?.call(MicEvent.lost);
        unawaited(out.close());
      },
    );
    _watch(mic, onEvent);
    _probeBluetooth(() async {
      if (_listening != out) return;
      final InputDevice? phone = await _phoneInstead();
      if (phone == null) return;
      await _deafen();
      unawaited(_live?.cancel());
      _live = null;
      await _release();
      try {
        await _stream(out, config.copyWith(device: (value: phone)), onEvent);
        onEvent?.call(MicEvent.phone);
      } on Object {
        onEvent?.call(MicEvent.lost);
      }
    });
  }

  Future<void> stopListening() => _queue.run(_stopListening);

  Future<void> _stopListening() async {
    final StreamController<Uint8List>? out = _listening;
    if (out == null) return;
    _listening = null;
    await _deafen();
    try {
      await _recorder!.stop();
    } finally {
      // Neither is awaited: nobody may be listening any more.
      unawaited(_live?.cancel());
      _live = null;
      unawaited(out.close());
      await _release();
    }
  }

  Future<bool> start({void Function(MicEvent)? onEvent}) =>
      _queue.run(() async {
        if (_closed || _path != null || _listening != null) return false;
        final AudioRecorder mic = _recorder ??= AudioRecorder();
        if (!await mic.hasPermission() || _closed) {
          await _release();
          return false;
        }
        final String path = _path = await source.voicePath();
        try {
          await _capture(
            path,
            await _usable(
              mic,
              source.voiceConfig.copyWith(
                audioInterruption: AudioInterruptionMode.none,
                audioRouteChange: AudioRouteChangeMode.follow,
              ),
            ),
            onEvent,
          );
          return !_closed;
        } on Object {
          await _cancel();
          rethrow;
        }
      });

  /// Records into [path] with [config].
  Future<void> _capture(
    String path,
    RecordConfig config,
    void Function(MicEvent)? onEvent,
  ) async {
    final AudioRecorder mic = _recorder ??= AudioRecorder();
    await mic.start(config, path: path);
    _timer
      ..reset()
      ..start();
    levels.clear();
    _loudest = null;
    // Levels are decoration: a platform without them still records.
    _heard = mic.onAmplitudeChanged(VoiceLevels.interval).listen((a) {
      _hear(a.current);
      levels.addDb(a.current);
    }, onError: (Object _) {});
    _watch(mic, onEvent);
    _probeBluetooth(() async {
      if (_path != path) return;
      final InputDevice? phone = await _phoneInstead();
      if (phone == null) return;
      await _deafen();
      await _release();
      try {
        await _capture(path, config.copyWith(device: (value: phone)), onEvent);
        onEvent?.call(MicEvent.phone);
      } on Object {
        await _cancel();
        onEvent?.call(MicEvent.lost);
      }
    });
  }

  /// Says so when capture stops being captured. With other apps' sound left
  /// to interrupt nothing and a lost device followed to the next, that is
  /// only when there is no microphone left or it failed.
  void _watch(AudioRecorder mic, void Function(MicEvent)? onEvent) {
    _state = mic.onStateChanged().listen((state) {
      if (state != RecordState.record) onEvent?.call(MicEvent.lost);
    }, onError: (Object _) {});
  }

  /// Runs [check] if the microphone has given nothing for a while. Android
  /// records from a connected headset or car of its own accord, and some
  /// cars give silence.
  void _probeBluetooth(Future<void> Function() check) {
    _probe?.cancel();
    _probe = Timer(bluetoothMicWait, () {
      unawaited(
        _queue.run(() async {
          if (!_closed && (_loudest ?? -160) <= _deadDb) await check();
        }),
      );
    });
  }

  static bool _bluetooth(InputDevice device) =>
      device.type == InputDeviceType.bluetoothSco ||
      device.type == InputDeviceType.bluetoothLe;

  Future<List<InputDevice>> _inputs(AudioRecorder mic) async {
    try {
      return await mic.listInputDevices();
    } on Object {
      return const [];
    }
  }

  /// The phone's microphone, after marking the Bluetooth ones as silent. Null
  /// if Bluetooth wasn't in play. Only Android names its device types.
  Future<InputDevice?> _phoneInstead() async {
    final List<InputDevice> inputs = await _inputs(_recorder!);
    final List<InputDevice> bluetooth = [...inputs.where(_bluetooth)];
    // Already on the phone's.
    if (bluetooth.every((d) => _deaf.contains(d.id))) return null;
    final InputDevice? phone = inputs
        .where((d) => d.type == InputDeviceType.builtIn)
        .firstOrNull;
    if (phone != null) _deaf.addAll(bluetooth.map((d) => d.id));
    return phone;
  }

  /// [config], on the phone's microphone if every Bluetooth one gave nothing
  /// before.
  Future<RecordConfig> _usable(AudioRecorder mic, RecordConfig config) async {
    if (_deaf.isEmpty) return config;
    final List<InputDevice> inputs = await _inputs(mic);
    final Iterable<InputDevice> bluetooth = inputs.where(_bluetooth);
    if (bluetooth.isEmpty || !bluetooth.every((d) => _deaf.contains(d.id))) {
      return config;
    }
    final InputDevice? phone = inputs
        .where((d) => d.type == InputDeviceType.builtIn)
        .firstOrNull;
    return phone == null ? config : config.copyWith(device: (value: phone));
  }

  /// Throws [SilentMicrophone] rather than hand over a recording of nothing.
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
      if (_loudest != null && silent) throw const SilentMicrophone();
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
      await _release();
    }
  });

  Future<void> cancel() => _queue.run(_cancel);

  Future<void> _deafen() async {
    _probe?.cancel();
    _probe = null;
    await _state?.cancel();
    _state = null;
    await _heard?.cancel();
    _heard = null;
  }

  Future<void> _release() async {
    final AudioRecorder? mic = _recorder;
    _recorder = null;
    await mic?.dispose();
  }

  Future<void> _cancel() async {
    final String? path = _path;
    if (path == null) return;
    _timer.stop();
    await _deafen();
    _path = null;
    try {
      await _recorder?.cancel();
    } finally {
      await source.releaseVoice(path, null);
      await _release();
    }
  }

  Future<void> dispose() {
    _closed = true;
    return _queue.run(() async {
      try {
        await _stopListening();
        await _cancel();
      } finally {
        await _release();
        levels.dispose();
      }
    });
  }
}

/// The loudest of some 16-bit little-endian samples, in dBFS.
double _peakDb(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  var peak = 0;
  for (var i = 0; i + 1 < bytes.length; i += 2) {
    peak = math.max(peak, data.getInt16(i, Endian.little).abs());
  }
  return peak == 0 ? -160 : 20 * math.log(peak / 32768) / math.ln10;
}
