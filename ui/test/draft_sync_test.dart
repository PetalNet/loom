import "dart:async";
import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/composer/application/room_drafts.dart";
import "package:loom_ui_shell/src/features/composer/data/sign_outs.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/media/data/media_drafts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/contacts.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/presentation/account_devices.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

import "imessage_fake.dart";

/// An account whose server can be made unreachable, and that counts writes.
class _Account extends MockLoom {
  bool reachable = true;
  int writes = 0;

  /// While set and unfinished, the account's copy can't be read yet.
  Completer<void>? restoring;
  @override
  Future<String?> readDraft({required String roomId}) async {
    await restoring?.future;
    return await super.readDraft(roomId: roomId);
  }

  @override
  Future<void> writeDraft({required String roomId, required String data}) {
    if (!reachable) throw StateError("Device verification required");
    writes++;
    return super.writeDraft(roomId: roomId, data: data);
  }
}

/// The storage all tabs of a browser have in common.
class _Browser implements SignOuts {
  /// The login whose session is saved.
  String? saved = "first";
  final _ended = <String?, int>{};
  @override
  String? login() => saved;
  @override
  String? last(String? login) => _ended[login]?.toString();
  @override
  void note(String? login) => _ended[login] = (_ended[login] ?? 0) + 1;
}

const room = "!garden:example.org";

