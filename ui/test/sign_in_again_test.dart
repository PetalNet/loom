import "dart:async";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/data/sync_monitor.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/session/presentation/sign_in_again_prompt.dart";
import "package:material_ui/material_ui.dart";

/// Sync statuses come from the test, as the core reports them.
class _Account extends MockLoom {
  final status = StreamController<String>();
  @override
  Stream<String> startSync() => status.stream;
}

/// Signed in on this device, with no recovery to read its history again.
class _Unbacked extends _Account {
  @override
  bool get storesOnDevice => true;
  @override
  Future<E2eeStatus> e2EeStatus() async => const E2eeStatus(
    deviceId: "WRENPHONE",
    recovery: "Disabled",
    backup: "Unknown",
    crossSigningComplete: true,
    deviceVerified: true,
    hasIdentity: true,
  );
}

void main() {
  testWidgets("sync stopped on stale keys is not taken for a lost connection", (
    t,
  ) async {
    await t.pumpWidget(const SizedBox());
    final sources = <StreamController<String>>[];
    final statuses = <String>[];
    final StreamSubscription<String> sub = monitorSync(
      subscribe: () {
        sources.add(StreamController<String>());
        return sources.last.stream;
      },
      refresh: () async {},
    ).listen(statuses.add);
    sources.single
      ..add("synced")
      ..add(staleKeys);
    await t.pump();
    // The core says nothing more. Any other status left silent this long
    // is reported as a reconnect and subscribed to again.
    await t.pump(const Duration(minutes: 10));
    check(statuses).deepEquals(["synced", staleKeys]);
    check(sources).length.equals(1);
    unawaited(sub.cancel());
    await t.pump();
  });

  testWidgets("stale keys ask before anything is signed out", (t) async {
    final session = _Account();
    addTearDown(session.status.close);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: const MaterialApp(
          home: SignInAgainPrompt(child: Scaffold(body: Text("Chats"))),
        ),
      ),
    );
    Future<void> report(String status) async {
      session.status.add(status);
      await t.pump();
      await t.pumpAndSettle();
    }

    await report("synced");
    check(find.text("Sign in again?").evaluate()).isEmpty();
    await report(staleKeys);
    check(find.text("Sign in again?").evaluate()).isNotEmpty();
    // Declining changes nothing: no page opens, nobody is signed out.
    await t.tap(find.text("Cancel"));
    await t.pumpAndSettle();
    check(find.text("Sign in again?").evaluate()).isEmpty();
    check(find.text("Chats").evaluate()).isNotEmpty();
    check(find.text("Account & devices").evaluate()).isEmpty();
    // Asked once each time sync stops, not on every look at the status.
    await report("running");
    await report(staleKeys);
    check(find.text("Sign in again?").evaluate()).length.equals(1);
    // Agreeing only opens the page that signs out, which says why sync
    // stopped and asks again itself.
    await t.tap(find.text("Continue"));
    await t.pumpAndSettle();
    check(find.text("Account & devices").evaluate()).isNotEmpty();
    check(find.textContaining("Stopped · sign out and back in").evaluate())
        .isNotEmpty();
    check(find.text("Sign out of Loom?").evaluate()).isEmpty();
  });

  // On a phone the account page is all of Settings that this opens.
  testWidgets("signing out from there says what state recovery is in", (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    final session = _Unbacked();
    addTearDown(session.status.close);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: const MaterialApp(
          home: SignInAgainPrompt(child: Scaffold(body: Text("Chats"))),
        ),
      ),
    );
    session.status.add(staleKeys);
    await t.pump();
    await t.pumpAndSettle();
    await t.tap(find.text("Continue"));
    await t.pumpAndSettle();
    await t.tap(find.text("Sign out"));
    // Counting media drafts reads the disk, which fake time can't wait on.
    for (
      var i = 0;
      i < 40 && find.text("Sign out of Loom?").evaluate().isEmpty;
      i++
    ) {
      await t.runAsync(() => Future<void>.delayed(Durations.short2));
      await t.pump(Durations.medium2);
      final Finder contacts = find.text("Continue");
      if (contacts.evaluate().isNotEmpty) await t.tap(contacts);
    }
    check(find.text("Sign out of Loom?").evaluate()).length.equals(1);
    check(
      find
          .text(
            "Key backup isn’t on for this device · Recovery isn’t set up\n"
            "If you sign out now, some messages may never be readable again.",
          )
          .evaluate(),
    ).length.equals(1);
  });

  testWidgets("a session the server ended asks too, and says what is lost", (
    t,
  ) async {
    final session = _Account();
    addTearDown(session.status.close);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: const MaterialApp(
          home: SignInAgainPrompt(child: Scaffold(body: Text("Chats"))),
        ),
      ),
    );
    session.status.add(signedOut);
    await t.pump();
    await t.pumpAndSettle();
    check(find.text("Sign in again?").evaluate()).length.equals(1);
    check(find.textContaining("Your server has ended this session").evaluate())
        .isNotEmpty();
    check(find.textContaining("can't be read again").evaluate()).isNotEmpty();
    check(syncEnded("offline")).isFalse();
  });

  // Drafts follow the account (#413): only what it doesn't have goes, which
  // can be one that synced before the account's identity was reset.
  for (final String status in const [staleKeys, signedOut]) {
    testWidgets("says what signing out removes on $status", (t) async {
      final session = _Account();
      addTearDown(session.status.close);
      await t.pumpWidget(
        ProviderScope(
          overrides: [...previewOverrides(session)],
          child: const MaterialApp(
            home: SignInAgainPrompt(child: Scaffold(body: Text("Chats"))),
          ),
        ),
      );
      session.status.add(status);
      await t.pump();
      await t.pumpAndSettle();
      final String note = t
          .widget<Text>(find.textContaining("Signing out removes"))
          .data!;
      check(note)
        ..contains("encryption keys")
        ..contains("unsent messages")
        ..contains("drafts that only this device still has");
      check("drafts".allMatches(note)).length.equals(1);
    });
  }
}
