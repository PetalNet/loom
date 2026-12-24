import "dart:io";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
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
    hasIdentity: true,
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
        ProviderScope(
          key: ObjectKey(session),
          overrides: [accountProvider.overrideWithBuild((_, _) => session)],
          child: const MaterialApp(home: VerificationPage()),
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
    check(find.text("Profile, sync, security and devices").evaluate())
        .isNotEmpty();
    await t.tap(find.text("Account & devices"));
    await t.pumpAndSettle();
    check(find.byType(AccountDevices).evaluate()).isNotEmpty();
  });

  test("the fixture account takes no pushes", () {
    check(MockLoom().receivesPushes).isFalse();
  });

  test("the fixture account keeps nothing on the device", () {
    check(MockLoom().storesOnDevice).isFalse();
  });

  testWidgets("the preview has no iMessage account of the device's own", (
    t,
  ) async {
    final session = MockLoom();
    final scope = ProviderContainer(overrides: previewOverrides(session));
    addTearDown(scope.dispose);
    check(scope.read(localIMessageProvider)).isFalse();
    final plain = ProviderContainer();
    addTearDown(plain.dispose);
    check(plain.read(localIMessageProvider)).equals(localAndroid);
  });

  test("no screen asks whether it is the offline preview", () {
    final hits = <String>[];
    for (final FileSystemEntity file in Directory(
      "lib",
    ).listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith(".dart")) continue;
      final String path = file.path.replaceAll(r"\", "/");
      if (!path.contains("/presentation/") &&
          !path.contains("/app/") &&
          !path.contains("/components/")) {
        continue;
      }
      final List<String> lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].trimLeft().startsWith("//")) continue;
        if (lines[i].contains("offlinePreviewProvider")) {
          hits.add("$path:${i + 1}: ${lines[i]}");
        }
      }
    }
    check(because: hits.join("\n"), hits).isEmpty();
  });
}
