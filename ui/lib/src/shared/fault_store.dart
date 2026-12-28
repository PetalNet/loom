import "dart:io";

import "package:flutter/foundation.dart";
import "package:path_provider/path_provider.dart";

import "kept_faults.dart";

/// The files Android's native side and the app share for error reports (#96):
/// see FaultSpool.kt.
class FaultStore implements KeptFaults {
  const new();

  Future<Directory?> _files() async =>
      defaultTargetPlatform == TargetPlatform.android
      ? await getApplicationSupportDirectory()
      : null;

  @override
  Future<List<String>> take() async {
    final Directory? dir = await _files();
    if (dir == null) return const [];
    final spool = Directory("${dir.path}/faults");
    final kept = <File>[
      File("${dir.path}/last_crash.json"),
      if (spool.existsSync())
        ...spool.listSync().whereType<File>().where(
          (f) => f.path.endsWith(".json"),
        ),
    ];
    final taken = <String>[];
    for (final file in kept) {
      if (!file.existsSync()) continue;
      taken.add(await file.readAsString());
      await file.delete();
    }
    return taken;
  }

  /// The crash handler and the `:openbubbles` process read this file, not the
  /// setting, which that process would go on seeing as it first was.
  @override
  Future<void> mark({required bool on}) async {
    final Directory? dir = await _files();
    if (dir == null) return;
    final marker = File("${dir.path}/reports_on");
    if (on) {
      await marker.create();
    } else if (marker.existsSync()) {
      await marker.delete();
    }
  }
}
