import "dart:async";
import "dart:typed_data";

import "package:flutter/widgets.dart";
import "package:video_player_platform_interface/video_player_platform_interface.dart";

/// Plays nothing, but says what it was told and where it "is".
class FakePlayer extends VideoPlayerPlatform {
  /// Takes the place of the real one until the next.
  new() {
    VideoPlayerPlatform.instance = this;
  }

  Duration length = const Duration(minutes: 1);
  final calls = <String>[];
  Duration at = Duration.zero;
  final _events = <int, StreamController<VideoEvent>>{};
  int _last = 0;

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final int id = ++_last;
    _events[id] = StreamController<VideoEvent>()
      ..add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          duration: length,
          size: Size.zero,
        ),
      );
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _events[playerId]!.stream;

  @override
  Widget buildView(int playerId) => const SizedBox();

  @override
  Future<void> dispose(int playerId) async => calls.add("dispose");

  @override
  Future<void> play(int playerId) async => calls.add("play");

  @override
  Future<void> pause(int playerId) async => calls.add("pause");

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    at = position;
    calls.add("seek ${position.inMilliseconds}");
  }

  @override
  Future<Duration> getPosition(int playerId) async => at;

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
}

Future<Uint8List> someAudio() async => Uint8List(4);
