import "dart:convert";
import "dart:io";

import "package:path_provider/path_provider.dart";

/// Removes what the core (`keep_record`), and Loom before it, leave beside
/// the record when they are cut off.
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

/// Deletes every store in [folder], keys and all: the one the session used,
/// and any that a sign-in which never finished, or an older version, left.
/// The core gives them their names (`OpenStore`).
Future<void> deleteStores(Directory folder) async {
  final name = RegExp(r"^store(-[-0-9]*)?$");
  await for (final FileSystemEntity entry in folder.list(followLinks: false)) {
    final String last = entry.path.split(Platform.pathSeparator).last;
    if (entry is Directory && name.hasMatch(last)) {
      await entry.delete(recursive: true);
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
  if (!folder.existsSync()) return;
  await deleteUnfinishedRecords(folder);
  // No record names a store any more.
  await deleteStores(folder);
}

void finishLogout() {}
