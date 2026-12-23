import "dart:typed_data";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/settings_rows.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/settings/application/account_service.dart";
import "package:loom_ui_shell/src/features/settings/presentation/account_devices.dart";
import "package:loom_ui_shell/src/features/settings/presentation/account_sessions.dart";
import "package:material_ui/material_ui.dart";

/// A made-up account with three devices.
class _Account implements AccountService {
  String name = "Wren Okafor";
  final rows = <AccountRow>[
    {"id": "AAAAAAAA", "name": "Pocket phone", "current": true, "seen": null},
    {"id": "BBBBBBBB", "name": "Desk laptop", "current": false, "seen": null},
    {"id": "CCCCCCCC", "name": null, "current": false, "seen": null},
  ];

  @override
  Future<AccountRow> profile() async => {
    "name": name,
    "server": "https://matrix.example.org",
    "device": "AAAAAAAA",
  };

  @override
  Future<List<AccountRow>> devices() async => [...rows];

  @override
  Future<void> setName(String value) async => name = value;

  @override
  Future<void> setPhoto(Uint8List bytes) async {}

  @override
  Future<void> renameDevice(String id, String name) async =>
      rows.firstWhere((r) => r["id"] == id)["name"] = name;

  @override
  Future<AccountRow> revoke(
    String id, {
    String? challenge,
    String? password,
    bool dummy = false,
  }) async {
    rows.removeWhere((r) => r["id"] == id);
    return {"stage": "done"};
  }
}

/// A signed-in account: unlike the preview's, it keeps a cache, keys and
/// drafts on the device, so leaving it asks first.
class _Stored extends MockLoom {
  @override
  bool get storesOnDevice => true;
}

Future<_Account?> _open(WidgetTester t, {bool signedIn = true}) async {
  final session = signedIn ? _Stored() : MockLoom();
  final account = signedIn ? _Account() : null;
  await t.pumpWidget(
    ProviderScope(
      overrides: previewOverrides(session),
      child: MaterialApp(
        home: AccountDevices(session: session, service: account),
      ),
    ),
  );
  await t.pumpAndSettle();
  return account;
}

