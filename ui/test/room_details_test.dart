import "dart:async";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/room_details.dart";
import "package:loom_ui_shell/src/features/conversation/domain/chat_trust.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/trust_lock.dart";
import "package:loom_ui_shell/src/features/inbox/data/room_list.dart";
import "package:loom_ui_shell/src/features/networks/registry.dart";
import "package:loom_ui_shell/src/features/people/application/people.dart";
import "package:loom_ui_shell/src/features/people/application/room_admin.dart";
import "package:loom_ui_shell/src/features/people/presentation/contact_profile.dart";
import "package:loom_ui_shell/src/features/people/presentation/room_details.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

const _walks = "!weekenders-matrix:example.org";
const _darkroom = "!darkroom-discord:example.org";
const _theo = "!theo-matrix:example.org";
const _topic = "Saturday loops around the reservoir. Bring water.";

/// The preview account with a room's details and encryption set by the test.
class _Account extends MockLoom implements RoomTrustSource {
  new({
    this.allowed = true,
    this.plain = const {},
    this.topic,
    this.trust,
    this.unjoined = false,
    this.canEncrypt = false,
    this.cutTopic,
  });

  /// What the core says of every room's people, or null for no answer.
  RoomTrust? trust;
  final changes = StreamController<void>.broadcast();

  /// Every room is an invitation.
  final bool unjoined;

  @override
  Future<RoomTrust> roomTrust({required String roomId}) async =>
      trust ?? (throw StateError("the core has no answer"));
  @override
  Stream<void> trustChanges() => changes.stream;

  /// Whether this account's power level allows renaming and inviting.
  final bool allowed;

  /// Rooms that are not encrypted.
  final Set<String> plain;

  /// Whether this account's power level allows turning encryption on. The
  /// core only says so of a room that is not encrypted.
  final bool canEncrypt;

  /// Every topic that was sent, and every room encryption was asked for in.
  final sentTopics = <String>[];
  final encrypting = <String>[];

  /// A topic for every room, in place of the preview's own.
  String? topic;

  /// What the page is given to show of a topic too long to show whole.
  String? cutTopic;

  /// Takes the topic away, as an admin clearing it would.
  bool noTopic = false;

  /// Set to make the next change fail, as a server refusing it would.
  bool refuse = false;
  final renamed = <String>[];

  /// What another admin just called the room, or made its topic, that this
  /// device has not heard of.
  String? theirs;

  /// Whose ID looks like a bridge's bot.
  String? bridgeBot;

  /// How often a room's details were read.
  int detailReads = 0;

  /// What the core tells of the room, in place of every change there is.
  StreamController<void>? tells;

  @override
  Stream<void> roomChanges({required String roomId}) {
    if (deaf > 0) {
      deaf--;
      return Stream.error(StateError("not listening"));
    }
    return tells?.stream ?? super.roomChanges(roomId: roomId);
  }

  /// How often the core still fails to tell of changes.
  int deaf = 0;

  /// What the sync says, once a test has it say something.
  StreamController<String>? status;

  @override
  Stream<String> startSync() => status?.stream ?? super.startSync();

  /// Nobody else is in the room.
  bool alone = false;

  @override
  Future<List<Typer>> mentionCandidates({required String roomId}) async =>
      alone ? const [] : await super.mentionCandidates(roomId: roomId);

  /// The core's answer to a text typed over [was]: whether it goes no
  /// further, and what the room has instead.
  ({bool stop, String? now}) _compare(String text, String was) {
    final String now = theirs ?? was;
    if (text == now) return (stop: true, now: null);
    return (stop: now != was, now: now == was ? null : now);
  }

  @override
  Future<RoomDetails> roomDetails({required String roomId}) async {
    detailReads++;
    final RoomDetails own = await super.roomDetails(roomId: roomId);
    final String? whole = noTopic ? null : topic ?? own.topic;
    final bool mayTopic = allowed && own.canSetTopic;
    return RoomDetails(
      topic: whole == null ? null : cutTopic ?? whole,
      topicText: mayTopic ? whole : null,
      canSetTopic: mayTopic,
      canEncrypt: canEncrypt && plain.contains(roomId),
      bridgeBot: bridgeBot,
      canRename: allowed && own.canRename,
      canSetAvatar: false,
      canInvite: allowed && own.canInvite,
    );
  }

