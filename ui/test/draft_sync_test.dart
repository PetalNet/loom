import "dart:async";
import "dart:convert";
import "dart:io";
import "dart:math" as math;

import "package:checks/checks.dart";
import "package:clock/clock.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart" hide setUp, test, testWidgets;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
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

import "fixed_clock.dart";
import "imessage_fake.dart";

/// An account whose server can be made unreachable, and that counts writes.
class _Account extends MockLoom {
  bool reachable = true;
  int writes = 0;

  /// Off, a write arrives but its answer doesn't.
  bool answers = true;

  /// What was sent in reply to which message.
  final replies = <(String, String)>[];
  @override
  Future<void> reply({
    required String roomId,
    required String itemId,
    required String body,
  }) async => replies.add((itemId, body));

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

  /// While set, asking the server for a draft ends as this does.
  Future<Never>? asked;
  @override
  Future<String?> fetchDraft({required String roomId}) =>
      asked ?? super.fetchDraft(roomId: roomId);

  /// Whether the account has this device's identity.
  Future<bool> Function()? published;
  @override
  Future<bool> identityIsPublished() async => await published?.call() ?? true;

  /// How often a message was looked up, each time without an answer.
  int? lookups;
  @override
  Future<ReplyQuote?> quotedMessage({
    required String roomId,
    required String eventId,
  }) {
    if (lookups case final int n) {
      lookups = n + 1;
      throw Exception("Connection lost");
    }
    return super.quotedMessage(roomId: roomId, eventId: eventId);
  }

  @override
  Future<void> writeDraft({required String roomId, required String data}) {
    if (!reachable) throw StateError("Device verification required");
    writes++;
    final Future<void> done = super.writeDraft(roomId: roomId, data: data);
    return answers ? done : throw StateError("Connection lost");
  }
}

int _now() => clock.now().millisecondsSinceEpoch;

/// Another device's settings.
Future<SharedPreferences> _device() async => _Settings();

/// Settings that no other device's have a part in.
class _Settings extends Fake implements SharedPreferences {
  final _values = <String, String>{};
  @override
  Set<String> getKeys() => _values.keys.toSet();
  @override
  bool containsKey(String key) => _values.containsKey(key);
  @override
  String? getString(String key) => _values[key];
  @override
  Future<bool> setString(String key, String value) async {
    _values[key] = value;
    return true;
  }

  @override
  Future<bool> remove(String key) async => _values.remove(key) != null;
}

/// An account with a device that still has a build before 2027. Its entry is
/// read with the new one as `merged` in core/src/drafts.rs does; a test has
/// the core's cases for that.
class _Mixed extends _Account {
  static const taken = "dev.petalnet.loom.old";
  static const joined = "dev.petalnet.loom.joined";

  /// The entry new builds write, and the old build's.
  Map<String, Object?>? entry;
  Map<String, Object?>? old;

  /// Whether the old entry gets as far as being cleared.
  bool clears = true;

  /// What happens while a draft is on its way.
  Future<void> Function()? writing;

  /// Whether the old entry has a draft in it.
  bool get live => (old?["text"] ?? "") != "";

  /// The old build saves [text]; when [late], it was typed long before.
  void types(String text, {bool late = false, int? ts}) => old = {
    "text": text,
    "reply": null,
    "ts":
        ts ??
        (late ? 7 : [_now(), (old?["ts"] as int? ?? 0) + 1].reduce(math.max)),
  };

  static bool _holds(String whole, String part) =>
      whole.startsWith(part) || "\n$whole\n".contains("\n$part\n");

  Map<String, Object?>? read() {
    final Map<String, Object?>? entry = this.entry;
    final Map<String, Object?>? old = this.old?["moved"] == true
        ? null
        : this.old;
    if (old == null) return entry;
    final mine = old["text"]! as String;
    final ts = old["ts"]! as int;
    if (entry == null) {
      return {"body": mine, "replaces": 0, "ts": ts, taken: ts};
    }
    final theirs = entry["body"]! as String;
    final was = entry["ts"]! as int;
    if (entry[taken] == ts) return entry;
    final bool ends =
        theirs.isNotEmpty && (mine.isEmpty || !_holds(mine, theirs));
    return {
      ...entry,
      taken: ts,
      if (mine.isNotEmpty)
        "body": _holds(mine, theirs)
            ? mine
            : _holds(theirs, mine)
            ? theirs
            : "$mine\n$theirs",
      "ts": math.max(ts, was + 1),
      joined: [
        if (ends) ...[...?entry[joined] as List<Object?>?, was],
      ],
    };
  }

