import "dart:async";
import "dart:convert";
import "dart:io";

import "package:checks/checks.dart";
import "package:flutter/foundation.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_spike/src/rust/api/loom.dart" show SavedAs;
import "package:loom_ui_shell/src/components/photo.dart";
import "package:loom_ui_shell/src/components/settings_rows.dart";
import "package:loom_ui_shell/src/features/media/data/media_drafts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/account_service.dart";
import "package:loom_ui_shell/src/features/settings/presentation/account_devices.dart";
import "package:loom_ui_shell/src/features/settings/presentation/account_sessions.dart";
import "package:loom_ui_shell/src/features/transcripts/application/transcripts.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

const _saved = SavedAs(
  user: "@quill:example.org",
  device: "AAAAAAAA",
  store: "store-1700000000000-0",
);

/// A 1 by 1 PNG.
final Uint8List _png = base64Decode(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwAD"
  "hgGAWjR9awAAAABJRU5ErkJggg==",
);

/// A made-up account with three devices.
class _Account implements AccountService {
  String name = "Wren Okafor";
  final rows = <AccountRow>[
    {"id": "AAAAAAAA", "name": "Pocket phone", "current": true, "seen": null},
    {"id": "BBBBBBBB", "name": "Desk laptop", "current": false, "seen": null},
    {"id": "CCCCCCCC", "name": null, "current": false, "seen": null},
  ];

  /// What sign-out did, in order, across the server and this device.
  final log = <String>[];

  /// While set and unfinished, the server hasn't answered for the profile
  /// or the devices.
  Completer<void>? slow;

  @override
  Future<void> signOut() async => log.add("server");

  @override
  Future<SavedAs> savedAs() async => _saved;

  @override
  Future<AccountRow> profile() async {
    await slow?.future;
    return _profile();
  }

  AccountRow _profile() => {
    "name": name,
    "server": "https://matrix.example.org",
    "device": "AAAAAAAA",
  };

  @override
  Future<List<AccountRow>> devices() async {
    await slow?.future;
    return [...rows];
  }

  @override
  Future<void> setName(String value) async => name = value;

  /// The photo last set.
  Uint8List? photo;

  @override
  Future<void> setPhoto(Uint8List bytes) async => photo = bytes;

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

/// Its photo is "before" until [account] has been given another.
class _Pictured extends _Stored {
  _Account? account;
  int asked = 0;

  @override
  Future<String?> ownAvatar() async {
    asked++;
    return account?.photo == null ? "before" : "after";
  }

  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) async => _png;
}

/// Sync statuses come from the test, as the core reports them.
class _Dropping extends _Stored {
  final status = StreamController<String>();
  @override
  Stream<String> startSync() async* {
    yield "synced";
    yield* status.stream;
  }
}

/// iMessage on this phone, as the account page sees it.
class _Phone extends OpenBubblesNetwork {
  new(this.log);
  final List<String> log;
  bool stuck = false;

  @override
  Future<void> signOut() async {
    log.add("imessage");
    if (stuck) throw PlatformException(code: "worker_unavailable");
  }

  void report({String? problem, Wire? now}) {
    error = problem;
    if (now != null) state = now;
    notifyListeners();
  }
}

const _room = "!garden:example.org";

/// A signed-in Android phone with iMessage, and data on it to sign out of.
Future<
  ({
    MockLoom session,
    _Account account,
    _Phone phone,
    SharedPreferences store,
    File record,
  })
