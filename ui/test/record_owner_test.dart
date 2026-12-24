import "dart:convert";
import "dart:io";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_spike/src/rust/api/loom.dart" show SavedAs;
import "package:loom_ui_shell/src/features/session/data/purge.dart";
import "package:loom_ui_shell/src/features/session/data/record_owner.dart";

// One account can have two sign-ins here: a tab that still has the first open,
// and the second, whose record is the saved one. What the first does must not
// cost the second its record or its keys.
void main() {
  String record(String device, String store, {String token = "made-up"}) =>
      jsonEncode({
        "homeserver": "https://matrix.example.org/",
        "user_id": "@quill:example.org",
        "device_id": device,
        "access_token": token,
        "store": store,
      });
  SavedAs own(String device, String store) =>
      SavedAs(user: "@quill:example.org", device: device, store: store);

  test("a renewed record takes the place of its own sign-in's only", () {
    final String saved = record("ONE", "loom-1700000000000");
    check(renews(saved, record("ONE", "loom-1700000000000", token: "new")))
        .isTrue();
    check(renews(record("TWO", "loom-1700000000001"), saved)).isFalse();
    check(renews(record("ONE", "loom-1700000000001"), saved)).isFalse();
    // Signed out meanwhile.
    check(renews(null, saved)).isFalse();
  });

  test("signing the older sign-in out leaves the newer one's keys", () async {
    final Directory dir = Directory.systemTemp.createTempSync("loom-record");
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File("${dir.path}/session.json");
    void there(List<String> stores) {
      for (final name in stores) {
        Directory("${dir.path}/$name").createSync();
      }
    }

    List<String> left() => [
      for (final f in dir.listSync()) f.path.split(Platform.pathSeparator).last,
    ]..sort();

    there(["store-1-0", "store-2-0"]);
    file.writeAsStringSync(record("TWO", "store-2-0"));
    await purgeFolder(dir, own("ONE", "store-1-0"));
    check(left()).deepEquals(["session.json", "store-2-0"]);

    there(["store-1-0"]);
    await purgeFolder(dir, own("TWO", "store-2-0"));
    check(left()).isEmpty();

    // Without a record none of them is anyone's.
    there(["store", "store-1-0"]);
    await purgeFolder(dir, own("ONE", "store-1-0"));
    check(left()).isEmpty();
  });

  test("the same holds for the web's databases", () {
    const first = "loom-1700000000000";
    const second = "loom-1700000360000";
    const third = "loom-1700007200000";
    final now = DateTime.fromMillisecondsSinceEpoch(1700007260000);
    Set<String> gone(String? saved) => databasesToDelete(
      own: own("ONE", first),
      saved: saved,
      present: [
        for (final name in [first, second, third]) ...[
          "$name::matrix-sdk-crypto",
          "$name::new-in-a-later-version",
        ],
        "loom-media-v1",
      ],
      now: now,
    );
    bool of(String name, String store) => name.startsWith(store);

    final Set<String> replaced = gone(record("TWO", second));
    check(replaced).every((it) => it.startsWith(first));
    check(replaced).contains("$first::new-in-a-later-version");

    final Set<String> all = gone(record("ONE", first));
    for (final store in [first, second, third]) {
      check(all.where((n) => of(n, store))).isNotEmpty();
    }
    check(all).not((it) => it.contains("loom-media-v1"));

    // Already signed out: what is left goes, but not what another tab may be
    // signing in with now.
    final Set<String> none = gone(null);
    check(none).contains("$first::matrix-sdk-crypto");
    check(none).contains("$second::matrix-sdk-crypto");
    check(none.where((n) => of(n, third))).isEmpty();
  });
}
