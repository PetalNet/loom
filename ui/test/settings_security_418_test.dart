import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/settings_rows.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/account_service.dart";
import "package:loom_ui_shell/src/features/settings/presentation/account_sessions.dart";
import "package:loom_ui_shell/src/features/settings/presentation/security_page.dart";
import "package:loom_ui_shell/src/features/settings/presentation/settings_page.dart";
import "package:loom_ui_shell/src/features/verification/presentation/verification_page.dart";
import "package:material_ui/material_ui.dart";

/// A session whose device the test verifies, or whose check it breaks.
class _Session extends MockLoom {
  bool verified = false;
  bool broken = false;

  @override
  Future<E2eeStatus> e2EeStatus() async => broken
      ? throw StateError("offline")
      : E2eeStatus(
          deviceId: "WRENPHONE",
          recovery: "Enabled",
          backup: "Enabled",
          crossSigningComplete: verified,
          deviceVerified: verified,
          hasIdentity: true,
        );
}

class _Service extends Fake implements AccountService {
  @override
  Future<List<AccountRow>> devices() async => [
    {"id": "WRENPHONE", "name": "Pocket phone", "current": true, "seen": null},
    {"id": "WRENDESK", "name": "Desk laptop", "current": false, "seen": null},
  ];

  @override
  Future<Map<String, String?>> devicePages(List<String> ids) async => {};
}

Future<void> _settings(
  WidgetTester t, {
  _Session? session,
  bool service = true,
  double width = 390,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, 1600);
  addTearDown(t.view.reset);
  final _Session shown = session ?? _Session();
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        ...previewOverrides(shown),
        if (service) accountServiceProvider.overrideWith((_, _) => _Service()),
      ],
      child: const MaterialApp(home: SettingsPage()),
    ),
  );
  // A wide window opens on the account page, whose sync indicator spins for
  // the preview's contacts: they never sync, so it would never settle.
  await t.pump();
  await t.pump(const Duration(seconds: 1));
}

Future<void> _tap(WidgetTester t, Finder what) async {
  await t.tap(what);
  await t.pumpAndSettle();
}

/// The row [title] of the Settings list.
Finder _listed(String title) => find.byWidgetPredicate(
  (w) => w is ListTile && (w.title as Text?)?.data == title,
);
Finder _row(String title) => find.widgetWithText(SettingsRow, title);

void main() {
  for (final width in [390.0, 1100.0]) {
    testWidgets("Security holds verification, backup, recovery and devices, "
        "and Back from each returns to it, at $width wide", (t) async {
      await _settings(t, width: width);
      await _tap(t, _listed("Security"));
      check(find.widgetWithText(AppBar, "Security")).findsOne();
      check(find.text("Key backup Enabled · Recovery Enabled")).findsOne();
      check(find.text("2 signed in")).findsOne();
      for (final (String row, Type page) in [
        ("This device isn’t verified", VerificationPage),
        ("Devices", AccountSessions),
      ]) {
        for (final system in [true, false]) {
          await _tap(t, _row(row));
          check(because: row, find.byType(page)).findsOne();
          if (system) {
            await t.binding.handlePopRoute();
          } else {
            await t.tap(find.byTooltip("Back"));
          }
          await t.pumpAndSettle();
          check(because: row, find.byType(page)).findsNothing();
          check(because: row, find.byType(SecurityPage)).findsOne();
        }
      }
    });
  }

  testWidgets("without an account service, Security has no Devices", (t) async {
    await _settings(t, service: false);
    check(find.text("This device isn’t verified")).findsOne();
    await _tap(t, _listed("Security"));
    check(_row("This device isn’t verified")).findsOne();
    check(find.text("Devices")).findsNothing();
  });

  testWidgets("the Settings list says that this device isn't verified, and "
      "stops once it is", (t) async {
    final session = _Session();
    await _settings(t, session: session);
    Finder says(String detail) =>
        find.descendant(of: _listed("Security"), matching: find.text(detail));
    check(says("This device isn’t verified")).findsOne();

    // From a search straight to the verification page.
    await t.enterText(find.byType(TextField).first, "verification");
    await t.pumpAndSettle();
    await _tap(t, _listed("Device verification"));
    session.verified = true;
    await t.pageBack();
    await t.pumpAndSettle();
    check(says("Verification, recovery and devices")).findsOne();

    // The page asks again as it opens, and the row says the same.
    session.verified = false;
    await _tap(t, _listed("Security"));
    check(_row("This device isn’t verified")).findsOne();
    await t.pageBack();
    await t.pumpAndSettle();
    check(says("This device isn’t verified")).findsOne();
  });

  testWidgets("a check that fails is not taken for a verified device", (
    t,
  ) async {
    await _settings(t, session: _Session()..broken = true);
    check(find.text("Couldn’t check this device")).findsOne();
    await _tap(t, _listed("Security"));
    check(_row("Device verification")).findsOne();
    check(find.text("Couldn’t check. Open to verify or restore.")).findsOne();
  });

  testWidgets("Search finds the page that holds each security setting", (
    t,
  ) async {
    await _settings(t);
    for (final (String words, String page) in [
      ("security", "Security"),
      ("encryption", "Security"),
      ("verification", "Security"),
      ("verification", "Device verification"),
      ("recovery", "Security"),
      ("devices", "Security"),
      ("sessions", "Security"),
      ("advanced", "About"),
      ("sign out", "Account & devices"),
    ]) {
      await t.enterText(find.byType(TextField).first, words);
      await t.pumpAndSettle();
      check(because: "$words: $page", _listed(page)).findsOne();
    }
    // The account page no longer answers for what left it.
    for (final moved in ["security", "recovery", "sessions", "revoke"]) {
      await t.enterText(find.byType(TextField).first, moved);
      await t.pumpAndSettle();
      check(because: moved, _listed("Account & devices")).findsNothing();
    }
  });
}
