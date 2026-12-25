import "dart:ffi" show Abi;

import "package:flutter/services.dart";
import "package:path_provider/path_provider.dart";

import "../domain/speech.dart";
import "model_files.dart";
import "pcm_source.dart";
import "sherpa_engine.dart";

SpeechPlatform? speechPlatform() {
  if (Abi.current() != Abi.androidArm64) return null;
  Future<String> folder() async =>
      "${(await getApplicationSupportDirectory()).path}/speech/${speechModel.id}";
  return (
    engine: SherpaEngine(
      folder: folder,
      library: "libsherpa-onnx-c-api.so",
      source: AndroidPcmSource.new,
      token: RootIsolateToken.instance,
    ),
    model: DownloadedModel(speechModel, folder),
    store: const _Store(),
    device: () async {
      final Map<String, Object?> m = (await voiceChannel
          .invokeMapMethod<String, Object?>("device"))!;
      return (
        heat: m["heat"]! as int,
        battery: m["battery"]! as int,
        charging: m["charging"]! as bool,
        saver: m["saver"]! as bool,
      );
    },
  );
}

/// VoiceTranscripts.kt encrypts each note with a key held in the phone's
/// keystore.
class _Store implements TranscriptStore {
  const new();

  @override
  Future<String?> load(String key) =>
      voiceChannel.invokeMethod<String>("load", key);
  @override
  Future<void> save(String key, String json) =>
      voiceChannel.invokeMethod<void>("save", [key, json]);
  @override
  Future<bool> any() async =>
      await voiceChannel.invokeMethod<bool>("any") ?? false;
  @override
  Future<void> clear() => voiceChannel.invokeMethod<void>("clear");
}
