import "dart:async";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/verification/presentation/verify_sheet.dart";
import "package:material_ui/material_ui.dart";

class _DelayedVerification implements DeviceVerification {
  final flow = Completer<String>();
  int requests = 0;
  int polls = 0;

  @override
  Future<String> requestSelfVerification() {
    requests++;
    return flow.future;
  }

  @override
  Future<VerificationSnapshot> verificationState({required String flowId}) {
    polls++;
    throw StateError("Unexpected poll");
  }

  @override
  Future<String?> incomingVerification() async => null;

  @override
  Future<String> requestUserVerification({required String userId}) =>
      throw StateError("Unexpected request");

  @override
  Future<UserTrust> trustOf({required String userId}) =>
      throw StateError("Unexpected lookup");

  @override
  Future<void> verificationAction({
    required String flowId,
    required VerificationAction action,
  }) async {}
}

void main() {
  testWidgets(
    "slow verification starts once and ignores a late result after closing",
    (t) async {
      final device = _DelayedVerification();
      await t.pumpWidget(
        const MaterialApp(home: Scaffold(body: Text("Account"))),
      );
      final Future<bool> result = t
          .element(find.text("Account"))
          .showVerification(device);
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 3));
      check(device.requests).equals(1);
      await t.tap(find.text("Cancel"));
      await t.pumpAndSettle();
      check(await result).isFalse();
      device.flow.complete("late");
      await t.pump();
      check(device.polls).equals(0);
      check(t.takeException()).isNull();
    },
  );
}
