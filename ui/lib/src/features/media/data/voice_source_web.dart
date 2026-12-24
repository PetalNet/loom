import "dart:typed_data";

import "package:image_picker/image_picker.dart" show XFile;
import "package:record/record.dart";
import "package:web/web.dart" as web;

// record_web encodes WAV directly regardless of browser MediaRecorder codecs.
const voiceConfig = RecordConfig(
  encoder: AudioEncoder.wav,
  numChannels: 1,
  sampleRate: 24000,
);

Future<String> voicePath() async => "voice.wav";

Future<XFile> voiceFile(String url) async {
  if (!url.startsWith("blob:")) {
    throw const FormatException("Invalid recording");
  }
  final Uint8List bytes = await XFile(url).readAsBytes();
  if (bytes.length <= 44) throw const FormatException("Empty recording");
  // Cache the bytes directly; XFile.fromData would create a second object URL.
  return XFile(
    "voice.wav",
    name: "voice.wav",
    mimeType: "audio/wav",
    bytes: bytes,
  );
}

Future<void> releaseVoice(String path, String? result) async {
  if (result != null && result.startsWith("blob:")) {
    web.URL.revokeObjectURL(result);
  }
}
