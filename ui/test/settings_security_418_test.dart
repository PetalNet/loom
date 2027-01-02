import "dart:async";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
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
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

/// A session whose device the test verifies, or whose check it breaks.
class _Session extends MockLoom {
  bool verified = false;
  bool broken = false;
  KeyUpload upload = const KeyUpload(state: KeyUploadState.done, left: 0);

  @override
  Stream<KeyUpload> keyUpload() => Stream.value(upload);

  /// While set and unfinished, a check has no answer.
  Completer<void>? slow;

  @override
  Future<E2eeStatus> e2EeStatus() async {
    await slow?.future;
    if (broken) throw StateError("offline");
    return E2eeStatus(
      deviceId: "WRENPHONE",
      recovery: "Enabled",
      backup: "Enabled",
      crossSigningComplete: verified,
      deviceVerified: verified,
      hasIdentity: true,
    );
  }
}

class _Service extends Fake implements AccountService {
  static const List<AccountRow> both = [
    {"id": "WRENPHONE", "name": "Pocket phone", "current": true, "seen": null},
    {"id": "WRENDESK", "name": "Desk laptop", "current": false, "seen": null},
  ];

  /// When set, each request for the devices waits here for its answer.
  List<Completer<List<AccountRow>>>? asked;

  @override
  Future<List<AccountRow>> devices() async {
    final List<Completer<List<AccountRow>>>? waiting = asked;
    if (waiting == null) return both;
    final answer = Completer<List<AccountRow>>();
    waiting.add(answer);
    return await answer.future;
  }

  @override
  Future<Map<String, String?>> devicePages(List<String> ids) async => {};
}

