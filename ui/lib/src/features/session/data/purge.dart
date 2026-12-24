import "dart:convert";
import "dart:io";

import "package:path_provider/path_provider.dart";

import "saved_identity.dart";

/// Removes what [writeSessionRecord] and the core (`keep_record`) leave
/// beside the record when they are cut off.
Future<void> deleteUnfinishedRecords(Directory folder) async {
  await for (final FileSystemEntity file in folder.list()) {
    final String name = file.uri.pathSegments.last;
    if (file is File &&
        name.startsWith("session.json.") &&
        name.endsWith(".new")) {
      await file.delete();
    }
  }
}

Future<void> purgeStore(String user) async {
  final dir = "${(await getApplicationSupportDirectory()).path}/loom";
  final record = File("$dir/session.json");
  if (record.existsSync()) {
    if ((jsonDecode(await record.readAsString()) as Map)["user_id"] != user) {
      throw StateError("Session changed");
    }
    await record.delete();
  }
  // A record being written when the app was killed: it holds the tokens too.
  final folder = Directory(dir);
  if (folder.existsSync()) await deleteUnfinishedRecords(folder);
  final directory = Directory("$dir/store");
  if (directory.existsSync()) await directory.delete(recursive: true);
}

void finishLogout() {}
