import "dart:typed_data";

import "package:flutter/services.dart";

const voiceChannel = MethodChannel("dev.petalnet.loom/voice_transcripts");

/// Mono 16-bit samples and how many make a second.
typedef PcmChunk = ({int rate, Int16List samples});

/// Decodes a voice note a little at a time, so a long one never sits decoded
/// in memory.
abstract interface class PcmSource {
  Future<void> open(Uint8List audio, int fromMs);

  /// About a quarter of a second, or null at the end.
  Future<PcmChunk?> read();
  Future<void> close();
}

/// Android's own decoders: whatever the phone can play.
class AndroidPcmSource implements PcmSource {
  int? _id;

  @override
  Future<void> open(Uint8List audio, int fromMs) async =>
      _id = await voiceChannel.invokeMethod<int>("open", [audio, fromMs]);

  @override
  Future<PcmChunk?> read() async {
    final List<Object?>? chunk = await voiceChannel.invokeListMethod<Object?>(
      "read",
      _id,
    );
    if (chunk == null) return null;
    final bytes = chunk[1]! as Uint8List;
    return (
      rate: chunk[0]! as int,
      // The bytes may start anywhere in the message, so copy to align them.
      samples: Uint8List.fromList(bytes).buffer.asInt16List(),
    );
  }

  @override
  Future<void> close() async {
    final int? id = _id;
    _id = null;
    if (id != null) await voiceChannel.invokeMethod<void>("close", id);
  }
}
