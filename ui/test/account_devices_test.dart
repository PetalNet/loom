import "dart:async";
import "dart:convert";
import "dart:io";

import "package:checks/checks.dart";
import "package:clock/clock.dart";
import "package:flutter/foundation.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:image_picker/image_picker.dart" show XFile;
import "package:loom_spike/src/rust/api/loom.dart" show SavedAs;
import "package:loom_ui_shell/src/components/photo.dart";
import "package:loom_ui_shell/src/components/settings_rows.dart";
import "package:loom_ui_shell/src/features/composer/application/room_drafts.dart";
import "package:loom_ui_shell/src/features/conversation/application/composer.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/inbox/data/room_list.dart";
import "package:loom_ui_shell/src/features/media/data/media_drafts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/openbubbles/data/store.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/account_service.dart";
import "package:loom_ui_shell/src/features/settings/presentation/account_devices.dart";
import "package:loom_ui_shell/src/features/settings/presentation/account_sessions.dart";
import "package:loom_ui_shell/src/features/settings/presentation/security_page.dart";
import "package:loom_ui_shell/src/features/transcripts/application/transcripts.dart";
import "package:loom_ui_shell/src/features/verification/application/e2ee_status.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";
import "package:shared_preferences/shared_preferences.dart";

import "chat_scope.dart";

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

  /// Set while the server can't be reached.
  bool unreachable = false;

  @override
  Future<void> signOut() async {
    if (unreachable) throw StateError("offline");
    log.add("server");
  }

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

  /// Where the server signs devices out, null for one it names no page for.
  /// While [noAnswer] it can't be asked, and [askedPages] counts the times.
  final pages = <String, String?>{};
  bool noAnswer = false;
  int askedPages = 0;

  /// While set and unfinished, the server hasn't answered for [pages].
  Completer<void>? slowPages;

  @override
  Future<Map<String, String?>> devicePages(List<String> ids) async {
    askedPages++;
    await slowPages?.future;
    if (noAnswer) throw StateError("account pages: the server timed out");
    return {for (final id in ids) id: pages[id]};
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
    steps.add((challenge, password, dummy));
    if (answers.isNotEmpty) return answers.removeAt(0);
    rows.removeWhere((r) => r["id"] == id);
    return {"stage": "done"};
  }

  /// What the server answers sign-outs with before it takes one.
  final answers = <AccountRow>[];

  /// The sign-outs asked for, as (session, password, dummy).
  final steps = <(String?, String?, bool)>[];
}

/// A signed-in account: unlike the preview's, it keeps a cache, keys and
/// drafts on the device, so leaving it asks first.
class _Stored extends MockLoom {
  @override
  bool get storesOnDevice => true;
}

/// Its key backup and recovery are what the test says, once it answers.
class _Backed extends _Stored {
  new(this.answer);
  final Future<E2eeStatus> Function() answer;

  /// How the upload of its keys stands, where a test says so.
  Stream<KeyUpload> Function()? upload;
  @override
  Stream<KeyUpload> keyUpload() => upload?.call() ?? super.keyUpload();
  @override
  Future<E2eeStatus> e2EeStatus() => answer();
}

