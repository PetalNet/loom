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
    final void Function() stop = followSavedRecord(
      listen: saved.listen,
      read: saved.read,
      adopt: (record) async {
        adopted.add(record);
        return true;
      },
    );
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
    followSavedRecord(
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
    );
    await pumpEventQueue();
    check(adopted).deepEquals(["second"]);
  });

  test(
    "a refusal counts only if no other tab goes on with the session",
    () async {
      Future<bool> elsewhere(String? record, {bool news = true}) =>
          goesOnElsewhere(read: () async => record, adopt: (_) async => news);
      check(await elsewhere("theirs")).isTrue();
      check(await elsewhere("ours", news: false)).isFalse();
      check(await elsewhere(null)).isFalse();
      // A record that can't be read, or is another account's, is no reason to
      // hide that sync has stopped.
      check(
        await goesOnElsewhere(
          read: () async => throw StateError("sealed"),
          adopt: (_) async => true,
        ),
      ).isFalse();
      check(
        await goesOnElsewhere(
          read: () async => "someone else's",
          adopt: (_) async => throw StateError("another session's record"),
        ),
      ).isFalse();
    },
  );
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
