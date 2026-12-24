import "dart:convert";
import "dart:io";

Future<bool> hasSavedSession(String dir) async =>
    File("$dir/session.json").existsSync();

/// The record the core returned from a login, which [writeSessionRecord]
/// saved; null when there is none.
Future<String?> readSessionRecord(String dir) async {
  final file = File("$dir/session.json");
  return file.existsSync() ? await file.readAsString() : null;
}

Future<void> writeSessionRecord(String dir, String record) async {
  await Directory(dir).create(recursive: true);
  await File("$dir/session.json").writeAsString(record, flush: true);
}

/// Select a cache from the same app-private record Rust is about to restore.
/// Never infer an account from whichever preferences were written most recently.
Future<({String user, String device})?> readSavedIdentity(String dir) async {
  try {
    final file = File("$dir/session.json");
    if (await file.length() > 1024 * 1024) return null;
    final Object? record = jsonDecode(await file.readAsString());
    if (record
        case {
          "user_id": final String user,
          "device_id": final String device,
          "homeserver": final String server,
          "access_token": final String token,
        }
        when user.startsWith("@") &&
            user.contains(":") &&
            device.isNotEmpty &&
            server.isNotEmpty &&
            token.isNotEmpty) {
      return (user: user, device: device);
    }
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
  return null;
}

void Function() onPageExit(void Function() save) => () {};
