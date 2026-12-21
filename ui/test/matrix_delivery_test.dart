import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/matrix_delivery.dart";

void main() {
  test("delivery belongs to both the login and its device", () {
    final id = matrixDeliveryScope("@one:example.org", "A");
    check(id).equals(matrixDeliveryScope("@one:example.org", "A"));
    check(id == matrixDeliveryScope("@two:example.org", "A")).isFalse();
    check(id == matrixDeliveryScope("@one:example.org", "B")).isFalse();
    check(RegExp(r"^[0-9a-f]{64}$").hasMatch(id)).isTrue();
  });
  testWidgets(
    "stale readiness never suppresses fallback and sign-out asks Android to stop",
    (t) async {
      const channel = MethodChannel("dev.petalnet.loom/matrix_delivery");
      final messenger = t.binding.defaultBinaryMessenger;
      var stopped = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == "disable") {
          stopped = true;
          return true;
        }
        return {"enabled": true, "running": false, "ready": true};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      check((await matrixDeliveryStatus()).ready).isFalse();
      await stopMatrixDelivery();
      check(stopped).isTrue();
    },
  );
}
