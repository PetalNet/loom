import "dart:convert";
import "dart:typed_data";

import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show ProviderFamily;
// The generated FRB binding lives in the sibling package, as in
// live_session.dart.
// ignore: implementation_imports
import "package:loom_spike/src/rust/api/loom.dart" show SavedAs;

import "../../push/application/matrix_delivery.dart";
import "../../session/data/live_session.dart";
import "../../session/domain/session.dart";

typedef AccountRow = Map<String, Object?>;

/// What the account pages ask the signed-in Matrix account for: its profile
/// and its devices. The offline preview has none, so its pages hide these.
abstract class AccountService {
  /// `name`, `server` and `device`.
  Future<AccountRow> profile();

  /// One row per signed-in device: `id`, `name`, `current` and `seen`
  /// (milliseconds since the epoch). On an account that signed in with OAuth
  /// another device's row is `elsewhere`: it is signed out on a page of the
  /// server's, which [devicePages] asks for.
  Future<List<AccountRow>> devices();

  /// Where the server signs each of the devices [ids] out, by ID; null when
  /// it names no page for that. Throws when it could not be asked.
  Future<Map<String, String?>> devicePages(List<String> ids);
  Future<void> setName(String name);
  Future<void> setPhoto(Uint8List bytes);
  Future<void> renameDevice(String id, String name);

  /// One step of signing another device out. The answer's `stage` is "done"
  /// or the sign-in step the server asks for next, with its `session`. A
  /// step in the browser has its `page` too, and goes on with the session
  /// alone once the person has approved it there.
  Future<AccountRow> revoke(
    String id, {
    String? challenge,
    String? password,
    bool dummy = false,
  });

  /// Ends this device's session on the homeserver, the one step of signing
  /// out that needs the server. Throws while the server hasn't confirmed it.
  Future<void> signOut();

  /// Which saved session record is this session's own.
  Future<SavedAs> savedAs();
}

/// A signed-in session's own service, or null for the offline preview.
final ProviderFamily<AccountService?, LoomSession> accountServiceProvider =
    Provider.autoDispose.family<AccountService?, LoomSession>(
      (_, session) =>
          session is LiveSession ? LiveAccountService(session) : null,
    );

class LiveAccountService implements AccountService {
  const new(this.session);
  final LiveSession session;

  @override
  Future<AccountRow> profile() async =>
      jsonDecode(await (await session.ready).accountProfile()) as AccountRow;

  @override
  Future<List<AccountRow>> devices() async => (jsonDecode(
    await (await session.ready).accountDevices(),
  ) as List<Object?>).cast<AccountRow>();

  @override
  Future<Map<String, String?>> devicePages(List<String> ids) async =>
      (jsonDecode(
        await (await session.ready).accountDevicePages(ids: ids),
      ) as Map<String, Object?>).cast<String, String?>();

  @override
  Future<void> setName(String name) async =>
      await (await session.ready).updateDisplayName(name: name);

  @override
  Future<void> setPhoto(Uint8List bytes) async =>
      await (await session.ready).updateAvatar(bytes: bytes);

  @override
  Future<void> renameDevice(String id, String name) async =>
      await (await session.ready).renameSession(id: id, name: name);

  @override
  Future<AccountRow> revoke(
    String id, {
    String? challenge,
    String? password,
    bool dummy = false,
  }) async => jsonDecode(
    await (await session.ready).revokeSession(
      id: id,
      session: challenge,
      password: password,
      dummy: dummy,
    ),
  ) as AccountRow;

  @override
  Future<void> signOut() async {
    try {
      await stopMatrixDelivery(signingOut: session);
    } on Object {
      // Never strand a user in a session. The service also checks scope.
    }
    await LiveSession.checkEnded(await session.ready);
    // The core keeps no renewed record from here on, or again if this fails.
    await (await session.ready).logoutHere();
    // One it handed over before that must not outlive the sign-out.
    await LiveSession.stopKeepingRecord();
  }

  @override
  Future<SavedAs> savedAs() async => await (await session.ready).savedAs();
}
