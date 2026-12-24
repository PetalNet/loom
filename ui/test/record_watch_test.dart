import "dart:async";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/session/data/record_watch.dart";

// Two tabs share one OAuth session, and each renewal makes the other tab's
// tokens useless (#255). A tab that misses one tries its own spent tokens,
// is refused, and would tell the person that the server ended a session the
// other tab goes on with.
void main() {
  test("a renewal another tab saved while this one opened is taken", () async {
    // This tab began opening with "first"; the other tab saves "second"
    // before anything here listens.
    final saved = _Storage("first")..save("second");
    final adopted = <String>[];
    final void Function() stop = SavedRecord(
      listen: saved.listen,
      read: saved.read,
      adopt: (record) async {
        adopted.add(record);
        return true;
      },
      openAgain: () => fail("nothing was refused"),
    ).follow();
    await pumpEventQueue();
    check(adopted).deepEquals(["second"]);
    saved.save("third");
    await pumpEventQueue();
    check(adopted).deepEquals(["second", "third"]);
    stop();
    saved.save("fourth");
    await pumpEventQueue();
    check(adopted).length.equals(2);
  });

  test("one saved as the listener starts is not lost either", () async {
    final saved = _Storage("first");
    final adopted = <String>[];
    SavedRecord(
      listen: (heard) {
        // The last moment at which nobody would be told.
        saved.save("second");
        return saved.listen(heard);
      },
      read: saved.read,
      adopt: (record) async {
        adopted.add(record);
        return true;
      },
      openAgain: () => fail("nothing was refused"),
    ).follow();
    await pumpEventQueue();
    check(adopted).deepEquals(["second"]);
  });

  test(
    "a refusal counts only if no other tab goes on with the session",
    () async {
      var opened = 0;
      Future<bool> ended(
        Future<String?> Function() read,
        Future<bool> Function(String record) adopt,
      ) => SavedRecord(
        listen: (_) => () {},
        read: read,
        adopt: adopt,
        openAgain: () => opened++,
      ).refused();
      check(await ended(() async => "theirs", (_) async => true)).isFalse();
      check(opened).equals(1);
      check(await ended(() async => "ours", (_) async => false)).isTrue();
      check(await ended(() async => null, (_) async => true)).isTrue();
      // A record that can't be read, or is another account's, is no reason to
      // hide that sync has stopped.
      check(
        await ended(() async => throw StateError("sealed"), (_) async => true),
      ).isTrue();
      check(
        await ended(
          () async => "someone else's",
          (_) async => throw StateError("another session's record"),
        ),
      ).isTrue();
      check(opened).equals(1);
    },
  );

  // The other tab may still be sealing its record when this one is refused.
  test("a session that was said to have ended opens again", () async {
    final saved = _Storage("ours");
    var opened = 0;
    final record = SavedRecord(
      listen: saved.listen,
      read: saved.read,
      adopt: (record) async => switch (record) {
        "ours" => false,
        "theirs" => true,
        _ => throw StateError("another session's record"),
      },
      openAgain: () => opened++,
    )..follow();
    await pumpEventQueue();
    check(await record.refused()).isTrue();
    saved.save("another device's");
    await pumpEventQueue();
    check(opened).equals(0);
    saved.save("theirs");
    await pumpEventQueue();
    check(opened).equals(1);
  });

  test("signing out reads the record once more, if sync had ended", () async {
    final saved = _Storage("ours");
    var opened = 0;
    final record = SavedRecord(
      // An event that never came.
      listen: (_) => () {},
      read: saved.read,
      adopt: (record) async => record == "theirs",
      openAgain: () => opened++,
    );
    check(await record.refused()).isTrue();
    check(await record.maySignOut()).isTrue();
    saved.save("theirs");
    check(await record.maySignOut()).isFalse();
    check(opened).equals(1);
    // A session that works is signed out whatever another tab renewed.
    final working = SavedRecord(
      listen: (_) => () {},
      read: saved.read,
      adopt: (_) async => true,
      openAgain: () => opened++,
    );
    check(await working.maySignOut()).isTrue();
    check(opened).equals(1);
  });
}

/// localStorage as a tab sees it: what is there, and events for what other
/// tabs save from the moment it listens.
class _Storage {
  new(this._record);
  String _record;
  final _heard = StreamController<String>.broadcast(sync: true);

  void save(String record) {
    _record = record;
    _heard.add(record);
  }

  Future<String?> read() async => _record;

  void Function() listen(void Function(String record) saved) {
    final StreamSubscription<String> sub = _heard.stream.listen(saved);
    return () => unawaited(sub.cancel());
  }
}
