import "dart:io";

import "package:clock/clock.dart";
import "package:image_picker/image_picker.dart" show XFile;
import "package:path_provider/path_provider.dart";
import "package:record/record.dart";

const voiceConfig = RecordConfig(numChannels: 1);

Future<String> voicePath() async {
  final Directory dir = await getTemporaryDirectory();
  return "${dir.path}/loom-voice-${clock.now().microsecondsSinceEpoch}.m4a";
}

Future<XFile> voiceFile(String path) async => XFile.fromData(
  await File(path).readAsBytes(),
  path: "voice.m4a",
  mimeType: "audio/mp4",
);

Future<void> releaseVoice(String path, String? result) async {
  final file = File(path);
  if (file.existsSync()) await file.delete();
}
