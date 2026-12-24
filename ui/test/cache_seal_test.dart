import "dart:async";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/experimental/persist.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:shared_preferences/shared_preferences.dart";

const _options = StorageOptions();

void main() {
  test(
    "a sealed cache stores no plaintext and drops older plaintext",
    () async {
      SharedPreferences.setMockInitialValues({});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await PrefsStorage(prefs).write("old", "secret one", _options);
      final storage = PrefsStorage(
        prefs,
        seal: CacheSeal({}, (_, plain) async => "e1:${plain.length}"),
      );
      await storage.write("rooms", "secret two", _options);
      check(prefs.getString("cache.rooms")!).not((it) => it.contains("secret"));
      check(storage.read("rooms")?.data).equals("secret two");
      check(storage.read("old")).isNull();
      check(prefs.containsKey("cache.old")).isFalse();
    },
  );

  test("the newest write wins when encryptions finish out of order", () async {
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final pending = <String, Completer<String>>{};
    final storage = PrefsStorage(
      prefs,
      seal: CacheSeal(
        {},
        (_, plain) => (pending[plain] = Completer<String>()).future,
      ),
    );
    final Future<void> older = storage.write("rooms", "older", _options);
    final Future<void> newer = storage.write("rooms", "newer", _options);
    pending["newer"]!.complete("e1:newer");
    await newer;
    pending["older"]!.complete("e1:older");
    await older;
    check(prefs.getString("cache.rooms")!).contains("e1:newer");
    check(storage.read("rooms")?.data).equals("newer");
  });
}
