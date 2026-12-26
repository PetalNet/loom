import "dart:async";
import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/composer/application/room_drafts.dart";
import "package:loom_ui_shell/src/features/composer/data/sign_outs.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/presentation/account_devices.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

/// An account whose server can be made unreachable, and that counts writes.
class _Account extends MockLoom {
  bool reachable = true;
  int writes = 0;

  /// The sync status, once a test takes it over.
  StreamController<String>? status;
  @override
  Stream<String> startSync() => status?.stream ?? super.startSync();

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
      check(signOutLoss(text: 1, media: 0))
          .equals("Text drafts not synced yet: 1");
      account.reachable = true;
      check(await drafts.flush(account)).equals(0);
      check(signOutLoss(text: 0, media: 0)).isNull();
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

  test("a draft sent here does not come back with its own late echo", () async {
    drafts.write(room, "On my way", null);
    await drafts.push(account, room);
    final String echo = account.accountDrafts[room]!;
    drafts.write(room, "", null);
    await drafts.push(account, room);
    // Sync still has what was uploaded before it was sent.
    account.accountDrafts[room] = echo;
    check((await drafts.pull(account, room)).text).equals("");
    // Nor on the next start.
    final again = RoomDrafts(store, account.userId());
    check((await again.pull(account, room)).text).equals("");
    // The next draft is newer than the one cleared, whatever the clock says.
    drafts.write(room, "Nearly there", null);
    check((await drafts.pull(account, room)).text).equals("Nearly there");
  });

  test("a draft no sync has brought yet is not written over", () async {
    drafts.write(room, "Bring the folding chairs", null);
    elsewhere("Is Thursday still good?");
    await drafts.push(account, room);
    const both = "Bring the folding chairs\nIs Thursday still good?";
    check(account.accountDrafts[room]!).contains(jsonEncode(both));
    check(drafts.read(room).text).equals(both);
    check(drafts.unsynced).equals(0);
  });

  test("two drafts of the same time end up as the account's", () async {
    drafts.write(room, "Bring the folding chairs", null);
    await drafts.push(account, room);
    final mine =
        jsonDecode(account.accountDrafts[room]!) as Map<String, Object?>;
    account.accountDrafts[room] = jsonEncode({
      "text": "Is Thursday still good?",
      "reply": null,
      "ts": mine["ts"],
    });
    check((await drafts.pull(account, room)).text)
        .equals("Is Thursday still good?");
  });

  test("a draft that went on from this one replaces it", () async {
    account.reachable = false;
    drafts.write(room, "Bring the", null);
    elsewhere("Bring the folding chairs");
    check((await drafts.pull(account, room)).text)
        .equals("Bring the folding chairs");
  });

  test("signing out leaves nothing behind of a draft that was sent", () async {
    drafts.write(room, "On my way", null);
    await drafts.push(account, room);
    drafts.write(room, "", null);
    await drafts.push(account, room);
    check(store.getKeys()).isNotEmpty();
    await wipeDevice();
    check(store.getKeys()).isEmpty();
  });

  group("while a chat is open", () {
    late String chat;
    setUp(() {
      chat = account.book.contacts
          .firstWhere((p) => p.id == "theo")
          .routes
          .single
          .roomId;
    });
    final Finder field = find.byType(TextField);
    String shown(WidgetTester tester) =>
        tester.widget<TextField>(field).controller!.text;

    Future<void> open(
      WidgetTester tester, {
      String person = "theo",
      bool route = true,
    }) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel("com.llfbandit.record/messages"),
        (_) async => null,
      );
      final Contact p = account.book.contacts.firstWhere((p) => p.id == person);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            deviceSettingsProvider.overrideWithValue(store),
            ...previewOverrides(account),
          ],
          child: MaterialApp(
            home: Conversation(person: p, initialRoom: route ? chat : null),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    }

    /// A sync brings [text], written on another device.
    Future<void> arrives(WidgetTester tester, String text) async {
      account.accountDrafts[chat] = jsonEncode({
        "text": text,
        "reply": null,
        "ts": DateTime.now().millisecondsSinceEpoch + 60000,
      });
      account.draftNews.add(chat);
      await tester.pumpAndSettle();
    }

    testWidgets("a newer draft shows without opening it again", (tester) async {
      drafts.write(chat, "Bring the folding chairs", null);
      await drafts.push(account, chat);
      final int before = account.writes;
      await open(tester);
      await arrives(tester, "Bring the folding chairs and a tarp");
      check(shown(tester)).equals("Bring the folding chairs and a tarp");
      await arrives(tester, "Is Thursday still good?");
      check(shown(tester)).equals("Is Thursday still good?");
      await close(tester);
      check(account.writes).equals(before);
    });

    testWidgets("one cleared on another device goes", (tester) async {
      drafts.write(chat, "On my way", null);
      await drafts.push(account, chat);
      await open(tester);
      check(shown(tester)).equals("On my way");
      await arrives(tester, "");
      check(shown(tester)).equals("");
      await close(tester);
      check(drafts.read(chat).text).equals("");
    });

