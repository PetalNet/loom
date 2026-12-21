import "package:image_picker/image_picker.dart" show XFile;
import "package:record/record.dart";

import "voice_source_io.dart"
    if (dart.library.js_interop) "voice_source_web.dart"
    as source;

class VoiceDraft {
  const new({required this.file, required this.durationMs});
  final XFile file;
  final int durationMs;
}

/// Operations are serialized so closing the chat while a permission prompt
/// is open cannot leave the microphone running or a stale file behind.
class VoiceRecorder {
  final _timer = Stopwatch();
  AudioRecorder? _recorder;
  Future<void> _tail = Future.value();
  String? _path;
  bool _closed = false;

  Future<T> _run<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<bool> start() => _run(() async {
    if (_closed || _path != null) return false;
    final mic = _recorder ??= AudioRecorder();
    if (!await mic.hasPermission() || _closed) return false;
    final path = _path = await source.voicePath();
    try {
      await mic.start(source.voiceConfig, path: path);
      _timer
        ..reset()
        ..start();
      return !_closed;
    } on Object {
      await _cancel();
      rethrow;
    }
  });

  Future<VoiceDraft> stop() => _run(() async {
    if (_closed || _path == null) throw StateError("No recording");
    _timer.stop();
    final duration = _timer.elapsedMilliseconds;
    final String? result;
    try {
      result = await _recorder!.stop();
    } on Object {
      await _cancel();
      rethrow;
    }
    final path = _path!;
    _path = null;
    try {
      if (result == null || result.isEmpty || duration < 1) {
        throw const FormatException("Empty recording");
      }
      final file = await source.voiceFile(result);
      if (await file.length() == 0) {
        throw const FormatException("Empty recording");
      }
      return VoiceDraft(file: file, durationMs: duration);
    } finally {
      await source.releaseVoice(path, result);
    }
  });

  Future<void> cancel() => _run(_cancel);

  Future<void> _cancel() async {
    final path = _path;
    if (path == null) return;
    _timer.stop();
    _path = null;
    try {
      await _recorder!.cancel();
    } finally {
      await source.releaseVoice(path, null);
    }
  }

  Future<void> dispose() {
    _closed = true;
    return _run(() async {
      try {
        await _cancel();
      } finally {
        await _recorder?.dispose();
        _recorder = null;
      }
    });
  }
}
