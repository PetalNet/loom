import "dart:convert";
import "dart:io";

import "package:path_provider/path_provider.dart";

Future<void> purgeStore(String user) async {
  final dir = "${(await getApplicationSupportDirectory()).path}/loom";
  final record = File("$dir/session.json");
  if (record.existsSync()) {
    if ((jsonDecode(await record.readAsString()) as Map)["user_id"] != user) {
      throw StateError("Session changed");
    }
    await record.delete();
  }
  final directory = Directory("$dir/store");
  if (directory.existsSync()) await directory.delete(recursive: true);
}

void finishLogout() {}
