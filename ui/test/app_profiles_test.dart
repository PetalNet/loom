import "dart:async";
import "dart:convert";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_contacts/loom_contacts.dart";
import "package:loom_spike/src/rust/api/loom.dart" as rust;
import "package:loom_ui_shell/src/components/photo.dart";
import "package:loom_ui_shell/src/features/conversation/application/members.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/mention_pill.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/sender_face.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/people/application/directory.dart";
import "package:loom_ui_shell/src/features/people/application/new_chat.dart";
import "package:loom_ui_shell/src/features/people/application/people.dart";
import "package:loom_ui_shell/src/features/people/domain/app_profile.dart";
import "package:loom_ui_shell/src/features/people/domain/group_people.dart";
import "package:loom_ui_shell/src/features/people/domain/people_book.dart";
import "package:loom_ui_shell/src/features/people/presentation/contact_link_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/push/application/push.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

const _sam = "@sam:example.org";
const _roomSam = Typer(userId: _sam, name: "samwise_92", avatar: "grass");
const _png =
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=";

RoomSummary _room(
  String id,
  String name, {
  bool isDirect = false,
  bool isSpace = false,
  bool isBridgeBot = false,
  String? dmUser,
  String? loneMember,
  int? members,
  List<String> handles = const [],
}) => RoomSummary(
  faces: const [],
  reactions: true,
  id: id,
  name: name,
  unread: BigInt.zero,
  previewSettled: true,
  lastRead: false,
  encrypted: true,
  network: "matrix",
  dmIdentifiers: handles,
  dmUser: dmUser,
  loneMember: loneMember,
  memberCount: members,
  isDirect: isDirect,
  markedUnread: false,
  invite: false,
  isSpace: isSpace,
  isChannel: false,
  isBridgeBot: isBridgeBot,
  favourite: false,
  lowPriority: false,
  muted: false,
  archived: false,
);

final RoomSummary _dm = _room(
  "!dm:x",
  "Sam Ortiz",
  isDirect: true,
  dmUser: _sam,
);
final RoomSummary _group = _room("!group:x", "Climbing", members: 4);

TimelineEntry _entry(
  String id, {
  String? sender,
  String body = "hello",
  String? html,
  ReplyQuote? reply,
  Map<String, List<String>> reactions = const {},
  List<String> readBy = const [],
}) => TimelineEntry(
  id: id,
  sender: sender ?? "@user:loom.test",
  senderName: sender == null ? null : "samwise_92",
  senderAvatar: sender == null ? null : "grass",
  body: body,
  html: html,
  reply: reply,
  isOwn: sender == null,
  kind: "text",
  ts: BigInt.from(DateTime(2026, 12, 9, 22).millisecondsSinceEpoch),
  delivery: "sent",
  edited: false,
  reactions: reactions,
  myReactions: const [],
  reactionStates: const {},
  reactionBridge: const {},
  tapbacks: const {},
  readBy: readBy,
  readReceipts: [for (final u in readBy) ReadReceipt(userId: u)],
);

class _Session extends MockLoom {
  new(
    this._rooms, {
    this.rosters = const {},
    this.entries = const [],
    this.callRoom = false,
    this.roomAnswer,
    this.peopleAnswer,
  });
  final List<RoomSummary> _rooms;

  /// Whether the group lets this account call on everyone with "@room".
  final bool callRoom;

  /// While set and open, the answer about "@room" waits for it.
  final Completer<void>? roomAnswer;
  int roomAsked = 0;

  /// While set and open, the answer about who is in the room waits for it.
  final Completer<void>? peopleAnswer;

  @override
  Future<bool> canMentionRoom({required String roomId}) async {
    roomAsked++;
    await roomAnswer?.future;
    return callRoom && roomId == "!group:x";
  }

  final Map<String, List<Typer>> rosters;
  final List<TimelineEntry> entries;
  final asked = <String>[];
  final sent = <String>[];
  final typers = StreamController<List<Typer>>.broadcast();

  @override
  String? get addressBook => null;

  @override
  Stream<List<RoomSummary>> rooms() => Stream.value(_rooms);

  @override
  Future<List<Typer>> mentionCandidates({required String roomId}) async {
    asked.add(roomId);
    if (roomId == "!broken:x") throw StateError("no roster");
    return rosters[roomId] ?? const [];
  }

