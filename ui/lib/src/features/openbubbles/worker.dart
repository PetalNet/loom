import "dart:async";
import "dart:convert";

import "package:flutter/foundation.dart";
import "package:flutter/services.dart";
import "package:flutter/widgets.dart";
import "package:loom_openbubbles_private/adapter.dart";

import "../../shared/error_reports.dart";

Future<void> startLocalWorker() async {
  WidgetsFlutterBinding.ensureInitialized();
  const alerts = MethodChannel("dev.petalcat.loom/openbubbles");
  const channel = MethodChannel("dev.petalcat.loom/openbubbles_worker");
  // This engine has no plugins, so it can't read the error report setting.
  // It sends nothing: its service keeps what broke, only while reports are
  // on, and the app sends it (#96).
  void keep(Object error, StackTrace? stack) {
    if (!reports.available) return;
    unawaited(
      channel
          .invokeMethod<void>("fault", jsonEncode(workerFault(error, stack)))
          .catchError((Object _) {}),
    );
  }

  PlatformDispatcher.instance.onError = (error, stack) {
    keep(error, stack);
    return false;
  };
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    if (!details.silent) keep(details.exception, details.stack);
  };
  Future<void> notify(Map<String, Object?> message) async {
    try {
      await alerts.invokeMethod<Object?>("alertsIncoming", message);
    } on Object {
      // The OS may refuse notification delivery. Receiving must continue.
    }
  }

  final adapter = OpenBubblesAdapter(
    backgroundAllowed: () async =>
        await alerts.invokeMethod<bool>("alertsBackgroundEnabled") ?? false,
    onIncoming: (message) => unawaited(notify(message)),
  );
  channel.setMethodCallHandler((call) async {
    if (call.method != "request" || call.arguments is! String) {
      throw PlatformException(code: "invalid_request");
    }
    // A handler's error goes back to the caller, past the handlers above.
    try {
      return await adapter.request(call.arguments as String);
    } on PlatformException {
      rethrow;
    } on Object catch (error, stack) {
      keep(error, stack);
      rethrow;
    }
  });
  await channel.invokeMethod<void>("ready");
}
