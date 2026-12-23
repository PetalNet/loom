import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/presentation/account_devices.dart";
import "package:loom_ui_shell/src/features/settings/presentation/settings_page.dart";
import "package:loom_ui_shell/src/features/verification/presentation/verification_page.dart";
import "package:material_ui/material_ui.dart";

/// A fixture account whose device is already trusted.
class _Trusted extends MockLoom {
  @override
  Future<E2eeStatus> e2EeStatus() async => const E2eeStatus(
    deviceId: "FIXTURE",
    recovery: "enabled",
    backup: "enabled",
    crossSigningComplete: true,
    deviceVerified: true,
  );
}

void main() {
  // #337: screens show what the session says, never a preview's own words.
  testWidgets("verification is titled by the session's trust", (t) async {
    for (final (session, title) in [
      (MockLoom(), "Device not verified"),
      (_Trusted(), "Device verified"),
    ]) {
      await t.pumpWidget(
        MaterialApp(
          key: ObjectKey(session),
          home: VerificationPage(session: session),
        ),
      );
      await t.pumpAndSettle();
      check(find.text(title).evaluate()).isNotEmpty();
      check(find.text("Preview device").evaluate()).isEmpty();
    }
  });

  testWidgets("the preview's settings open the same account page", (t) async {
    final session = MockLoom();
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(home: SettingsPage(session: session)),
      ),
    );
    await t.pumpAndSettle();
    check(find.text("Preview sign-in").evaluate()).isEmpty();
    check(
      find.text("Profile, sessions and verification").evaluate(),
    ).isNotEmpty();
    await t.tap(find.text("Account & devices"));
    await t.pumpAndSettle();
    check(find.byType(AccountDevices).evaluate()).isNotEmpty();
  });

  test("the fixture account takes no pushes", () {
    check(MockLoom().receivesPushes).isFalse();
  });
}
