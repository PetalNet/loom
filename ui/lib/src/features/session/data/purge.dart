import "dart:io";

import "package:path_provider/path_provider.dart";

Future<void> purgeStore(String user) async {
  final directory = Directory(
    "${(await getApplicationSupportDirectory()).path}/loom/store",
  );
  if (directory.existsSync()) await directory.delete(recursive: true);
}

void finishLogout() {}
