import "dart:convert";
import "dart:io";

// The generated FRB binding lives in the sibling package, as in
// live_session.dart.
// ignore: implementation_imports
import "package:loom_spike/src/rust/api/loom.dart" as rust;

Future<bool> hasSavedSession(String dir) async =>
    File("$dir/session.json").existsSync();

/// The record of the last sign-in, as the core keeps it; null when there is
/// none.
Future<String?> readSessionRecord(String dir) async {
  final file = File("$dir/session.json");
  return file.existsSync() ? await file.readAsString() : null;
}

/// Keeps the record a login returned. The core writes it, as it does each
/// time an OAuth session's tokens are renewed (#255): whole, and readable by
/// this user only. Then it deletes the keys of the device this one replaces,
/// and never before: until here the sign-in could still fail.
Future<void> writeSessionRecord(String dir, String record) =>
    rust.keepSignIn(dataDir: dir, record: record);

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

/// Web only: another tab saved the session record. Here there are no other
/// tabs.
void Function() onSessionRecordSaved(
  String dir,
  void Function(String record) saved,
) => () {};

/// Web only: another tab goes on with this session. Here there is none.
void openAgain() {}