void main() {
  late SharedPreferences store;
  late _Account account;
  late RoomDrafts drafts;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = await SharedPreferences.getInstance();
    account = _Account();
    drafts = RoomDrafts(store, account.userId());
  });

  /// What signing out does to this device's copy.
  Future<void> wipeDevice() async {
    for (final String key in store.getKeys().toList()) {
      if (isAccountCache(key, account.userId())) await store.remove(key);
    }
  }

  /// Another device signed in to the same account saves [text].
  void elsewhere(String text) {
    final int ts = DateTime.now().millisecondsSinceEpoch + 60000;
    account.accountDrafts[room] = jsonEncode({
      "text": text,
      "reply": null,
      "ts": ts,
    });
  }

  group("a chat that is on this device alone", () {
    final String own = localRoomId((
      sender: "mailto:me@example.org",
      peer: "tel:+14155550123",
    ), "a" * 32);
    setUp(ApplePhone.new);
    tearDown(() {
      MediaDrafts.reset();
      RoomDrafts.reset();
    });

    test("never has its draft sent to the account", () async {
      drafts
        ..write(own, "Only here", null)
        ..write(room, "Bring the folding chairs", null);
      await drafts.push(account, own);
      check(account.writes).equals(0);
      // Nor does it count as one that is still to go there.
      check(drafts.unsynced).equals(1);
      check(await drafts.flush(account)).equals(0);
      check(account.writes).equals(1);
      check(account.accountDrafts.keys).deepEquals([room]);
      // Cleared, there is nothing to tell the account either.
      drafts.write(own, "", null);
      await drafts.push(account, own);
      check(await drafts.flush(account)).equals(0);
      check(account.writes).equals(1);
      check(store.getKeys().where((key) => key.contains(own))).isEmpty();
    });

    test("never takes a draft from the account", () async {
      account
        ..accountDrafts[own] = jsonEncode({
          "text": "From elsewhere",
          "reply": null,
          "ts": DateTime.now().millisecondsSinceEpoch + 60000,
        })
        // Reading it would wait for good.
        ..restoring = Completer();
      drafts.write(own, "Only here", null);
      check((await drafts.pull(account, own)).text).equals("Only here");
    });

    test("loses its draft with its network, and no other does", () async {
      drafts
        ..write(own, "Only here", null)
        ..write(room, "Bring the folding chairs", null);
      final other = RoomDrafts(store, "@lena:example.org")
        ..write(own, "Another login's", null);
      await drafts.eraseLocal();
      check(drafts.read(own).text).isEmpty();
      check(drafts.read(room).text).equals("Bring the folding chairs");
      check(other.read(own).text).isEmpty();
      // A chat still open as that happens saves its words too late.
      await MediaDrafts.eraseApple(() async {});
      drafts
        ..write(own, "Too late", null)
        ..write(room, "Bring chairs", null);
      check(drafts.read(own).text).isEmpty();
      check(drafts.read(room).text).equals("Bring chairs");
      MediaDrafts.keepApple();
      drafts.write(own, "Another login", null);
      check(drafts.read(own).text).equals("Another login");
    });
  });

  test("a draft survives signing out and back in", () async {
    drafts.write(room, "Bring the folding chairs", null);
    check(await drafts.flush(account)).equals(0);
    await wipeDevice();
    check(drafts.read(room).text).equals("");
    check((await drafts.pull(account, room)).text)
        .equals("Bring the folding chairs");
    // It is this device's working copy again.
    check(drafts.read(room).text).equals("Bring the folding chairs");
    check(drafts.unsynced).equals(0);
  });

  test("a draft typed on another device opens here", () async {
    elsewhere("Is Thursday still good?");
    check((await drafts.pull(account, room)).text)
        .equals("Is Thursday still good?");
  });

  test("sending it on another device clears it here", () async {
    drafts.write(room, "Is Thursday still good?", null);
    await drafts.push(account, room);
    elsewhere("");
    check((await drafts.pull(account, room)).text).equals("");
    check(drafts.read(room).text).equals("");
    check(store.getKeys().where((k) => k.startsWith("draft."))).isEmpty();
  });

  test(
    "clearing it elsewhere keeps text here that never reached the account",
    () async {
      account.reachable = false;
      drafts.write(room, "A long reply about the allotment rota", null);
      await check(drafts.push(account, room)).throws<StateError>();
      elsewhere("");
      check((await drafts.pull(account, room)).text)
          .equals("A long reply about the allotment rota");
      check(drafts.read(room).text)
          .equals("A long reply about the allotment rota");
      check(drafts.unsynced).equals(1);
      // It then goes out as the newest copy, so other devices take it.
      account.reachable = true;
      await drafts.push(account, room);
      await wipeDevice();
      check((await drafts.pull(account, room)).text)
          .equals("A long reply about the allotment rota");
    },
  );

  test(
    "a draft from elsewhere joins unsynced text here instead of replacing it",
    () async {
      account.reachable = false;
      drafts.write(room, "Bring the folding chairs", null);
      elsewhere("Is Thursday still good?");
      const both = "Bring the folding chairs\nIs Thursday still good?";
      check((await drafts.pull(account, room)).text).equals(both);
      // Asking again adds nothing more.
      check((await drafts.pull(account, room)).text).equals(both);
      check(drafts.unsynced).equals(1);
    },
  );

  test("newer typing here beats the account's older copy", () async {
    drafts.write(room, "First thought", null);
    await drafts.push(account, room);
    drafts.write(room, "Second thought", null);
    check((await drafts.pull(account, room)).text).equals("Second thought");
    await drafts.push(account, room);
    await wipeDevice();
    check((await drafts.pull(account, room)).text).equals("Second thought");
  });

  test(
    "a message typed and sent straight away never reaches the account",
    () async {
      drafts
        ..write(room, "On my way", null)
        ..write(room, "", null);
      await drafts.push(account, room);
      check(account.writes).equals(0);
      check(store.getKeys().where((k) => k.startsWith("draft."))).isEmpty();
    },
  );

  test("sending a synced draft clears the account's copy too", () async {
    drafts.write(room, "On my way", null);
    await drafts.push(account, room);
    drafts.write(room, "", null);
    await drafts.push(account, room);
    check(store.getKeys().where((k) => k.startsWith("draft."))).isEmpty();
    await wipeDevice();
    check((await drafts.pull(account, room)).text).equals("");
  });

  test(
    "sending while the draft is still uploading clears it afterwards",
    () async {
      drafts.write(room, "On my way", null);
      final Future<void> uploading = drafts.push(account, room);
      drafts.write(room, "", null);
      await uploading;
      check((await drafts.pull(account, room)).text).equals("");
      await wipeDevice();
      check((await drafts.pull(account, room)).text).equals("");
    },
  );

  test("unchanged drafts are not sent again", () async {
    drafts.write(room, "Bring the folding chairs", null);
    await drafts.push(account, room);
    drafts.write(room, "Bring the folding chairs", null);
    await drafts.push(account, room);
    check(account.writes).equals(1);
  });

  test(
    "a draft that can't sync stays here, is counted, and is retried",
    () async {
      account.reachable = false;
      drafts.write(room, "Bring the folding chairs", null);
      await check(drafts.push(account, room)).throws<StateError>();
      check(drafts.read(room).text).equals("Bring the folding chairs");
      check(await drafts.flush(account)).equals(1);
      check(signOutNote(apple: false, text: 1, media: 0))
          .endsWith("Text drafts not synced yet: 1");
      account.reachable = true;
      check(await drafts.flush(account)).equals(0);
      check(signOutNote(apple: false, text: 0, media: 0))
          .not((it) => it.contains("drafts"));
    },
  );

  test("a draft saved by an older build syncs on sign-out", () async {
    await store.setString(
      "draft.${jsonEncode([account.userId(), room])}",
      jsonEncode({"text": "From before the update", "reply": null}),
    );
    check(drafts.unsynced).equals(1);
    check(await drafts.flush(account)).equals(0);
    await wipeDevice();
    check((await drafts.pull(account, room)).text)
        .equals("From before the update");
  });

  test("a tab writes no draft back once another has signed out", () async {
    final browser = _Browser();
    final SignOuts own = signOuts;
    signOuts = browser;
    addTearDown(() => signOuts = own);
    // Two tabs on one login, each with a session of its own.
    final here = MockLoom();
    final there = MockLoom();
    RoomDrafts.begin(here);
    RoomDrafts.begin(there);
    final mine = RoomDrafts(store, here.userId(), here)
      ..write(room, "Still here", null);
    check(mine.read(room).text).equals("Still here");
    RoomDrafts.end(there);
    await store.clear();
    // This one is closed, and saves what is in its bar.
    mine.write(room, "Written back", null);
    check(mine.ended).isTrue();
    check(store.getKeys()).isEmpty();
    // Whoever signs in next here keeps theirs.
    browser.saved = "second";
    final next = MockLoom();
    RoomDrafts.begin(next);
    final theirs = RoomDrafts(store, next.userId(), next)
      ..write(room, "Mine", null);
    check(theirs.read(room).text).equals("Mine");
    check(mine.ended).isTrue();
    // The first tab still has its bar, and empties it. It is the same person.
    mine.write(room, "", null);
    check(theirs.read(room).text).equals("Mine");
  });

  test("a tab left on an earlier login that signs out ends no other", () async {
    final browser = _Browser();
    final SignOuts own = signOuts;
    signOuts = browser;
    addTearDown(() => signOuts = own);
    final stale = MockLoom();
    RoomDrafts.begin(stale);
    // Another tab signs in without that one having signed out.
    browser.saved = "second";
    final next = MockLoom();
    final beside = MockLoom();
    RoomDrafts.begin(next);
    RoomDrafts.begin(beside);
    RoomDrafts.end(stale);
    final theirs = RoomDrafts(store, next.userId(), next)
      ..write(room, "Mine", null);
    check(theirs.ended).isFalse();
    check(theirs.read(room).text).equals("Mine");
    // Its own sign-out still reaches each of its tabs.
    RoomDrafts.end(next);
    check(RoomDrafts(store, beside.userId(), beside).ended).isTrue();
  });

  test("another login's drafts are left alone", () async {
    RoomDrafts(store, "@someone:example.org").write(room, "Not mine", null);
    check(await drafts.flush(account)).equals(0);
    check(account.writes).equals(0);
  });

  testWidgets("typing in a chat reaches the account, and opens from it", (
    tester,
  ) async {
    final Contact p = account.book.contacts.firstWhere((p) => p.id == "theo");
    final String chat = p.routes.single.roomId;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    Future<void> open(Key key) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            deviceSettingsProvider.overrideWithValue(store),
            ...previewOverrides(account),
          ],
          child: MaterialApp(
            home: Conversation(key: key, person: p, initialRoom: chat),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final Finder field = find.byType(TextField);
    await open(const ValueKey("first"));
    await tester.enterText(field, "Bring the folding chairs");
    // Saved here at once, sent on only after typing has paused.
    await tester.pump(const Duration(milliseconds: 400));
    check(drafts.read(chat).text).equals("Bring the folding chairs");
    check(account.writes).equals(0);
    await tester.pump(const Duration(seconds: 2));
    check(account.writes).equals(1);
    check(account.accountDrafts[chat]!).contains("Bring the folding chairs");

    // Leaving the chat sends the latest without waiting for a pause.
    await tester.enterText(field, "Bring the folding chairs and a tarp");
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    check(account.accountDrafts[chat]!).contains("and a tarp");

    await wipeDevice();
    await open(const ValueKey("second"));
    check(tester.widget<TextField>(field).controller!.text)
        .equals("Bring the folding chairs and a tarp");
  });

  testWidgets(
    "a saved draft is there on the first frame while the account is slow",
    (tester) async {
      final Contact p = account.book.contacts.firstWhere((p) => p.id == "theo");
      final String chat = p.routes.single.roomId;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel("com.llfbandit.record/messages"),
        (_) async => null,
      );
      // The account holds an older copy and answers late, as it does while
      // the session is still restoring after a cold start.
      account.accountDrafts[chat] = jsonEncode({
        "text": "Bring the",
        "reply": null,
        "ts": 1,
      });
      account.restoring = Completer<void>();
      drafts.write(chat, "Bring the folding chairs", null);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            deviceSettingsProvider.overrideWithValue(store),
            ...previewOverrides(account),
          ],
          child: MaterialApp(
            home: Conversation(person: p, initialRoom: chat),
          ),
        ),
      );
      final Finder field = find.byType(TextField);
      check(tester.widget<TextField>(field).controller!.text)
          .equals("Bring the folding chairs");

      // Typing before the account answers builds on the saved draft.
      await tester.enterText(field, "Bring the folding chairs, please");
      await tester.pump(const Duration(milliseconds: 400));
      account.restoring!.complete();
      await tester.pumpAndSettle(const Duration(seconds: 3));
      check(tester.widget<TextField>(field).controller!.text)
          .equals("Bring the folding chairs, please");
      check(account.accountDrafts[chat]!).contains("chairs, please");
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );

  testWidgets("a newer draft from the account replaces an untouched one", (
    tester,
  ) async {
    final Contact p = account.book.contacts.firstWhere((p) => p.id == "theo");
    final String chat = p.routes.single.roomId;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    drafts.write(chat, "Bring the folding chairs", null);
    await drafts.push(account, chat);
    account.accountDrafts[chat] = jsonEncode({
      "text": "Bring the folding chairs and a tarp",
      "reply": null,
      "ts": DateTime.now().millisecondsSinceEpoch + 60000,
    });
    account.restoring = Completer<void>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deviceSettingsProvider.overrideWithValue(store),
          ...previewOverrides(account),
        ],
        child: MaterialApp(
          home: Conversation(person: p, initialRoom: chat),
        ),
      ),
    );
    final Finder field = find.byType(TextField);
    check(tester.widget<TextField>(field).controller!.text)
        .equals("Bring the folding chairs");
    account.restoring!.complete();
    await tester.pumpAndSettle();
    check(tester.widget<TextField>(field).controller!.text)
        .equals("Bring the folding chairs and a tarp");
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
