import "dart:async";
import "dart:isolate";
import "dart:ui";

import "package:checks/checks.dart";
import "package:clock/clock.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/composer/application/room_drafts.dart";
import "package:loom_ui_shell/src/features/ghost/ghost_store.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/push/application/push.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:shared_preferences/shared_preferences.dart";

const _me = "@one:example.org";
const _room = "!walks:example.org";

/// One window's copy of what all of them save on [disk], as the plugin keeps
/// it: a reload takes the place of the whole copy with what was there when it
/// was asked for.
class _Window extends Fake implements SharedPreferences {
  new(this.disk) : _copy = Map.of(disk);
  final Map<String, String> disk;
  final Map<String, String> _copy;

  /// Holds up the answer to each reload.
  Completer<void>? slow;

  @override
  Set<String> getKeys() => _copy.keys.toSet();
  @override
  bool containsKey(String key) => _copy.containsKey(key);
  @override
  String? getString(String key) => _copy[key];
  @override
  Future<void> reload() async {
    final Map<String, String> then = Map.of(disk);
    await slow?.future;
    _copy
      ..clear()
      ..addAll(then);
  }

  @override
  Future<bool> setString(String key, String value) async {
    _copy[key] = disk[key] = value;
    return true;
  }

  @override
  Future<bool> remove(String key) async {
    _copy.remove(key);
    disk.remove(key);
    return true;
  }
}