    testWidgets("what is typed there stays, and nothing is lost", (
      tester,
    ) async {
      await open(tester);
      await tester.enterText(field, "Bring the folding chairs");
      await tester.pump(const Duration(seconds: 3));
      final int before = account.writes;
      await arrives(tester, "Is Thursday still good?");
      check(shown(tester)).equals("Bring the folding chairs");
      // Leaving it like that writes nothing over the newer one.
      await tester.pump(const Duration(seconds: 3));
      check(account.writes).equals(before);
      check(account.accountDrafts[chat]!).contains("Is Thursday still good?");
      // Typing on keeps it below.
      await tester.enterText(field, "Bring the folding chairs, please");
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 3));
      check(shown(tester)).equals("Bring the folding chairs, please");
      const both = "Bring the folding chairs, please\nIs Thursday still good?";
      check(account.accountDrafts[chat]!).contains(jsonEncode(both));
      await close(tester);
      check(drafts.read(chat).text).equals(both);
    });

    testWidgets("leaving a chat typed in doesn't return what was sent", (
      tester,
    ) async {
      await open(tester);
      await tester.enterText(field, "On my way");
      await tester.pump(const Duration(seconds: 3));
      await arrives(tester, "");
      check(shown(tester)).equals("On my way");
      await close(tester);
      check(drafts.read(chat).text).equals("");
      check(jsonDecode(account.accountDrafts[chat]!))
          .isA<Map<String, Object?>>()
          .has((m) => m["text"] ?? m["body"], "text")
          .equals("");
    });

    testWidgets("coming back to the app shows what was written elsewhere", (
      tester,
    ) async {
      await open(tester);
      await tester.enterText(field, "Bring the");
      await tester.pump(const Duration(seconds: 3));
      const <AppLifecycleState>[
        .inactive,
        .hidden,
        .paused,
        .hidden,
        .inactive,
        .resumed,
      ].forEach(tester.binding.handleAppLifecycleStateChanged);
      await arrives(tester, "Bring the folding chairs");
      check(shown(tester)).equals("Bring the folding chairs");
      await close(tester);
    });

    testWidgets("the first sync's draft shows in a chat opened before it", (
      tester,
    ) async {
      await open(tester);
      check(shown(tester)).equals("");
      await arrives(tester, "Is Thursday still good?");
      check(shown(tester)).equals("Is Thursday still good?");
      await close(tester);
    });

    testWidgets("a draft goes out once there is a connection again", (
      tester,
    ) async {
      account.status = StreamController<String>()..add("synced");
      addTearDown(account.status!.close);
      await open(tester);
      account.status!.add("error: reconnecting");
      account.reachable = false;
      await tester.enterText(field, "Bring the folding chairs");
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 3));
      check(account.writes).equals(0);
      account.reachable = true;
      await tester.pump(const Duration(minutes: 1));
      check(account.writes).equals(0);
      account.status!.add("synced");
      await tester.pump();
      await tester.pump();
      check(account.accountDrafts[chat]!).contains("Bring the folding chairs");
      await close(tester);
    });

    testWidgets("drafts go out once the device is verified", (tester) async {
      account.reachable = false;
      // One of a chat that isn't open.
      drafts.write("!elsewhere:example.org", "Is Thursday still good?", null);
      await open(tester);
      await tester.enterText(field, "Bring the folding chairs");
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 3));
      check(account.writes).equals(0);
      account.reachable = true;
      account.draftNews.add(null);
      await tester.pump();
      await tester.pump();
      check(account.accountDrafts[chat]!).contains("Bring the folding chairs");
      check(account.accountDrafts["!elsewhere:example.org"]!)
          .contains("Is Thursday still good?");
      await close(tester);
    });

    testWidgets("a sync with no new draft writes nothing", (tester) async {
      drafts.write(chat, "Bring the folding chairs", null);
      await drafts.push(account, chat);
      final int before = account.writes;
      await open(tester);
      account.draftNews.add(chat);
      await tester.pump(const Duration(seconds: 3));
      check(shown(tester)).equals("Bring the folding chairs");
      await close(tester);
      check(account.writes).equals(before);
    });

    for (final late in [false, true]) {
      testWidgets("a contact opens on the network whose draft is in the account"
          "${late ? ", once a sync brings it" : ""}", (tester) async {
        final Contact p = account.book.contacts.firstWhere(
          (p) => p.routes.length > 1,
        );
        chat = p.routes.last.roomId;
        Future<void> arrive() async {
          account.accountDrafts[chat] = jsonEncode({
            "text": "Is Thursday still good?",
            "reply": null,
            "ts": 7,
          });
          account.draftNews.add(chat);
        }

        if (!late) await arrive();
        await open(tester, person: p.id, route: false);
        if (late) {
          check(shown(tester)).equals("");
          await arrive();
          await tester.pumpAndSettle();
        }
        check(shown(tester)).equals("Is Thursday still good?");
        await close(tester);
      });
    }

    testWidgets("a contact typed to stays on its network", (tester) async {
      final Contact p = account.book.contacts.firstWhere(
        (p) => p.routes.length > 1,
      );
      chat = p.routes.last.roomId;
      await open(tester, person: p.id, route: false);
      await tester.enterText(field, "Hello");
      await arrives(tester, "Is Thursday still good?");
      check(shown(tester)).equals("Hello");
      await close(tester);
      check(drafts.read(p.routes.first.roomId).text).equals("Hello");
    });
  });
}
