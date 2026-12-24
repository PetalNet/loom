import "dart:convert";
import "dart:io";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/session/data/purge.dart";
import "package:loom_ui_shell/src/features/session/data/saved_identity.dart";

// The core writes the record (`keep_sign_in` and `keep_record` in core/src,
// tested there). The app reads it, and removes it with the keys.
void main() {
  test(
    "the app finds whose session is saved before the core opens it",
    () async {
      final Directory dir = Directory.systemTemp.createTempSync("loom-record");
      addTearDown(() => dir.deleteSync(recursive: true));
      check(await readSessionRecord(dir.path)).isNull();
      final String record = jsonEncode({
        "homeserver": "https://matrix.example.org/",
        "user_id": "@quill:example.org",
        "device_id": "QUILLDEVICE",
        "access_token": "made-up",
        "store": "store-1700000000000-0",
      });
      File("${dir.path}/session.json").writeAsStringSync(record);
      check(await readSessionRecord(dir.path)).equals(record);
      check(await readSavedIdentity(dir.path))
          .equals((user: "@quill:example.org", device: "QUILLDEVICE"));
    },
  );

  // Each sign-in has a store of its own. One that was given up as Loom was
  // closed, or that an older version made, is named by no record.
  test("signing out deletes every store, whoever left it", () async {
    final Directory dir = Directory.systemTemp.createTempSync("loom-record");
    addTearDown(() => dir.deleteSync(recursive: true));
    for (final name in [
      "store",
      "store-1700000000000-0",
      "store-1700000000001-12",
      "store-notes",
      "speech",
    ]) {
      Directory("${dir.path}/$name").createSync();
      File("${dir.path}/$name/keys.db").writeAsStringSync("made-up");
    }
    File("${dir.path}/store.db").writeAsStringSync("made-up");
    await deleteStores(dir);
    final List<String> left = [
      for (final f in dir.listSync()) f.path.split(Platform.pathSeparator).last,
    ]..sort();
    check(left).deepEquals(["speech", "store-notes", "store.db"]);
  });

  // A record cut off while it was written holds the tokens as well.
  test("signing out leaves no unfinished record behind", () async {
    final Directory dir = Directory.systemTemp.createTempSync("loom-record");
    addTearDown(() => dir.deleteSync(recursive: true));
    for (final name in [
      "session.json.12-0.new",
      "session.json.core.new",
      "store.db",
    ]) {
      File("${dir.path}/$name").writeAsStringSync("made-up");
    }
    await deleteUnfinishedRecords(dir);
    check(dir.listSync().map((f) => f.uri.pathSegments.last))
        .deepEquals(["store.db"]);
  });
}
