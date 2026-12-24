import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/people/application/people.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:shared_preferences/shared_preferences.dart";

// #111: combining and splitting people by hand, kept in the address book.
void main() {
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  // Each container is one launch of the app; the device's saved address book
  // outlives it.
  Future<(ProviderContainer, List<Set<String>>)> launch(_Rooms s) async {
    final c = ProviderContainer.test(
      overrides: [
        accountProvider.overrideWithBuild((_, _) => s),
        cacheStorageProvider.overrideWithValue(PrefsStorage(prefs)),
      ],
    )..listen(contactsProvider(s), (_, _) {});
    await pumpEventQueue();
    return (c, _people(c, s));
  }

  test("combined people stay one person after a reload", () async {
    final s = _Rooms();
    final (ProviderContainer c, List<Set<String>> before) = await launch(s);
    check(before).deepEquals([
      {"!eli-sms", "!eli-gv"},
      {"!parker-signal"},
      {"!parker-discord"},
      {"!group"},
    ]);
    final IList<Contact> all = c.read(contactsProvider(s)).requireValue;
    await c
        .read(addressBookProvider(s))
        .link(
          all.firstWhere((p) => p.name == "!parker-discord"),
          all.firstWhere((p) => p.name == "!parker-signal"),
        );
    final combined = [
      {"!eli-sms", "!eli-gv"},
      {"!parker-signal", "!parker-discord"},
      {"!group"},
    ];
    check(_people(c, s)).deepEquals(combined);
    c.dispose();

    final (_, List<Set<String>> reloaded) = await launch(s);
    check(reloaded).deepEquals(combined);
  });

  test("combining onto a combined person keeps everyone in it", () async {
    final s = _Rooms();
    final (ProviderContainer c, _) = await launch(s);
    final AddressBook book = c.read(addressBookProvider(s));
    Contact who(String room) => c
        .read(contactsProvider(s))
        .requireValue
        .firstWhere((p) => p.routes.any((r) => r.roomId == room));
    await book.link(who("!parker-signal"), who("!parker-discord"));
    await book.link(who("!eli-sms"), who("!parker-discord"));
    check(_people(c, s)).deepEquals([
      {"!eli-sms", "!eli-gv", "!parker-signal", "!parker-discord"},
      {"!group"},
    ]);
  });

  // Splitting undoes the automatic phone-number merge too, and keeps it
  // undone after a reload.
  test("a split person stays apart after a reload", () async {
    final s = _Rooms();
    final (ProviderContainer c, _) = await launch(s);
    final Contact eli = c
        .read(contactsProvider(s))
        .requireValue
        .firstWhere((p) => p.routes.length == 2);
    await c.read(addressBookProvider(s)).split(eli);
    final apart = [
      {"!eli-sms"},
      {"!parker-signal"},
      {"!parker-discord"},
      {"!eli-gv"},
      {"!group"},
    ];
    check(_people(c, s)).deepEquals(apart);
    c.dispose();

    final (ProviderContainer c2, List<Set<String>> reloaded) = await launch(s);
    check(reloaded).deepEquals(apart);

    // Combining them again brings them back together.
    Contact who(String room) => c2
        .read(contactsProvider(s))
        .requireValue
        .firstWhere((p) => p.routes.any((r) => r.roomId == room));
    await c2.read(addressBookProvider(s)).link(who("!eli-gv"), who("!eli-sms"));
    check(_people(c2, s)).deepEquals([
      {"!eli-sms", "!eli-gv"},
      {"!parker-signal"},
      {"!parker-discord"},
      {"!group"},
    ]);
  });
}

List<Set<String>> _people(ProviderContainer c, _Rooms s) => [
  for (final p in c.read(contactsProvider(s)).requireValue)
    {for (final r in p.routes) r.roomId},
];

class _Rooms extends MockLoom {
  @override
  String? get addressBook => null;

  RoomSummary room(String id, {String? tel, bool direct = true}) => RoomSummary(
    faces: const [],
    reactions: true,
    id: id,
    name: id,
    unread: BigInt.zero,
    previewSettled: true,
    lastRead: false,
    encrypted: true,
    network: "matrix",
    dmIdentifiers: [?tel],
    isDirect: direct,
    markedUnread: false,
    invite: false,
    isSpace: false,
    isChannel: false,
    isBridgeBot: false,
    favourite: false,
    lowPriority: false,
    muted: false,
    archived: false,
  );

  @override
  Stream<List<RoomSummary>> rooms() => Stream.value([
    room("!eli-sms", tel: "tel:+15550100"),
    room("!parker-signal"),
    room("!parker-discord"),
    room("!eli-gv", tel: "tel:+1 555 0100"),
    room("!group", direct: false),
  ]);
}