  @override
  Future<String?> setRoomName({
    required String roomId,
    required String name,
    required String was,
  }) async {
    if (refuse) throw StateError("refused");
    final (:bool stop, :String? now) = _compare(name, was);
    if (stop) return now;
    renamed.add(name);
    return await super.setRoomName(roomId: roomId, name: name, was: was);
  }

  @override
  Future<String?> setRoomTopic({
    required String roomId,
    required String topic,
    required String was,
  }) async {
    if (refuse) throw StateError("refused");
    final (:bool stop, :String? now) = _compare(topic, was);
    if (stop) return now;
    sentTopics.add(topic);
    this.topic = null;
    cutTopic = null;
    return await super.setRoomTopic(roomId: roomId, topic: topic, was: was);
  }

  @override
  Future<void> enableEncryption({required String roomId}) async {
    if (refuse) throw StateError("refused");
    encrypting.add(roomId);
  }

  /// The room's encryption event has come back from the server.
  void encrypted(String roomId) {
    plain.remove(roomId);
    // Moves the row, as any sync does.
    unawaited(
      super.setRoomTopic(roomId: "!none:example.org", topic: "", was: ""),
    );
  }

  @override
  Future<void> inviteToRoom({
    required String roomId,
    required String userId,
  }) async {
    if (refuse) throw StateError("refused");
    await super.inviteToRoom(roomId: roomId, userId: userId);
  }

  @override
  Future<void> leaveRoom({required String roomId}) async {
    if (refuse) throw StateError("refused");
    await super.leaveRoom(roomId: roomId);
  }

  @override
  Stream<List<RoomSummary>> rooms() => super.rooms().map(
    (rows) => [
      for (final r in rows)
        RoomSummary(
          id: r.id,
          name: r.name,
          lastSender: r.lastSender,
          lastMessage: r.lastMessage,
          lastTs: r.lastTs,
          previewSettled: r.previewSettled,
          lastRead: r.lastRead,
          unread: r.unread,
          encrypted: !plain.contains(r.id),
          // The preview's room IDs name their network.
          network: r.id.contains("-matrix:") ? "matrix" : "discord",
          dmIdentifiers: r.dmIdentifiers,
          isDirect: r.isDirect,
          markedUnread: r.markedUnread,
          invite: unjoined || r.invite,
          isSpace: r.isSpace,
          isChannel: r.isChannel,
          server: r.server,
          isBridgeBot: r.isBridgeBot,
          favourite: r.favourite,
          lowPriority: r.lowPriority,
          muted: r.muted,
          archived: r.archived,
          faces: r.faces,
          reactions: r.reactions,
        ),
    ],
  );
}