>
_phone(WidgetTester t, {Completer<void>? slow}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  final session = _Stored();
  final String user = session.userId();
  final account = _Account()..slow = slow;
  final phone = _Phone(account.log);
  addTearDown(phone.dispose);
  SharedPreferences.setMockInitialValues({
    "cache.rooms.$user": "[]",
    "draft.${jsonEncode([user, _room])}": jsonEncode({
      "text": "Bring the folding chairs",
      "reply": null,
    }),
    "openbubbles.engine": "kept",
  });
  final SharedPreferences store = await SharedPreferences.getInstance();
  final Directory dir = (await t.runAsync(
    () => Directory.systemTemp.createTemp("loom-sign-out"),
  ))!;
  addTearDown(() => dir.deleteSync(recursive: true));
  final record = File("${dir.path}/loom/session.json")
    ..createSync(recursive: true)
    ..writeAsStringSync(
      jsonEncode({
        "user_id": _saved.user,
        "device_id": _saved.device,
        "store": _saved.store,
      }),
    );
  final TestDefaultBinaryMessenger messenger = t.binding.defaultBinaryMessenger;
  MediaDrafts.reset();
  const drafts = MethodChannel("dev.petalnet.loom/media_drafts");
  const paths = MethodChannel("plugins.flutter.io/path_provider");
  messenger
    ..setMockMethodCallHandler(drafts, (call) async {
      if (call.method == "discardAll") account.log.add("media");
      return 0;
    })
    ..setMockMethodCallHandler(paths, (_) async => dir.path);
  addTearDown(() {
    messenger
      ..setMockMethodCallHandler(drafts, null)
      ..setMockMethodCallHandler(paths, null);
  });
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        accountProvider.overrideWithBuild((_, _) => session),
        cacheStorageProvider.overrideWithValue(null),
        deviceSettingsProvider.overrideWithValue(store),
        transcriptsProvider.overrideWithValue(null),
        openBubblesProvider.overrideWithValue(phone),
      ],
      child: MaterialApp(home: AccountDevices(service: account)),
    ),
  );
  await t.pump();
  await t.pump();
  return (
    session: session,
    account: account,
    phone: phone,
    store: store,
    record: record,
  );
}

/// Taps sign out and agrees to everything it asks.
Future<void> _signOut(WidgetTester t, String button) async {
  await t.tap(find.text(button));
  // Real files and channels sit behind sign-out, which fake time can't await.
  for (var i = 0; i < 60; i++) {
    await t.runAsync(() => Future<void>.delayed(Durations.short1));
    await t.pump(Durations.medium2);
    for (final agree in ["Continue", "Sign out"]) {
      final Finder dialog = find.descendant(
        of: find.byType(Dialog),
        matching: find.text(agree),
      );
      if (dialog.evaluate().isNotEmpty) await t.tap(dialog);
    }
    if (find.byType(Dialog).evaluate().isEmpty &&
        t.widget<TextButton>(find.byType(TextButton)).onPressed != null &&
        i > 4) {
      break;
    }
  }
  await t.pump(Durations.long4);
}

Future<_Account?> _open(
  WidgetTester t, {
  bool signedIn = true,
  MockLoom? session,
}) async {
  session ??= signedIn ? _Stored() : MockLoom();
  final _Account? account = signedIn ? _Account() : null;
  await t.pumpWidget(
    ProviderScope(
      overrides: previewOverrides(session),
      child: MaterialApp(home: AccountDevices(service: account)),
    ),
  );
  if (signedIn) {
    // The preview's contacts never sync, which the indicator would spin for
    // (#411). These tests are of an account whose contacts have.
    await t.pump();
    ProviderScope.containerOf(t.element(find.byType(AccountDevices)))
        .read(addressBookProvider(session))
      ..pending = false
      ..status = "Synced"
      ..notifyListeners();
  }
  await t.pumpAndSettle();
  return account;
}