/// Ghost Mode as Android's windows save it, each from an engine of its own.
void main() {
  late Map<String, String> disk;
  GhostState saved() => GhostState.decode(disk[ghostKey(_me)]!);

  /// The other engine of the process, in the middle of a save. The engines
  /// share nothing of Dart's but the names of their ports.
  ReceivePort otherSaves() {
    final port = ReceivePort();
    addTearDown(port.close);
    final bool first = IsolateNameServer.registerPortWithName(
      port.sendPort,
      "saving ${ghostKey(_me)}",
    );
    check(first).isTrue();
    return port;
  }

  void otherIsDone() =>
      IsolateNameServer.removePortNameMapping("saving ${ghostKey(_me)}");

  setUp(() {
    disk = {ghostKey(_me): const GhostState().encode()};
    addTearDown(otherIsDone);
  });

  testWidgets("two windows that save at once keep both changes", (t) async {
    final ghost = GhostController(_me, _Window(disk));
    addTearDown(ghost.dispose);
    // It has read what is saved and is about to save its own change.
    otherSaves();
    final Future<void> saving = ghost.setGlobal(ghostForever);
    await t.pump(const Duration(milliseconds: 500));
    // This window has Ghost Mode on all the same.
    check(ghost.isGlobalActive).isTrue();
    disk[ghostKey(_me)] = const GhostState(chats: {"sam": ghostForever})
        .encode();
    otherIsDone();
    await t.pump(const Duration(milliseconds: 500));
    await saving;
    check(saved().globalUntil).equals(ghostForever);
    check(saved().chats).deepEquals({"sam": ghostForever});
    check(ghost.isChatActive("sam")).isTrue();
    // The next one waits for nobody.
    await ghost.setGlobal(null);
    check(saved().globalUntil).isNull();
  });

  testWidgets("a clock that jumps takes no window's turn away", (t) async {
    final ghost = GhostController(_me, _Window(disk));
    addTearDown(ghost.dispose);
    otherSaves();
    var now = DateTime(2030);
    final Future<void> saving = withClock(
      Clock(() => now),
      () => ghost.setGlobal(ghostForever),
    );
    await t.pump(const Duration(milliseconds: 500));
    now = now.add(const Duration(hours: 1));
    await t.pump(const Duration(milliseconds: 500));
    disk[ghostKey(_me)] = const GhostState(chats: {"sam": ghostForever})
        .encode();
    otherIsDone();
    await t.pump(const Duration(milliseconds: 500));
    await saving;
    check(saved().globalUntil).equals(ghostForever);
    check(saved().chats).deepEquals({"sam": ghostForever});
  });

  testWidgets("a window that lost its turn writes over nothing", (t) async {
    final window = _Window(disk);
    final ghost = GhostController(_me, window);
    addTearDown(ghost.dispose);
    final Completer<void> slow = window.slow = Completer();
    final Future<void> saving = ghost.setGlobal(ghostForever);
    await t.pump();
    // Another took this one for closed, and saves a change of its own.
    otherIsDone();
    otherSaves();
    disk[ghostKey(_me)] = const GhostState(chats: {"sam": ghostForever})
        .encode();
    window.slow = null;
    slow.complete();
    await t.pump(const Duration(milliseconds: 500));
    check(saved().globalUntil).isNull();
    otherIsDone();
    await t.pump(const Duration(milliseconds: 500));
    await saving;
    check(saved().globalUntil).equals(ghostForever);
    check(saved().chats).deepEquals({"sam": ghostForever});
  });

  testWidgets("a window that went away while saving holds up no other", (
    t,
  ) async {
    final ghost = GhostController(_me, _Window(disk));
    addTearDown(ghost.dispose);
    otherSaves();
    final Future<void> saving = ghost.setGlobal(ghostForever);
    for (var i = 0; i < 100; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await saving;
    check(saved().globalUntil).equals(ghostForever);
    await ghost.setGlobal(null);
    check(saved().globalUntil).isNull();
  });

  testWidgets("what is typed while Ghost Mode is read stays", (t) async {
    final window = _Window(disk);
    final ghost = GhostController(_me, window);
    addTearDown(ghost.dispose);
    final drafts = RoomDrafts(window, _me, MockLoom())
      ..write(_room, "Shall we", null)
      ..write("!other:example.org", "Sent by now", null);
    await t.pump();
    final Completer<void> slow = window.slow = Completer();
    final Future<void> saving = ghost.setGlobal(ghostForever);
    await t.pump();
    drafts
      ..write(_room, "Shall we walk?", null)
      ..write("!other:example.org", "", null);
    slow.complete();
    window.slow = null;
    await saving;
    await t.pump();
    check(drafts.read(_room).text).equals("Shall we walk?");
    check(drafts.read("!other:example.org").text).equals("");
    // What another window saves later is still taken.
    disk.removeWhere((key, _) => isAccountDraft(key, _me));
    await ghost.setGlobal(null);
    check(drafts.read(_room).text).equals("");
  });

  // Each of these reads what another engine may have saved.
  for (final (String name, Future<void> Function() read) in [
    ("settings are opened", () => Control.load(_me)),
    ("a push comes", () => commitPush(r"$one", 0, () async {})),
  ]) {
    testWidgets("what is typed while $name stays", (t) async {
      SharedPreferences.resetStatic();
      final onDisk = <String, Object>{};
      Completer<void>? slow;
      const channel = MethodChannel("plugins.flutter.io/shared_preferences");
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method.startsWith("getAll")) {
          final Map<String, Object> then = Map.of(onDisk);
          await slow?.future;
          return then;
        }
        final Map<Object?, Object?> to = call.arguments as Map;
        final key = to["key"]! as String;
        if (to["value"] case final Object value) {
          onDisk[key] = value;
        } else {
          onDisk.remove(key);
        }
        return true;
      });
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final drafts = RoomDrafts(prefs, _me, MockLoom())
        ..write(_room, "Shall we", null);
      await t.pump();
      final Completer<void> hold = slow = Completer();
      final Future<void> reading = read();
      await t.pump();
      drafts.write(_room, "Shall we walk?", null);
      await t.pump();
      // Another read right after it would hide what this one lost.
      final Completer<void> next = slow = Completer();
      hold.complete();
      await t.pump();
      check(drafts.read(_room).text).equals("Shall we walk?");
      next.complete();
      await reading;
      check(drafts.read(_room).text).equals("Shall we walk?");
    });
  }

  testWidgets("a draft erased by signing out while Ghost Mode is read is not "
      "written back", (t) async {
    final window = _Window(disk);
    final ghost = GhostController(_me, window);
    addTearDown(ghost.dispose);
    final session = MockLoom();
    final drafts = RoomDrafts(window, session.userId(), session);
    final Completer<void> slow = window.slow = Completer();
    final Future<void> saving = ghost.setGlobal(ghostForever);
    await t.pump();
    drafts.write(_room, "Shall we walk?", null);
    RoomDrafts.end(session);
    for (final String key in window.getKeys()) {
      if (isAccountDraft(key, session.userId())) await window.remove(key);
    }
    slow.complete();
    await saving;
    await t.pump();
    check(disk.keys.where((key) => isAccountDraft(key, session.userId())))
        .isEmpty();
  });
}
