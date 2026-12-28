import "dart:typed_data";

import "transcript.dart";

/// How a finished run went, for Settings. Never holds any text.
typedef SpeechTiming = ({
  int audioMs,
  int wallMs,
  int loadMs,
  int? firstWordsMs,
  int peakMemoryMb,
});

/// How loud the audio is in each tenth of a second, starting `from` tenths in.
typedef Levels = ({int from, Uint8List values});

/// New words as they are worked out, and the levels heard on the way. The
/// last one has the timing.
typedef SpeechPart = ({List<Word> words, Levels? levels, SpeechTiming? timing});

/// How many samples a second [SpeechEngine.listen] takes.
const dictationRate = 16000;

/// Turns speech into words on this device. Implementations never send audio
/// or text anywhere.
abstract interface class SpeechEngine {
  /// Words from [fromMs] on. Cancelling stops the work at the next chunk.
  Stream<SpeechPart> run(Uint8List audio, {int fromMs = 0});

  /// Live speech: [audio] is mono 16-bit samples at [dictationRate]. Gives
  /// all the text so far each time it grows, and closes once [audio] has and
  /// the last words are out. It waits for a run that is under way.
  Stream<String> listen(Stream<Uint8List> audio);

  /// Frees the model's memory. The next run loads it again.
  Future<void> unload();
}

/// Whether the phone can spare the work right now.
typedef DeviceState = ({
  /// Android's thermal status: 0 none, 2 moderate, 3 severe.
  int heat,
  int battery,
  bool charging,
  bool saver,
});

extension DeviceRoom on DeviceState {
  /// For work nobody asked for.
  bool get spare => heat < 2 && !saver && (charging || battery > 20);

  /// For a note the user is asking to read now.
  bool get cool => heat < 3;
}

/// Where transcripts are kept, encrypted, on this device only.
abstract interface class TranscriptStore {
  Future<String?> load(String key);
  Future<void> save(String key, String json);

  /// Whether any are kept, readable or not.
  Future<bool> any();
  Future<void> clear();
}

enum ModelState { absent, downloading, ready, failed }

/// The speech model's files on this device.
abstract interface class ModelFiles {
  int get totalBytes;
  Future<bool> present();

  /// Bytes on the device so far. Resumes a stopped download; cancelling
  /// keeps what has arrived. Finishes only after every checksum matches.
  Stream<int> download();
  Future<void> remove();
}

/// Everything transcripts need from the platform.
typedef SpeechPlatform = ({
  SpeechEngine engine,
  ModelFiles model,
  TranscriptStore store,
  Future<DeviceState> Function() device,
});