/// A page with one button that opens the details page of [room]'s chat.
/// [native] is what the core says of every room, or null when it can't.
Future<void> _open(
  WidgetTester tester,
  _Account session,
  String room, {
  bool? native,
  List<RoomPerson>? people,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...previewOverrides(session),
        if (people != null)
          moderatedPeopleProvider.overrideWith((ref, key) async => people.lock),
        if (native != null)
          roomPowersProvider.overrideWith(
            (ref, key) async => RoomPowers(
              native: native,
              joinRule: "invite",
              joinRuleChoices: const [],
              restrictedSpaces: const [],
              historyVisibility: "shared",
              canSetHistory: false,
              canSetAlias: false,
              canEdit: true,
              canDeleteOwn: true,
              canDeleteOthers: false,
              canUnban: false,
            ),
          ),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Consumer(
            builder: (c, ref, _) {
              final Contact? card = ref
                  .watch(contactsProvider(session))
                  .value
                  ?.where((p) => p.routes.any((r) => r.roomId == room))
                  .firstOrNull;
              return TextButton(
                onPressed: card == null
                    ? null
                    : () => unawaited(openContactProfile(c, card)),
                child: const Text("Open"),
              );
            },
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text("Open"));
  await tester.pumpAndSettle();
}

Future<void> _menu(WidgetTester tester) async {
  await tester.tap(find.byTooltip("More options"));
  await tester.pumpAndSettle();
}

int _count(String text) => find.text(text).evaluate().length;

void main() {
  testWidgets(
    "a Matrix group's page says it is encrypted and gives its topic",
    (tester) async {
      await _open(tester, _Account(), _walks);
      check(_count("Encrypted, not checked")).equals(1);
      check(_count("Not encrypted")).equals(0);
      check(_count("Topic")).equals(1);
      check(_count(_topic)).equals(1);
    },
  );

  testWidgets("a page whose room can't be listened to at first catches up", (
    tester,
  ) async {
    final session = _Account(topic: "Old loops", plain: {})..deaf = 3;
    await _open(tester, session, _walks);
    check(_count("Old loops")).equals(1);
    session.topic = "New loops";
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    check(session.deaf).equals(0);
    // Once when opened and once when it could listen, not for each failure.
    check(session.detailReads).equals(2);
    check(_count("New loops")).equals(1);
    // From then on it is told of each change.
    session
      ..topic = "Newer loops"
      ..encrypted("!none:example.org");
    await tester.pumpAndSettle();
    check(_count("Newer loops")).equals(1);
  });

  testWidgets("a room's details are read again once the connection is back", (
    tester,
  ) async {
    final status = StreamController<String>()..add("synced");
    addTearDown(status.close);
    final session = _Account()
      ..tells = StreamController<void>.broadcast()
      ..status = status;
    await _open(tester, session, _walks);
    status.add("error: offline");
    await tester.pumpAndSettle();
    final int before = session.detailReads;
    check(before).isGreaterThan(0);
    status.add("running");
    await tester.pumpAndSettle();
    check(session.detailReads).equals(before + 1);
    // Only coming back is news.
    status.add("synced");
    await tester.pumpAndSettle();
    check(session.detailReads).equals(before + 1);
  });

  testWidgets("a room that is not encrypted says so just as plainly", (
    tester,
  ) async {
    await _open(tester, _Account(plain: {_walks}), _walks);
    check(_count("Not encrypted")).equals(1);
    check(_count("Encrypted, not checked")).equals(0);
  });

  testWidgets("the line says what the chat's lock says, whatever that is", (
    tester,
  ) async {
    RoomTrust trust({
      bool verified = true,
      bool changed = false,
      bool unsigned = false,
      bool complete = true,
      bool current = true,
      bool ownChanged = false,
    }) => RoomTrust(
      people: [
        PersonTrust(
          userId: "@theo:example.org",
          name: "Theo Ellis",
          verified: verified,
          changed: changed,
          onBridge: false,
          canVerify: true,
          unsignedDevices: unsigned,
        ),
      ],
      complete: complete,
      unreadable: const [],
      current: current,
      ownChanged: ownChanged,
      ownUnsignedDevices: false,
    );
    // The room card and the lock of the same chat, side by side.
    Future<void> show(_Account session, {bool cached = false}) async {
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            ...previewOverrides(session),
            if (cached)
              roomsFromCacheProvider.overrideWith((ref, session) => true),
          ],
          child: MaterialApp(
            home: Scaffold(
              appBar: AppBar(
                actions: [
                  TrustLock(
                    room: roomMapProvider(session)
                        .select((r) => r.value?[_theo]),
                    cached: roomsFromCacheProvider(session),
                  ),
                ],
              ),
              body: const RoomAboutCard(roomId: _theo, encryption: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    void says(String title, TrustLevel level) {
      check(because: title, find.byTooltip(title).evaluate()).length.equals(1);
      check(because: title, _count(title)).equals(1);
      check(because: title, [
        for (final i in tester.widgetList<TrustIcon>(find.byType(TrustIcon)))
          i.level,
      ]).deepEquals([level, level]);
    }

    for (final (RoomTrust? answer, String title, TrustLevel level) in [
      (trust(), "Encrypted and verified", TrustLevel.verified),
      (trust(verified: false), "Encrypted, not verified", TrustLevel.own),
      (trust(unsigned: true), "Encrypted, unverified session", TrustLevel.own),
      (trust(complete: false), "Encrypted, not verified", TrustLevel.own),
      (trust(current: false), "Encrypted, not checked", TrustLevel.own),
      (
        trust(verified: false, changed: true),
        "Identity changed",
        TrustLevel.exposed,
      ),
      (
        trust(verified: false, ownChanged: true),
        "Your identity changed",
        TrustLevel.exposed,
      ),
      (null, "Encrypted, not checked", TrustLevel.own),
    ]) {
      await show(_Account(trust: answer));
      says(title, level);
    }
    await show(_Account(trust: trust(), plain: {_theo}));
    says("Not encrypted", TrustLevel.exposed);
    // A row restored from the saved list, and one not joined yet, earn
    // nothing, whatever they say of themselves.
    for (final plain in <Set<String>>[
      {},
      {_theo},
    ]) {
      await show(_Account(trust: trust(), plain: plain), cached: true);
      says("Encryption not known yet", TrustLevel.thirdParty);
      await show(_Account(trust: trust(), plain: plain, unjoined: true));
      says("Not joined yet", TrustLevel.thirdParty);
    }

    // It follows a change while the page is open.
    final session = _Account(trust: trust());
    await show(session);
    says("Encrypted and verified", TrustLevel.verified);
    session
      ..trust = trust(verified: false, changed: true)
      ..changes.add(null);
    await tester.pumpAndSettle();
    says("Identity changed", TrustLevel.exposed);
  });

  testWidgets("a person's page gives their Matrix chat's encryption", (
    tester,
  ) async {
    final session = _Account(plain: {_theo});
    await _open(tester, session, _theo);
    check(_count("Not encrypted")).equals(1);
    // A direct chat has nothing to rename, invite to or leave from here.
    await _menu(tester);
    check(_count("Leave chat")).equals(0);
    check(_count("Rename chat")).equals(0);
    // The chat itself can be left, and the page says which chat that is.
    await tester.tap(find.text("Leave Matrix chat"));
    await tester.pumpAndSettle();
    check(_count("Leave the Matrix chat with Theo Ellis?")).equals(1);
    await tester.tap(find.text("Leave"));
    await tester.pumpAndSettle();
    check(
      (await tester.runAsync(() => session.rooms().first))!.map((r) => r.id),
    ).not((it) => it.contains(_theo));
  });

  testWidgets(
    "a bridged group makes no claim about encryption and cannot be left here",
    (tester) async {
      await _open(tester, _Account(topic: "Test strips and timers"), _darkroom);
      check(_count("Encrypted, not checked")).equals(0);
      check(_count("Not encrypted")).equals(0);
      // Its topic is still its topic.
      check(_count("Test strips and timers")).equals(1);
      await _menu(tester);
      check(_count("Shared media")).equals(1);
      for (final gone in [
        "Rename chat",
        "Change chat photo",
        "Invite people",
        "Leave chat",
      ]) {
        check(because: gone, _count(gone)).equals(0);
      }
    },
  );

  testWidgets(
    "a member's profile can't hide or add what a group's page offers",
    (tester) async {
      // Listed under another network, but the core says it is Matrix's own.
      await _open(tester, _Account(), _darkroom, native: true);
      await _menu(tester);
      check(_count("Leave chat")).equals(1);

      // And the other way round.
      await tester.pumpWidget(const SizedBox());
      await _open(tester, _Account(), _walks, native: false);
      check(_count("Encrypted, not checked")).equals(0);
      await _menu(tester);
      check(_count("Leave chat")).equals(0);
    },
  );

  testWidgets("the menu lists only what this account may do in the room", (
    tester,
  ) async {
    await _open(tester, _Account(), _walks);
    await _menu(tester);
    check(_count("Rename chat")).equals(1);
    check(_count("Invite people")).equals(1);
    check(_count("Leave chat")).equals(1);
    // The preview has no room photos, so the row is left out, not greyed.
    check(_count("Change chat photo")).equals(0);

    await tester.pumpWidget(const SizedBox());
    await _open(tester, _Account(allowed: false), _walks);
    await _menu(tester);
    check(_count("Rename chat")).equals(0);
    check(_count("Invite people")).equals(0);
    // Anyone in a room can leave it.
    check(_count("Leave chat")).equals(1);
  });

  testWidgets("a long topic is cut until it is tapped", (tester) async {
    final String long = List.filled(60, "Bring water and a hat.").join(" ");
    await _open(tester, _Account(topic: long), _walks);
    final Finder topic = find.text(long);
    final double short = tester.getSize(topic).height;
    check(_count("Show more")).equals(1);
    await tester.tap(find.text("Show more"));
    await tester.pumpAndSettle();
    check(tester.getSize(topic).height).isGreaterThan(short);
    check(_count("Show less")).equals(1);
  });

  testWidgets("a topic that is cleared stays drawn as it folds away", (
    tester,
  ) async {
    final session = _Account();
    await _open(tester, session, _walks);
    session.noTopic = true;
    ProviderScope.containerOf(tester.element(find.text(_topic)))
        .invalidate(roomDetailsProvider);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    check(_count(_topic)).equals(1);
    await tester.pumpAndSettle();
    check(find.text(_topic).hitTestable().evaluate()).isEmpty();
  });

  testWidgets("a topic is edited whole, with its line breaks, and a refusal "
      "is said in the dialog", (tester) async {
    final long =
        "Saturday loops.\n\n${List.filled(60, "Bring water and a hat.").join(" ")}";
    final session = _Account(
      topic: long,
      cutTopic: "${long.substring(0, 1000)}…",
    );
    await _open(tester, session, _walks);
    await tester.tap(find.byTooltip("Edit topic"));
    await tester.pumpAndSettle();
    final Finder field = find.byType(TextField);
    // More than the page shows: saving must not lose the rest.
    check(tester.widget<TextField>(field).controller!.text).equals(long);

    // Unchanged is nothing to send.
    await tester.tap(find.text("Save"));
    await tester.pumpAndSettle();
    check(session.sentTopics).isEmpty();
    check(field.evaluate()).isEmpty();

    await tester.tap(find.byTooltip("Edit topic"));
    await tester.pumpAndSettle();
    await tester.enterText(field, "x" * 17000);
    await tester.tap(find.text("Save"));
    await tester.pumpAndSettle();
    check(_count("That topic is too long")).equals(1);

    session.refuse = true;
    await tester.enterText(field, "Sunday loops\nBring a hat");
    await tester.tap(find.text("Save"));
    await tester.pumpAndSettle();
    check(_count("Could not change the topic. Try again.")).equals(1);
    check(session.sentTopics).isEmpty();

    session.refuse = false;
    await tester.tap(find.text("Save"));
    await tester.pumpAndSettle();
    check(session.sentTopics).deepEquals(["Sunday loops\nBring a hat"]);
    check(field.evaluate()).isEmpty();
    // The page follows the room, with nothing else having moved its row.
    check(_count("Sunday loops\nBring a hat")).equals(1);
  });

  testWidgets("a topic is taken away with an empty one, and one can be added", (
    tester,
  ) async {
    final session = _Account();
    await _open(tester, session, _walks);
    await tester.tap(find.byTooltip("Edit topic"));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), "  \n ");
    await tester.tap(find.text("Save"));
    await tester.pumpAndSettle();
    check(session.sentTopics).deepEquals([""]);
    check(find.text(_topic).hitTestable().evaluate()).isEmpty();
    check(find.byTooltip("Edit topic").evaluate()).isEmpty();

    await tester.tap(find.text("Add a topic"));
    await tester.pumpAndSettle();
    check(tester.widget<TextField>(find.byType(TextField)).controller!.text)
        .isEmpty();
    await tester.enterText(find.byType(TextField), "New loops");
    await tester.tap(find.text("Save"));
    await tester.pumpAndSettle();
    check(_count("New loops")).equals(1);
    check(find.text("Add a topic").hitTestable().evaluate()).isEmpty();
  });

  testWidgets("the topic is read-only without the power, and in a bridged "
      "group", (tester) async {
    await _open(tester, _Account(allowed: false), _walks);
    check(_count(_topic)).equals(1);
    check(find.byTooltip("Edit topic").evaluate()).isEmpty();
    check(_count("Add a topic")).equals(0);

    // Whatever the core said, a bridged group is run on its own network.
    await tester.pumpWidget(const SizedBox());
    await _open(
      tester,
      _Account(topic: "Test strips", plain: {_darkroom}, canEncrypt: true),
      _darkroom,
    );
    check(_count("Test strips")).equals(1);
    check(find.byTooltip("Edit topic").evaluate()).isEmpty();
    check(_count("Turn on encryption")).equals(0);
  });

  testWidgets("encryption is turned on only after a yes that says it can't be "
      "undone, and the page waits for the room to say it is", (tester) async {
    final session = _Account(plain: {_walks}, canEncrypt: true);
    await _open(tester, session, _walks);
    check(_count("Not encrypted")).equals(1);

    await tester.tap(find.text("Turn on encryption"));
    await tester.pumpAndSettle();
    check(_count("Turn on encryption?")).equals(1);
    check(find.textContaining("can't be undone").evaluate()).length.equals(1);
    check(find.textContaining("bridge to another network").evaluate()).length
        .equals(1);
    await tester.tap(find.text("Cancel"));
    await tester.pumpAndSettle();
    check(session.encrypting).isEmpty();

    // A refusal is said in the card, and it can be tried again.
    session.refuse = true;
    await tester.tap(find.text("Turn on encryption"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Turn on"));
    await tester.pumpAndSettle();
    check(_count("Encryption was not turned on. Try again.")).equals(1);
    check(session.encrypting).isEmpty();

    session.refuse = false;
    await tester.tap(find.text("Turn on encryption"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Turn on"));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    check(session.encrypting).deepEquals([_walks]);
    // Sent is not encrypted yet, and is not said to be; nor asked twice.
    check(_count("Not encrypted")).equals(1);
    await tester.tap(find.text("Turn on encryption"));
    await tester.pump(const Duration(seconds: 1));
    check(_count("Turn on encryption?")).equals(0);

    session.encrypted(_walks);
    await tester.pumpAndSettle();
    check(_count("Not encrypted")).equals(0);
    check(_count("Encrypted, not checked")).equals(1);
    check(_count("Turn on encryption")).equals(0);
    check(session.encrypting).deepEquals([_walks]);
  });

  testWidgets("whose name keeps encryption from being offered is said", (
    tester,
  ) async {
    const says =
        "Encryption isn't offered: @bridge:example.org looks like a bridge's bot";
    await _open(
      tester,
      _Account(plain: {_walks})..bridgeBot = "@bridge:example.org",
      _walks,
    );
    check(_count(says)).equals(1);
    check(_count("Turn on encryption")).equals(0);
    // Not of a room that is encrypted after all.
    await tester.pumpWidget(const SizedBox());
    await _open(tester, _Account()..bridgeBot = "@bridge:example.org", _walks);
    check(_count(says)).equals(0);
  });

  testWidgets("encryption is not offered without the power or once it is on", (
    tester,
  ) async {
    await _open(tester, _Account(plain: {_walks}), _walks);
    check(_count("Not encrypted")).equals(1);
    check(_count("Turn on encryption")).equals(0);
    await tester.pumpWidget(const SizedBox());
    await _open(tester, _Account(canEncrypt: true), _walks);
    check(_count("Turn on encryption")).equals(0);
  });

  testWidgets("a person's chat can be encrypted, but is not asked for a "
      "topic", (tester) async {
    await _open(tester, _Account(plain: {_theo}, canEncrypt: true), _theo);
    check(_count("Turn on encryption")).equals(1);
    check(_count("Add a topic")).equals(0);
  });

  testWidgets("renaming sends the name and reports a refusal in the dialog", (
    tester,
  ) async {
    final session = _Account();
    await _open(tester, session, _walks);
    await _menu(tester);
    await tester.tap(find.text("Rename chat"));
    await tester.pumpAndSettle();
    final Finder field = find.byType(TextField);
    check(tester.widget<TextField>(field).controller!.text)
        .equals("Weekend walks");

    await tester.enterText(field, "   ");
    await tester.tap(find.text("Rename"));
    await tester.pumpAndSettle();
    check(_count("Enter a name")).equals(1);
    check(session.renamed).isEmpty();

    session.refuse = true;
    await tester.enterText(field, "Sunday walks");
    await tester.tap(find.text("Rename"));
    await tester.pumpAndSettle();
    check(_count("Could not rename the chat. Try again.")).equals(1);

    session.refuse = false;
    await tester.tap(find.text("Rename"));
    await tester.pumpAndSettle();
    check(session.renamed).deepEquals(["Sunday walks"]);
    check(find.byType(TextField).evaluate()).isEmpty();
  });

  testWidgets("a topic or name another admin just set is not replaced unseen, "
      "and what was typed stays", (tester) async {
    for (final (open, save, typed, theirs) in [
      ("Edit topic", "Save", "My loops", "Their \u202eloops\nand more"),
      ("Rename chat", "Rename", "My walks", "Their walks"),
    ]) {
      final session = _Account()..theirs = theirs;
      await _open(tester, session, _walks);
      if (open == "Edit topic") {
        await tester.tap(find.byTooltip(open));
      } else {
        await _menu(tester);
        await tester.tap(find.text(open));
      }
      await tester.pumpAndSettle();
      final Finder field = find.byType(TextField);
      List<String> sent() => [...session.sentTopics, ...session.renamed];

      await tester.enterText(field, typed);
      await tester.tap(find.widgetWithText(FilledButton, save));
      await tester.pumpAndSettle();
      check(sent()).isEmpty();
      check(tester.widget<TextField>(field).controller!.text).equals(typed);
      final String shown = theirs
          .replaceAll("\u202e", "")
          .split("\n")
          .join(" ");
      check(
        find.textContaining("Someone just changed it to “$shown”").evaluate(),
      ).length.equals(1);

      // Said again, now that it has been seen, it is meant.
      await tester.tap(find.widgetWithText(FilledButton, save));
      await tester.pumpAndSettle();
      check(sent()).deepEquals([typed]);
      check(field.evaluate()).isEmpty();
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets("saving a topic unchanged does not pass for having it when "
      "someone took it away", (tester) async {
    final session = _Account()..theirs = "";
    await _open(tester, session, _walks);
    await tester.tap(find.byTooltip("Edit topic"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Save"));
    await tester.pumpAndSettle();
    check(session.sentTopics).isEmpty();
    check(find.byType(TextField).evaluate()).length.equals(1);
    check(find.textContaining("Someone just removed it").evaluate()).length
        .equals(1);
  });

  testWidgets("a message does not have the details read again, a change to "
      "the room does", (tester) async {
    final session = _Account()..tells = StreamController<void>.broadcast();
    addTearDown(session.tells!.close);
    await _open(tester, session, _walks);
    final int reads = session.detailReads;
    check(reads).isGreaterThan(0);
    for (final body in ["On my way", "Nearly there"]) {
      await session.sendText(roomId: _walks, body: body);
      await tester.pumpAndSettle();
    }
    check(session.detailReads).equals(reads);

    session.topic = "Evening loops";
    session.tells!.add(null);
    await tester.pumpAndSettle();
    check(session.detailReads).equals(reads + 1);
    check(_count("Evening loops")).equals(1);
  });

  testWidgets("a request left over in an otherwise empty, invite-only room "
      "can still be reached", (tester) async {
    RoomPerson fern(String membership) => RoomPerson(
      userId: "@fern:far.example",
      name: "Fern",
      membership: membership,
      role: "member",
      roles: const [],
      canKick: false,
      canBan: false,
      canUnban: false,
      canAccept: true,
      canDecline: true,
      me: false,
      onlyAdmin: false,
    );
    for (final (membership, listed) in [("knock", 1), ("ban", 0)]) {
      await _open(
        tester,
        _Account()..alone = true,
        _walks,
        native: true,
        people: [fern(membership)],
      );
      await _menu(tester);
      check(because: membership, _count("People")).equals(listed);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets("inviting takes a Matrix ID and nothing else, and shows it "
      "whole before it is sent", (tester) async {
    final session = _Account();
    await _open(tester, session, _walks);
    await _menu(tester);
    await tester.tap(find.text("Invite people"));
    await tester.pumpAndSettle();
    final Finder field = find.byType(TextField);

    for (final wrong in [
      "nora",
      "@nora:example.org @mallory:example.org",
      "@nora\u202e:example.org",
      "@n\u043era:example.org",
      "@nora:example.org/x",
    ]) {
      await tester.enterText(field, wrong);
      await tester.tap(find.text("Invite"));
      await tester.pumpAndSettle();
      check(
        because: wrong,
        _count("Enter an ID like @name:example.org"),
      ).equals(1);
    }
    check(session.invited).isEmpty();

    await tester.enterText(field, " @nora:example.org ");
    await tester.tap(find.text("Invite"));
    await tester.pumpAndSettle();
    check(_count("Invite this account?")).equals(1);
    check(_count("@nora:example.org")).equals(1);
    // The room is encrypted: what the invite hands over is said.
    check(find.textContaining("the keys to read").evaluate()).length.equals(1);
    check(session.invited).isEmpty();

    // Cancel goes back to the ID, unsent.
    await tester.tap(find.text("Cancel"));
    await tester.pumpAndSettle();
    check(session.invited).isEmpty();
    check(field.evaluate()).length.equals(1);

    await tester.tap(find.text("Invite"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Invite").last);
    await tester.pumpAndSettle();
    check(session.invited).deepEquals([(_walks, "@nora:example.org")]);
    check(find.byType(TextField).evaluate()).isEmpty();
  });

  testWidgets("an invite to a chat that is not encrypted claims no keys", (
    tester,
  ) async {
    await _open(tester, _Account(plain: {_walks}), _walks);
    await _menu(tester);
    await tester.tap(find.text("Invite people"));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), "@nora:example.org");
    await tester.tap(find.text("Invite"));
    await tester.pumpAndSettle();
    check(_count("Invite this account?")).equals(1);
    check(find.textContaining("keys").evaluate()).isEmpty();
  });

  testWidgets("leaving asks first, then closes the page and drops the chat", (
    tester,
  ) async {
    final session = _Account();
    Future<bool> listed() async =>
        (await tester.runAsync(() => session.rooms().first))!
            .any((r) => r.id == _walks);

    await _open(tester, session, _walks);
    await _menu(tester);
    await tester.tap(find.text("Leave chat"));
    await tester.pumpAndSettle();
    check(_count("Leave Weekend walks?")).equals(1);
    await tester.tap(find.text("Cancel"));
    await tester.pumpAndSettle();
    check(await listed()).isTrue();
    check(_count("Encrypted, not checked")).equals(1);

    // A refusal keeps the page and the chat.
    session.refuse = true;
    await _menu(tester);
    await tester.tap(find.text("Leave chat"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Leave"));
    await tester.pumpAndSettle();
    check(_count("Could not leave Weekend walks")).equals(1);
    check(await listed()).isTrue();
    // It stays in the page, with a way to try again that asks again.
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    check(_count("Could not leave Weekend walks")).equals(1);
    check(_count("Encrypted, not checked")).equals(1);

    session.refuse = false;
    await tester.tap(find.text("Try again"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Leave"));
    await tester.pumpAndSettle();
    check(await listed()).isFalse();
    check(_count("Encrypted, not checked")).equals(0);
    check(_count("Open")).equals(1);
  });
}
