import "dart:async";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/people/presentation/contact_profile.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/verification/presentation/onboarding.dart";
import "package:loom_ui_shell/src/features/verification/presentation/verification_page.dart";
import "package:loom_ui_shell/src/features/verification/presentation/verify_person.dart";
import "package:loom_ui_shell/src/features/verification/presentation/verify_sheet.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

const _emoji = ["🐶", "🐱", "🦁", "🐎", "🦄", "🐷", "🐘"];
const _names = ["Dog", "Cat", "Lion", "Horse", "Unicorn", "Pig", "Elephant"];

/// An account nobody has set encryption up for, and one other person.
class _Account extends Fake implements LoomSession, DeviceVerification {
  new({this.asksPassword = false, this.hasBackup = false, this.gate});
  final bool asksPassword;

  /// Another app already keeps a key backup for the account.
  final bool hasBackup;

  /// Holds the setup open until completed, as a slow server would.
  final Completer<void>? gate;
  bool setUp = false;
  final passwords = <String?>[];

  /// Where the server wants new keys approved, and whether they were.
  String? approvalPage;
  bool approvedThere = false;

  /// The network is gone for as many setups as this.
  int failing = 0;
  final approvals = <bool>[];
  final asked = <String>[];
  final trust = <String, UserTrust>{};
  String state = "requested";

  /// The name the other person goes by; null when they have set none.
  String? peerName = "Mira Okafor";

  @override
  DeviceVerification get verification => this;
  @override
  String userId() => "@tester:loom.test";
  @override
  Future<E2eeStatus> e2EeStatus() async => E2eeStatus(
    deviceId: "FRESH",
    recovery: setUp ? "Enabled" : "Disabled",
    backup: setUp ? "Enabled" : "Unknown",
    crossSigningComplete: setUp,
    deviceVerified: setUp,
    hasIdentity: setUp,
  );
  @override
  Future<RecoverySetup> setupRecovery({
    String? password,
    bool approved = false,
  }) async {
    passwords.add(password);
    approvals.add(approved);
    await gate?.future;
    if (failing > 0) {
      failing--;
      throw StateError("made-up network failure");
    }
    if (hasBackup) {
      return const RecoverySetup(state: RecoverySetupState.exists);
    }
    if (approvalPage case final page? when !(approved && approvedThere)) {
      return RecoverySetup(
        state: RecoverySetupState.approvalNeeded,
        page: page,
      );
    }
    if (asksPassword && password != "correct horse") {
      return const RecoverySetup(state: RecoverySetupState.passwordNeeded);
    }
    setUp = true;
    return const RecoverySetup(
      state: RecoverySetupState.done,
      recoveryKey: "EsTc 1234 abcd 5678",
    );
  }

  String? incoming;
  @override
  Future<String?> incomingVerification() async => incoming;
  @override
  Future<UserTrust> trustOf({required String userId}) async =>
      trust[userId] ?? const UserTrust(verified: false, canVerify: false);
  @override
  Future<String> requestUserVerification({required String userId}) async {
    asked.add(userId);
    return "flow";
  }

  @override
  Future<VerificationSnapshot> verificationState({
    required String flowId,
  }) async => VerificationSnapshot(
    peer: asked.lastOrNull ?? "@mira:loom.test",
    peerName: peerName ?? asked.lastOrNull ?? "@mira:loom.test",
    state: state,
    emoji: state == "sas" ? _emoji : const [],
    emojiNames: state == "sas" ? _names : const [],
  );
  @override
  Future<void> verificationAction({
    required String flowId,
    required VerificationAction action,
  }) async {
    if (action == VerificationAction.acceptRequest) state = "sas";
    if (action == VerificationAction.confirmMatch) {
      state = "done";
      trust[asked.lastOrNull ?? "@mira:loom.test"] = const UserTrust(
        verified: true,
        canVerify: true,
      );
    }
  }
}

class _Chats extends MockLoom implements RoomTrustSource {
  new(this._rooms, this.account);
  final List<RoomSummary> _rooms;
  final _Account account;
  @override
  String? get addressBook => null;
  @override
  Stream<List<RoomSummary>> rooms() => Stream.value(_rooms);
  @override
  DeviceVerification? get verification => account;
  final changes = StreamController<void>.broadcast();
  @override
  Future<RoomTrust> roomTrust({required String roomId}) async =>
      throw StateError("not what these tests are about");
  @override
  Stream<void> trustChanges() => changes.stream;
}

