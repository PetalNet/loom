import "dart:async";
import "dart:convert";

import "package:crypto/crypto.dart";
import "package:flutter/services.dart";
import "package:flutter/widgets.dart";
import "package:flutter_local_notifications/flutter_local_notifications.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:path_provider/path_provider.dart";

import "../../../shared/error_reports.dart";
import "../../openbubbles/application/alerts.dart";
import "../../openbubbles/application/network.dart";
import "../../session/data/live_session.dart";
import "../../session/data/saved_identity.dart"
    if (dart.library.js_interop) "../../session/data/saved_identity_web.dart";
import "../../session/domain/session.dart" show LoomSession;
import "push.dart";

const _delivery = MethodChannel("dev.petalnet.loom/matrix_delivery");

Future<bool> backgroundDeliveryEnabled() async {
  final bool? enabled = await _delivery.invokeMethod<bool>("globalEnabled");
  if (enabled == null) throw StateError("No delivery preference");
  return enabled;
}

/// Only change the device gate. Each connection keeps its own opt-out and
/// registration, including when the gate is changed during a reconnect.
Future<void> setBackgroundDelivery(
  bool enabled,
  LoomSession? session,
  WidgetRef ref,
) async {
  final OpenBubblesNetwork? local = enabled
      ? ref.read(openBubblesProvider)
      : null;
  if (await _delivery.invokeMethod<bool>("setGlobalEnabled", enabled) != true) {
    throw StateError("Could not update background delivery");
  }
  if (!enabled) {
    if (await setIMessageBackground(false)) {
      throw StateError("Local connection still running");
    }
    return;
  }
  if (session is LiveSession) {
    unawaited(resumeMatrixDelivery(session));
  }
  await local?.resumeBackground();
}

String matrixDeliveryScope(String user, String device) =>
    sha256.convert(utf8.encode(jsonEncode([user, device]))).toString();

String? _supportDirPath;

Future<({String scope, String user})?> matrixDeliveryIdentity() async {
  final String dir = _supportDirPath ??=
      (await getApplicationSupportDirectory()).path;
  final ({String device, String user})? login = await readSavedIdentity(
    "$dir/loom",
  );
  if (login == null) return null;
  return (
    scope: matrixDeliveryScope(login.user, login.device),
    user: login.user,
  );
}

typedef MatrixDeliveryStatus = ({
  bool enabled,
  bool running,
  bool ready,
  bool pinned,
  bool disabled,
});

Future<MatrixDeliveryStatus> matrixDeliveryStatus() async {
  final Map<String, Object?>? result = await _delivery
      .invokeMapMethod<String, Object?>("status");
  if (result == null) throw StateError("No delivery status");
  final running = result["running"] == true;
  final bool ready = running && result["ready"] == true;
  return (
    pinned: result["pinned"] == true,
    disabled: result["disabled"] == true,
    enabled: result["enabled"] == true,
    running: running,
    ready: ready,
  );
}

// An asynchronous restore or resume must not re-enable a logging-out session.
// The marker follows this exact session, even if the same user signs in again.
final _signingOut = Expando<bool>();

Future<void> stopMatrixDelivery({LiveSession? signingOut}) async {
  if (!pushSupported) return;
  if (signingOut != null) _signingOut[signingOut] = true;
  try {
    final method = signingOut == null ? "disable" : "signOut";
    if (await _delivery.invokeMethod<bool>(method) != true) {
      throw StateError("Android did not stop the connection");
    }
  } on MissingPluginException {
    // There is no service on platforms without the Android host.
  }
}

void recoverMatrixDelivery(LiveSession session) {
  _signingOut[session] = null;
  if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
    unawaited(resumeMatrixDelivery(session));
  }
}

/// The activity is the only owner allowed to enroll a new login. Boot and
/// headless engines may only restart an already enrolled account.
Future<bool> enableMatrixDelivery(
  LiveSession session, {
  bool automatic = false,
  bool battery = false,
  bool Function()? current,
}) async {
  if (!pushSupported || _signingOut[session] == true) return false;
  final ({String scope, String user})? id = await matrixDeliveryIdentity();
  if (id == null || id.user != session.userId()) return false;
  final String? device = session.restoringDeviceId;
  if (device != null && id.scope != matrixDeliveryScope(id.user, device)) {
    return false;
  }
  final bool push = (automatic || battery) && await recentRemotePush();
  if (_signingOut[session] == true || current?.call() == false) return false;
  return await _delivery.invokeMethod<bool>(
        battery
            ? (push ? "batteryPush" : "battery")
            : automatic
            ? (push ? "autoPush" : "autoEnable")
            : "enable",
        id.scope,
      ) ??
      false;
}

Future<void> resumeMatrixDelivery(
  LiveSession session, {
  bool Function()? current,
}) async {
  if (!pushSupported) return;
  try {
    await session.ready;
    await enableMatrixDelivery(session, automatic: true, current: current);
  } on Object {
    // A later resume retries. The UI and UnifiedPush remain independent.
  }
}

/// Keeps the account's sync going for [runMatrixDelivery], and reports how
/// it does. Nobody is using Loom for it, so it never shows them as online.
@visibleForTesting
StreamSubscription<String> deliverySync(
  LiveSession session,
  Future<void> Function(String state) report,
) => session.startUnattendedSync().listen(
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
    final String? scope = await _delivery.invokeMethod<String>("ready");
    final ({String scope, String user})? id = await matrixDeliveryIdentity();
    if (id == null || id.scope != scope) {
      await report("signedOut");
      return;
    }
    await initPush(action, distributor: false);
    if (closed) return;
    final LiveSession? session = await LiveSession.restore();
    if (closed) return;
    if (session == null ||
        session.userId() != id.user ||
        (await matrixDeliveryIdentity())?.scope != scope) {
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
              (await matrixDeliveryIdentity())?.scope == scope &&
              !closed;
        } on Object {
          return false;
        }
      },
    );
    sync = deliverySync(session, report);
  } on Object catch (error, stack) {
    reports.capture(error, stack);
    await report("failed");
  }
}
