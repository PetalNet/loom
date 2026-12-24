import "dart:convert";
import "dart:io";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/session/data/purge.dart";
import "package:loom_ui_shell/src/features/session/data/saved_identity.dart";

// An OAuth session's record is rewritten each time its tokens are renewed
// (#255). Each write replaces the file whole, so a reader never finds half
// of one, and nothing is left beside it.
void main() {
  test("a renewed record replaces the saved one whole", () async {
    final Directory dir = Directory.systemTemp.createTempSync("loom-record");
    addTearDown(() => dir.deleteSync(recursive: true));
    String record(String access, String refresh) => jsonEncode({
      "homeserver": "https://matrix.example.org/",
      "user_id": "@quill:example.org",
      "device_id": "QUILLDEVICE",
      "access_token": access,
      "refresh_token": refresh,
      "client_id": "loom-client",
      "store": "store",
    });

    check(await readSessionRecord(dir.path)).isNull();
    await writeSessionRecord(dir.path, record("first-access", "first-refresh"));
    await Future.wait([
      for (var i = 0; i < 8; i++)
        writeSessionRecord(dir.path, record("access-$i", "refresh-$i")),
    ]);
    final saved = jsonDecode((await readSessionRecord(dir.path))!) as Map;
    check(saved["access_token"]).isA<String>().startsWith("access-");
    check(saved["refresh_token"])
        .equals("refresh-${(saved["access_token"] as String).split("-").last}");
    check(dir.listSync().map((f) => f.uri.pathSegments.last))
        .deepEquals(["session.json"]);
    // The app still finds whose session it is before the core restores it.
    check(await readSavedIdentity(dir.path))
        .equals((user: "@quill:example.org", device: "QUILLDEVICE"));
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
