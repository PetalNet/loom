import "dart:async";
import "dart:convert";

import "package:crypto/crypto.dart";
import "package:flutter/services.dart";
import "package:flutter_local_notifications/flutter_local_notifications.dart";
import "package:path_provider/path_provider.dart";

import "live.dart";
import "push.dart";
import "src/features/session/data/saved_identity.dart"
    if (dart.library.js_interop) "src/features/session/data/saved_identity_web.dart";

const _delivery = MethodChannel("dev.petalnet.loom/matrix_delivery");

String matrixDeliveryScope(String user, String device) =>
    sha256.convert(utf8.encode(jsonEncode([user, device]))).toString();

Future<({String scope, String user})?> _identity() async {
  final directory = await getApplicationSupportDirectory();
  final login = await readSavedIdentity("${directory.path}/loom");
  if (login == null) return null;
  return (
    scope: matrixDeliveryScope(login.user, login.device),
    user: login.user,
  );
}

typedef MatrixDeliveryStatus = ({bool enabled, bool running, bool ready});

Future<MatrixDeliveryStatus> matrixDeliveryStatus() async {
  final result = await _delivery.invokeMapMethod<String, Object?>("status");
  if (result == null) throw StateError("No delivery status");
  final running = result["running"] == true;
  final ready = running && result["ready"] == true;
  return (enabled: result["enabled"] == true, running: running, ready: ready);
}

Future<void> stopMatrixDelivery() async {
  if (!pushSupported) return;
  try {
    if (await _delivery.invokeMethod<bool>("disable") != true) {
      throw StateError("Android did not stop the connection");
    }
  } on MissingPluginException {
    // There is no service on platforms without the Android host.
  }
}

Future<bool> enableMatrixDelivery(LiveSession session) async {
  if (!pushSupported) return false;
  final notifications = FlutterLocalNotificationsPlugin()
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
  if (await notifications?.requestNotificationsPermission() != true) {
    return false;
  }
  final id = await _identity();
  if (id == null || id.user != session.userId()) return false;
  if (await _delivery.invokeMethod<bool>("foregroundStartAllowed") != true) {
    return false;
  }
  return await _delivery.invokeMethod<bool>("enable", id.scope) ?? false;
}

/// Called only by Android's dedicated engine in the main application process.
/// Rust shares the existing client, encryption store and sync loop.
Future<void> runMatrixDelivery(
  void Function(NotificationResponse) action,
) async {
  var closed = false;
  StreamSubscription<String>? sync;
  StreamSubscription<Object?>? notices;
  Future<void> report(String state) async {
    if (closed) return;
    try {
      await _delivery.invokeMethod<bool>("report", state);
    } on PlatformException {
      // The Android owner may already be shutting down.
    } on MissingPluginException {
      // The channel was detached on shutdown.
    }
  }

  _delivery.setMethodCallHandler((call) async {
    if (call.method != "shutdown") throw MissingPluginException();
    closed = true;
    await notices?.cancel();
    await sync?.cancel();
    return true;
  });
  try {
    final scope = await _delivery.invokeMethod<String>("ready");
    final id = await _identity();
    if (id == null || id.scope != scope) {
      await report("signedOut");
      return;
    }
    await initPush(action, distributor: false);
    if (closed) return;
    final session = await LiveSession.restore();
    if (closed) return;
    if (session == null ||
        session.userId() != id.user ||
        (await _identity())?.scope != scope) {
      await report("signedOut");
      return;
    }
    if (closed) return;
    notices = listenAndroidNotices(
      session,
      active: () async {
        if (closed) return false;
        try {
          return await _delivery.invokeMethod<bool>("foreground") == false &&
              (await _identity())?.scope == scope &&
              !closed;
        } on Object {
          return false;
        }
      },
    );
    sync = session.startSync().listen(
      (state) {
        if (state == "synced") {
          unawaited(report("connected"));
        } else if (state != "running") {
          unawaited(report("offline"));
        }
      },
      onError: (Object _) => unawaited(report("offline")),
      onDone: () => unawaited(report("failed")),
    );
  } on Object {
    await report("failed");
  }
}
