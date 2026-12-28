import "dart:io";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_spike/src/rust/api/loom.dart" as rust;
import "package:loom_ui_shell/src/features/push/application/matrix_delivery.dart";
import "package:loom_ui_shell/src/features/session/data/live_session.dart";

class _Session extends Fake implements rust.LoomSession {
  @override
  Future<String> userId() async => "@one:example.org";
}

void main() {
  test("delivery belongs to both the login and its device", () {
    final String id = matrixDeliveryScope("@one:example.org", "A");
    check(id).equals(matrixDeliveryScope("@one:example.org", "A"));
    check(id == matrixDeliveryScope("@two:example.org", "A")).isFalse();
    check(id == matrixDeliveryScope("@one:example.org", "B")).isFalse();
    check(RegExp(r"^[0-9a-f]{64}$").hasMatch(id)).isTrue();
  });
  testWidgets(
    "stale readiness never suppresses fallback and explicit off stops Android",
    (t) async {
      const channel = MethodChannel("dev.petalnet.loom/matrix_delivery");
      final TestDefaultBinaryMessenger messenger =
          t.binding.defaultBinaryMessenger;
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
  testWidgets("a delivery Android has shut down reports nothing more", (
    t,
  ) async {
    const channel = MethodChannel("dev.petalnet.loom/matrix_delivery");
    final TestDefaultBinaryMessenger messenger =
        t.binding.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    for (final shutDown in [false, true]) {
      final reports = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == "report") {
          reports.add(call.arguments);
          return true;
        }
        if (shutDown) {
          await messenger.handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(const MethodCall("shutdown")),
            (_) {},
          );
        }
        throw PlatformException(code: "gone");
      });
      await runMatrixDelivery((_) {});
      check(reports).deepEquals([if (!shutDown) "failed"]);
    }
  });
  testWidgets("restore, explicit choice and sign-out use distinct operations", (
    t,
  ) async {
    const service = MethodChannel("dev.petalnet.loom/matrix_delivery");
    const paths = MethodChannel("plugins.flutter.io/path_provider");
    final TestDefaultBinaryMessenger messenger =
        t.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(service, (call) async {
      calls.add(call);
      return true;
    });
    addTearDown(() {
      messenger
        ..setMockMethodCallHandler(service, null)
        ..setMockMethodCallHandler(paths, null);
    });
    await t.runAsync(() async {
      final Directory dir = await Directory.systemTemp.createTemp("delivery");
      try {
        messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
        await Directory("${dir.path}/loom").create();
        await File("${dir.path}/loom/session.json").writeAsString(
          '{"user_id":"@one:example.org","device_id":"A","homeserver":"https://example.org","access_token":"fixture"}',
        );
        final session = LiveSession(_Session(), "@one:example.org");
        await resumeMatrixDelivery(session);
        await resumeMatrixDelivery(session, current: () => false);
        await enableMatrixDelivery(session);
        await stopMatrixDelivery(signingOut: session);
        await resumeMatrixDelivery(session);
        final stale = LiveSession.restoring(
          "@one:example.org",
          "B",
          () async => _Session(),
        )..resumeAfterPaint();
        await resumeMatrixDelivery(stale);
      } finally {
        await dir.delete(recursive: true);
      }
    });
    expect(calls.map((c) => c.method), ["autoEnable", "enable", "signOut"]);
    expect(calls.first.arguments, matrixDeliveryScope("@one:example.org", "A"));
  });
}