void main() {
  test("the sign-out confirmation is one full log out", () {
    final plain = signOutNote(apple: false, text: 0, media: 0);
    check(plain).contains("signed out of everything in Loom on this device");
    for (final gone in [
      "Matrix",
      "iMessage",
      "drafts:",
      "stay on this phone",
    ]) {
      check(plain).not((it) => it.contains(gone));
    }
    // iMessage is named only where it runs, and never as something left behind.
    final phone = signOutNote(apple: true, text: 0, media: 0);
    check(phone).contains("including iMessage on this phone");
    check(phone).not((it) => it.contains("stay"));
    // Drafts are counted only while some would be lost: text drafts sync
    // with the account, so only ones that couldn't are named.
    check(
      signOutNote(apple: false, text: 2, media: 0),
    ).endsWith("Text drafts not synced yet: 2");
    check(
      signOutNote(apple: false, text: 0, media: 3),
    ).endsWith("Media drafts: 3");
    check(
      signOutNote(apple: false, text: 1),
    ).endsWith("Text drafts not synced yet: 1\nMedia drafts: unknown");
  });

  test("cache cleanup selects only that login’s keys", () {
    const user = "@me:example.org";
    for (final key in [
      "cache.rooms.$user",
      "cache.people.$user",
      "cache.timeline.$user.!room:example.org",
      'draft.["$user","!room:example.org"]',
    ]) {
      check(isAccountCache(key, user)).isTrue();
      check(isAccountCache(key, "@me:example")).isFalse();
      check(isAccountCache(key, "@me:other.org")).isFalse();
    }
    for (final key in [
      "cache.rooms.$user.uk",
      "cache.timeline.$user.uk.!room:other.org",
      "openbubbles.engine",
      "imessage.history",
    ]) {
      check(isAccountCache(key, user)).isFalse();
    }
  });

  testWidgets("preview keeps verification and hides real session operations", (
    t,
  ) async {
    await _open(t, signedIn: false);
    check(find.text(MockLoom().userId()).evaluate()).length.equals(1);
    check(find.text("This device isn’t verified").evaluate()).isNotEmpty();
    // The preview account can still be left (#337); what it has no server
    // for stays hidden.
    check(find.text("Sign out").evaluate()).length.equals(1);
    for (final hidden in ["Devices", "Edit name"]) {
      check(find.text(hidden).evaluate()).isEmpty();
      check(find.byTooltip(hidden).evaluate()).isEmpty();
    }
    check(find.byTooltip("Change profile photo").evaluate()).isEmpty();
  });

  testWidgets("the header shows the profile, with sign out beside it and no "
      "rows for name, photo, contacts or sessions", (t) async {
    await _open(t);
    check(find.text("Wren Okafor").evaluate()).length.equals(1);
    check(find.byTooltip("Change profile photo").evaluate()).isNotEmpty();
    // Sign out sits with the account at the top, above every group.
    final out = t.getTopLeft(find.text("Sign out")).dy;
    check(out).isLessThan(t.getTopLeft(find.byType(SettingsGroup).first).dy);
    for (final gone in [
      "Display name",
      "Change profile photo",
      "Sync now",
      "Import phone contacts",
      "Sessions",
      "Revoke",
      "Desk laptop",
      "Sign out here",
    ]) {
      check(find.text(gone).evaluate()).isEmpty();
    }
    // One entry for each account chats come through, with its own status.
    check(
      find.widgetWithText(SettingsRow, "Matrix").evaluate(),
    ).length.equals(1);
    check(
      find.text("https://matrix.example.org · Synced").evaluate(),
    ).isNotEmpty();
  });

  testWidgets("the name is edited in place", (t) async {
    final account = (await _open(t))!;
    final below = t.getTopLeft(find.text("Synced")).dy;
    await t.tap(find.text("Wren Okafor"));
    await t.pumpAndSettle();
    check(find.byType(AlertDialog).evaluate()).isEmpty();
    // Opening the editor moves nothing under it.
    check(t.getTopLeft(find.text("Synced")).dy).equals(below);
    await t.enterText(find.byType(TextField), "Wren O.");
    await t.tap(find.byTooltip("Save name"));
    await t.pumpAndSettle();
    check(account.name).equals("Wren O.");
    check(find.byType(TextField).evaluate()).isEmpty();
    check(find.text("Wren O.").evaluate()).length.equals(1);

    await t.tap(find.text("Wren O."));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), "Someone else");
    await t.tap(find.byTooltip("Cancel"));
    await t.pumpAndSettle();
    check(account.name).equals("Wren O.");
  });

  testWidgets("one sync indicator opens the detail for each thing", (t) async {
    await _open(t);
    check(find.text("Synced").evaluate()).length.equals(1);
    await t.tap(find.text("Synced"));
    await t.pumpAndSettle();
    check(find.text("Sync").evaluate()).length.equals(1);
    check(find.widgetWithText(SettingsRow, "Messages").evaluate()).isNotEmpty();
    check(find.widgetWithText(SettingsRow, "Contacts").evaluate()).isNotEmpty();
  });

  testWidgets("signing out still asks first", (t) async {
    await _open(t);
    await t.tap(find.text("Sign out"));
    await t.pumpAndSettle();
    // The preview's contacts never finish syncing, which asks first too.
    if (find.text("Wait for contacts to sync?").evaluate().isNotEmpty) {
      await t.tap(find.text("Continue"));
      await t.pumpAndSettle();
    }
    // Counting media drafts reads the disk, which fake time can't wait on.
    for (
      var i = 0;
      i < 40 && find.text("Sign out of Loom?").evaluate().isEmpty;
      i++
    ) {
      await t.runAsync(() => Future<void>.delayed(Durations.short2));
      await t.pumpAndSettle();
    }
    check(find.text("Sign out of Loom?").evaluate()).length.equals(1);
    await t.tap(find.text("Cancel"));
    await t.pumpAndSettle();
    check(find.text("Sign out of Loom?").evaluate()).isEmpty();
    check(find.text("Wren Okafor").evaluate()).length.equals(1);
  });

  testWidgets("devices have their own short page", (t) async {
    final account = (await _open(t))!;
    check(find.text("3 signed in").evaluate()).length.equals(1);
    await t.tap(find.text("Devices"));
    await t.pumpAndSettle();
    check(find.byType(AccountSessions).evaluate()).length.equals(1);
    // One row per device and no buttons under them.
    check(
      find
          .descendant(
            of: find.byType(AccountSessions),
            matching: find.byType(SettingsRow),
          )
          .evaluate(),
    ).length.equals(3);
    check(find.byType(TextButton).evaluate()).isEmpty();
    check(find.text("This device").evaluate()).length.equals(1);
    check(find.text("Unnamed device").evaluate()).length.equals(1);

    // This device can be renamed but not signed out from here.
    await t.tap(find.text("Pocket phone"));
    await t.pumpAndSettle();
    check(find.text("Rename").evaluate()).length.equals(1);
    check(find.text("Sign out this device").evaluate()).isEmpty();
    await t.tap(find.text("Rename"));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextFormField), "Travel phone");
    await t.tap(find.text("Save"));
    await t.pumpAndSettle();
    check(account.rows.first["name"]).equals("Travel phone");
    check(find.text("Travel phone").evaluate()).length.equals(1);

    await t.tap(find.text("Desk laptop"));
    await t.pumpAndSettle();
    await t.tap(find.text("Sign out this device"));
    await t.pumpAndSettle();
    check(find.text("Sign out Desk laptop?").evaluate()).length.equals(1);
    await t.tap(find.text("Sign out"));
    await t.pumpAndSettle();
    check(find.text("Desk laptop").evaluate()).isEmpty();
    check(account.rows).length.equals(2);

    await t.pageBack();
    await t.pumpAndSettle();
    check(find.text("2 signed in").evaluate()).length.equals(1);
  });
  testWidgets("signing out of the preview account ends it with nothing to "
      "review", (tester) async {
    final session = MockLoom();
    await tester.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(
          home: Consumer(
            builder: (_, ref, _) => ref.watch(accountProvider).value == null
                ? const Text("Signed out")
                : AccountDevices(session: session),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    check(
      find.text("Review drafts and cached Matrix data").evaluate(),
    ).isEmpty();
    await tester.tap(find.text("Sign out"));
    await tester.pumpAndSettle();
    check(find.text("Sign out?").evaluate()).isEmpty();
    check(find.text("Wait for contacts to sync?").evaluate()).isEmpty();
    check(find.text("Signed out").evaluate()).isNotEmpty();
  });
}