Future<void> _settings(
  WidgetTester t, {
  _Session? session,
  bool service = true,
  _Service? account,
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
        if (service)
          accountServiceProvider.overrideWith((_, _) => account ?? _Service()),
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
  for (final width in [390.0, 1150.0]) {
    testWidgets("search opens the requested setting at $width", (t) async {
      await _settings(t, width: width);
      for (final (term, label) in [
        ("typing", "Share typing activity"),
        ("join events", "Show room events"),
        ("local test", "Send local test"),
        ("what's new", "What’s new"),
      ]) {
        await t.enterText(find.byType(TextField).first, term);
        await t.pump(const Duration(milliseconds: 500));
        check(_listed(label)).findsOne();
        await _tap(t, _listed(label));
        check(_row(label)).findsOne();
        if (width < 500) {
          await t.pageBack();
          await t.pumpAndSettle();
        } else {
          check(t.widget<ListTile>(_listed(label)).selected).isTrue();
        }
        check(
          t.widget<TextField>(find.byType(TextField).first).controller?.text,
        ).equals(term);
      }
    });
  }

  testWidgets("mobile fallback only changes when explicitly toggled", (
    t,
  ) async {
    const channel = MethodChannel("dev.petalnet.loom/network");
    final TestDefaultBinaryMessenger messenger =
        t.binding.defaultBinaryMessenger;
    final writes = <bool>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      check(call.method).equals("mobileFallback");
      if (call.arguments case final bool value) writes.add(value);
      return writes.lastOrNull ?? false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await _settings(t);
    for (final term in [
      "wifi",
      "Wi-Fi",
      "mobile data",
      "cellular",
      "fallback",
    ]) {
      await t.enterText(find.byType(TextField).first, term);
      await t.pumpAndSettle();
      check(_listed("Account")).findsNothing();
      check(_listed("Use mobile data if Wi-Fi fails")).findsOne();
    }
    await _tap(t, _listed("Use mobile data if Wi-Fi fails"));
    final Finder label = find.text("Use mobile data if Wi-Fi fails");
    await t.ensureVisible(label);
    check(writes).isEmpty();
    await t.tap(label);
    await t.pumpAndSettle();
    check(writes).deepEquals([true]);
    await t.tap(label);
    await t.pumpAndSettle();
    check(writes).deepEquals([true, false]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets("Security and verification say in plain words that keys are not "
      "backed up yet", (t) async {
    await _settings(
      t,
      session: _Session()
        ..upload = const KeyUpload(state: KeyUploadState.unfinished, left: 3),
    );
    await _tap(t, _listed("Privacy & security"));
    const keys = "3 message keys aren’t backed up yet";
    check(find.text("$keys · Recovery is set up")).findsOne();
    await _tap(t, _row("This device isn’t verified"));
    check(_row(keys)).findsOne();
    check(_row("Recovery is set up")).findsOne();
    check(find.text("Enabled")).findsNothing();
  });

  for (final width in [390.0, 1100.0]) {
    testWidgets("Security holds verification, backup, recovery and devices, "
        "and Back from each returns to it, at $width wide", (t) async {
      await _settings(t, width: width);
      await _tap(t, _listed("Privacy & security"));
      check(find.widgetWithText(AppBar, "Privacy & security")).findsOne();
      check(find.text("Key backup is up to date · Recovery is set up"))
          .findsOne();
      check(find.text("2 signed in")).findsOne();
      for (final (String row, Type page) in [
        ("This device isn’t verified", VerificationPage),
        ("Signed-in devices", AccountSessions),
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
    await _tap(t, _listed("Privacy & security"));
    check(_row("This device isn’t verified")).findsOne();
    check(find.text("Signed-in devices")).findsNothing();
  });

  testWidgets("the Settings list says that this device isn't verified, and "
      "stops once it is", (t) async {
    final session = _Session();
    await _settings(t, session: session);
    Finder says(String detail) => find.descendant(
      of: _listed("Privacy & security"),
      matching: find.text(detail),
    );
    check(says("This device isn’t verified")).findsOne();

    // From a search straight to the verification page.
    await t.enterText(find.byType(TextField).first, "verification");
    await t.pumpAndSettle();
    await _tap(t, _listed("Device verification"));
    session.verified = true;
    await t.pageBack();
    await t.pumpAndSettle();
    check(says("Verification, Ghost Mode and receipts")).findsOne();

    // The page asks again as it opens, and the row says the same.
    session.verified = false;
    await _tap(t, _listed("Privacy & security"));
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
    await _tap(t, _listed("Privacy & security"));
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
      final shape = t.widget<Material>(card).shape! as RoundedRectangleBorder;
      final corners = shape.borderRadius as BorderRadius;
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
      ["Account", "Networks & bridges"],
      ["Chats", "Notifications", "Appearance"],
      ["Privacy & security", "Connectivity"],
      ["About Loom"],
    ];
    check(groups(t)).deepEquals(order);
    // Nothing to look for is not a search.
    await t.enterText(find.byType(TextField).first, "  ");
    await t.pumpAndSettle();
    check(groups(t)).deepEquals(order);
    // What a search finds is one group, with one start and one end.
    // Mount both rounded ends even for a one-letter query with many row hits.
    t.view.physicalSize = const Size(390, 5200);
    for (final words in ["a", "privacy", "devices", "swipe"]) {
      await t.enterText(find.byType(TextField).first, words);
      await t.pumpAndSettle();
      check(because: words, groups(t)).length.equals(1);
    }
  });

  testWidgets("every page of its own can be found by its name", (t) async {
    await _settings(t);
    for (final page in [
      "Account",
      "Networks & bridges",
      "Bridge bots",
      "Chats",
      "Notifications",
      "Connectivity",
      "Appearance",
      "Privacy & security",
      "Ignored people",
      "Privacy & security",
      "Device verification",
      "Swipe actions",
      "Reactions",
      "About Loom",
    ]) {
      await t.enterText(find.byType(TextField).first, page);
      await t.pumpAndSettle();
      check(because: page, _listed(page)).findsOne();
    }
  });

  /// Whether [row]'s icon says that this device is verified.
  bool green(WidgetTester t, Finder row) {
    final Icon icon = t.widget(
      find.descendant(of: row, matching: find.byType(Icon)).first,
    );
    return icon.icon == Symbols.verified_user_rounded;
  }

  testWidgets("a check that fails after a verified answer is not green", (
    t,
  ) async {
    final session = _Session()..verified = true;
    await _settings(t, session: session);
    // The list was told that it is verified; the page's own check fails.
    session.broken = true;
    await _tap(t, _listed("Privacy & security"));
    check(find.text("Couldn’t check. Open to verify or restore.")).findsOne();
    check(green(t, _row("Device verification"))).isFalse();

    // The same on coming back from verifying.
    session.broken = false;
    await _tap(t, _row("Device verification"));
    await t.pageBack();
    await t.pumpAndSettle();
    check(green(t, _row("This device is verified"))).isTrue();
    await _tap(t, _row("This device is verified"));
    session.broken = true;
    await t.pageBack();
    await t.pumpAndSettle();
    check(green(t, _row("Device verification"))).isFalse();
  });

  testWidgets("Security says it is checking, never what it knew before", (
    t,
  ) async {
    final session = _Session()..verified = true;
    await _settings(t, session: session);
    session.slow = Completer<void>();
    await t.tap(_listed("Privacy & security"));
    // From the page's first frame on.
    for (var i = 0; i < 40; i++) {
      await t.pump(const Duration(milliseconds: 20));
      check(find.text("This device is verified")).findsNothing();
    }
    final Finder row = _row("Device verification");
    check(find.descendant(of: row, matching: find.text("Checking…")))
        .findsOne();
    check(green(t, row)).isFalse();
    session.slow!.complete();
    await t.pumpAndSettle();
    check(green(t, _row("This device is verified"))).isTrue();
  });

  testWidgets("the Settings list keeps its warning colour when an unverified "
      "device can't be checked again", (t) async {
    final session = _Session();
    await _settings(t, session: session);
    Color? fill() => t
        .widget<CircleAvatar>(
          find.descendant(
            of: _listed("Privacy & security"),
            matching: find.byType(CircleAvatar),
          ),
        )
        .backgroundColor;
    final Color warning = Theme.of(t.element(find.byType(SettingsPage)))
        .colorScheme
        .errorContainer;
    check(fill()).equals(warning);
    session.broken = true;
    await _tap(t, _listed("Privacy & security"));
    await t.pageBack();
    await t.pumpAndSettle();
    check(find.text("Couldn’t check this device")).findsOne();
    check(fill()).equals(warning);
  });

  testWidgets("a late answer never brings back devices that are gone", (
    t,
  ) async {
    final asked = <Completer<List<AccountRow>>>[];
    await _settings(t, account: _Service()..asked = asked);
    await _tap(t, _listed("Privacy & security"));
    // The page's own request is still out as the devices page asks too.
    await t.tap(_row("Signed-in devices"));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    asked[1].complete(_Service.both);
    await t.pumpAndSettle();
    await t.pageBack();
    await t.pumpAndSettle();
    check(asked).length.equals(3);
    asked[2].complete([_Service.both.first]);
    await t.pumpAndSettle();
    check(find.text("Only this device is signed in")).findsOne();
    asked[0].complete(_Service.both);
    await t.pumpAndSettle();
    check(find.text("Only this device is signed in")).findsOne();
  });

  testWidgets("Search finds the page that holds each security setting", (
    t,
  ) async {
    await _settings(t);
    for (final (String words, String page) in [
      ("security", "Privacy & security"),
      ("encryption", "Privacy & security"),
      ("verification", "Privacy & security"),
      ("verification", "Device verification"),
      ("recovery", "Privacy & security"),
      ("devices", "Privacy & security"),
      ("sessions", "Privacy & security"),
      ("advanced", "About Loom"),
      ("sign out", "Account"),
    ]) {
      await t.enterText(find.byType(TextField).first, words);
      await t.pumpAndSettle();
      check(because: "$words: $page", _listed(page)).findsOne();
    }
    // The account page no longer answers for what left it.
    for (final moved in ["security", "recovery", "sessions", "revoke"]) {
      await t.enterText(find.byType(TextField).first, moved);
      await t.pumpAndSettle();
      check(because: moved, _listed("Account")).findsNothing();
    }
  });
}