void main() {
  test("the sign-out confirmation is one full log out", () {
    final String plain = signOutNote(apple: false, text: 0, media: 0);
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
    final String phone = signOutNote(apple: true, text: 0, media: 0);
    check(phone).contains("including iMessage on this phone");
    check(phone).not((it) => it.contains("stay"));
    // Drafts are counted only while some would be lost: text drafts sync
    // with the account, so only ones that couldn't are named.
    check(signOutNote(apple: false, text: 2, media: 0))
        .endsWith("Text drafts not synced yet: 2");
    check(signOutNote(apple: false, text: 0, media: 3))
        .endsWith("Media drafts: 3");
    check(signOutNote(apple: false, text: 1))
        .endsWith("Text drafts not synced yet: 1\nMedia drafts: unknown");
    // The server may never have heard of a sign-out from a session it ended.
    const listed = "This device may still be listed there.";
    check(plain).not((it) => it.contains(listed));
    check(signOutNote(apple: false, text: 0, media: 0, ended: true))
        .contains(listed);
  });

  test("cache cleanup selects only that login’s keys", () {
    const user = "@me:example.org";
    for (final key in [
      "cache.rooms.$user",
      "cache.people.$user",
      "cache.reads.$user",
      "cache.links.$user",
      "cache.links.$user.#1",
      "cache.timeline.$user.!room:example.org",
      'draft.["$user","!room:example.org"]',
    ]) {
      check(isAccountCache(key, user)).isTrue();
      check(isAccountCache(key, "@me:example")).isFalse();
      check(isAccountCache(key, "@me:other.org")).isFalse();
    }
    for (final key in [
      "cache.rooms.$user.uk",
      "cache.links.$user.uk",
      "cache.links.$user.uk.#1",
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
    final double out = t.getTopLeft(find.text("Sign out")).dy;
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
    check(find.widgetWithText(SettingsRow, "Matrix").evaluate()).length
        .equals(1);
    check(find.text("https://matrix.example.org · Synced").evaluate())
        .isNotEmpty();
  });

  testWidgets("the name is edited in place", (t) async {
    final _Account account = (await _open(t))!;
    final double below = t.getTopLeft(find.text("Synced")).dy;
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

  // #118: the photo's address is kept for the whole session, so nothing else
  // would show the new one.
  testWidgets("a photo just chosen replaces the one shown", (t) async {
    final session = _Pictured();
    final _Account account = (await _open(t, session: session))!;
    session.account = account;
    MatrixPhoto shown() => t.widget(
      find.descendant(
        of: find.byType(AccountPhoto),
        matching: find.byType(MatrixPhoto),
      ),
    );
    check(shown().source).equals("before");
    check(session.asked).equals(1);

    const picker = MethodChannel("plugins.flutter.io/image_picker");
    final Directory folder = Directory.systemTemp.createTempSync("loom-photo");
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File("${folder.path}/picked")..writeAsBytesSync(_png);
    final TestDefaultBinaryMessenger messenger =
        t.binding.defaultBinaryMessenger
          ..setMockMethodCallHandler(picker, (_) async => file.path);
    addTearDown(() => messenger.setMockMethodCallHandler(picker, null));

    await t.tap(find.byType(AccountPhoto));
    // The picked file is read and decoded in real time.
    for (var i = 0; i < 100 && account.photo == null; i++) {
      await t.runAsync(() => Future<void>.delayed(Durations.short1));
      await t.pump(Durations.short2);
      final Finder yes = find.text("Use photo");
      if (yes.evaluate().isNotEmpty) await t.tap(yes, warnIfMissed: false);
    }
    await t.pumpAndSettle();
    check(account.photo).isNotNull().deepEquals(_png);
    check(session.asked).equals(2);
    check(shown().source).equals("after");
    check(
      find
          .descendant(
            of: find.byType(AccountPhoto),
            matching: find.byType(Image),
          )
          .evaluate(),
    ).isNotEmpty();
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

  testWidgets("signing out wipes the Matrix data, then iMessage", (t) async {
    final (
      :MockLoom session,
      :_Account account,
      :_Phone phone,
      :SharedPreferences store,
      :File record,
    ) = await _phone(
      t,
    );
    await _signOut(t, "Sign out");
    // The server lets go first; iMessage goes last, after the Matrix data.
    check(account.log).deepEquals(["server", "media", "imessage"]);
    // The imported engine is not account data, and the alert generation
    // outlives every login so an old notification can't act on the next.
    check(store.getKeys())
        .deepEquals({"openbubbles.engine", "alerts.generation"});
    check(record.existsSync()).isFalse();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets("iMessage that can’t be erased doesn’t hold back the Matrix "
      "wipe, and sign-out can be finished", (t) async {
    final (
      :MockLoom session,
      :_Account account,
      :_Phone phone,
      :SharedPreferences store,
      :File record,
    ) = await _phone(
      t,
    );
    phone.stuck = true;
    await _signOut(t, "Sign out");
    check(account.log).deepEquals(["server", "media", "imessage"]);
    // Everything of the Matrix account is gone although iMessage failed.
    // The imported engine is not account data, and the alert generation
    // outlives every login so an old notification can't act on the next.
    check(store.getKeys())
        .deepEquals({"openbubbles.engine", "alerts.generation"});
    check(record.existsSync()).isFalse();
    // The page stays, says what is left, and offers only to finish.
    check(find.textContaining("iMessage is still on this phone").evaluate())
        .length
        .equals(1);
    check(find.text("Sign out").evaluate()).isEmpty();
    check(find.byType(SettingsGroup).evaluate()).isEmpty();

    phone.stuck = false;
    account.log.clear();
    await _signOut(t, "Finish signing out");
    // The server is not asked twice, and nothing is asked of the user.
    check(account.log).deepEquals(["media", "imessage"]);
    check(find.textContaining("iMessage is still on this phone").evaluate())
        .isEmpty();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets("the one sync indicator answers for contacts and iMessage", (
    t,
  ) async {
    final loading = Completer<void>();
    final (
      :MockLoom session,
      :_Account account,
      :_Phone phone,
      :SharedPreferences store,
      :File record,
    ) = await _phone(
      t,
      slow: loading,
    );
    final AddressBook book = ProviderScope.containerOf(
      t.element(find.byType(AccountDevices)),
    ).read(addressBookProvider(session));
    Future<void> contacts({required bool pending, bool locked = false}) async {
      book
        ..pending = pending
        ..locked = locked
        ..status = locked
            ? "Unlock with recovery key"
            : pending
            ? "Pending"
            : "Synced"
        ..notifyListeners();
      await t.pump();
      await t.pump(Durations.long4);
    }

    String shown() => [
      "Synced",
      "Syncing…",
      "Needs attention",
    ].where((l) => find.text(l).evaluate().isNotEmpty).single;

    // Fetching the profile and devices for this page is not syncing.
    await contacts(pending: false);
    check(find.text("Checking…").evaluate()).isNotEmpty();
    check(shown()).equals("Synced");
    loading.complete();
    await t.pump();
    await t.pump(Durations.long4);
    check(find.text("Wren Okafor").evaluate()).length.equals(1);

    // Unsynced contacts are still syncing, as the detail behind it says.
    await contacts(pending: true);
    check(shown()).equals("Syncing…");
    await contacts(pending: false, locked: true);
    check(shown()).equals("Needs attention");
    await contacts(pending: false);
    check(shown()).equals("Synced");

    // iMessage that was never set up is fine; a fault or a half-finished
    // setup is not.
    phone.report(problem: "Couldn’t resume background iMessage.");
    await t.pump();
    await t.pump(Durations.long4);
    check(shown()).equals("Needs attention");
    phone.report(now: const {"stage": "needs_login"});
    await t.pump();
    await t.pump(Durations.long4);
    check(shown()).equals("Needs attention");
    phone.report(now: const {"stage": "registered", "connected": true});
    await t.pump();
    await t.pump(Durations.long4);
    check(shown()).equals("Synced");
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets("with no connection it says offline, not connecting", (t) async {
    final session = _Dropping();
    addTearDown(session.status.close);
    await _open(t, session: session);
    // The Matrix account's row, then the header's indicator.
    Future<void> shows(String status, String row, String indicator) async {
      session.status.add(status);
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      check(find.text("https://matrix.example.org · $row").evaluate()).length
          .equals(1);
      check(find.text(indicator).evaluate()).length.equals(1);
    }

    await shows("synced", "Synced", "Synced");
    // As in a chat, one failure is not offline yet.
    await shows("error: a", "Connecting", "Syncing…");
    await shows("error: b", "Offline", "Offline");
    await shows(reconnecting, "Reconnecting", "Reconnecting…");
    await shows("error: c", "Offline", "Offline");

    await t.tap(find.text("Offline"));
    await t.pumpAndSettle();
    check(
      find
          .descendant(
            of: find.widgetWithText(SettingsRow, "Messages"),
            matching: find.text("Offline"),
          )
          .evaluate(),
    ).length.equals(1);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();

    await shows("synced", "Synced", "Synced");
    // A session the server ended will not come back by itself.
    await shows(signedOut, "Stopped · sign out and back in", "Needs attention");
  });

  testWidgets("devices have their own short page", (t) async {
    final _Account account = (await _open(t))!;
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
                : const AccountDevices(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    check(find.text("Review drafts and cached Matrix data").evaluate())
        .isEmpty();
    await tester.tap(find.text("Sign out"));
    await tester.pumpAndSettle();
    check(find.text("Sign out of Loom?").evaluate()).isEmpty();
    check(find.text("Wait for contacts to sync?").evaluate()).isEmpty();
    check(find.text("Signed out").evaluate()).isNotEmpty();
  });
}
