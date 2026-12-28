import "dart:io";

import "package:flutter/foundation.dart";
import "package:path_provider/path_provider.dart";

/// The crash LoomApplication.kt wrote down last time, which is then deleted.
Future<String?> takeStoredCrash() async {
  if (defaultTargetPlatform != TargetPlatform.android) return null;
  final Directory dir = await getApplicationSupportDirectory();
  final file = File("${dir.path}/last_crash.json");
  if (!file.existsSync()) return null;
  final String crash = await file.readAsString();
  await file.delete();
  return crash;
}