E2eeStatus _keys({required String backup, required String recovery}) =>
    E2eeStatus(
      deviceId: "AAAAAAAA",
      recovery: recovery,
      backup: backup,
      crossSigningComplete: true,
      deviceVerified: true,
      hasIdentity: true,
    );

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
_phone(
  WidgetTester t, {
  Completer<void>? slow,
  OpenBubblesNetwork? imessage,
  MockLoom? loom,
}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  final MockLoom session = loom ?? _Stored();
  final String user = session.userId();
  final account = _Account()..slow = slow;
  final phone = _Phone(account.log);
  addTearDown(phone.dispose);
  SharedPreferences.setMockInitialValues({
    "cache.${roomCacheKey(user)}": "[]",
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
  HistoryStore.reset();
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
        openBubblesProvider.overrideWithValue(imessage ?? phone),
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

@Dependencies([Composer])
void main() {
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
    await _open(t);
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

  test("the sign-out confirmation is one full log out", () {
    final String plain = signOutNote(apple: false);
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
    final String phone = signOutNote(apple: true);
    check(phone).contains("including iMessage on this phone and its drafts");
    check(phone).not((it) => it.contains("stay"));
    // Drafts are counted only while some would be lost: text drafts sync
    // with the account, so only ones that couldn't are named.
    check(signOutLoss(text: 0, media: 0)).isNull();
    check(signOutLoss(text: 2, media: 0))
        .equals("Text drafts not synced yet: 2");
    check(signOutLoss(text: 0, media: 3)).equals("Media drafts: 3");
    check(signOutLoss(text: 1, media: null))
        .equals("Text drafts not synced yet: 1\nMedia drafts: unknown");
    // One that couldn't be asked for again may be lost.
    check(signOutLoss(text: 1, unchecked: 2, media: 0)).equals(
      "Text drafts not synced yet: 1\nText drafts that couldn’t be checked: 2",
    );
    check(signOutLoss(text: 0, unchecked: 1, media: 0))
        .equals("Text drafts that couldn’t be checked: 1");
    // The server may never have heard of a sign-out from a session it ended.
    const listed = "This device may still be listed there.";
    check(plain).not((it) => it.contains(listed));
    check(signOutNote(apple: false, ended: true)).contains(listed);
  });

  test("cache cleanup selects only that login’s keys", () {
    const user = "@me:example.org";
    for (final key in [
      "cache.${roomCacheKey(user)}",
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

  testWidgets("preview hides real session operations", (t) async {
    await _open(t, signedIn: false);
    check(find.text(MockLoom().userId()).evaluate()).length.equals(1);
    // The preview account can still be left (#337); what it has no server
    // for stays hidden.
    check(find.text("Sign out").evaluate()).length.equals(1);
    for (final hidden in ["Devices", "Edit name"]) {
      check(find.text(hidden).evaluate()).isEmpty();
      check(find.byTooltip(hidden).evaluate()).isEmpty();
    }
    check(find.byTooltip("Change profile photo").evaluate()).isEmpty();
  });

  // #418: these are on Settings › Security alone.
  testWidgets("the account page has no verification or devices", (t) async {
    await _open(t);
    for (final moved in [
      "Security",
      "Device verification",
      "This device is verified",
      "This device isn’t verified",
      "Devices",
    ]) {
      check(because: moved, find.text(moved).evaluate()).isEmpty();
    }
    check(find.textContaining("Key backup").evaluate()).isEmpty();
    check(find.textContaining("signed in").evaluate()).isEmpty();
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

  testWidgets("sync details show whole on a small phone", (t) async {
    await t.binding.setSurfaceSize(const Size(360, 560));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final MockLoom session = (await _phone(t)).session;
    ProviderScope.containerOf(t.element(find.byType(AccountDevices)))
        .read(addressBookProvider(session))
      ..pending = false
      ..status = "Synced"
      ..notifyListeners();
    await t.pumpAndSettle();
    await t.tap(find.text("Synced"));
    await t.pumpAndSettle();
    final Finder sheet = find.byType(BottomSheet);
    for (final row in ["Messages", "Contacts", "iMessage"]) {
      check(find.descendant(of: sheet, matching: find.text(row)).hitTestable())
          .findsOne();
    }
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets("Back leaves the account page", (t) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => _Stored())],
        child: MaterialApp(
          home: Builder(
            builder: (c) => TextButton(
              onPressed: () => Navigator.of(c).push(
                MaterialPageRoute<void>(
                  builder: (_) => AccountDevices(service: _Account()),
                ),
              ),
              child: const Text("Account"),
            ),
          ),
        ),
      ),
    );
    // Its indicator may spin, so nothing here waits for the page to rest.
    await t.tap(find.text("Account"));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    check(find.byType(AccountDevices)).findsOne();
    await t.binding.handlePopRoute();
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    check(find.byType(AccountDevices)).findsNothing();
  });

  /// Taps sign out on the page and waits for its confirmation.
  Future<void> askToSignOut(WidgetTester t) async {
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
  }

  testWidgets("signing out still asks first", (t) async {
    await _open(t);
    await askToSignOut(t);
    await t.tap(find.text("Cancel"));
    await t.pumpAndSettle();
    check(find.text("Sign out of Loom?").evaluate()).isEmpty();
    check(find.text("Wren Okafor").evaluate()).length.equals(1);
  });

  // Whether the history can be read again is for the person to see there.
  for (final (String name, Future<E2eeStatus> Function() answer, String says)
      in [
        (
          "verified with a backup",
          () async => _keys(backup: "Enabled", recovery: "Enabled"),
          "Key backup is up to date · Recovery is set up",
        ),
        (
          "missing a backup",
          () async => _keys(backup: "Unknown", recovery: "Disabled"),
          "Key backup isn’t on for this device · Recovery isn’t set up\n"
              "If you sign out now, some messages may never be readable again.",
        ),
        (
          "whose backup is being turned on",
          () async => _keys(backup: "Enabling", recovery: "Enabled"),
          "Key backup is being turned on · Recovery is set up\n"
              "If you sign out now, some messages may never be readable again.",
        ),
        (
          "one that can't be checked",
          () async => throw StateError("offline"),
          "Couldn’t check key backup and recovery\n"
              "If you sign out now, some messages may never be readable again.",
        ),
      ]) {
    testWidgets("the sign-out confirmation names the backup and recovery of "
        "an account $name", (t) async {
      await _open(t, session: _Backed(answer));
      await askToSignOut(t);
      check(find.descendant(of: find.byType(Dialog), matching: find.text(says)))
          .findsOne();
    });
  }

  test("no state of backup and recovery is said in the SDK's words, or says "
      "that there is no backup", () {
    const backups = [
      "Unknown",
      "Creating",
      "Enabling",
      "Resuming",
      "Enabled",
      "Downloading",
      "Disabling",
    ];
    for (final backup in backups) {
      for (final recovery in ["Unknown", "Enabled", "Disabled", "Incomplete"]) {
        for (final KeyUploadState state in KeyUploadState.values) {
          for (final int? left in [null, 0, 1, 12]) {
            if (left == 0 && state != KeyUploadState.done) continue;
            final upload = KeyUpload(state: state, left: left);
            final E2eeStatus keys = _keys(backup: backup, recovery: recovery);
            final String says = keys.words(upload);
            for (final word in [
              ...backups,
              "Disabled",
              "Incomplete",
              "exist",
              "No backup",
              "no backup",
            ]) {
              check(says).not((it) => it.contains(word));
            }
            // Only every key being in it is a backup nothing is missing from.
            final bool done =
                backup == "Enabled" && state == KeyUploadState.done;
            check(says.contains("up to date")).equals(done);
            check(says).not((it) => it.contains("is on"));
            check(says.contains("is set up")).equals(recovery == "Enabled");
            // Nothing but that lets signing out go without a warning.
            final String? risk = keys.signOutRisk(upload);
            check(risk == null).equals(done);
            // One that isn't on has nothing to wait for.
            if (backup != "Enabled") check(risk!).contains("sign out now");
          }
        }
      }
    }
  });

  testWidgets("the sign-out confirmation says that keys are not backed up, "
      "and follows them", (t) async {
    final uploads = StreamController<KeyUpload>();
    addTearDown(uploads.close);
    await _open(
      t,
      session: _Backed(
        () async => _keys(backup: "Enabled", recovery: "Enabled"),
      )..upload = () => uploads.stream,
    );
    check(uploads.hasListener, because: "only once asked").isFalse();
    await askToSignOut(t);
    Future<void> says(String keys, {required bool risk}) async {
      await t.pumpAndSettle();
      final String said = [
        for (final Text text in t.widgetList<Text>(
          find.descendant(of: find.byType(Dialog), matching: find.byType(Text)),
        ))
          text.data,
      ].join("\n");
      check(said).contains(keys);
      check(said.contains("never be readable again")).equals(risk);
    }

    await says("Checking that every message key is backed up…", risk: true);
    uploads.add(const KeyUpload(state: KeyUploadState.uploading, left: 12));
    await says("Backing up message keys: 12 to go", risk: true);
    uploads.add(const KeyUpload(state: KeyUploadState.unfinished, left: 2));
    await says("2 message keys aren’t backed up yet", risk: true);
    uploads.add(const KeyUpload(state: KeyUploadState.done, left: 0));
    await says("Key backup is up to date", risk: false);
    // The server no longer has the backup they are in, or didn't say.
    uploads.add(const KeyUpload(state: KeyUploadState.gone));
    await says("The key backup is gone from the server", risk: true);
    uploads.add(const KeyUpload(state: KeyUploadState.replaced));
    await says(
      "Your account has another key backup, which this device doesn’t use",
      risk: true,
    );
    uploads.add(const KeyUpload(state: KeyUploadState.unchecked));
    await says("Key backup couldn’t be checked", risk: true);
    // It was on when this opened, and is off by now.
    uploads.add(const KeyUpload(state: KeyUploadState.off));
    await says("Key backup isn’t on for this device", risk: true);
    uploads.addError(StateError("closed"));
    await says("Some message keys may not be backed up yet", risk: true);
    await t.tap(find.text("Cancel"));
    await t.pumpAndSettle();
    check(uploads.hasListener).isFalse();
  });

  testWidgets("keys that are still being backed up don't hold back signing "
      "out", (t) async {
    final uploads = StreamController<KeyUpload>()
      ..add(const KeyUpload(state: KeyUploadState.uploading, left: 12));
    addTearDown(uploads.close);
    final (
      session: _,
      :_Account account,
      phone: _,
      store: _,
      :File record,
    ) = await _phone(
      t,
      loom: _Backed(() async => _keys(backup: "Enabled", recovery: "Enabled"))
        ..upload = () => uploads.stream,
    );
    await _signOut(t, "Sign out");
    check(account.log).deepEquals(["server", "media", "imessage"]);
    check(record.existsSync()).isFalse();
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets("what signing out would lose is in view on a short screen", (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await _open(
      t,
      session:
          _Backed(() async => _keys(backup: "Enabled", recovery: "Enabled"))
            ..upload = () => Stream.value(
              const KeyUpload(state: KeyUploadState.unfinished, left: 2),
            ),
    );
    await askToSignOut(t);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(640, 320);
    addTearDown(t.view.reset);
    await t.pumpAndSettle();
    final Rect view = t.getRect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(SingleChildScrollView),
      ),
    );
    // Nothing can be asked for the media drafts here, which is said too.
    for (final lost in ["Media drafts: unknown", "2 message keys"]) {
      final Rect at = t.getRect(find.textContaining(lost));
      check(because: lost, at.top).isGreaterOrEqual(view.top);
      check(because: lost, at.top + 20).isLessOrEqual(view.bottom);
    }
    check(t.getRect(find.textContaining("Media drafts")).bottom)
        .isLessOrEqual(view.bottom);
  });

  testWidgets("the sign-out confirmation doesn't wait for a slow check, and "
      "takes its answer", (t) async {
    final slow = Completer<E2eeStatus>();
    await _open(t, session: _Backed(() => slow.future));
    await askToSignOut(t);
    check(find.text("Checking key backup and recovery…")).findsOne();
    slow.complete(_keys(backup: "Enabled", recovery: "Incomplete"));
    await t.pumpAndSettle();
    check(
      find.text(
        "Key backup is up to date · Recovery isn’t finished on this device",
      ),
    ).findsOne();
  });

  testWidgets("the sign-out confirmation asks afresh, not from when the page "
      "opened", (t) async {
    var backup = "Enabled";
    await _open(
      t,
      session: _Backed(() async => _keys(backup: backup, recovery: "Enabled")),
    );
    backup = "Unknown";
    await askToSignOut(t);
    check(
      find.text(
        "Key backup isn’t on for this device · Recovery is set up\n"
        "If you sign out now, some messages may never be readable again.",
      ),
    ).findsOne();
  });

  for (final (String name, Future<E2eeStatus> Function() answer) in [
    ("never answers", () => Completer<E2eeStatus>().future),
    ("fails", () async => throw StateError("offline")),
  ]) {
    testWidgets("a recovery check that $name doesn't hold back signing out", (
      t,
    ) async {
      final (session: _, :_Account account, phone: _, store: _, :File record) =
          await _phone(t, loom: _Backed(answer));
      await _signOut(t, "Sign out");
      check(account.log).deepEquals(["server", "media", "imessage"]);
      check(record.existsSync()).isFalse();
      debugDefaultTargetPlatformOverride = null;
    });
  }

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

  testWidgets("signing out leaves nothing of what a chat and its thread held", (
    t,
  ) async {
    final loom = _Stored();
    const room = "!theo-matrix:example.org";
    final String root = loom.post(room, "Where do we eat?", own: false);
    final String other = loom.post(room, "Who drives?", own: false);
    final (
      session: _,
      :_Account account,
      phone: _,
      :SharedPreferences store,
      record: _,
    ) = await _phone(
      t,
      loom: loom,
    );
    final kept = <Object?, Object?>{};
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("dev.petalnet.loom/media_drafts"),
      (call) async {
        switch (call.method) {
          case "load":
            return kept[call.arguments];
          case "count":
            return kept.length;
          case "discardAll":
            kept.clear();
            return 0;
        }
        final [Object? key, Object? data] = call.arguments as List<Object?>;
        data == null ? kept.remove(key) : kept[key] = data;
        return null;
      },
    );
    final NavigatorState pages = t.state(find.byType(Navigator).first);
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 500));
      }
    }

    @Dependencies([Composer])
    void stage(String name) => chatContainer(t)
        .read(composerProvider.notifier)
        .addPhotos([
          XFile.fromData(
            Uint8List(8),
            path: name,
            name: name,
            mimeType: "application/pdf",
          ),
        ]);
    // The chat, and the thread over it.
    for (final ThreadRef? thread in [null, (room: room, root: root)]) {
      pages
          .push(
            MaterialPageRoute<void>(
              builder: (_) => Conversation(
                person: loom.book.contacts.firstWhere((p) => p.id == "theo"),
                initialRoom: room,
                thread: thread,
              ),
            ),
          )
          .ignore();
      await settle();
      stage("lease.pdf");
      await settle();
    }
    // Another thread, with only words in it.
    pages
        .push(
          MaterialPageRoute<void>(
            builder: (_) => Conversation(
              person: loom.book.contacts.firstWhere((p) => p.id == "theo"),
              initialRoom: room,
              thread: (room: room, root: other),
            ),
          ),
        )
        .ignore();
    await settle();
    await t.enterText(find.byType(EditableText), "Not me");
    await settle();
    check(kept).length.equals(2);
    check(store.getKeys()).any((it) => it.contains(other));
    // From Settings, over both.
    pages
        .push(
          MaterialPageRoute<void>(
            builder: (_) => AccountDevices(service: account),
          ),
        )
        .ignore();
    await settle();
    await t.tap(find.text("Sign out"));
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
      if (account.log.contains("imessage")) break;
    }
    await settle();
    check(account.log).contains("imessage");
    check(find.byType(Conversation).evaluate()).isEmpty();
    check(kept).isEmpty();
    check(store.getKeys())
        .deepEquals({"openbubbles.engine", "alerts.generation"});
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

  testWidgets("a chat still open writes no draft back once they are erased, "
      "and does while signed in", (t) async {
    final (
      :MockLoom session,
      :_Account account,
      :_Phone phone,
      :SharedPreferences store,
      record: _,
    ) = await _phone(
      t,
    );
    final drafts = RoomDrafts(store, session.userId(), session);
    account.unreachable = true;
    await _signOut(t, "Sign out");
    check(account.log).isEmpty();
    drafts.write(_room, "Still here", null);
    check(drafts.read(_room).text).equals("Still here");

    // iMessage stays, so the page does too, and with it the chats.
    account.unreachable = false;
    phone.stuck = true;
    await _signOut(t, "Sign out");
    check(account.log).deepEquals(["server", "media", "imessage"]);
    drafts.write(_room, "Written back", null);
    await t.pump();
    check(store.getKeys().where((key) => key.startsWith("draft."))).isEmpty();
    // The same person signing in again keeps theirs.
    final next = RoomDrafts(store, session.userId(), _Stored())
      ..write(_room, "Mine again", null);
    check(next.read(_room).text).equals("Mine again");
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets("signing out of just iMessage leaves the Matrix account alone", (
    t,
  ) async {
    // Freshly started: iMessage is stopped, its engine file is gone, and only
    // the phone knows that a login is still saved.
    var saved = true;
    final calls = <String>[];
    final TestDefaultBinaryMessenger messenger =
        t.binding.defaultBinaryMessenger;
    final handlers = <String, Object? Function(MethodCall)>{
      "local_imessage": (call) {
        calls.add(call.method);
        if (call.method == "hasData") return saved;
        if (call.method == "signOut") {
          saved = false;
          return true;
        }
        return false;
      },
      "engine_file": (_) => "missing",
      "openbubbles_history": (_) => null,
      "imessage_alerts": (_) => <String, Object?>{"background": false},
    };
    for (final MapEntry(:key, :value) in handlers.entries) {
      final channel = MethodChannel("dev.petalnet.loom/$key");
      messenger.setMockMethodCallHandler(channel, (call) async => value(call));
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }
    final network = OpenBubblesNetwork();
    addTearDown(network.dispose);
    final (
      :MockLoom session,
      :_Account account,
      :_Phone phone,
      :SharedPreferences store,
      :File record,
    ) = await _phone(
      t,
      imessage: network,
    );
    final Set<String> kept = store.getKeys();
    await t.tap(find.text("iMessage"));
    await t.pump();
    await t.pump(Durations.extralong4);
    await t.pump(Durations.extralong4);
    check(find.text("Import OpenBubbles engine").evaluate()).isNotEmpty();
    final Finder row = find.text("Sign out of iMessage");
    await t.scrollUntilVisible(
      row,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await t.pump(Durations.extralong4);
    // Asking whether anything is saved is all that reached the phone.
    check(calls.toSet()).deepEquals({"hasData"});

    await t.tap(row);
    await t.pump(Durations.extralong4);
    for (final said in [
      "Apple sign-in",
      "registration",
      "saved messages",
      "imported history",
      "iMessage drafts",
      "removed from this phone",
      "Matrix account stays signed in",
    ]) {
      check(
        find
            .descendant(
              of: find.byType(Dialog),
              matching: find.textContaining(said),
            )
            .evaluate(),
      ).isNotEmpty();
    }
    await t.tap(find.text("Cancel"));
    await t.pump(Durations.extralong4);
    check(calls.toSet()).deepEquals({"hasData"});
    check(row.evaluate()).isNotEmpty();

    await t.tap(row);
    await t.pump(Durations.extralong4);
    await t.tap(find.text("Sign out"));
    await t.pump();
    await t.pump(Durations.extralong4);
    await t.pump(Durations.extralong4);
    await t.pump(Durations.extralong4);
    check(calls.where((c) => c == "signOut")).length.equals(1);
    check(calls).not((it) => it.contains("request"));
    check(row.evaluate()).isEmpty();

    // The Matrix login, its caches and its drafts were never touched.
    check(account.log).isEmpty();
    check(store.getKeys()).deepEquals(kept);
    check(record.existsSync()).isTrue();

    await t.pageBack();
    await t.pump();
    await t.pump(Durations.extralong4);
    check(find.text("On this phone · Not connected").evaluate()).length
        .equals(1);
    check(find.text("Needs attention").evaluate()).isEmpty();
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
    check(find.text("Wren Okafor").evaluate()).isEmpty();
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
    final account = _Account();
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(MockLoom()),
          accountServiceProvider.overrideWith((_, _) => account),
        ],
        child: const MaterialApp(home: SecurityPage()),
      ),
    );
    await t.pumpAndSettle();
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

  /// The devices page of [account], and every page it opens in the browser.
  Future<List<String>> openDevices(
    WidgetTester t,
    _Account account, {
    bool browser = true,
  }) async {
    const launcher = MethodChannel("plugins.flutter.io/url_launcher");
    final opened = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(launcher, (
      call,
    ) async {
      if (call.method == "launch") {
        opened.add((call.arguments as Map)["url"] as String);
      }
      return browser;
    });
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        launcher,
        null,
      ),
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => MockLoom())],
        child: MaterialApp(home: AccountSessions(service: account)),
      ),
    );
    await t.pumpAndSettle();
    return opened;
  }

  testWidgets("device activity ticks through the last seconds", (t) async {
    final account = _Account();
    account.rows.first["seen"] = clock.now().millisecondsSinceEpoch - 58000;
    await openDevices(t, account);
    check(find.textContaining("Last active 58s")).findsOne();
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    check(find.textContaining("Last active 59s")).findsOne();
    await t.pump(const Duration(seconds: 1));
    check(find.textContaining("Last active 1m")).findsOne();
  });

  const approval =
      "https://matrix.example.org/_matrix/client/v3/auth/m.login.sso/fallback/web?session=proof";
  const AccountRow asksApproval = {
    "stage": "m.login.sso",
    "session": "proof",
    "page": approval,
  };

  testWidgets("the devices page shows it is loading until they are there", (
    t,
  ) async {
    final account = _Account()..slow = Completer<void>();
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => MockLoom())],
        child: MaterialApp(home: AccountSessions(service: account)),
      ),
    );
    await t.pump();
    check(find.byType(LinearProgressIndicator)).findsOne();
    account.slow!.complete();
    await t.pumpAndSettle();
    check(find.byType(LinearProgressIndicator)).findsNothing();
    check(find.text("Desk laptop")).findsOne();
  });

  testWidgets("a device is signed out once that was approved in the browser", (
    t,
  ) async {
    final account = _Account()
      // More often than a password may be wrong.
      ..answers.addAll([for (var i = 0; i < 5; i++) asksApproval]);
    final List<String> opened = await openDevices(t, account);
    await t.tap(find.text("Desk laptop"));
    await t.pumpAndSettle();
    await t.tap(find.text("Sign out this device"));
    await t.pumpAndSettle();
    await t.tap(find.text("Sign out"));
    await t.pumpAndSettle();
    check(opened).isEmpty();
    check(find.text("Approve in your browser")).findsOne();
    check(find.textContaining("Opens matrix.example.org.")).findsOne();

    for (var i = 0; i < 5; i++) {
      check(find.text("Not approved yet").evaluate().length)
          .equals(i == 0 ? 0 : 1);
      await t.tap(find.text("Open page"));
      await t.pumpAndSettle();
      check(opened).deepEquals([for (var n = 0; n <= i; n++) approval]);
      await t.tap(find.text("Approved"));
      await t.pumpAndSettle();
    }
    check(account.steps).deepEquals([
      (null, null, false),
      for (var i = 0; i < 5; i++) ("proof", null, false),
    ]);
    check(find.text("Desk laptop")).findsNothing();
    check(find.byType(Dialog)).findsNothing();
  });

  testWidgets("an approval page's port is shown, and a server that changes "
      "is pointed out", (t) async {
    AccountRow at(String host) => {
      ...asksApproval,
      "page": "https://$host/approve?session=proof",
    };
    final account = _Account()
      ..answers.addAll([
        at("matrix.example.org:8448"),
        at("matrix.example.org:8448"),
        at("matrlx.example.org"),
      ]);
    await openDevices(t, account);
    await t.tap(find.text("Desk laptop"));
    await t.pumpAndSettle();
    await t.tap(find.text("Sign out this device"));
    await t.pumpAndSettle();
    await t.tap(find.text("Sign out"));
    await t.pumpAndSettle();
    for (var i = 0; i < 2; i++) {
      check(find.textContaining("Opens matrix.example.org:8448.")).findsOne();
      await t.tap(find.text("Open page"));
      await t.pumpAndSettle();
      await t.tap(find.text("Approved"));
      await t.pumpAndSettle();
    }
    check(find.text("The page has moved")).findsOne();
    check(
      find.textContaining(
        "Opens matrlx.example.org, not matrix.example.org:8448 as before. Go "
        "on only if you expected that.",
      ),
    ).findsOne();
  });

  testWidgets("giving up on the approval leaves the device signed in", (
    t,
  ) async {
    final account = _Account()..answers.addAll([asksApproval, asksApproval]);
    final List<String> opened = await openDevices(t, account);
    for (final give in ["before the page", "after it"]) {
      await t.tap(find.text("Desk laptop"));
      await t.pumpAndSettle();
      await t.tap(find.text("Sign out this device"));
      await t.pumpAndSettle();
      await t.tap(find.text("Sign out"));
      await t.pumpAndSettle();
      if (give == "after it") {
        await t.tap(find.text("Open page"));
        await t.pumpAndSettle();
      }
      await t.tap(find.text("Cancel"));
      await t.pumpAndSettle();
      check(find.byType(Dialog)).findsNothing();
      check(find.text("Desk laptop")).findsOne();
    }
    check(opened).deepEquals([approval]);
    check(account.steps.length).equals(2);
  });

  testWidgets("with no browser to approve in, it says so", (t) async {
    final account = _Account()..answers.add(asksApproval);
    await openDevices(t, account, browser: false);
    await t.tap(find.text("Desk laptop"));
    await t.pumpAndSettle();
    await t.tap(find.text("Sign out this device"));
    await t.pumpAndSettle();
    await t.tap(find.text("Sign out"));
    await t.pumpAndSettle();
    await t.tap(find.text("Open page"));
    await t.pumpAndSettle();
    check(find.text("Couldn’t open the browser. Try again.")).findsOne();
  });

  testWidgets("an OAuth account signs devices out on its server's page, or is "
      "not offered it", (t) async {
    const page = "https://account.example.org/account?device_id=BBBBBBBB";
    final account = _Account();
    account.rows[1]["elsewhere"] = true;
    account.rows[2]["elsewhere"] = true;
    account.pages["BBBBBBBB"] = page;
    final List<String> opened = await openDevices(t, account);

    await t.tap(find.text("Unnamed device"));
    await t.pumpAndSettle();
    check(find.text("Rename")).findsOne();
    check(find.text("Sign out this device")).findsNothing();
    await t.tapAt(Offset.zero);
    await t.pumpAndSettle();

    await t.tap(find.text("Desk laptop"));
    await t.pumpAndSettle();
    await t.tap(find.text("Sign out this device"));
    await t.pumpAndSettle();
    check(find.textContaining("Opens account.example.org.")).findsOne();
    await t.tap(find.text("Open page"));
    await t.pumpAndSettle();
    check(opened).deepEquals([page]);
    check(account.steps).isEmpty();
    check(find.text("Desk laptop")).findsOne();

    // Signed out there, it is gone when Loom is in front again.
    account.rows.removeAt(1);
    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(t.binding.handleAppLifecycleStateChanged);
    await t.pumpAndSettle();
    check(find.text("Desk laptop")).findsNothing();
  });

  testWidgets("a server that can't be asked where devices sign out is said "
      "to be, and asked again", (t) async {
    const page = "https://account.example.org/account?device_id=BBBBBBBB";
    final account = _Account()
      ..noAnswer = true
      ..slowPages = Completer<void>()
      ..pages["BBBBBBBB"] = page;
    account.rows[1]["elsewhere"] = true;
    account.rows[2]["elsewhere"] = true;
    const failed = "Couldn’t check where devices sign out";
    Future<void> choose() async {
      await t.tap(find.text("Desk laptop"));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      await t.tap(find.text("Sign out this device"));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
    }

    // The devices are there before the server has said anything.
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => MockLoom())],
        child: MaterialApp(home: AccountSessions(service: account)),
      ),
    );
    await t.pump();
    await t.pump();
    check(find.text("Desk laptop")).findsOne();
    check(find.text(failed)).findsNothing();
    // Asked for by then, the sign-out waits for the same answer.
    await choose();
    check(account.askedPages).equals(1);
    account.slowPages!.complete();
    account.slowPages = null;
    await t.pumpAndSettle();
    check(find.byType(Dialog)).findsNothing();
    check(find.textContaining("Couldn’t ask your server where")).findsOne();
    check(find.text(failed)).findsOne();

    // It is not taken for a server with no page: the way out stays, and asks.
    int asked = account.askedPages;
    await choose();
    await t.pumpAndSettle();
    check(account.askedPages).isGreaterThan(asked);
    check(find.text(failed)).findsOne();

    account.noAnswer = false;
    asked = account.askedPages;
    await t.tap(find.text(failed));
    await t.pumpAndSettle();
    check(account.askedPages).equals(asked + 1);
    check(find.text(failed)).findsNothing();
    await choose();
    check(find.textContaining("Opens account.example.org.")).findsOne();
    await t.tap(find.text("Cancel"));
    await t.pumpAndSettle();

    // Once it has said that it names none, there is nothing to offer.
    await t.tap(find.text("Unnamed device"));
    await t.pumpAndSettle();
    check(find.text("Sign out this device")).findsNothing();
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
