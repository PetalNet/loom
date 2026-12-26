import "dart:io";

import "package:flutter/foundation.dart";
// The generated FRB binding lives in the sibling package, as in
// live_session.dart.
// ignore: implementation_imports
import "package:loom_spike/src/rust/api/loom.dart" as rust;
import "package:path_provider/path_provider.dart";

import "record_owner.dart";

/// Removes what the core (`write_record`), and Loom before it, leave beside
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

final _storeName = RegExp(r"^store(-[-0-9]*)?$");

/// The chats of a network on this device, as the core keeps them.
final _localStore = RegExp(r"^local-[a-z]+\.sqlite3(-wal|-shm)?$");

/// Deletes every store in [folder], keys and all: the one the session used,
/// and any that a sign-in which never finished, or an older version, left.
/// The core gives them their names (`OpenStore`). The chats kept on this
/// device were in the session's rooms, and go with them.
Future<void> deleteStores(Directory folder) async {
  await for (final FileSystemEntity entry in folder.list(followLinks: false)) {
    final String last = entry.path.split(Platform.pathSeparator).last;
    if (entry is Directory && _storeName.hasMatch(last) ||
        entry is File && _localStore.hasMatch(last)) {
      await entry.delete(recursive: true);
    }
  }
}

/// Removes the session [own], which has ended, from this device: its record
/// and every store. If the saved record is another sign-in's, that and its
/// store stay, and only [own]'s store goes.
Future<void> purgeStore(rust.SavedAs own) async => await purgeFolder(
  Directory("${(await getApplicationSupportDirectory()).path}/loom"),
  own,
);

@visibleForTesting
Future<void> purgeFolder(Directory folder, rust.SavedAs own) async {
  if (!folder.existsSync()) return;
  final record = File("${folder.path}/session.json");
  if (record.existsSync()) {
    if (recordOwner(await record.readAsString()) != own) {
      final store = Directory("${folder.path}/${own.store}");
      if (_storeName.hasMatch(own.store) && store.existsSync()) {
        await store.delete(recursive: true);
      }
      return;
    }
    await record.delete();
  }
  // A record being written when the app was killed: it holds the tokens too.
  await deleteUnfinishedRecords(folder);
  // No record names a store any more.
  await deleteStores(folder);
}

void finishLogout() {}