  /// The old entries a homeserver that keeps them serves in turn, and how
  /// often it was asked.
  List<Map<String, Object?>> turns = [];
  int served = 0;

  String? get _json {
    if (turns.isNotEmpty) old = turns[served++ % turns.length];
    if (served > 5000) throw StateError("Asked without end");
    return read() == null ? null : jsonEncode(read());
  }

  @override
  Future<String?> readDraft({required String roomId}) async => _json;
  @override
  Future<String?> fetchDraft({required String roomId}) async => _json;
  @override
  Future<void> writeDraft({
    required String roomId,
    required String data,
  }) async {
    writes++;
    await writing?.call();
    entry = jsonDecode(data) as Map<String, Object?>;
    if (clears && live && entry![taken] == old!["ts"]) {
      old = {"text": "", "ts": (old!["ts"]! as int) + 1, "moved": true};
    }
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
    final int ts = clock.now().millisecondsSinceEpoch + 60000;
    account.accountDrafts[room] = jsonEncode({"body": text, "ts": ts});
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
          "ts": clock.now().millisecondsSinceEpoch + 60000,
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
      account.accountDrafts[chat] = jsonEncode({"body": "Bring the", "ts": 1});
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
      "body": "Bring the folding chairs and a tarp",
      "ts": clock.now().millisecondsSinceEpoch + 60000,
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
      "body": "Is Thursday still good?",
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

  test("a draft another device wrote over unseen is not lost", () async {
    drafts.write(room, "Bring the folding chairs", null);
    await drafts.push(account, room);
    // Written in the same moment, so without having read this one.
    void over(String text) => account.accountDrafts[room] = jsonEncode({
      "body": text,
      "replaces": 0,
      "ts": clock.now().millisecondsSinceEpoch + 60000,
    });
    over("Is Thursday still good?");
    const both = "Bring the folding chairs\nIs Thursday still good?";
    check((await drafts.pull(account, room)).text).equals(both);
    await drafts.push(account, room);
    check(account.accountDrafts[room]!).contains(jsonEncode(both));
    // Nor is it by a clear that didn't know of it.
    over("");
    check((await drafts.pull(account, room)).text).equals(both);
  });

  test("an older draft that was never seen here is not written over", () async {
    account.accountDrafts[room] = jsonEncode({
      "body": "Is Thursday still good?",
      "replaces": 0,
      "ts": 7,
    });
    drafts.write(room, "Bring the folding chairs", null);
    await drafts.push(account, room);
    check(drafts.read(room).text)
        .equals("Bring the folding chairs\nIs Thursday still good?");
    check(drafts.unsynced).equals(0);
  });

  test("an upload whose answer was lost is not taken for another's", () async {
    drafts.write(room, "Bring the chairs", null);
    account.answers = false;
    await check(drafts.push(account, room)).throws<StateError>();
    account.answers = true;
    drafts.write(room, "Bring the folding chairs", null);
    await drafts.push(account, room);
    check(drafts.read(room).text).equals("Bring the folding chairs");
  });

  group("before signing out", () {
    const limit = Duration(milliseconds: 50);

    test("a draft the account can't return is sent again", () async {
      // Synced, then the account's identity was reset on another device: the
      // entry of the one before reads as none.
      drafts.write(room, "Bring the folding chairs", null);
      await drafts.push(account, room);
      account.accountDrafts.clear();
      check(await drafts.settle(account, limit))
          .equals((unsynced: 0, unchecked: 0));
      check(account.accountDrafts[room]!).contains("Bring the folding chairs");
      // Where this device can't write under the new one either, it counts.
      account.accountDrafts.clear();
      account.reachable = false;
      check(await drafts.settle(account, limit))
          .equals((unsynced: 1, unchecked: 0));
    });

    test(
      "one that can't be checked may be lost, and holds nothing up",
      () async {
        drafts
          ..write(room, "Bring the folding chairs", null)
          ..write("!away:example.org", "Is Thursday still good?", null);
        await drafts.flush(account);
        final Object error = StateError("Offline");
        account.asked = Future<Never>.error(error)..ignore();
        check(await drafts.settle(account, limit))
            .equals((unsynced: 0, unchecked: 2));
        final clock = Stopwatch()..start();
        account.asked = Completer<Never>().future;
        check(await drafts.settle(account, limit))
            .equals((unsynced: 0, unchecked: 2));
        check(clock.elapsed).isLessThan(const Duration(seconds: 2));
        // They weren't changed for that.
        account.asked = null;
        final int before = account.writes;
        check(await drafts.settle(account, limit))
            .equals((unsynced: 0, unchecked: 0));
        check(account.writes).equals(before);
      },
    );

    test("one sent on another device since is not brought back", () async {
      drafts.write(room, "On my way", null);
      await drafts.push(account, room);
      final int before = account.writes;
      elsewhere("");
      check(await drafts.settle(account, limit))
          .equals((unsynced: 0, unchecked: 0));
      check(drafts.read(room).text).equals("");
      check(account.writes).equals(before);
    });

    test("a thread's draft counts and is not sent", () async {
      RoomDrafts(
        store,
        account.userId(),
        null,
        r"$root",
      ).write(room, "In the thread", null);
      check(await drafts.settle(account, limit))
          .equals((unsynced: 1, unchecked: 0));
      check(account.accountDrafts).isEmpty();
    });
  });

  test(
    "before signing out, one of an identity the account no longer has",
    () async {
      // This device can still open its entry, but no other one can.
      drafts.write(room, "Bring the folding chairs", null);
      await drafts.push(account, room);
      final int before = account.writes;
      drafts.write("!away:example.org", "Is Thursday still good?", null);
      const limit = Duration(milliseconds: 50);
      account.published = () async => false;
      check(await drafts.settle(account, limit))
          .equals((unsynced: 1, unchecked: 1));
      account.published = () async => throw Exception("Offline");
      check(await drafts.settle(account, limit))
          .equals((unsynced: 1, unchecked: 1));
      account.published = () => Completer<bool>().future;
      check(await drafts.settle(account, limit))
          .equals((unsynced: 1, unchecked: 1));
      // Nothing went where only this device could read it.
      check(account.writes).equals(before);
      account.published = () async => true;
      check(await drafts.settle(account, limit))
          .equals((unsynced: 0, unchecked: 0));
    },
  );

  group("with a build before 2027 on the same account", () {
    late _Mixed account;
    setUp(() => account = _Mixed());
    String shown() => drafts.read(room).text;

    test("both entries are read as the core reads them", () {
      // The core's own test goes by the same file.
      final cases = jsonDecode(
        File("../core/testdata/draft_both_formats.json").readAsStringSync(),
      ) as List<Object?>;
      check(cases).isNotEmpty();
      for (final Map<String, Object?> it
          in cases.cast<Map<String, Object?>>()) {
        account
          ..entry = it["new"] as Map<String, Object?>?
          ..old = it["old"] as Map<String, Object?>?;
        check(
          because: "${it["what"]}",
          account.read(),
        ).isNotNull().deepEquals(it["read"]! as Map<String, Object?>);
      }
    });

    test("what it typed joins the draft and the text here", () async {
      final elsewhere = RoomDrafts(await _device(), account.userId())
        ..write(room, "Bring chairs", null);
      await elsewhere.push(account, room);
      account.types("On my way", late: true);
      // Typed here before either was read.
      drafts.write(room, "Is Thursday still good?", null);
      await drafts.push(account, room);
      check(shown()).equals("Is Thursday still good?\nOn my way\nBring chairs");
      check(account.entry!["body"]).equals(shown());
      check(account.live).isFalse();
      // It doesn't come again once this is sent.
      drafts.write(room, "", null);
      await drafts.push(account, room);
      check(account.read()!["body"]).equals("");
    });

    test("it can go on typing there for ever", () async {
      drafts.write(room, "Bring chairs", null);
      await drafts.push(account, room);
      for (var n = 0; n < 40; n++) {
        account.types("Message $n");
        await drafts.pull(account, room);
        drafts.write(room, "${drafts.read(room).text}!", null);
        // Another before that has gone, with a time like the last one's.
        account.types("Again $n");
        await drafts.push(account, room).timeout(const Duration(seconds: 5));
        // One of the same moment shows with the next sync.
        await drafts.pull(account, room);
        await drafts.push(account, room);
        check(shown()).contains("Again $n");
        drafts.write(room, "Bring chairs", null);
        await drafts.push(account, room);
        check(account.live).isFalse();
      }
    });

    test("one with a fast clock hides nothing", () async {
      final int year = const Duration(days: 365).inMilliseconds;
      for (var n = 0; n < 40; n++) {
        account.types("Early $n", ts: _now() + year + n);
        await drafts.pull(account, room);
        drafts.write(room, "", null);
        await drafts.push(account, room);
      }
      account.types("On my way");
      // A device that wasn't there for the others.
      final next = RoomDrafts(await _device(), account.userId());
      check((await next.pull(account, room)).text).equals("On my way");
      // And here with the next draft at the latest.
      drafts.write(room, "Bring chairs", null);
      await drafts.push(account, room);
      check(shown()).equals("Bring chairs\nOn my way");
    });

    test(
      "one from before a clear with a fast clock joins the next draft",
      () async {
        drafts.write(room, "Hello", null);
        await drafts.push(account, room);
        final int year = const Duration(days: 365).inMilliseconds;
        account.types("", ts: _now() + year);
        await drafts.pull(account, room);
        account
          ..entry = {"body": "", "replaces": 0, "ts": _now()}
          ..types("", ts: _now() + 2 * year);
        await drafts.pull(account, room);
        account.types("On my way", late: true);
        drafts.write(room, "Bring chairs", null);
        await drafts.push(account, room);
        check(shown()).equals("Bring chairs\nOn my way");
        check(account.read()!["body"]).equals(shown());
      },
    );

    test("old entries served in turn neither grow a draft nor keep it busy", () async {
      drafts.write(room, "Bring chairs", null);
      await drafts.push(account, room);
      final int now = _now();
      for (final (int first, int second) in [
        (5, 7),
        (now + 50000, now + 90000),
      ]) {
        account.turns = [
          {"text": "On my way", "reply": null, "ts": first},
          {"text": "Running late", "reply": null, "ts": second},
        ];
        Future<void> synced() async {
          await drafts.pull(account, room);
          await drafts.sync(account, room);
        }

        // Syncs alone write nothing, and ask for nothing but what they brought.
        int writes = account.writes;
        int served = account.served;
        for (var n = 0; n < 40; n++) {
          await synced();
          check("\n".allMatches(shown())).length.isLessOrEqual(2);
        }
        check(account.writes).equals(writes);
        check(account.served).equals(served + 40);
        // Nor does it end when a draft here is on its way.
        for (var n = 0; n < 5; n++) {
          drafts.write(room, "${shown()}!", null);
          writes = account.writes;
          served = account.served;
          for (var again = 0; again < 20; again++) {
            await synced();
          }
          check(account.writes - writes).isLessOrEqual(2);
          check(account.served - served).isLessOrEqual(25);
        }
        // Only what was changed since is there again, and once.
        final int length = shown().length;
        for (var n = 0; n < 40; n++) {
          await synced();
        }
        check(shown().length).isLessOrEqual(length + 25);
        account.turns = [];
      }
    });

    test(
      "old entries served in turn end where only joined drafts were seen",
      () async {
        final int now = _now();
        account
          ..entry = {"body": "Bring chairs", "replaces": 0, "ts": now}
          ..turns = [
            {"text": "On my way", "reply": null, "ts": 5},
            {"text": "Running late", "reply": null, "ts": 7},
          ];
        await drafts.pull(account, room);
        drafts.write(room, "${shown()}, please", null);
        await drafts.push(account, room);
        check(account.writes).equals(1);
        check(account.served).isLessThan(8);
        final int length = shown().length;
        for (var n = 0; n < 40; n++) {
          await drafts.pull(account, room);
          await drafts.sync(account, room);
        }
        check(account.writes).equals(1);
        check(shown().length).isLessOrEqual(length + 25);
        check(shown()).contains("Bring chairs, please");
      },
    );

    test("old entries served in turn stay out of a bar typed in", () async {
      drafts.write(room, "Bring chairs", null);
      await drafts.push(account, room);
      bool touched(({String text, Event? reply}) _) => false;
      drafts.opened(room, touched);
      addTearDown(() => drafts.closed(room, touched));
      account.turns = [
        {"text": "On my way", "reply": null, "ts": 5},
        {"text": "Running late", "reply": null, "ts": 7},
      ];
      for (var n = 0; n < 40; n++) {
        await drafts.sync(account, room);
        drafts.write(room, "Bring chairs $n", null);
        await drafts.push(account, room);
      }
      check(shown().split("\n"))
          .unorderedEquals(["Bring chairs 39", "On my way", "Running late"]);
    });

    for (final updated in [true, false]) {
      test("a new draft dated before its own is not written over unread, "
          "${updated ? "after the update" : "when it lands late"}", () async {
        account.types("On my way");
        final ts = account.old!["ts"]! as int;
        if (updated) {
          // This device had that build, which couldn't see the other draft.
          await store.setString(
            "draft.${jsonEncode([account.userId(), room])}",
            jsonEncode({
              "text": "On my way",
              "reply": null,
              "ts": ts,
              "synced": true,
              "remote": true,
            }),
          );
        } else {
          await drafts.pull(account, room);
        }
        account.entry = {"body": "Bring chairs", "replaces": 0, "ts": ts - 10};
        drafts.write(room, "On my way!", null);
        await drafts.push(account, room);
        check(shown())
          ..startsWith("On my way!")
          ..endsWith("\nBring chairs");
        check(account.entry!["body"]).equals(shown());
        check(account.live).isFalse();
      });
    }

    test("two devices take over at once", () async {
      account.types("On my way");
      final other = RoomDrafts(await _device(), account.userId());
      await drafts.pull(account, room);
      await other.pull(account, room);
      drafts.write(room, "On my way, Theo", null);
      other.write(room, "On my way now", null);
      // Both ask before either has written, so the second replaces the first.
      final Map<String, Object?>? before = account.old;
      await drafts.push(account, room);
      account
        ..entry = null
        ..old = before;
      await other.push(account, room);
      await drafts.pull(account, room);
      await drafts.push(account, room);
      final body = account.read()!["body"]! as String;
      check(body)
        ..contains("On my way, Theo")
        ..contains("On my way now");
      check("On my way".allMatches(body)).length.equals(2);
      check(account.live).isFalse();
    });

    test("an interruption leaves its entry known", () async {
      account
        ..types("On my way")
        ..clears = false;
      await drafts.pull(account, room);
      drafts.write(room, "", null);
      await drafts.push(account, room);
      check(account.live).isTrue();
      // Not here, nor on a device that saw nothing of that.
      check((await drafts.pull(account, room)).text).equals("");
      final next = RoomDrafts(await _device(), account.userId());
      check((await next.pull(account, room)).text).equals("");
      // The next draft clears it, and what is typed there later is new.
      account.clears = true;
      next.write(room, "Bring chairs", null);
      await next.push(account, room);
      check(account.entry!["body"]).equals("Bring chairs");
      check(account.live).isFalse();
      account.types("Running late");
      check((await next.pull(account, room)).text)
          .equals("Running late\nBring chairs");
    });

    test("one uploaded late is never noted unread", () async {
      // Here the last one taken over has a later time than that.
      account.types("Early", ts: _now() + 60000);
      await drafts.pull(account, room);
      account.types("On my way", late: true);
      drafts.write(room, "Early!", null);
      await drafts.push(account, room);
      check(account.live).isTrue();
      check((await drafts.pull(account, room)).text)
          .equals("On my way\nEarly!");
    });

    test("what is sent there goes here, and stays gone", () async {
      drafts.write(room, "Hello", null);
      await drafts.push(account, room);
      drafts.write(room, "", null);
      await drafts.push(account, room);
      account.types("On my way");
      check((await drafts.pull(account, room)).text).equals("On my way");
      account.types("");
      check(await drafts.settle(account, const Duration(seconds: 1)))
          .equals((unsynced: 0, unchecked: 0));
      check(shown()).equals("");
      check(account.read()!["body"]).equals("");
      // By a clock that is behind, too.
      account.types("Running late", ts: 7);
      check((await drafts.pull(account, room)).text).equals("Running late");
      account.types("", ts: 8);
      await drafts.settle(account, const Duration(seconds: 1));
      check(shown()).equals("");
      check(account.read()!["body"]).equals("");
    });

    group("a sent draft joined with that build's", () {
      final bar = <String>[];
      // A bar somebody typed in keeps what it has.
      bool touched(({String text, Event? reply}) _) => false;
      setUp(() async {
        bar.clear();
        drafts.write(room, "Bring chairs", null);
        await drafts.push(account, room);
      });

      test("is taken out of it", () async {
        drafts.opened(room, touched);
        addTearDown(() => drafts.closed(room, touched));
        // It goes on typing meanwhile.
        for (final text in ["On", "On my way"]) {
          account.types(text);
          await drafts.pull(account, room);
        }
        check(shown()).equals("On my way\nBring chairs");
        account.types("On my way!");
        await drafts.pull(account, room);
        drafts.write(room, "", null);
        check(shown()).equals("On my way!");
        await drafts.push(account, room);
        check(account.read()!["body"]).equals("On my way!");
      });

      test("is so when the bar had more by then", () async {
        drafts.opened(room, touched);
        addTearDown(() => drafts.closed(room, touched));
        account.types("On my way");
        await drafts.pull(account, room);
        drafts.write(room, "Bring chairs, please", null);
        await drafts.push(account, room);
        check(account.entry!["body"]).equals("Bring chairs, please\nOn my way");
        drafts.write(room, "", null);
        await drafts.push(account, room);
        check(account.read()!["body"]).equals("On my way");
      });

      test("is so before the clear has gone", () async {
        account.types("On my way");
        drafts.write(room, "", null);
        await drafts.push(account, room);
        check(shown()).equals("On my way");
        check(account.read()!["body"]).equals("On my way");
        check(account.live).isFalse();
      });

      test("is so while the clear goes", () async {
        drafts.write(room, "", null);
        account.writing = () async {
          account
            ..writing = null
            ..types("On");
          await drafts.pull(account, room);
          account.types("On my way");
          await drafts.pull(account, room);
        };
        await drafts.push(account, room);
        check(shown()).equals("On my way");
        check(account.read()!["body"]).equals("On my way");
      });

      test("is so when it was only just written", () async {
        drafts.write(room, "", null);
        await drafts.push(account, room);
        drafts.write(room, "See you", null);
        // Sent before the answer to that has come.
        account.writing = () async {
          account.writing = null;
          drafts.write(room, "", null);
          account.types("On my way");
        };
        await drafts.push(account, room);
        check(account.read()!["body"]).equals("On my way");
      });

      test("doesn't come back when that build sends its own", () async {
        account.types("On my way");
        await drafts.pull(account, room);
        drafts.write(room, "", null);
        account.types("", ts: _now() + 1000);
        await drafts.push(account, room);
        check(shown()).equals("");
        check(account.read()!["body"]).equals("");
      });

      test("takes no words that only look the same", () async {
        // Typed there, not joined.
        account.types("For Theo:\nBring chairs");
        drafts.write(room, "", null);
        await drafts.push(account, room);
        check(shown()).equals("For Theo:\nBring chairs");
        // Nor what another device wrote without having read it.
        drafts.write(room, "Hello", null);
        await drafts.push(account, room);
        account.entry = {
          "body": "Theo said:\nHello",
          "replaces": 0,
          "ts": _now() + 1000,
        };
        drafts.write(room, "", null);
        await drafts.push(account, room);
        check(shown()).equals("Theo said:\nHello");
      });

      test("goes from what another new build joined too", () async {
        final other = RoomDrafts(await _device(), account.userId())
          ..write(room, "Is Thursday still good?", null);
        await other.push(account, room);
        check(account.entry!["body"])
            .equals("Is Thursday still good?\nBring chairs");
        drafts.write(room, "", null);
        await drafts.push(account, room);
        check(shown()).equals("Is Thursday still good?");
        // Typed on there, the words are that draft's own.
        other.write(room, "Bring tea\nBring chairs", null);
        await other.push(account, room);
        await drafts.pull(account, room);
        check(shown()).contains("Bring tea\nBring chairs");
      });
    });

    test("unsynced text of its own is kept after the update", () async {
      // Typed offline before the update: it didn't note what it had seen.
      await store.setString(
        "draft.${jsonEncode([account.userId(), room])}",
        jsonEncode({
          "text": "Is Thursday still good?",
          "reply": null,
          "ts": 20,
          "synced": false,
          "remote": true,
        }),
      );
      account.entry = {"body": "Bring chairs", "replaces": 0, "ts": 10};
      await drafts.push(account, room);
      check(account.entry!["body"])
          .equals("Is Thursday still good?\nBring chairs");
    });
  });

  test("a time no clock is wrong by doesn't block the room", () async {
    account.accountDrafts[room] = jsonEncode({
      "body": "Far away",
      "ts": 8640000000000000,
    });
    drafts.write(room, "On my way", null);
    await drafts.push(account, room);
    check(account.accountDrafts[room]!).contains("On my way");
    drafts.write(room, "", null);
    await drafts.push(account, room);
    check(account.accountDrafts[room]!).contains(jsonEncode(""));
    // Nor does one that is already on this device.
    final String here = jsonEncode([account.userId(), room]);
    await store.setString("drafted.$here", "8640000000000000");
    await store.setString(
      "draft.$here",
      jsonEncode({
        "text": "Bring chairs",
        "reply": null,
        "ts": 8640000000000000,
        "synced": true,
        "remote": true,
      }),
    );
    check(drafts.read(room).text).equals("Bring chairs");
    drafts.write(room, "", null);
    await drafts.push(account, room);
    final cleared =
        jsonDecode(account.accountDrafts[room]!) as Map<String, Object?>;
    check(cleared["body"]).equals("");
    check(cleared["ts"]! as int)
        .isLessThan(DateTime(2100).millisecondsSinceEpoch);
    check(store.getKeys().where((k) => k.startsWith("draft."))).isEmpty();
  });

  group("with no chat open", () {
    for (final verified in [true, false]) {
      testWidgets(
        "a draft goes out once ${verified ? "the device is verified" : "there is a connection again"}",
        (tester) async {
          account.status = StreamController<String>()..add("synced");
          addTearDown(account.status!.close);
          account.reachable = false;
          drafts.write(room, "Bring the folding chairs", null);
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                deviceSettingsProvider.overrideWithValue(store),
                ...previewOverrides(account),
              ],
              child: const LoomApp(),
            ),
          );
          await tester.pumpAndSettle();
          check(find.byType(Conversation).evaluate()).isEmpty();
          if (!verified) {
            account.status!.add("error: reconnecting");
            await tester.pump(const Duration(seconds: 3));
          }
          check(account.accountDrafts).isEmpty();
          account.reachable = true;
          verified
              ? account.draftNews.add(null)
              : account.status!.add("synced");
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          check(account.accountDrafts[room] ?? "")
              .contains("Bring the folding chairs");
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 3));
        },
      );
    }
  });

  group("the synced draft", () {
    final original = Event(
      id: "item-4",
      eventId: r"$original:example.org",
      roomId: room,
      body: "Dinner at 7?",
      time: DateTime(2026, 12, 1, 18),
      delivery: Delivery.received,
      sender: "@theo:example.org",
      senderName: "Theo",
      senderAvatar: "mxc://example.org/theo",
    );
    Map<String, Object?> held() =>
        jsonDecode(account.accountDrafts[room]!) as Map<String, Object?>;

    test("has the text and only the ID of what it replies to", () async {
      drafts.write(room, "On my way", original);
      await drafts.push(account, room);
      final Map<String, Object?> draft = held();
      check(draft["ts"]).isA<int>();
      check(draft..remove("ts")).deepEquals({
        "body": "On my way",
        "m.relates_to": {
          "m.in_reply_to": {"event_id": r"$original:example.org"},
        },
        "replaces": 0,
      });
      // This device still knows the message itself.
      check(drafts.read(room).reply?.body).equals("Dinner at 7?");
      drafts.write(room, "", null);
      await drafts.push(account, room);
      check(held().keys).unorderedEquals(["body", "replaces", "ts"]);
    });

    test("opens with its reply, and with fields not known here", () async {
      account.accountDrafts[room] = jsonEncode({
        "body": "On my way",
        "m.relates_to": {
          "m.in_reply_to": {"event_id": r"$original:example.org"},
          "rel_type": "com.example.other",
        },
        "ts": 7,
        "com.example.mood": ["hungry"],
      });
      final (:String text, :Event? reply) = await drafts.pull(account, room);
      check(text).equals("On my way");
      check(reply?.eventId).equals(r"$original:example.org");
      check(isReplyById(reply!)).isTrue();
      // And after a restart.
      check(RoomDrafts(store, account.userId()).read(room).reply?.eventId)
          .equals(r"$original:example.org");
    });

    test("doesn't make this device forget the message", () async {
      drafts.write(room, "On my way", original);
      await drafts.push(account, room);
      account.accountDrafts[room] = jsonEncode({
        ...held(),
        "body": "On my way!",
        "replaces": held()["ts"],
        "ts": (held()["ts"]! as int) + 1,
      });
      final (:String text, :Event? reply) = await drafts.pull(account, room);
      check(text).equals("On my way!");
      check(reply?.body).equals("Dinner at 7?");
    });

    test("one that makes no sense is none", () async {
      for (final Object? bad in [
        <Object?>[],
        {"ts": 7},
        {"body": 1, "ts": 7},
        {"body": "On my way", "ts": -1},
        {"body": "On my way", "ts": 8640000000000000},
        {
          "body": "On my way",
          "ts": clock
              .now()
              .add(const Duration(days: 36501))
              .millisecondsSinceEpoch,
        },
        {"body": "On my way"},
      ]) {
        account.accountDrafts[room] = jsonEncode(bad);
        check((await drafts.pull(account, room)).text).equals("");
      }
    });

    test("one saved on this device before it synced this way loads", () async {
      // As builds until December 2026 wrote it.
      await store.setString(
        "draft.${jsonEncode([account.userId(), room])}",
        jsonEncode({
          "text": "On my way",
          "reply": {
            "id": "item-4",
            "eid": r"$original:example.org",
            "room": room,
            "body": "Dinner at 7?",
            "ts": 1764612000000,
            "d": "received",
            "s": "@theo:example.org",
            "sn": "Theo",
          },
          "ts": 1764612060000,
          "synced": true,
          "remote": true,
        }),
      );
      final (:String text, :Event? reply) = drafts.read(room);
      check(text).equals("On my way");
      check(reply?.senderName).equals("Theo");
      check(isReplyById(reply!)).isFalse();
      drafts.write(room, "On my way!", reply);
      await drafts.push(account, room);
      check(held()["replaces"]).equals(1764612060000);
    });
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
        "body": text,
        "ts": clock.now().millisecondsSinceEpoch + 60000,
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
          .has((m) => m["body"], "body")
          .equals("");
    });

    testWidgets("sending leaves only what was joined to it", (tester) async {
      await open(tester);
      await tester.enterText(field, "Bring chairs");
      await tester.pump(const Duration(seconds: 3));
      final synced =
          jsonDecode(account.accountDrafts[chat]!) as Map<String, Object?>;
      final ts = synced["ts"]! as int;
      // As the core reads it once an older build has typed there.
      account.accountDrafts[chat] = jsonEncode({
        ...synced,
        "body": "On my way\nBring chairs",
        "ts": ts + 1,
        "dev.petalnet.loom.old": ts - 9,
        "dev.petalnet.loom.joined": [ts],
      });
      account.draftNews.add(chat);
      await tester.pumpAndSettle();
      check(shown(tester)).equals("Bring chairs");
      await tester.tap(find.byTooltip("Send message"));
      await tester.pumpAndSettle(const Duration(seconds: 3));
      check(drafts.read(chat).text).equals("On my way");
      final left =
          jsonDecode(account.accountDrafts[chat]!) as Map<String, Object?>;
      check(left["body"]).equals("On my way");
      await close(tester);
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

    /// The account has a draft in reply to [id], which this device never saw.
    void replying(String id) => account.accountDrafts[chat] = jsonEncode({
      "body": "On my way",
      "m.relates_to": {
        "m.in_reply_to": {"event_id": id},
      },
      "replaces": 0,
      "ts": 7,
    });

    testWidgets("a reply that is only an ID shows and answers its message", (
      tester,
    ) async {
      final List<TimelineEntry> chatted = (await tester.runAsync(
        () => account.timeline(roomId: chat).first,
      ))!;
      final TimelineEntry target = chatted.first;
      final String id = target.eventId!;
      replying(id);
      await open(tester);
      check(shown(tester)).equals("On my way");
      final Finder bar = find.bySemanticsLabel(
        RegExp(RegExp.escape(target.body)),
      );
      check(bar.evaluate()).isNotEmpty();
      final int before = account.writes;
      await tester.pump(const Duration(seconds: 3));
      // Looking it up changes no draft.
      check(account.writes).equals(before);
      await tester.tap(find.byTooltip("Send message"));
      await tester.pumpAndSettle();
      check(account.replies).deepEquals([(id, "On my way")]);
      await close(tester);
    });

    testWidgets("a reply to a message that can't be found keeps its text", (
      tester,
    ) async {
      replying(r"$gone:example.org");
      await open(tester);
      check(tester.takeException()).isNull();
      check(shown(tester)).equals("On my way");
      check(find.text("…").evaluate()).isNotEmpty();
      await close(tester);
      check(drafts.read(chat).reply?.eventId).equals(r"$gone:example.org");
    });

    testWidgets("a reply's message is asked for only once", (tester) async {
      account.lookups = 0;
      replying(r"$gone:example.org");
      await open(tester);
      await tester.pump(const Duration(minutes: 5));
      check(account.lookups).equals(1);
      await close(tester);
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
            "body": "Is Thursday still good?",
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
