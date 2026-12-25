import "dart:async";
import "dart:typed_data";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart" hide expect;
import "package:loom_spike/src/rust/api/loom.dart" as rust;
import "package:loom_ui_shell/src/features/session/data/live_session.dart";

void main() {
  test("a chat queues messages in the order they were sent", () async {
    final core = _Slow();
    final session = LiveSession(core, "@me:example");
    final Future<void> reply = session.reply(
      roomId: "!a",
      itemId: r"$asked",
      body: "reply",
    );
    final Future<void> photo = session.sendMedia(
      roomId: "!a",
      bytes: [1],
      filename: "photo",
      mimetype: "image/png",
    );
    final Future<void> text = session.sendText(roomId: "!a", body: "text");
    final Future<void> place = session.sendLocation(
      roomId: "!a",
      body: "place",
      geoUri: "geo:0,0",
    );
    // Another chat doesn't wait for this one.
    final Future<void> other = session.sendText(roomId: "!b", body: "other");
    await pumpEventQueue();
    check(core.asked).deepEquals({
      "!a": ["reply"],
      "!b": ["other"],
    });

    core.answer("reply");
    await reply;
    await pumpEventQueue();
    check(core.asked["!a"]!).deepEquals(["reply", "photo"]);

    // One that fails says so, and lets the next go.
    final Future<void> failed = check(photo).throws<StateError>();
    core.waiting["photo"]!.completeError(StateError("refused"));
    await failed;
    await pumpEventQueue();
    check(core.asked["!a"]!).deepEquals(["reply", "photo", "text"]);

    core.answer("text");
    await text;
    await pumpEventQueue();
    core
      ..answer("place")
      ..answer("other");
    await Future.wait([place, other]);
  });
}

/// A core that takes as long over each message as the test wants.
class _Slow implements rust.LoomSession {
  final asked = <String, List<String>>{};
  final waiting = <String, Completer<void>>{};

  void answer(String message) => waiting[message]!.complete();

  Future<void> _take(String roomId, String message) {
    (asked[roomId] ??= []).add(message);
    return (waiting[message] = Completer()).future;
  }

  @override
  Future<String> userId() async => "@me:example";

  @override
  Future<void> sendText({
    required String roomId,
    required String body,
    String? thread,
  }) => _take(roomId, body);

  @override
  Future<void> sendLocation({
    required String roomId,
    required String body,
    required String geoUri,
    String? thread,
  }) => _take(roomId, body);

  @override
  Future<bool> timelineAction({
    required String roomId,
    required String itemId,
    required rust.TimelineAction action,
    String? thread,
  }) async {
    await _take(roomId, (action as rust.TimelineAction_Reply).body);
    return true;
  }

  @override
  Future<void> sendMedia({
    required String roomId,
    required List<int> bytes,
    required String filename,
    required String mimetype,
    String? caption,
    int? width,
    int? height,
    BigInt? durationMs,
    Float32List? waveform,
    rust.MediaThumbnail? thumbnail,
    String? replyTo,
    String? thread,
  }) => _take(roomId, filename);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
