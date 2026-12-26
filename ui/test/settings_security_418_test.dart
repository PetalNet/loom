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

  /// The list's rows, in groups: each starts and ends in the large corners.
  List<List<String>> groups(WidgetTester t) {
    final found = <List<String>>[];
    double? under;
    var ends = true;
    for (final Element row in find.byType(ListTile).evaluate()) {
      final Finder tile = find.byWidget(row.widget);
      final Finder card = find
          .ancestor(of: tile, matching: find.byType(Material))
          .first;
      final corners = t.widget<Material>(card).borderRadius! as BorderRadius;
      final Rect at = t.getRect(card);
      final starts = corners.topLeft.x == 22;
      if (under != null) {
        // The gap says the same as the corners on both its sides.
        check(at.top - under).equals(starts ? 14 : 2);
        check(ends).equals(starts);
      }
      under = at.bottom;
      if (starts) found.add([]);
      found.last.add(((row.widget as ListTile).title! as Text).data!);
      ends = corners.bottomLeft.x == 22;
    }
    check(ends).isTrue();
    return found;
  }

  testWidgets("the Settings list keeps its order and its groups", (t) async {
    await _settings(t);
    const order = [
      ["Account & devices", "Chat accounts", "Bridges"],
      ["Chats", "Notifications", "Appearance"],
      ["Privacy", "Security"],
      ["About"],
    ];
    check(groups(t)).deepEquals(order);
    // Nothing to look for is not a search.
    await t.enterText(find.byType(TextField).first, "  ");
    await t.pumpAndSettle();
    check(groups(t)).deepEquals(order);
    // What a search finds is one group, with one start and one end.
    for (final words in ["a", "privacy", "devices", "swipe"]) {
      await t.enterText(find.byType(TextField).first, words);
      await t.pumpAndSettle();
      check(because: words, groups(t)).length.equals(1);
    }
  });

  testWidgets("every page of its own can be found by its name", (t) async {
    await _settings(t);
    for (final page in [
      "Account & devices",
      "Chat accounts",
      "Bridges",
      "Chats",
      "Notifications",
      "Background delivery",
      "Appearance",
      "Privacy",
      "Ignored people",
      "Security",
      "Device verification",
      "Swipe actions",
      "Reactions",
      "About",
    ]) {
      await t.enterText(find.byType(TextField).first, page);
      await t.pumpAndSettle();
      check(because: page, _listed(page)).findsOne();
    }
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
