import "package:flutter/services.dart";
import "package:flutter/widgets.dart";
import "package:loom_openbubbles_private/adapter.dart";

Future<void> startLocalWorker() async {
  WidgetsFlutterBinding.ensureInitialized();
  final adapter = OpenBubblesAdapter();
  const channel = MethodChannel("dev.petalcat.loom/openbubbles_worker");
  channel.setMethodCallHandler((call) async {
    if (call.method != "request" || call.arguments is! String) {
      throw PlatformException(code: "invalid_request");
    }
    return await adapter.request(call.arguments as String);
  });
  await channel.invokeMethod<void>("ready");
}
