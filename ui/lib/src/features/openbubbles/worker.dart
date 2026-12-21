import "dart:async";

import "package:flutter/services.dart";
import "package:flutter/widgets.dart";
import "package:loom_openbubbles_private/adapter.dart";

Future<void> startLocalWorker() async {
  WidgetsFlutterBinding.ensureInitialized();
  const alerts = MethodChannel("dev.petalcat.loom/openbubbles");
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
  const channel = MethodChannel("dev.petalcat.loom/openbubbles_worker");
  channel.setMethodCallHandler((call) async {
    if (call.method != "request" || call.arguments is! String) {
      throw PlatformException(code: "invalid_request");
    }
    return await adapter.request(call.arguments as String);
  });
  await channel.invokeMethod<void>("ready");
}