  @override
  Future<List<Typer>> roomPeople({required String roomId}) async {
    await peopleAnswer?.future;
    return [...?rosters[roomId], Typer(userId: userId(), name: "Tavi")];
  }

  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) =>
      Stream.value(
        roomId == "!group:x" || roomId == "!pair:x" ? entries : const [],
      );

  @override
  Stream<List<Typer>> typing({required String roomId}) =>
      roomId == "!group:x" ? typers.stream : const Stream.empty();

  @override
  Future<void> sendText({required String roomId, required String body}) async {
    sent.add(body);
  }
}

AddressBook _book(List<RoomSummary> rooms, {PrefsStorage? cache}) {
  final b = AddressBook(MockLoom(), cache, noLinks)..update(rooms);
  addTearDown(b.dispose);
  return b;
}

void _view(WidgetTester t) {
  t.view
    ..physicalSize = const Size(600, 1600)
    ..devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

void main() {
  group("people from groups", () {
    final List<rust.RoomSummary> rooms = [
      _room("!huge:x", "Everyone", members: 9000),
      _room("!big:x", "City chat", members: 50),
      _room("!mid:x", "Climbing", members: 12),
      _room("!small:x", "Trip", members: 3),
      _room("!unknown:x", "New here"),
      _room("!space:x", "Space", isSpace: true, members: 2),
      _room("!bot:x", "Bot", isBridgeBot: true, members: 2),
      _dm,
    ];

    test("small rooms come first and big ones wait to be asked for", () {
      List<String> names({required bool big}) => [
        for (final r in groupRooms(rooms, big: big)) r.name,
      ];
      check(names(big: false)).deepEquals(["Trip", "Climbing"]);
      check(names(big: true))
          .deepEquals(["Trip", "Climbing", "City chat", "New here"]);
    });

    test("each account appears once, by the smallest room you share", () {
      const ava = Typer(userId: "@ava:x", name: "Ava");
      const bo = Typer(userId: "@bo:x", name: "Bo");
      const cy = Typer(userId: "@cy:x", name: "Cy");
      final List<GroupPerson> met = groupPeople(
        groupRooms(rooms, big: true),
        const {
          "!big:x": [ava, bo, cy, _roomSam],
          "!mid:x": [bo, ava],
          "!small:x": [bo],
        },
        known: const {_sam},
      );
      check([for (final m in met) (m.person.name, m.room.name, m.size)])
          .deepEquals([
            ("Bo", "Trip", 3),
            ("Ava", "Climbing", 12),
            ("Cy", "City chat", 50),
          ]);
    });
  });

  group("an account linked by hand", () {
    final rust.RoomSummary ines = _room(
      "!ines:x",
      "Inés",
      isDirect: true,
      dmUser: "@ines:x",
    );

    test("survives a restart and sync, and can be unlinked", () async {
      final AddressBook a = _book([ines, _group]);
      final String id = a.cards.firstWhere((c) => c.name == "Inés").id;
      a.linkAccount(id, _sam, "samwise_92");
      await a.commit();
      check(a.profiles[_sam]?.name).equals("Inés");
      // No chat, card or inbox row comes of it.
      check(a.cards.length).equals(2);
      check(a.cards.firstWhere((c) => c.id == id).routes.length).equals(1);

      final AddressBook b = _book([]);
      b.store.merge(a.store.encode());
      b.update([ines, _group]);
      final LinkedAccount account = b.accounts[id]!.single;
      check((account.userId, account.name)).equals((_sam, "samwise_92"));
      check(b.profiles[_sam]?.contactId).equals(id);

      b.store.unlink(account.source);
      await b.commit();
      check(b.accounts[id]).isNull();
      check(b.profiles[_sam]).isNull();
      // The other device hears of it, and it can be linked again.
      a.store.merge(b.store.encode());
      a.update([ines, _group]);
      check(a.profiles[_sam]).isNull();
      a.linkAccount(id, _sam, "samwise_92");
      await a.commit();
      check(a.profiles[_sam]?.name).equals("Inés");
    });

    test("writes only fields older versions skip", () {
      final AddressBook a = _book([ines]);
      final String id = a.cards.single.id;
      a.linkAccount(id, _sam, "samwise_92");
      final String source = ContactStore.key(MockLoom().userId(), _sam);
      for (final field in ["profile", "handles", "phone", "saved", "edited"]) {
        check(a.store.has("$field/$source")).isFalse();
      }
    });

    test("brings its chat along once there is one", () async {
      final AddressBook a = _book([ines]);
      final String id = a.cards.single.id;
      a.linkAccount(id, _sam, "samwise_92");
      await a.commit();
      a.update([ines, _dm]);
      check(a.cards.single.routes.map((r) => r.roomId).toSet())
          .deepEquals({"!ines:x", "!dm:x"});
      // Unlinking that chat by hand sticks.
      a.detach(id, a.sources["!dm:x"]!);
      a.update([ines, _dm]);
      check(a.cards.length).equals(2);
    });

    test("splitting the contact takes it off too", () async {
      final AddressBook a = _book([ines]);
      final Contact card = a.cards.single;
      a.linkAccount(card.id, _sam, "samwise_92");
      await a.commit();
      await a.split(card);
      check(a.profiles[_sam]).isNull();
    });
  });

  group("the resolver", () {
    test("knows a DM's partner by the contact's name and photo", () async {
      final AddressBook a = _book([_dm, _group]);
      final String id = a.cards.firstWhere((c) => c.name == "Sam Ortiz").id;
      check(a.profiles[_sam]?.name).equals("Sam Ortiz");
      a.store
        ..save(id)
        ..put("name/$id", "Sam from work");
      await a.setAvatarBytes(id, base64Decode(_png));
      final AppProfile p = a.profiles[_sam]!;
      check(p.name).equals("Sam from work");
      final String? field = contactPhotoField(p.avatar);
      check(field).equals("avatar/$id");
      check(a.photoField(field!)).isNotNull();
    });

    test("leaves strangers, groups and chats titled by number alone", () {
      final AddressBook a = _book([
        _group,
        _room("!n:x", "+1 (555) 010-0100", isDirect: true, dmUser: "@n:x"),
        _room("!i:x", "@id:x", isDirect: true, dmUser: "@id:x"),
      ]);
      check(a.profiles.isEmpty).isTrue();
      check(Profiles.none.typer(_roomSam)).identicalTo(_roomSam);
    });

    test("round-trips for notifications", () {
      final all = IMap<String, AppProfile>(const {
        _sam: (contactId: "c", name: "Sam Ortiz", avatar: null),
        "@b:x": (contactId: "d", name: "Bo", avatar: "mxc://x/y"),
      });
      check(decodeProfiles(encodeProfiles(all))).equals(all);
    });
  });

  test(
    "clearing a private DM name restores the saved contact after pinning",
    () async {
      final AddressBook book = _book([_dm]);
      final String id = book.cards.single.id;
      book.store.put("name/$id", "Sam from work");
      await book.commit();
      await book.renameForMe(id, "Coach");
      check(book.cards.single.name).equals("Coach");
      check(book.originalName(book.cards.single)).equals("Sam from work");
      check(book.profiles[_sam]?.name).equals("Coach");
      await book.pin(id, true);
      await book.renameForMe(id, "");
      check(book.cards.single.name).equals("Sam from work");
      check(book.profiles[_sam]?.name).equals("Sam from work");
    },
  );

  test("a private group title survives a headless push without renaming the sender", () async {
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String user = MockLoom().userId();
    final AddressBook book = _book([_group], cache: PrefsStorage(prefs));
    final String id = book.cards.single.id;
    await book.renameForMe(id, "  Weekend crew  ");
    await pumpEventQueue();
    final raw = rust.PushPreview_Message(
      room: "Climbing",
      sender: "Sam",
      senderId: _sam,
      body: "Ready?",
      isDirect: false,
      ts: BigInt.one,
    );
    rust.PushPreview_Message push() =>
        asContact(raw, savedProfiles(prefs, user), roomId: _group.id);
    check(book.names[_group.id]).equals("Weekend crew");
    check(noticeText(push())).equals(("Weekend crew", "Sam: Ready?"));
    check(noticeText(push(), preview: NoticePreview.private))
        .equals(("Loom", "New message"));
    check(raw.room).equals("Climbing");
    await book.renameForMe(id, "");
    await pumpEventQueue();
    check(noticeText(push())).equals(("Climbing", "Sam: Ready?"));
  });

  testWidgets(
    "Rename for me updates the open group and clearing it restores the name",
    (t) async {
      _view(t);
      final s = _Session([_group]);
      addTearDown(s.typers.close);
      final c = ProviderContainer.test(overrides: previewOverrides(s));
      final AddressBook book = c
          .listen(addressBookProvider(s), (_, _) {})
          .read();
      await t.pumpWidget(
        UncontrolledProviderScope(container: c, child: const SizedBox()),
      );
      await t.pumpAndSettle();
      final Contact group = book.cards.firstWhere((p) => p.name == "Climbing");
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(home: Conversation(person: group)),
        ),
      );
      await t.pumpAndSettle();
      Future<void> rename(String value) async {
        await t.tap(find.byTooltip("More options").first);
        await t.pumpAndSettle();
        await t.tap(find.text("Rename for me"));
        await t.pumpAndSettle();
        await t.enterText(find.byType(TextField).last, value);
        await t.tap(find.text("Save"));
        await t.pumpAndSettle();
      }

      await rename("Weekend crew");
      check(find.text("Weekend crew")).findsOne();
      check(c.read(contactsProvider(s)).requireValue.single.name)
          .equals("Weekend crew");
      await rename("");
      check(find.text("Climbing")).findsOne();
      check(s.sent).isEmpty();
    },
  );

  test("notifications use the contact saved on the device", () async {
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String user = MockLoom().userId();
    final AddressBook a = _book([_dm], cache: PrefsStorage(prefs));
    final String id = a.cards.single.id;
    a.store.put("name/$id", "Sam from work");
    await a.setAvatarBytes(id, base64Decode(_png));
    await a.commit();
    await pumpEventQueue();

    rust.PushPreview_Message notice(String sender) => rust.PushPreview_Message(
      room: "Climbing",
      sender: "samwise_92",
      senderId: sender,
      senderAvatar: "grass",
      body: "hi",
      isDirect: false,
      ts: BigInt.one,
    );
    final Profiles profiles = savedProfiles(prefs, user);
    final rust.PushPreview_Message m = asContact(notice(_sam), profiles);
    check(noticeText(m)).equals(("Climbing", "Sam from work: hi"));
    check(savedPhoto(prefs, user, contactPhotoField(m.senderAvatar)!))
        .isNotNull();
    check(asContact(notice("@other:x"), profiles).sender).equals("samwise_92");
    check(savedProfiles(prefs, "@someone:else")[_sam]).isNull();
  });

  testWidgets("a contact is themselves across a group chat", (t) async {
    _view(t);
    final s = _Session(
      [_dm, _group],
      rosters: const {
        "!group:x": [_roomSam, Typer(userId: "@bo:x", name: "Bo")],
      },
      entries: [
        _entry("theirs", sender: _sam, body: "On belay"),
        _entry(
          "reply",
          reply: const ReplyQuote(
            eventId: "theirs",
            sender: _sam,
            senderName: "samwise_92",
            body: "On belay",
          ),
          body: "[samwise_92](https://matrix.to/#/$_sam) climb on",
          html: '<a href="https://matrix.to/#/%40sam%3Aexample.org">samwise_92</a> climb on',
          reactions: const {
            "🔥": [_sam],
          },
          readBy: const [_sam],
        ),
      ],
    );
    addTearDown(s.typers.close);
    final c = ProviderContainer.test(overrides: previewOverrides(s));
    final AddressBook book = c.listen(addressBookProvider(s), (_, _) {}).read();
    await t.pumpWidget(
      UncontrolledProviderScope(container: c, child: const SizedBox()),
    );
    await t.pumpAndSettle();
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          home: Consumer(
            builder: (_, ref, _) {
              final Contact? person = ref
                  .watch(contactsProvider(s))
                  .requireValue
                  .where((p) => p.name == "Climbing")
                  .firstOrNull;
              return person == null
                  ? const SizedBox()
                  : Conversation(person: person);
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    s.typers.add(const [_roomSam]);
    // The dots never settle.
    await t.pump();
    await t.pump(const Duration(seconds: 1));

    Finder has(String text) => find.textContaining(text, findRichText: true);
    check(has("samwise_92")).findsNothing();
    // The mention is a pill with the contact's name (#239).
    check(find.widgetWithText(MentionPill, "Sam Ortiz")).findsOne();
    check(has("climb on")).findsOne();
    check(has("Seen by Sam Ortiz")).findsOne();
    check(has("Sam Ortiz is typing")).findsAtLeast(1);
    s.typers.add(const []);
    await t.pumpAndSettle();

    // Who reacted, by name.
    await t.longPress(find.text("🔥").first);
    await t.pumpAndSettle();
    check(has("samwise_92")).findsNothing();
    check(find.descendant(of: find.byType(Dialog), matching: has("Sam Ortiz")))
        .findsOne();
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();

    // Renaming the contact renames them here at once.
    final String id = book.cards.firstWhere((p) => p.name == "Sam Ortiz").id;
    book.store
      ..save(id)
      ..put("name/$id", "Sam from work");
    await book.commit();
    await t.pumpAndSettle();
    check(has("Sam Ortiz")).findsNothing();
    check(find.widgetWithText(MentionPill, "Sam from work")).findsOne();
    check(c.read(shownMembersProvider((s, "!group:x")))!.map((p) => p.name))
        .contains("Sam from work");
    // The room's own profile is still there for what gets sent.
    final IList<rust.Typer> raw = await c.read(
      roomMembersProvider(s, "!group:x").future,
    );
    check(raw.map((p) => p.name)).contains("samwise_92");
  });

  testWidgets("mentioning a contact never sends their private name", (t) async {
    _view(t);
    final s = _Session(
      [_dm, _group],
      rosters: const {
        "!group:x": [_roomSam, Typer(userId: "@bo:x", name: "Bo")],
      },
      entries: [_entry("mine")],
    );
    addTearDown(s.typers.close);
    final c = ProviderContainer.test(overrides: previewOverrides(s));
    final AddressBook book = c.listen(addressBookProvider(s), (_, _) {}).read();
    await t.pumpWidget(
      UncontrolledProviderScope(container: c, child: const SizedBox()),
    );
    await t.pumpAndSettle();
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          home: Consumer(
            builder: (_, ref, _) {
              final Contact? person = ref
                  .watch(contactsProvider(s))
                  .requireValue
                  .where((p) => p.name == "Climbing")
                  .firstOrNull;
              return person == null
                  ? const SizedBox()
                  : Conversation(person: person);
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final String id = book.cards.firstWhere((p) => p.name == "Sam Ortiz").id;
    book.store
      ..save(id)
      ..put("name/$id", "Landlord");
    await book.commit();
    await t.pumpAndSettle();

    // Found by the private name, and shown with it.
    await t.enterText(find.byType(TextField), "hi @landl");
    await t.pumpAndSettle();
    await t.tap(find.text("Landlord"));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("Send message"));
    await t.pumpAndSettle();
    check(s.sent.single)
      ..contains("[samwise_92](https://matrix.to/#/")
      ..contains("sam")
      ..not((it) => it.contains("Landlord"));
  });

  testWidgets("a mention's pill says who it points at, not what it says", (
    t,
  ) async {
    _view(t);
    final answer = Completer<void>();
    String link(String id, String words) =>
        '<a href="https://matrix.to/#/$id">$words</a>';
    final String me = MockLoom().userId();
    final s = _Session(
      [_dm, _group],
      rosters: const {
        "!group:x": [_roomSam, Typer(userId: "@ava:x", name: "Ava Quill")],
      },
      entries: [
        // Every link says Noor, and none points at her.
        _entry(
          "theirs",
          sender: "@bo:x",
          body: "Noor Noor Noor Noor",
          html: [
            link("@ava:x", "Noor"),
            link(_sam, "Noor"),
            link(me, "Noor"),
            link("@gone:x", "Noor"),
          ].join(" "),
        ),
      ],
      peopleAnswer: answer,
    );
    addTearDown(s.typers.close);
    final c = ProviderContainer.test(overrides: previewOverrides(s))
      ..listen(addressBookProvider(s), (_, _) {});
    await t.pumpWidget(
      UncontrolledProviderScope(container: c, child: const SizedBox()),
    );
    await t.pumpAndSettle();
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          home: Consumer(
            builder: (_, ref, _) {
              final Contact? person = ref
                  .watch(contactsProvider(s))
                  .requireValue
                  .where((p) => p.name == "Climbing")
                  .firstOrNull;
              return person == null
                  ? const SizedBox()
                  : Conversation(person: person);
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    Iterable<String> labels() =>
        t.widgetList<MentionPill>(find.byType(MentionPill)).map((p) => p.label);
    // A saved contact is known at once; the others are their ID until the
    // room answers.
    check(labels()).deepEquals(["@ava:x", "Sam Ortiz", me, "@gone:x"]);
    answer.complete();
    await t.pumpAndSettle();
    check(labels()).deepEquals(["Ava Quill", "Sam Ortiz", "Tavi", "@gone:x"]);
    check(find.widgetWithText(MentionPill, "Noor")).findsNothing();

    // Held, the message lifts with the same names.
    await t.longPress(find.widgetWithText(MentionPill, "Ava Quill"));
    await t.pumpAndSettle();
    check(find.widgetWithText(MentionPill, "Ava Quill")).findsAtLeast(2);
    check(find.widgetWithText(MentionPill, "Noor")).findsNothing();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets("a group offers @room last, and only where it can be sent", (
    t,
  ) async {
    _view(t);
    for (final allowed in [true, false]) {
      final s = _Session(
        [_dm, _group],
        rosters: const {
          "!group:x": [_roomSam, Typer(userId: "@bo:x", name: "Bo")],
        },
        entries: [_entry("mine")],
        callRoom: allowed,
      );
      addTearDown(s.typers.close);
      final c = ProviderContainer.test(overrides: previewOverrides(s))
        ..listen(addressBookProvider(s), (_, _) {});
      await t.pumpWidget(
        UncontrolledProviderScope(container: c, child: const SizedBox()),
      );
      await t.pumpAndSettle();
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            home: Consumer(
              builder: (_, ref, _) {
                final Contact? person = ref
                    .watch(contactsProvider(s))
                    .requireValue
                    .where((p) => p.name == "Climbing")
                    .firstOrNull;
                return person == null
                    ? const SizedBox()
                    : Conversation(person: person);
              },
            ),
          ),
        ),
      );
      await t.pumpAndSettle();

      await t.enterText(find.byType(TextField), "@");
      await t.pumpAndSettle();
      check(find.text("Bo")).findsOne();
      if (!allowed) {
        // Not greyed out: it is not there.
        check(find.text("Notify everyone")).findsNothing();
        continue;
      }
      // Under the people, so Enter on a bare "@" never calls on everyone.
      check(t.getTopLeft(find.text("Notify everyone")).dy)
          .isGreaterThan(t.getTopLeft(find.text("Bo")).dy);
      await t.enterText(find.byType(TextField), "@bo");
      await t.pumpAndSettle();
      check(find.text("Notify everyone")).findsNothing();

      await t.enterText(find.byType(TextField), "@ro");
      await t.pumpAndSettle();
      await t.tap(find.text("Notify everyone"));
      await t.pumpAndSettle();
      check(find.widgetWithText(MentionPill, "room")).findsOne();
      await t.tap(find.byTooltip("Send message"));
      await t.pumpAndSettle();
      check(s.sent.single.trim()).equals("[room](https://matrix.to/#/@room)");
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets(
    "the @ picker opens whole: @room never arrives after the people",
    (t) async {
      _view(t);
      final answer = Completer<void>();
      final s = _Session(
        [_dm, _group],
        rosters: const {
          "!group:x": [_roomSam, Typer(userId: "@bo:x", name: "Bo")],
        },
        entries: [_entry("mine")],
        callRoom: true,
        roomAnswer: answer,
      );
      addTearDown(s.typers.close);
      final c = ProviderContainer.test(overrides: previewOverrides(s))
        ..listen(addressBookProvider(s), (_, _) {});
      await t.pumpWidget(
        UncontrolledProviderScope(container: c, child: const SizedBox()),
      );
      await t.pumpAndSettle();
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            home: Consumer(
              builder: (_, ref, _) {
                final Contact? person = ref
                    .watch(contactsProvider(s))
                    .requireValue
                    .where((p) => p.name == "Climbing")
                    .firstOrNull;
                return person == null
                    ? const SizedBox()
                    : Conversation(person: person);
              },
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      // The chat asked as it opened, before any "@".
      check(s.roomAsked).equals(1);

      // Typed before the answer: the picker holds back rather than show the
      // people and then grow a row under them.
      await t.enterText(find.byType(TextField), "@");
      await t.pumpAndSettle();
      check(find.text("Bo")).findsNothing();
      check(find.text("Notify everyone")).findsNothing();
      answer.complete();
      await t.pump();
      await t.pump();
      check(find.text("Bo")).findsOne();
      check(find.text("Notify everyone")).findsOne();
      final Offset bo = t.getTopLeft(find.text("Bo"));

      // Closed and opened again, it is whole on its first frame, where it was,
      // and nothing is asked again.
      await t.enterText(find.byType(TextField), "");
      await t.pumpAndSettle();
      check(find.text("Bo")).findsNothing();
      await t.enterText(find.byType(TextField), "@");
      await t.pump();
      check(find.text("Notify everyone")).findsOne();
      check(t.getTopLeft(find.text("Bo"))).equals(bo);
      await t.pumpAndSettle();
      check(t.getTopLeft(find.text("Bo"))).equals(bo);
      check(s.roomAsked).equals(1);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets("the link page finds, links and unlinks people from groups", (
    t,
  ) async {
    _view(t);
    final s = _Session(
      [
        _room("!ines:x", "Inés", isDirect: true, dmUser: "@ines:x"),
        _room("!big:x", "City chat", members: 400),
        _room("!huge:x", "Everyone", members: 9000),
        _room("!broken:x", "Broken", members: 5),
        _group,
      ],
      rosters: const {
        "!group:x": [_roomSam, Typer(userId: "@ines:x", name: "ines_room")],
        "!big:x": [_roomSam, Typer(userId: "@far:x", name: "Far Away")],
      },
    );
    addTearDown(s.typers.close);
    final c = ProviderContainer.test(overrides: previewOverrides(s));
    final AddressBook book = c.listen(addressBookProvider(s), (_, _) {}).read();
    await t.pumpWidget(
      UncontrolledProviderScope(container: c, child: const SizedBox()),
    );
    await t.pumpAndSettle();
    Future<void> open() async {
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<bool>(
                    builder: (_) => ContactLinkPage(
                      contact: book.cards.firstWhere((p) => p.name == "Inés"),
                    ),
                  ),
                ),
                child: const Text("open"),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text("open"));
      await t.pumpAndSettle();
    }

    await open();
    // Someone with their own chat isn't offered again by account.
    check(find.text("ines_room")).findsNothing();
    check(find.text("Climbing · 4 people")).findsOne();
    check(find.text("Far Away")).findsNothing();
    check(s.asked).not((it) => it.contains("!big:x"));

    await t.tap(find.text("Show people from big rooms"));
    await t.pumpAndSettle();
    check(find.text("City chat · 400 people")).findsOne();
    check(s.asked).not((it) => it.contains("!huge:x"));
    check(find.textContaining("aren't searched")).findsOne();

    await t.tap(find.text("samwise_92"));
    await t.pumpAndSettle();
    await t.tap(find.text("Link (1)"));
    await t.pumpAndSettle();
    check(book.profiles[_sam]?.name).equals("Inés");

    await open();
    check(find.text(_sam)).findsOne();
    check(find.text("Climbing · 4 people")).findsNothing();
    await t.tap(find.text(_sam));
    await t.pumpAndSettle();
    await t.tap(find.text("Unlink (1)"));
    await t.pumpAndSettle();
    check(book.profiles[_sam]).isNull();
  });

  testWidgets("a Matrix room of two that isn't marked direct can be combined", (
    t,
  ) async {
    _view(t);
    final s = _Session(
      [
        _room("!ines:x", "Inés", isDirect: true, dmUser: "@ines:x"),
        _room("!pair:x", "Sam Ortiz", loneMember: _sam, members: 2),
        _room("!bot:x", "Helper", loneMember: "@bot:x", isBridgeBot: true),
        _group,
      ],
      entries: [_entry("m1", sender: _sam, body: "from Sam")],
    );
    addTearDown(s.typers.close);
    final c = ProviderContainer.test(overrides: previewOverrides(s));
    final AddressBook book = c.listen(addressBookProvider(s), (_, _) {}).read();
    Contact card(String room) =>
        book.cards.firstWhere((p) => p.routes.any((r) => r.roomId == room));
    await t.pumpWidget(
      UncontrolledProviderScope(container: c, child: const SizedBox()),
    );
    await t.pumpAndSettle();
    // On its own it is a room, whose name is nobody's.
    check(book.profiles[_sam]).isNull();
    check(c.read(matrixContactsProvider(s)).map((p) => p.userId))
        .deepEquals(["@ines:x"]);
    check(c.read(directoryProvider(s)).fromChats.map((p) => p.name))
        .deepEquals(["Inés"]);

    check(book.groupRooms.unlock).deepEquals({"!pair:x", "!bot:x", "!group:x"});

    await t.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(home: ContactLinkPage(contact: card("!ines:x"))),
      ),
    );
    await t.pumpAndSettle();
    check(find.text("Helper")).findsNothing();
    check(find.text("Climbing")).findsNothing();
    await t.tap(find.text("Sam Ortiz"));
    await t.pumpAndSettle();
    await t.tap(find.text("Link (1)"));
    await t.pumpAndSettle();

    final Contact both = card("!pair:x");
    check(both.name).equals("Inés");
    check(both.routes.map((r) => r.roomId)).deepEquals(["!ines:x", "!pair:x"]);
    check(book.profiles[_sam]?.name).equals("Inés");
    check(c.read(directoryProvider(s)).contacts.map((p) => p.id))
        .deepEquals([both.id]);

    check(c.read(matrixContactsProvider(s)).map((p) => (p.userId, p.name)))
        .deepEquals([("@ines:x", "Inés")]);

    await t.pumpWidget(
      UncontrolledProviderScope(container: c, child: const SizedBox()),
    );
    // The combined chat is with one person, so no message is under a name.
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          home: Conversation(person: both, initialRoom: "!pair:x"),
        ),
      ),
    );
    await t.pumpAndSettle();
    check(find.textContaining("from Sam", findRichText: true)).findsOne();
    check(find.byType(SenderName)).findsNothing();
    check(book.groupRooms.unlock).deepEquals({"!bot:x", "!group:x"});
    await t.pumpWidget(
      UncontrolledProviderScope(container: c, child: const SizedBox()),
    );

    await book.split(both);
    check(book.groupRooms.contains("!pair:x")).isTrue();
    check(card("!pair:x").routes.length).equals(1);
    check(card("!pair:x").name).equals("Sam Ortiz");
    check(card("!ines:x").name).equals("Inés");
  });

  testWidgets("the link page says when it could not look in a group", (
    t,
  ) async {
    _view(t);
    final s = _Session([
      _room("!ines:x", "Inés", isDirect: true, dmUser: "@ines:x"),
      _room("!broken:x", "Broken", members: 5),
    ]);
    addTearDown(s.typers.close);
    final c = ProviderContainer.test(overrides: previewOverrides(s));
    final AddressBook book = c.listen(addressBookProvider(s), (_, _) {}).read();
    await t.pumpWidget(
      UncontrolledProviderScope(container: c, child: const SizedBox()),
    );
    await t.pumpAndSettle();
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          home: ContactLinkPage(
            contact: book.cards.firstWhere((p) => p.name == "Inés"),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    check(s.asked).deepEquals(["!broken:x"]);
    check(find.textContaining("Couldn’t load everyone")).findsOne();
    check(find.text("No one else found")).findsNothing();
    check(find.text("No matching accounts")).findsNothing();
  });

  testWidgets("a contact's saved photo draws from the address book", (t) async {
    final s = _Session([_dm]);
    addTearDown(s.typers.close);
    final c = ProviderContainer.test(overrides: previewOverrides(s));
    final AddressBook book = c.listen(addressBookProvider(s), (_, _) {}).read();
    await t.pumpWidget(
      UncontrolledProviderScope(container: c, child: const SizedBox()),
    );
    await t.pumpAndSettle();
    final String id = book.cards.single.id;
    await book.setAvatarBytes(id, base64Decode(_png));
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          home: MatrixPhoto(
            source: book.profiles[_sam]!.avatar,
            size: 40,
            fallback: const Text("fallback"),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    check(find.byType(Image)).findsOne();
  });
}