RoomSummary _dm(String id, String name, String network, {String? dmUser}) =>
    RoomSummary(
      faces: const [],
      reactions: true,
      id: id,
      name: name,
      unread: BigInt.zero,
      previewSettled: true,
      lastRead: false,
      encrypted: true,
      network: network,
      dmIdentifiers: const [],
      dmUser: dmUser,
      isDirect: true,
      markedUnread: false,
      invite: false,
      isSpace: false,
      isChannel: false,
      isBridgeBot: false,
      favourite: false,
      lowPriority: false,
      muted: false,
      archived: false,
      lastTs: BigInt.from(1766500000000),
      lastMessage: "See you there",
    );

void main() {
  testWidgets("a fresh account sets up recovery and is shown its key once", (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == "Clipboard.setData") {
          copied = (call.arguments as Map)["text"] as String;
        }
        return null;
      },
    );
    final account = _Account(asksPassword: true);
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => account)],
        child: const MaterialApp(home: VerificationPage()),
      ),
    );
    await t.pumpAndSettle();

    // Nothing that needs another device or an existing key is offered.
    check(find.text("Encryption isn't set up")).findsOne();
    check(find.text("Verify with another device")).findsNothing();
    check(find.text("Recover keys")).findsNothing();

    await t.tap(find.widgetWithText(FilledButton, "Set up recovery"));
    await t.pumpAndSettle();
    await t.tap(find.text("Create recovery key"));
    await t.pumpAndSettle();
    check(find.text("Confirm it's you")).findsOne();
    await t.enterText(find.byType(TextField), "wrong");
    await t.tap(find.text("Continue"));
    await t.pumpAndSettle();
    check(find.text("That password didn't work.")).findsOne();
    await t.enterText(find.byType(TextField), "correct horse");
    await t.tap(find.text("Continue"));
    await t.pumpAndSettle();
    check(account.passwords).deepEquals([null, "wrong", "correct horse"]);

    check(find.text("Save your recovery key")).findsOne();
    check(find.text("EsTc 1234 abcd 5678")).findsOne();
    await t.tap(find.text("Copy key"));
    await t.pumpAndSettle();
    check(copied).equals("EsTc 1234 abcd 5678");
    check(find.text("Copied")).findsOne();
    check(find.byType(SnackBar)).findsNothing();
    await t.tap(find.text("I saved it"));
    await t.pumpAndSettle();

    // The page now describes a set-up account, with no second setup.
    check(find.text("Device verified")).findsOne();
    check(find.text("Set up recovery")).findsNothing();
    check(find.text("EsTc 1234 abcd 5678")).findsNothing();
  });

  testWidgets(
    "an account without a password approves its keys in the browser",
    (t) async {
      await t.binding.setSurfaceSize(const Size(420, 900));
      addTearDown(() => t.binding.setSurfaceSize(null));
      const launcher = MethodChannel("plugins.flutter.io/url_launcher");
      final opened = <String>[];
      var browser = false;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(launcher, (
        call,
      ) async {
        if (browser && call.method == "launch") {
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
      const page = "https://matrix.example.org/approve?session=made-up";
      final account = _Account()..approvalPage = page;
      await t.pumpWidget(
        ProviderScope(
          overrides: [accountProvider.overrideWithBuild((_, _) => account)],
          child: const MaterialApp(home: VerificationPage()),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, "Set up recovery"));
      await t.pumpAndSettle();
      await t.tap(find.text("Create recovery key"));
      await t.pumpAndSettle();
      check(find.text("Approve it in your browser")).findsOne();
      check(find.textContaining("matrix.example.org")).findsOne();

      await t.tap(find.text("Open page"));
      await t.pumpAndSettle();
      check(find.text("Loom couldn't open a browser. Try again.")).findsOne();
      browser = true;
      await t.tap(find.text("Open page"));
      await t.pumpAndSettle();
      check(opened).deepEquals([page]);

      // Said too early, it says so and stays.
      await t.tap(find.text("I approved it"));
      await t.pumpAndSettle();
      check(find.textContaining("hasn't had your approval yet")).findsOne();
      await t.tap(find.text("Open page"));
      await t.pumpAndSettle();
      account.approvedThere = true;
      await t.tap(find.text("I approved it"));
      await t.pumpAndSettle();
      check(account.approvals).deepEquals([false, true, true]);
      check(account.passwords).deepEquals([null, null, null]);
      check(find.text("EsTc 1234 abcd 5678")).findsOne();
      await t.tap(find.text("I saved it"));
      await t.pumpAndSettle();
      check(find.text("Device verified")).findsOne();
    },
  );

  /// The setup dialog of [account] as its server first asks for approval,
  /// and every page it opens. No browser opens while [browser] says false.
  Future<List<String>> askedToApprove(
    WidgetTester t,
    _Account account, {
    bool Function()? browser,
  }) async {
    await t.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    const launcher = MethodChannel("plugins.flutter.io/url_launcher");
    final opened = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(launcher, (
      call,
    ) async {
      final bool opens = browser?.call() ?? true;
      if (opens && call.method == "launch") {
        opened.add((call.arguments as Map)["url"] as String);
      }
      return opens;
    });
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        launcher,
        null,
      ),
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => account)],
        child: const MaterialApp(home: VerificationPage()),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, "Set up recovery"));
    await t.pumpAndSettle();
    await t.tap(find.text("Create recovery key"));
    await t.pumpAndSettle();
    return opened;
  }

  testWidgets("the server the approval page is on is always on show, and one "
      "that changes is pointed out", (t) async {
    var browser = false;
    final account = _Account()
      ..approvalPage = "https://account.example.org:8443/approve?session=1";
    final List<String> opened = await askedToApprove(
      t,
      account,
      browser: () => browser,
    );
    const named = "Opens account.example.org:8443";
    check(find.text(named)).findsOne();
    await t.tap(find.text("Open page"));
    await t.pumpAndSettle();
    check(find.text("Loom couldn't open a browser. Try again.")).findsOne();
    check(find.text(named)).findsOne();
    browser = true;
    await t.tap(find.text("Open page"));
    await t.pumpAndSettle();
    check(find.text(named)).findsOne();
    await t.tap(find.text("I approved it"));
    await t.pumpAndSettle();
    check(find.textContaining("hasn't had your approval yet")).findsOne();
    check(find.text(named)).findsOne();

    // Another host, or the same one on another port, with the old one named
    // beside it, for as long as it is not the one first shown.
    for (final other in ["account.example.org", "acc0unt.example.org:8443"]) {
      account.approvalPage = "https://$other/approve?session=2";
      await t.tap(find.text("I approved it"));
      await t.pumpAndSettle();
      final Finder moved = find.text(
        "Opens $other, not account.example.org:8443 as before. Go on only if "
        "you expected that.",
      );
      check(moved).findsOne();
      check(find.text(named)).findsNothing();
      final int before = opened.length;
      browser = false;
      await t.tap(find.text("Open page"));
      await t.pumpAndSettle();
      check(moved).findsOne();
      check(opened.length).equals(before);
      browser = true;
      await t.tap(find.text("Open page"));
      await t.pumpAndSettle();
      check(opened.last).equals(account.approvalPage!);
      check(moved).findsOne();
    }
  });

  testWidgets("a network that failed on the way back does not lose the "
      "approval", (t) async {
    final account = _Account()..approvalPage = "https://matrix.example.org/a";
    final List<String> opened = await askedToApprove(t, account);
    await t.tap(find.text("Open page"));
    await t.pumpAndSettle();
    account
      ..approvedThere = true
      ..failing = 2;
    await t.tap(find.text("I approved it"));
    await t.pumpAndSettle();
    for (var i = 0; i < 2; i++) {
      check(find.text("Recovery isn't set up")).findsOne();
      await t.tap(find.text("Try again"));
      await t.pumpAndSettle();
    }
    check(account.approvals).deepEquals([false, true, true, true]);
    check(find.text("EsTc 1234 abcd 5678")).findsOne();
    check(opened).length.equals(1);
  });

  testWidgets("giving up on the approval leaves the account not set up", (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final account = _Account()
      ..approvalPage = "https://matrix.example.org/approve";
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => account)],
        child: const MaterialApp(home: VerificationPage()),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, "Set up recovery"));
    await t.pumpAndSettle();
    await t.tap(find.text("Create recovery key"));
    await t.pumpAndSettle();
    await t.tap(find.text("Cancel"));
    await t.pumpAndSettle();
    check(find.text("Encryption isn't set up")).findsOne();
    check(account.setUp).isFalse();
  });

  testWidgets("the back button can't lose the key", (t) async {
    await t.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final gate = Completer<void>();
    final account = _Account(gate: gate);
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => account)],
        child: const MaterialApp(home: VerificationPage()),
      ),
    );
    await t.pumpAndSettle();

    // Before anything is made, back is "Not now".
    await t.tap(find.widgetWithText(FilledButton, "Set up recovery"));
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    check(find.text("Create recovery key")).findsNothing();
    check(find.text("Encryption isn't set up")).findsOne();

    await t.tap(find.widgetWithText(FilledButton, "Set up recovery"));
    await t.pumpAndSettle();
    await t.tap(find.text("Create recovery key"));
    await t.pump();
    check(find.text("Creating your key…")).findsOne();
    // While the key is being made, back does nothing.
    await t.binding.handlePopRoute();
    await t.pump();
    check(find.text("Creating your key…")).findsOne();

    gate.complete();
    await t.pumpAndSettle();
    check(find.text("EsTc 1234 abcd 5678")).findsOne();
    // Nor while it is on screen: only "I saved it" leaves.
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    check(find.text("EsTc 1234 abcd 5678")).findsOne();
    await t.tap(find.text("I saved it"));
    await t.pumpAndSettle();
    check(find.text("Device verified")).findsOne();
  });

  testWidgets("an account another app set up is asked for that key", (t) async {
    await t.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final pages = <String, Widget>{
      "Unlock": const VerifyGate(child: Text("inbox")),
      "Recover keys": const VerificationPage(),
    };
    for (final MapEntry(key: unlock, value: page) in pages.entries) {
      await t.pumpWidget(
        ProviderScope(
          key: ValueKey(unlock),
          overrides: [
            deviceSettingsProvider.overrideWithValue(prefs),
            accountProvider.overrideWithBuild(
              (_, _) => _Account(hasBackup: true),
            ),
          ],
          child: MaterialApp(home: page),
        ),
      );
      await t.pumpAndSettle();
      check(find.text(unlock)).findsNothing();
      await t.tap(find.widgetWithText(FilledButton, "Set up recovery"));
      await t.pumpAndSettle();
      await t.tap(find.text("Create recovery key"));
      await t.pumpAndSettle();
      check(find.text("This account has a recovery key")).findsOne();
      await t.tap(find.text("Enter recovery key"));
      await t.pumpAndSettle();

      // The key field it pointed to is on screen, and making a second key
      // is no longer offered.
      check(find.byType(TextField)).findsOne();
      check(find.widgetWithText(FilledButton, unlock)).findsOne();
      check(find.text("Set up recovery")).findsNothing();
      check(find.text("Verify with another device")).findsNothing();
    }
  });

  testWidgets("sign-in on a fresh account offers setup, not unlocking", (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          deviceSettingsProvider.overrideWithValue(prefs),
          accountProvider.overrideWithBuild((_, _) => _Account()),
        ],
        child: const MaterialApp(home: VerifyGate(child: Text("inbox"))),
      ),
    );
    await t.pumpAndSettle();
    check(find.text("Protect your messages")).findsOne();
    check(find.text("Verify with another device")).findsNothing();
    check(find.text("Use recovery key")).findsNothing();
    await t.tap(find.widgetWithText(FilledButton, "Set up recovery"));
    await t.pumpAndSettle();
    await t.tap(find.text("Create recovery key"));
    await t.pumpAndSettle();
    await t.tap(find.text("I saved it"));
    await t.pumpAndSettle();
    check(find.text("inbox")).findsOne();
  });

  testWidgets("someone with keys is verified by comparing emoji", (t) async {
    final account = _Account()
      ..trust["@mira:loom.test"] = const UserTrust(
        verified: false,
        canVerify: true,
      );
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => account)],
        child: const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                VerifyPersonCard(
                  person: (userId: "@mira:loom.test", name: "Mira Okafor"),
                ),
                // No keys to compare: nothing to show.
                VerifyPersonCard(
                  person: (userId: "@odo:loom.test", name: "Odo Vance"),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    check(find.text("Verify Odo Vance")).findsNothing();
    await t.tap(find.text("Verify Mira Okafor"));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    check(account.asked).deepEquals(["@mira:loom.test"]);
    check(find.text("Waiting for Mira Okafor")).findsOne();
    check(find.text("@mira:loom.test")).findsOne();

    account.state = "sas";
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    check(
      find.text(
        "Check that Mira Okafor sees the same emoji, in the same order.",
      ),
    ).findsOne();
    check(find.text("@mira:loom.test")).findsOne();
    await t.tap(find.text("They match"));
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    check(find.text("Mira Okafor is verified")).findsOne();
    check(find.text("@mira:loom.test")).findsOne();
    await t.tap(find.text("Done"));
    await t.pumpAndSettle();
    check(find.text("Verified")).findsOne();
    check(find.text("Verify Mira Okafor")).findsNothing();
  });

  testWidgets("a person's request opens the same compare, named for them", (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    var deviceVerified = 0;
    final account = _Account()
      ..incoming = "flow"
      ..state = "incoming";
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => account)],
        child: MaterialApp(
          home: IncomingVerification(
            onVerified: () async => deviceVerified++,
            child: const Scaffold(body: Text("inbox")),
          ),
        ),
      ),
    );
    await t.pump(const Duration(seconds: 2));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    // A name is anyone's to take: who is asking is on screen at every
    // step, as their whole Matrix ID.
    check(find.text("Verify Mira Okafor?")).findsOne();
    check(find.text("@mira:loom.test")).findsOne();
    account.incoming = null;
    await t.tap(find.text("Accept"));
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    check(find.text("@mira:loom.test")).findsOne();
    await t.tap(find.text("They match"));
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    check(find.text("Mira Okafor is verified")).findsOne();
    check(find.text("@mira:loom.test")).findsOne();
    await t.tap(find.text("Done"));
    await t.pumpAndSettle();
    // Verifying someone else is not this device being verified.
    check(deviceVerified).equals(0);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets("a compare whose result is not in yet says nobody is verified", (
    t,
  ) async {
    final account = _Account()
      ..trust["@mira:loom.test"] = const UserTrust(
        verified: false,
        canVerify: true,
      )
      ..state = "confirming";
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => account)],
        child: const MaterialApp(
          home: Scaffold(
            body: VerifyPersonCard(
              person: (userId: "@mira:loom.test", name: "Mira Okafor"),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text("Verify Mira Okafor"));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    // Compared, and the trust it was for has not shown yet.
    check(find.text("Finishing up")).findsOne();
    check(find.text("Step 4 of 4 · Checking the result")).findsOne();
    check(find.text("Mira Okafor is verified")).findsNothing();
    check(find.text("They match")).findsNothing();

    // It never shows: the flow ends as one that verified nobody.
    account.state = "cancelled";
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    check(find.text("Verification cancelled")).findsOne();
    check(find.text("Mira Okafor is verified")).findsNothing();
    await t.tap(find.text("Close"));
    await t.pumpAndSettle();
    check(find.text("Verify Mira Okafor")).findsOne();
  });

  testWidgets("someone with no name is asked about by their whole ID", (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final account = _Account()
      ..incoming = "flow"
      ..state = "incoming"
      ..peerName = null;
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => account)],
        child: MaterialApp(
          home: IncomingVerification(
            onVerified: () async {},
            child: const Scaffold(body: Text("inbox")),
          ),
        ),
      ),
    );
    await t.pump(const Duration(seconds: 2));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    // Named by the ID, which is then not repeated under itself.
    check(find.text("Verify @mira:loom.test?")).findsOne();
    check(find.text("@mira:loom.test")).findsNothing();
    account.incoming = null;
    await t.tap(find.text("Decline"));
    await t.pumpAndSettle();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets("the contact page offers it for Matrix people only", (t) async {
    await t.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final account = _Account()
      ..trust["@mira:loom.test"] = const UserTrust(
        verified: false,
        canVerify: true,
      )
      ..trust["@signal_77:loom.test"] = const UserTrust(
        verified: false,
        canVerify: true,
      );
    final session = _Chats([
      _dm("!m", "Mira Okafor", "matrix", dmUser: "@mira:loom.test"),
      _dm("!s", "Odo Vance", "signal", dmUser: "@signal_77:loom.test"),
    ], account);
    Future<void> open(String name) async {
      await t.pumpWidget(
        ProviderScope(
          key: ValueKey(name),
          overrides: [...previewOverrides(session)],
          child: MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                final Contact? card = ref
                    .watch(addressBookProvider(session))
                    .cards
                    .where((c) => c.name == name)
                    .firstOrNull;
                if (card == null) return const SizedBox.shrink();
                return Scaffold(
                  body: Center(
                    child: FilledButton(
                      onPressed: () => openContactProfile(context, card),
                      child: const Text("Open profile"),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text("Open profile"));
      await t.pumpAndSettle();
    }

    await open("Mira Okafor");
    check(find.text("Verify Mira Okafor")).findsOne();
    // Verified elsewhere, and then their identity changes: the open page
    // follows both.
    for (final verified in [true, false]) {
      account.trust["@mira:loom.test"] = UserTrust(
        verified: verified,
        canVerify: true,
      );
      session.changes.add(null);
      await t.pumpAndSettle();
      check(find.text("Verified")).findsExactly(verified ? 1 : 0);
    }
    check(find.text("Verify Mira Okafor")).findsOne();
    await open("Odo Vance");
    check(find.text("Networks")).findsOne();
    check(find.text("Verify Odo Vance")).findsNothing();
  });
}
