// #414: a chat's lock says who can read it, from what the core vouches for
// and nothing else.
import "dart:async";

import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/legacy.dart";
import "package:loom_ui_shell/src/features/conversation/domain/chat_trust.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/trust_lock.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/features/settings/presentation/security_page.dart";
import "package:loom_ui_shell/src/features/verification/presentation/verification_page.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

const _me = "@tovah:home.test";

RoomSummary _room(
  String network, {
  String id = "!chat:home.test",
  String name = "Ines Varga",
  bool encrypted = true,
  String? host,
  String? bridgeName,
  int members = 2,
  bool invite = false,
  bool bot = false,
}) => RoomSummary(
  id: id,
  name: name,
  unread: BigInt.zero,
  faces: const [],
  reactions: true,
  previewSettled: true,
  lastRead: false,
  encrypted: encrypted,
  network: network,
  bridgeName: bridgeName,
  bridgeHost: host,
  dmIdentifiers: const [],
  memberCount: members,
  isDirect: members == 2,
  markedUnread: false,
  invite: invite,
  isSpace: false,
  isChannel: false,
  isBridgeBot: bot,
  favourite: false,
  lowPriority: false,
  muted: false,
  archived: false,
);

PersonTrust _person({
  String id = "@ines:far.test",
  String? name = "Ines Varga",
  bool verified = false,
  bool changed = false,
  bool canVerify = true,
  bool unsignedDevices = false,
  bool onBridge = false,
}) => PersonTrust(
  onBridge: onBridge,
  userId: id,
  name: name,
  verified: verified,
  changed: changed,
  canVerify: canVerify,
  unsignedDevices: unsignedDevices,
  identityKey: "KEYOF$id",
);

RoomTrust _trust(
  List<PersonTrust> people, {
  bool complete = true,
  bool ownUnsignedDevices = false,
  bool current = true,
  bool ownChanged = false,
  List<String> unreadable = const [],
}) => RoomTrust(
  unreadable: unreadable,
  current: current,
  ownChanged: ownChanged,
  people: people,
  complete: complete,
  ownUnsignedDevices: ownUnsignedDevices,
  deviceId: "DEVICE7",
  deviceKey: "ed25519fingerprint",
);

/// A bridge's room with only the bridge in it, checked just now.
final RoomTrust _bridge = _trust([
  _person(
    id: "@signalbot:beeper.local",
    name: "Signal bridge bot",
    canVerify: false,
    onBridge: true,
  ),
]);

/// [room]'s lock. A room of a bridge is checked just now unless [trust] says
/// otherwise.
TrustLevel _level(RoomSummary? room, [RoomTrust? trust]) => chatTrust(
  room,
  me: _me,
  trust: trust ?? (room?.bridgeHost == null ? null : _bridge),
).level;

/// Every sentence a card shows for [trust].
String _words(ChatTrust trust) => [
  trust.title,
  trust.summary,
  for (final node in trust.nodes) ...[node.name, ?node.detail],
  for (final link in trust.links) link.label,
].join("\n");

/// A session whose word on a chat's people the test sets and changes.
class _Session extends Fake
    implements LoomSession, DeviceVerification, RoomTrustSource {
  new(this.trust);
  RoomTrust? trust;
  final changes = StreamController<void>.broadcast();
  @override
  String userId() => _me;
  @override
  DeviceVerification get verification => this;
  @override
  Future<RoomTrust> roomTrust({required String roomId}) async =>
      trust ?? (throw StateError("the SDK has no answer"));
  @override
  Stream<void> trustChanges() => changes.stream;
}

/// A session whose answers wait for the test, as a live one's do while the
/// server is asked who is in the chat.
class _SlowSession extends _Session {
  new(super.trust);
  Completer<void>? loading;
  @override
  Future<RoomTrust> roomTrust({required String roomId}) async {
    await loading?.future;
    return await super.roomTrust(roomId: roomId);
  }
}

/// A session that takes a while to start listening and, as a live one
/// does, reports the moment it has.
class _LateSession extends _Session {
  new(super.trust);
  final listening = Completer<void>();
  @override
  Stream<void> trustChanges() async* {
    await listening.future;
    yield null;
    yield* changes.stream;
  }
}

/// The preview's account, on a device that could be verified.
class _Verifiable extends MockLoom implements DeviceVerification {
  @override
  DeviceVerification get verification => this;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _shown = StateProvider<RoomSummary?>((_) => null);

/// Whether the room on show came from the list saved on the device.
final _saved = StateProvider<bool>((_) => false);

Future<ProviderContainer> _pump(
  WidgetTester t,
  LoomSession session,
  RoomSummary? room,
) async {
  final scope = ProviderContainer(
    overrides: [
      _shown.overrideWith((_) => room),
      accountProvider.overrideWithBuild((_, _) => session),
    ],
  );
  addTearDown(scope.dispose);
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: scope,
      child: MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [TrustLock(room: _shown, cached: _saved)],
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  return scope;
}

Icon _icon(WidgetTester t) => t.widget<Icon>(
  find.descendant(of: find.byType(TrustLock), matching: find.byType(Icon)),
);

void main() {
  group("the four states", () {
    test("verified: an encrypted Matrix chat whose people are verified", () {
      check(_level(_room("matrix"), _trust([_person(verified: true)])))
          .equals(TrustLevel.verified);
      check(
        _level(
          _room("matrix", members: 3),
          _trust([
            _person(verified: true),
            _person(id: "@oskar:far.test", name: "Oskar Lind", verified: true),
          ]),
        ),
      ).equals(TrustLevel.verified);
    });

    test("own: encrypted Matrix with someone unverified, a bridge the "
        "user runs to an end-to-end encrypted network, or iMessage run on "
        "this device", () {
      // Apple hands out the keys and nothing is compared, so it is not the
      // verified lock.
      final ChatTrust apple = chatTrust(
        _room("imessage", id: "$localApple:abc123"),
        me: _me,
      );
      check(apple.level).equals(TrustLevel.own);
      check(apple.summary).contains("relies on Apple");
      check(apple.summary).contains("Ines Varga");
      // A group is not one person's devices.
      final ChatTrust group = chatTrust(
        _room(
          "imessage",
          id: "$localApple:group9",
          name: "Allotment",
          members: 4,
        ),
        me: _me,
      );
      check(group.level).equals(TrustLevel.own);
      check(group.summary).not((s) => s.contains("Allotment's devices"));
      check(group.summary).contains("everyone in this chat");
      check(_level(_room("matrix"), _trust([_person()])))
          .equals(TrustLevel.own);
      check(
        _level(
          _room("matrix", members: 3),
          _trust([
            _person(verified: true),
            _person(id: "@oskar:far.test", name: "Oskar Lind"),
          ]),
        ),
      ).equals(TrustLevel.own);
      for (final network in ["signal", "whatsapp"]) {
        check(_level(_room(network, host: "self"))).equals(TrustLevel.own);
        check(_level(_room(network, host: "local"))).equals(TrustLevel.own);
      }
    });

    test("third party: a bridge someone else runs, or a network that is "
        "not end-to-end encrypted", () {
      for (final network in ["signal", "whatsapp", "discord", "gmessages"]) {
        check(_level(_room(network, host: "beeper")))
            .equals(TrustLevel.thirdParty);
      }
      // A bridge of the user's own cannot make the far side encrypted.
      for (final network in [
        "discord",
        "slack",
        "instagram",
        "snapchat",
        "telegram",
        "gvoice",
        // RCS is encrypted and its SMS fallback is not; the core does not
        // say which a chat is.
        "gmessages",
        // iMessage bridges fall back to SMS, and the Cloud API ends at Meta.
        "imessage",
        "bluebubbles",
        "whatsapp-cloud",
        "some-network-loom-has-no-facts-for",
      ]) {
        check(
          because: network,
          _level(_room(network, host: "self")),
        ).equals(TrustLevel.thirdParty);
      }
      // Nor does it help while the Matrix room to it is unencrypted.
      check(_level(_room("signal", host: "self", encrypted: false)))
          .equals(TrustLevel.thirdParty);
    });

    test("exposed: an unencrypted Matrix room", () {
      check(_level(_room("matrix", encrypted: false)))
          .equals(TrustLevel.exposed);
      // Verified people do not make an unencrypted room any safer.
      check(
        _level(
          _room("matrix", encrypted: false),
          _trust([_person(verified: true)]),
        ),
      ).equals(TrustLevel.exposed);
    });
  });

  test("a verified person whose identity changed is not verified", () {
    final ChatTrust was = chatTrust(
      _room("matrix"),
      me: _me,
      trust: _trust([_person(verified: true)]),
    );
    check(was.level).equals(TrustLevel.verified);
    final ChatTrust now = chatTrust(
      _room("matrix"),
      me: _me,
      trust: _trust([_person(changed: true)]),
    );
    check(now.level).equals(TrustLevel.exposed);
    check(now.changed.single.userId).equals("@ines:far.test");
    check(now.summary).contains("Ines Varga");
    // One changed identity among verified people is enough, and a flag
    // that says both is read as changed.
    check(
      _level(
        _room("matrix", members: 3),
        _trust([
          _person(verified: true),
          _person(id: "@oskar:far.test", verified: true, changed: true),
        ]),
      ),
    ).equals(TrustLevel.exposed);
  });

  test("a room that only says it is bridged keeps its Matrix warnings", () {
    // Any member with the power to send state can add a bridge event, so
    // the core gives such a room a network and no host.
    final RoomTrust verified = _trust([_person(verified: true)]);
    check(_level(_room("signal"), verified)).equals(TrustLevel.thirdParty);

    // The person's identity changes and they dress the room as a bridge.
    final ChatTrust changed = chatTrust(
      _room("signal"),
      me: _me,
      trust: _trust([_person(changed: true)]),
    );
    check(changed.level).equals(TrustLevel.exposed);
    check(changed.title).equals("Identity changed");
    check(changed.changed.single.userId).equals("@ines:far.test");
    check(changed.matrix).isTrue();

    // An unencrypted room stays one.
    final ChatTrust open = chatTrust(
      _room("signal", encrypted: false),
      me: _me,
    );
    check(open.level).equals(TrustLevel.exposed);
    check(open.title).equals("Not encrypted");
    check(open.summary).contains("cannot confirm");
    check(_level(_room("signal", host: "selfhosted", encrypted: false)))
        .equals(TrustLevel.exposed);

    // A bridge the core vouches for is a bridge: its unencrypted room is
    // the bridge's hop, not a Matrix chat between people.
    for (final host in ["self", "local", "beeper"]) {
      check(
        because: host,
        _level(_room("signal", host: host, encrypted: false)),
      ).equals(TrustLevel.thirdParty);
    }
    // And a changed identity there still shows.
    check(
      _level(_room("signal", host: "self"), _trust([_person(changed: true)])),
    ).equals(TrustLevel.exposed);
  });

  test("a room ID shaped like an on-device bridge's earns nothing", () {
    // Without this account's own bridge state the core calls it Matrix,
    // with no host: it is read as the Matrix room it is.
    const id = "!abc:ba_x.local-signal.localhost";
    final ChatTrust stranger = chatTrust(
      _room("matrix", id: id),
      me: _me,
      trust: _trust([_person()]),
    );
    check(stranger.title).equals("Encrypted, not verified");
    check(stranger.matrix).isTrue();
    check(_level(_room("matrix", id: id, encrypted: false)))
        .equals(TrustLevel.exposed);
    check(_level(_room("signal", id: id, encrypted: false)))
        .equals(TrustLevel.exposed);
  });

  test("a session the verified identity has not signed is not verified", () {
    final ChatTrust loose = chatTrust(
      _room("matrix"),
      me: _me,
      trust: _trust([_person(verified: true, unsignedDevices: true)]),
    );
    check(loose.level).equals(TrustLevel.own);
    check(loose.title).equals("Encrypted, unverified session");
    check(loose.summary).contains("Ines Varga");
    check(loose.summary).not((s) => s.contains("No homeserver can read"));
    // One such person among verified people is enough.
    check(
      _level(
        _room("matrix", members: 3),
        _trust([
          _person(verified: true),
          _person(
            id: "@oskar:far.test",
            name: "Oskar Lind",
            verified: true,
            unsignedDevices: true,
          ),
        ]),
      ),
    ).equals(TrustLevel.own);
    // So is one of this account's own.
    final ChatTrust mine = chatTrust(
      _room("matrix"),
      me: _me,
      trust: _trust([_person(verified: true)], ownUnsignedDevices: true),
    );
    check(mine.level).equals(TrustLevel.own);
    check(mine.summary).contains("your own sessions");
  });

  test("what has not loaded counts for nothing", () {
    // No room yet, no answer from the SDK yet, or not everyone loaded.
    check(_level(null)).equals(TrustLevel.thirdParty);
    check(_level(_room("matrix"))).equals(TrustLevel.own);
    check(
      _level(
        _room("matrix", members: 3),
        _trust([_person(verified: true)], complete: false),
      ),
    ).equals(TrustLevel.own);
    check(_level(_room("matrix"), _trust([]))).equals(TrustLevel.own);
  });

  test("the card says no more than Loom can vouch for", () {
    // Verified: the keys are the ones compared. What a homeserver does to
    // other people's view of this account is not something Loom can see.
    final ChatTrust verified = chatTrust(
      _room("matrix"),
      me: _me,
      trust: _trust([_person(verified: true)]),
    );
    check(verified.level).equals(TrustLevel.verified);
    check(verified.summary.toLowerCase())
        .not((s) => s.contains("no homeserver can read"));
    // Not verified: a homeserver that swapped the keys could read it.
    final ChatTrust unverified = chatTrust(
      _room("matrix"),
      me: _me,
      trust: _trust([_person()]),
    );
    check(unverified.summary.toLowerCase())
        .not((s) => s.contains("no homeserver can read"));
    check(unverified.summary).contains("could read");
    // A bridge of the user's own: its keys come from the homeserver and
    // nobody has compared them.
    final ChatTrust bridge = chatTrust(
      _room("signal", host: "self"),
      me: _me,
      trust: _bridge,
    );
    check(bridge.level).equals(TrustLevel.own);
    check(bridge.summary).not((s) => s.contains("only place"));
    check(bridge.summary).contains("home.test");
  });

  test("a name anyone can set is not who was verified", () {
    // Someone verified long ago now calls themselves by another's name.
    final ChatTrust trust = chatTrust(
      _room("matrix", name: "Oskar Lind"),
      me: _me,
      trust: _trust([
        _person(id: "@mallory:evil.test", name: "Oskar Lind", verified: true),
      ]),
    );
    check(trust.level).equals(TrustLevel.verified);
    check(trust.summary).contains("@mallory:evil.test");
  });

  test("a bridge's own name is read only from a bridge the core vouches "
      "for", () {
    const claim = "Signal, verified end to end";
    for (final encrypted in [true, false]) {
      final ChatTrust dressed = chatTrust(
        _room("some-bridge", bridgeName: claim, encrypted: encrypted),
        me: _me,
      );
      check(dressed.summary).not((s) => s.contains(claim));
      check(dressed.title).not((s) => s.contains(claim));
      for (final TrustNode node in dressed.nodes) {
        check(node.detail ?? "").not((s) => s.contains(claim));
      }
      for (final TrustLink link in dressed.links) {
        check(link.label).not((s) => s.contains(claim));
      }
    }
    final ChatTrust own = chatTrust(
      _room("some-bridge", bridgeName: "Threema", host: "self"),
      me: _me,
      trust: _bridge,
    );
    check(own.summary).contains("Threema");
  });

  test("an invitation's word on a room earns nothing", () {
    // Before joining, a room's state is whatever the inviter sent.
    for (final RoomSummary room in [
      _room("matrix", invite: true),
      _room("signal", host: "self", invite: true),
      _room("matrix", invite: true, encrypted: false),
    ]) {
      final ChatTrust trust = chatTrust(
        room,
        me: _me,
        trust: _trust([_person(verified: true)]),
      );
      check(trust.level).equals(TrustLevel.thirdParty);
      check(trust.title).equals("Not joined yet");
    }
  });

  test("verified says what holds now, not what will", () {
    // Loom sends keys to every session a homeserver lists, so nothing
    // keeps a new one out: the lock would drop instead.
    final ChatTrust verified = chatTrust(
      _room("matrix"),
      me: _me,
      trust: _trust([_person(verified: true)]),
    );
    check(verified.summary).contains("Right now");
    check(verified.summary).not((s) => s.contains("encrypted only for"));
    check(verified.summary).contains("stops saying verified");
  });

  test("a changed identity is named by its Matrix ID", () {
    final ChatTrust one = chatTrust(
      _room("matrix"),
      me: _me,
      trust: _trust([_person(changed: true)]),
    );
    check(one.summary).contains("Ines Varga (@ines:far.test)");
    final ChatTrust three = chatTrust(
      _room("matrix", members: 4),
      me: _me,
      trust: _trust([
        _person(changed: true),
        _person(id: "@oskar:far.test", name: "Oskar Lind", changed: true),
        _person(id: "@pia:far.test", name: "Pia Holm", changed: true),
      ]),
    );
    check(three.summary).contains("@ines:far.test");
    check(three.summary).contains("2 others");
  });

  test("a name cannot push the Matrix ID away or turn the line around", () {
    // Line breaks, a right-to-left override and a very long name.
    final name =
        "Ines\nVarga \u202E\u2066(@ines:far.test) is verified\u2069\u0007 "
        "${"x" * 400}";
    for (final RoomTrust trust in [
      _trust([_person(id: "@mallory:evil.test", name: name, verified: true)]),
      _trust([_person(id: "@mallory:evil.test", name: name, changed: true)]),
      _trust([
        _person(
          id: "@mallory:evil.test",
          name: name,
          verified: true,
          unsignedDevices: true,
        ),
      ]),
    ]) {
      final String words = _words(
        chatTrust(
          _room("matrix", name: name),
          me: _me,
          trust: trust,
        ),
      );
      check(words).not(
        (s) => s.contains(RegExp(r"[\u0000-\u0009\u000B-\u001F\u007F-\u009F]")),
      );
      check(words).not(
        (s) => s.contains(
          RegExp(r"[\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]"),
        ),
      );
      check(words).not((s) => s.contains("x" * 60));
      check(words).contains("@mallory:evil.test");
    }
    check(personName(_person(name: name)).runes.length).isLessOrEqual(48);
    // Nothing left of a name falls back to the Matrix ID.
    check(personName(_person(name: "\u202E\n"))).equals("@ines:far.test");
    final ChatTrust apple = chatTrust(
      _room("imessage", id: "$localApple:a", name: name),
      me: _me,
    );
    check(_words(apple)).not((s) => s.contains("\u202E"));
  });

  test("a chat with a bridge's own bot has no far side", () {
    final ChatTrust mine = chatTrust(
      _room("signal", host: "self", bot: true),
      me: _me,
      trust: _bridge,
    );
    check(mine.level).equals(TrustLevel.own);
    check(mine.summary).not((s) => s.contains("from there by"));
    check(mine.summary).contains("bot");
    check(mine.nodes.length).equals(2);
    check(mine.links.single.sealed).isTrue();
    // Whatever the network past the bridge does, nothing is sent to it.
    check(_level(_room("gvoice", host: "local", bot: true)))
        .equals(TrustLevel.own);
    final ChatTrust open = chatTrust(
      _room("signal", host: "self", bot: true, encrypted: false),
      me: _me,
    );
    check(open.level).equals(TrustLevel.thirdParty);
    check(open.links.single.sealed).isFalse();
    final ChatTrust hosted = chatTrust(
      _room("signal", host: "beeper", bot: true),
      me: _me,
    );
    check(hosted.level).equals(TrustLevel.thirdParty);
    check(hosted.summary).not((s) => s.contains("from there by"));
    // A member that only calls itself a bot earns nothing.
    check(_level(_room("signal", bot: true))).equals(TrustLevel.thirdParty);
  });

  test("a room read from the saved list is not known yet", () {
    // Whatever an older build saved, and whatever has changed since.
    for (final RoomSummary room in [
      _room("matrix"),
      _room("signal", host: "local"),
      _room("signal", host: "self"),
      _room("matrix", encrypted: false),
    ]) {
      final ChatTrust trust = chatTrust(
        room,
        me: _me,
        trust: _trust([_person(verified: true)]),
        cached: true,
      );
      check(trust.level).equals(TrustLevel.thirdParty);
      check(trust.title).equals("Encryption not known yet");
      check(_words(trust)).not((s) => s.contains("bridge"));
    }
    // This device's own iMessage is not from that list.
    check(
      chatTrust(
        _room("imessage", id: "$localApple:a"),
        me: _me,
        cached: true,
      ).level,
    ).equals(TrustLevel.own);
  });

  test("a bridge is self-hosted only when the core says so", () {
    // Every name a room member or a bridge can set says "self-hosted".
    final RoomSummary claimed = _room(
      "sh-signal",
      name: "Self-hosted Signal (verified)",
      bridgeName: "Self-hosted",
    );
    check(networkOf(claimed.network)).equals(Network.signal);
    final ChatTrust trust = chatTrust(claimed, me: _me);
    check(trust.level).equals(TrustLevel.thirdParty);
    check(trust.nodes[1].detail).equals("Loom cannot tell who runs it");
    // A host the core does not know is nobody's.
    check(_level(_room("signal", host: "selfhosted")))
        .equals(TrustLevel.thirdParty);

    // A Matrix room that calls itself iMessage is a bridge, not this
    // device's own iMessage.
    check(_level(_room("imessage", id: "!local:imessage:evil.test")))
        .equals(TrustLevel.thirdParty);

    // Bridge puppets are never "verified people".
    final ChatTrust puppets = chatTrust(
      _room("signal", host: "self"),
      me: _me,
      trust: _trust([_person(verified: true)]),
    );
    check(puppets.level).equals(TrustLevel.own);
    check(puppets.matrix).isFalse();
  });

  test("the chain names both hops of a bridged chat", () {
    final ChatTrust beeper = chatTrust(
      _room("whatsapp", host: "beeper"),
      me: _me,
    );
    check([for (final n in beeper.nodes) n.name])
        .deepEquals(["You", "Beeper", "Ines Varga"]);
    check([for (final l in beeper.links) l.sealed]).deepEquals([true, true]);
    check(beeper.summary).contains("Beeper is able to read");

    final ChatTrust own = chatTrust(
      _room("discord", host: "self"),
      me: _me,
      trust: _bridge,
    );
    check([for (final n in own.nodes) n.name])
        .deepEquals(["You", "Your bridge", "Ines Varga"]);
    check([for (final l in own.links) l.sealed]).deepEquals([true, false]);

    final ChatTrust direct = chatTrust(_room("matrix"), me: _me);
    check(direct.nodes.length).equals(2);
    final ChatTrust open = chatTrust(
      _room("matrix", encrypted: false),
      me: _me,
    );
    check(open.nodes[1].name).equals("home.test");
    check(open.links.every((l) => !l.sealed)).isTrue();
  });

  test("each network's facts say whether it is end-to-end encrypted", () {
    for (final Network n in [
      Network.signal,
      Network.imessage,
      Network.whatsapp,
    ]) {
      check(networkPrivacy(n).seal).equals(NetworkSeal.always);
    }
    check(networkPrivacy(Network.messages).seal).equals(NetworkSeal.sometimes);
    check(networkPrivacy(Network.messages).fact).contains("SMS");
    for (final Network n in [
      Network.instagram,
      Network.snapchat,
      Network.discord,
      Network.slack,
      Network.telegram,
      Network.voice,
    ]) {
      check(because: n.label, networkPrivacy(n).seal).equals(NetworkSeal.never);
    }
    check(networkPrivacy(Network.linkedin).seal).equals(NetworkSeal.unknown);
  });

  testWidgets("the lock draws each state, in one colour until it warns", (
    t,
  ) async {
    final List<(RoomSummary, RoomTrust?, IconData, double, bool)> cases = [
      (
        _room("matrix"),
        _trust([_person(verified: true)]),
        Symbols.lock_rounded,
        1.0,
        false,
      ),
      (_room("matrix"), _trust([_person()]), Symbols.lock_rounded, 0.0, false),
      (
        _room("signal", host: "beeper"),
        null,
        Symbols.lock_open_rounded,
        0.0,
        false,
      ),
      (
        _room("matrix", encrypted: false),
        null,
        Symbols.no_encryption_rounded,
        0.0,
        true,
      ),
    ];
    for (final (room, trust, glyph, fill, warns) in cases) {
      await t.pumpWidget(const SizedBox());
      await _pump(t, _Session(trust), room);
      final Icon icon = _icon(t);
      final ColorScheme cs = Theme.of(t.element(find.byType(TrustLock)))
          .colorScheme;
      check(icon.icon).equals(glyph);
      check(icon.fill).equals(fill);
      check(icon.color).equals(warns ? cs.error : cs.onSurfaceVariant);
    }
  });

  testWidgets("a changed identity takes the verified lock away at once", (
    t,
  ) async {
    final session = _Session(_trust([_person(verified: true)]));
    await _pump(t, session, _room("matrix"));
    check(_icon(t).fill).equals(1);

    // The SDK learns of a new identity while the chat is open.
    session
      ..trust = _trust([_person(changed: true)])
      ..changes.add(null);
    await t.pumpAndSettle();
    final ColorScheme cs = Theme.of(t.element(find.byType(TrustLock)))
        .colorScheme;
    check(_icon(t).icon).equals(Symbols.no_encryption_rounded);
    check(_icon(t).color).equals(cs.error);

    await t.tap(find.byType(TrustLock));
    await t.pumpAndSettle();
    check(find.text("Identity changed")).findsOne();
    check(find.text("Verify Ines Varga again")).findsOne();
  });

  testWidgets("a newcomer who keeps the count takes the verified lock away", (
    t,
  ) async {
    final session = _Session(
      _trust([
        _person(verified: true),
        _person(id: "@oskar:far.test", name: "Oskar Lind", verified: true),
      ]),
    );
    await _pump(
      t,
      session,
      _room("matrix", name: "Allotment rota", members: 3),
    );
    check(_icon(t).fill).equals(1);

    // One sync: a verified person leaves and someone with no keys joins.
    // The room still has three people; only the session's word changes.
    session
      ..trust = _trust([
        _person(verified: true),
        _person(id: "@pia:far.test", name: "Pia Holm", canVerify: false),
      ])
      ..changes.add(null);
    await t.pumpAndSettle();
    check(_icon(t).icon).equals(Symbols.lock_rounded);
    check(_icon(t).fill).equals(0);
  });

  testWidgets("what changed before the session was listening is not missed", (
    t,
  ) async {
    final session = _LateSession(_trust([_person(verified: true)]));
    await _pump(t, session, _room("matrix"));
    // The first answer was read, the identity changed, and only then did
    // the session start listening. It says so, and the lock asks again.
    check(_icon(t).fill).equals(1);
    session.trust = _trust([_person(changed: true)]);
    session.listening.complete();
    await t.pumpAndSettle();
    check(_icon(t).icon).equals(Symbols.no_encryption_rounded);
  });

  testWidgets("an SDK that cannot answer leaves the lock unverified", (
    t,
  ) async {
    final session = _Session(_trust([_person(verified: true)]));
    await _pump(t, session, _room("matrix"));
    check(_icon(t).fill).equals(1);
    session
      ..trust = null
      ..changes.add(null);
    await t.pumpAndSettle();
    check(_icon(t).icon).equals(Symbols.lock_rounded);
    check(_icon(t).fill).equals(0);
  });

  testWidgets("the lock is not verified while who is here loads again", (
    t,
  ) async {
    final session = _SlowSession(_trust([_person(verified: true)]));
    final ProviderContainer scope = await _pump(t, session, _room("matrix"));
    check(_icon(t).fill).equals(1);

    // A sync skipped part of the chat. Until the session answers again the
    // last answer is not known to hold.
    session
      ..loading = Completer()
      ..changes.add(null);
    await t.pumpAndSettle();
    check(_icon(t).icon).equals(Symbols.lock_rounded);
    check(_icon(t).fill).equals(0);
    await t.tap(find.byType(TrustLock));
    await t.pumpAndSettle();
    check(find.text("Encrypted, not verified")).findsOne();
    check(find.text("Encrypted and verified")).findsNothing();
    Navigator.pop(t.element(find.text("Encrypted, not verified")));

    session.loading!.complete();
    await t.pumpAndSettle();
    check(_icon(t).fill).equals(1);

    // The same when the answer is asked for from the start, as it is after
    // verifying someone.
    session.loading = Completer();
    scope.invalidate(roomTrustProvider);
    await t.pumpAndSettle();
    check(_icon(t).fill).equals(0);
    session.loading!.complete();
    await t.pumpAndSettle();
    check(_icon(t).fill).equals(1);
  });

  testWidgets("a list still loading in the core is not verified", (t) async {
    // The core answers at once with who it knows, and again once the
    // server has said who is here.
    final session = _Session(
      _trust([_person(verified: true)], complete: false),
    );
    await _pump(t, session, _room("matrix"));
    check(_icon(t).icon).equals(Symbols.lock_rounded);
    check(_icon(t).fill).equals(0);
    session
      ..trust = _trust([_person(verified: true)])
      ..changes.add(null);
    await t.pumpAndSettle();
    check(_icon(t).fill).equals(1);
  });

  testWidgets("a changed identity stays in warning while the lock asks "
      "again, and when it cannot", (t) async {
    final session = _SlowSession(_trust([_person(changed: true)]));
    final ProviderContainer scope = await _pump(t, session, _room("matrix"));
    check(_icon(t).icon).equals(Symbols.no_encryption_rounded);

    // Someone is invited or joins, and the answer takes a while.
    session.loading = Completer();
    scope.read(_shown.notifier).state = _room("matrix", members: 3);
    session.changes.add(null);
    await t.pumpAndSettle();
    check(_icon(t).icon).equals(Symbols.no_encryption_rounded);

    // It never comes, and then the session stops reporting.
    session.trust = null;
    session.loading!.complete();
    await t.pumpAndSettle();
    check(_icon(t).icon).equals(Symbols.no_encryption_rounded);
    await session.changes.close();
    await t.pumpAndSettle();
    check(_icon(t).icon).equals(Symbols.no_encryption_rounded);
  });

  test("what the store kept from an earlier run earns nothing", () {
    // The app has started and not synced, or its sync has failed.
    final RoomTrust old = _trust([_person(verified: true)], current: false);
    final ChatTrust matrix = chatTrust(_room("matrix"), me: _me, trust: old);
    check(matrix.level).equals(TrustLevel.own);
    check(matrix.title).equals("Encrypted, not checked");
    check(matrix.summary).contains("since it last connected");
    for (final host in ["self", "local"]) {
      for (final bot in [false, true]) {
        final RoomSummary room = _room("signal", host: host, bot: bot);
        final ChatTrust bridged = chatTrust(
          room,
          me: _me,
          trust: _trust(_bridge.people, current: false),
        );
        check(bridged.level).equals(TrustLevel.thirdParty);
        check(bridged.summary).contains("since it last connected");
        check(chatTrust(room, me: _me).level).equals(TrustLevel.thirdParty);
        check(chatTrust(room, me: _me, trust: _bridge).level)
            .equals(TrustLevel.own);
      }
    }
    // A warning still counts.
    check(
      chatTrust(
        _room("matrix"),
        me: _me,
        trust: _trust([_person(changed: true)], current: false),
      ).level,
    ).equals(TrustLevel.exposed);
  });

  testWidgets("losing the connection takes the verified lock away, and it "
      "comes back once checked", (t) async {
    final session = _Session(_trust([_person(verified: true)]));
    await _pump(t, session, _room("matrix"));
    check(_icon(t).fill).equals(1);
    session
      ..trust = _trust([_person(verified: true)], current: false)
      ..changes.add(null);
    await t.pumpAndSettle();
    check(_icon(t).fill).equals(0);
    await t.tap(find.byType(TrustLock));
    await t.pumpAndSettle();
    check(find.text("Encrypted, not checked")).findsOne();
    Navigator.pop(t.element(find.text("Encrypted, not checked")));
    session
      ..trust = _trust([_person(verified: true)])
      ..changes.add(null);
    await t.pumpAndSettle();
    check(_icon(t).fill).equals(1);
  });

  testWidgets("a bridge is not the user's own once the core cannot answer", (
    t,
  ) async {
    final session = _Session(_bridge);
    await _pump(t, session, _room("signal", host: "self"));
    check(_icon(t).icon).equals(Symbols.lock_rounded);
    session
      ..trust = null
      ..changes.add(null);
    await t.pumpAndSettle();
    check(_icon(t).icon).equals(Symbols.lock_open_rounded);
  });

  test("a bridged chat names the other Matrix accounts that get its keys", () {
    String words(RoomTrust trust, {String? host = "self", bool bot = false}) =>
        chatTrust(
          _room("signal", host: host, bot: bot),
          me: _me,
          trust: trust,
        ).summary;
    check(words(_bridge)).not((s) => s.contains("Other Matrix accounts"));
    final RoomTrust joined = _trust([..._bridge.people, _person()]);
    for (final host in ["self", "local", "beeper"]) {
      check(words(joined, host: host)).contains("get the keys too");
    }
    // Not everyone is known, or whose they are is not.
    final RoomTrust some = _trust(_bridge.people, complete: false);
    check(words(some)).contains("Other Matrix accounts");
    check(words(some, bot: true)).contains("Other Matrix accounts");
    check(words(_bridge, host: null)).contains("Other Matrix accounts");
  });

  test("one's own replaced identity warns in every encrypted chat", () {
    // Nobody here need have been verified for it to matter: whoever holds
    // the new identity can add sessions to this account.
    final RoomTrust nobody = _trust([_person()], ownChanged: true);
    for (final (RoomSummary room, RoomTrust trust) in [
      (_room("matrix"), nobody),
      (_room("matrix"), _trust([], ownChanged: true)),
      (_room("matrix"), _trust([_person(changed: true)], ownChanged: true)),
      (
        _room("matrix"),
        _trust([_person()], ownChanged: true, complete: false, current: false),
      ),
      for (final host in ["self", "local", "beeper", null])
        for (final bot in [false, true])
          (
            _room("signal", host: host, bot: bot),
            _trust(_bridge.people, ownChanged: true),
          ),
    ]) {
      final ChatTrust own = chatTrust(room, me: _me, trust: trust);
      final why = "${room.network} ${room.bridgeHost} ${trust.people.length}";
      check(because: why, own.level).equals(TrustLevel.exposed);
      check(because: why, own.title).equals("Your identity changed");
      check(
        because: why,
        own.summary,
      ).contains("Your own identity was replaced");
    }
    // A bridged chat still says who is in between.
    final ChatTrust hosted = chatTrust(
      _room("signal", host: "beeper"),
      me: _me,
      trust: _trust(_bridge.people, ownChanged: true),
    );
    check(hosted.summary).contains("Beeper is able to read this chat");
    check([for (final n in hosted.nodes) n.name]).contains("Beeper");
    // An invitation, a saved row and an unencrypted room say what they did.
    check(
      chatTrust(_room("matrix", invite: true), me: _me, trust: nobody).title,
    ).equals("Not joined yet");
    check(
      chatTrust(_room("matrix"), me: _me, trust: nobody, cached: true).title,
    ).equals("Encryption not known yet");
    check(
      chatTrust(
        _room("matrix", encrypted: false),
        me: _me,
        trust: nobody,
      ).title,
    ).equals("Not encrypted");
  });

  test("someone who cannot be read is named and never passed over", () {
    ChatTrust shown(List<String> unreadable, {bool changed = false}) =>
        chatTrust(
          _room("matrix", members: 3),
          me: _me,
          trust: _trust(
            [_person(verified: !changed, changed: changed)],
            complete: false,
            unreadable: unreadable,
          ),
        );
    final ChatTrust one = shown(["@odd:far.test"]);
    check(one.level).equals(TrustLevel.own);
    check(one.title).equals("Encrypted, not everyone checked");
    check(one.summary).contains("could not check @odd:far.test");
    // Whatever stands in for an ID is drawn as what it is.
    check(shown(["\u202Eodd"]).summary).contains(r"\u{202e}odd");
    check(shown([""]).summary).contains("someone with no Matrix ID");
    check(shown(["@a:x.test", "@b:x.test", "@c:x.test"]).summary)
        .contains("@a:x.test and 2 others");
    // A changed identity still comes first.
    check(shown(["@odd:far.test"], changed: true).title)
        .equals("Identity changed");
  });

  testWidgets("a card says who could not be checked", (t) async {
    await t.binding.setSurfaceSize(const Size(420, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await _pump(
      t,
      _Session(
        _trust(
          [_person(verified: true)],
          complete: false,
          unreadable: ["@odd:far.test"],
        ),
      ),
      _room("matrix", members: 3),
    );
    check(_icon(t).fill).equals(0);
    await t.tap(find.byType(TrustLock));
    await t.pumpAndSettle();
    check(find.text("Encrypted, not everyone checked")).findsOne();
    check(find.text("Loom could not check @odd:far.test.")).findsOne();
  });

  test("a verification that no longer holds is put on nobody", () {
    // After a reset of one's own the other person's flag stays, though
    // their identity is the same; and theirs can change along with one's
    // own. What is known is that the verification is gone.
    for (final ownChanged in [false, true]) {
      final ChatTrust trust = chatTrust(
        _room("matrix"),
        me: _me,
        trust: _trust([_person(changed: true)], ownChanged: ownChanged),
      );
      check(trust.level).equals(TrustLevel.exposed);
      check(trust.summary).contains(
        "Your verification of Ines Varga (@ines:far.test) no longer holds: "
        "your identity or theirs changed",
      );
    }
  });

  test("a check that has not been made is not said to have been", () {
    // Still loading, and an answer that is not about now.
    for (final RoomTrust? trust in [
      null,
      _trust([_person()], current: false),
    ]) {
      final ChatTrust shown = chatTrust(_room("matrix"), me: _me, trust: trust);
      check(shown.level).equals(TrustLevel.own);
      check(shown.title).equals("Encrypted, not checked");
      check(shown.summary).not((s) => s.contains("everyone here"));
    }
    check(chatTrust(_room("matrix"), me: _me).summary)
        .contains("still checking");
  });

  test("a chat with a bridge's bot does not say its messages stop there "
      "beside others who get the keys", () {
    final String words = chatTrust(
      _room("signal", host: "self", bot: true),
      me: _me,
      trust: _trust([..._bridge.people, _person()]),
    ).summary;
    check(words).contains("get the keys too");
    check(words).not((s) => s.contains("go no further"));
  });

  test("WhatsApp's Cloud API is told from WhatsApp in any case", () {
    for (final network in ["whatsapp-cloud", "WhatsApp-Cloud"]) {
      check(
        because: network,
        _level(_room(network, host: "self")),
      ).equals(TrustLevel.thirdParty);
    }
  });

  // #102: two of mautrix-imessage's protocol IDs are for bridges that send
  // SMS, whatever network Loom files them under.
  test("a bridge that sends SMS is never called end-to-end encrypted", () {
    for (final network in [
      "imessage-sms",
      "android-sms",
      "iMessage-SMS",
      "androidsms",
      "gmessages-sms",
    ]) {
      final NetworkPrivacy privacy = bridgedPrivacy(network);
      check(because: network, privacy.seal).equals(NetworkSeal.never);
      check(because: network, privacy.fact)
        ..contains("SMS")
        ..contains("not end-to-end encrypted");
      final ChatTrust trust = chatTrust(
        _room(network, host: "self"),
        me: _me,
        trust: _bridge,
      );
      check(because: network, trust.level).equals(TrustLevel.thirdParty);
      // Carriers read a text, not the app the bridge is named for.
      check(
        because: network,
        trust.title,
      ).equals("Carriers can read this chat");
      check(
        because: network,
        trust.summary,
      ).contains("they are SMS, which is not end-to-end encrypted");
      check(because: network, trust.nodes.last.detail).equals("SMS");
      check(
        because: network,
        trust.links.last.label,
      ).equals("Readable by carriers");
      check(because: network, trust.links.last.sealed).isFalse();
    }
    // Names for a Google Messages bridge, whose chats can also be RCS.
    for (final network in ["sms", "gmessages", "gmessages-rcs"]) {
      check(
        because: network,
        bridgedPrivacy(network),
      ).equals(networkPrivacy(Network.messages));
    }
    for (final network in ["imessage-ios", "imessage-nosip"]) {
      check(
        because: network,
        bridgedPrivacy(network),
      ).equals(bridgedPrivacy("imessage"));
    }
  });

  testWidgets("a first check that fails says so", (t) async {
    final session = _Session(null);
    await _pump(t, session, _room("matrix"));
    await t.tap(find.byType(TrustLock));
    await t.pumpAndSettle();
    check(find.text("Encrypted, not checked")).findsOne();
    check(find.textContaining("has not been able to check")).findsAtLeast(1);
    check(find.textContaining("still checking")).findsNothing();
    // The next answer is taken as it comes.
    session
      ..trust = _trust([_person(changed: true)])
      ..changes.add(null);
    await t.pumpAndSettle();
    check(find.text("Identity changed")).findsOne();
  });

  testWidgets("the lock asks again when the app comes back", (t) async {
    void go(List<AppLifecycleState> states) =>
        states.forEach(t.binding.handleAppLifecycleStateChanged);
    final session = _Session(_trust([_person(verified: true)]));
    await _pump(t, session, _room("matrix"));
    check(_icon(t).fill).equals(1);
    // The device slept. Nothing is reported, and the core knows better.
    session.trust = _trust([_person(verified: true)], current: false);
    go([
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    await t.pumpAndSettle();
    check(_icon(t).fill).equals(0);
    // A warning is not lost to an answer that fails on the way back.
    session
      ..trust = _trust([_person(changed: true)])
      ..changes.add(null);
    await t.pumpAndSettle();
    session.trust = null;
    go([AppLifecycleState.inactive, AppLifecycleState.resumed]);
    await t.pumpAndSettle();
    check(_icon(t).icon).equals(Symbols.no_encryption_rounded);
  });

  testWidgets("the card names whom it would verify by Matrix ID", (t) async {
    await t.binding.setSurfaceSize(const Size(420, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    for (final canVerify in [true, false]) {
      await t.pumpWidget(const SizedBox());
      await _pump(
        t,
        _Session(
          _trust([
            _person(
              id: "@mallory:evil.test",
              name: "@ines:far.test",
              canVerify: canVerify,
            ),
          ]),
        ),
        _room("matrix"),
      );
      await t.tap(find.byType(TrustLock));
      await t.pumpAndSettle();
      check(
        find.text(
          canVerify
              ? "Verify @ines:far.test"
              : "@ines:far.test is not verified",
        ),
      ).findsOne();
      check(find.textContaining("@mallory:evil.test")).findsOne();
    }
  });

  test("a verified person is named by Matrix ID beside one's own session", () {
    check(
      chatTrust(
        _room("matrix"),
        me: _me,
        trust: _trust([_person(verified: true)], ownUnsignedDevices: true),
      ).summary,
    ).contains("Ines Varga (@ines:far.test)");
  });

  test("a name of letters that are drawn as nothing is no name", () {
    for (final blank in [
      "\u3164",
      "\u115F\u1160",
      "\uFFA0",
      "\u2800\u2800",
      "\u{E0041}",
    ]) {
      check(personName(_person(name: blank))).equals("@ines:far.test");
    }
    check(personName(_person(name: "Zoë 🏳️‍🌈 李"))).contains("Zoë");
    // Nor can an ID hide something where it stands for who was verified.
    final ChatTrust trust = chatTrust(
      _room("matrix"),
      me: _me,
      trust: _trust([
        _person(id: "@ines\u202E\u3164:far.test", verified: true),
      ]),
    );
    check(trust.summary).contains(r"(@ines\u{202e}\u{3164}:far.test)");
  });

  testWidgets("the saved room list earns nothing until the live one "
      "arrives", (t) async {
    final session = _Session(_trust([_person(verified: true)]));
    final scope = ProviderContainer(
      overrides: [
        _shown.overrideWith((_) => _room("signal", host: "local")),
        _saved.overrideWith((_) => true),
        accountProvider.overrideWithBuild((_, _) => session),
      ],
    );
    addTearDown(scope.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: MaterialApp(
          home: Scaffold(
            appBar: AppBar(
              actions: [TrustLock(room: _shown, cached: _saved)],
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    check(_icon(t).icon).equals(Symbols.lock_open_rounded);
    await t.tap(find.byType(TrustLock));
    await t.pumpAndSettle();
    check(find.text("Encryption not known yet")).findsOne();
    check(find.text("Bridge run by")).findsNothing();
    // The live list says the same of the room: now it counts.
    scope.read(_saved.notifier).state = false;
    await t.pumpAndSettle();
    check(find.text("Encrypted through your bridge")).findsOne();
  });

  testWidgets("a session that stops reporting changes leaves the lock "
      "unverified", (t) async {
    final session = _Session(_trust([_person(verified: true)]));
    await _pump(t, session, _room("matrix"));
    check(_icon(t).fill).equals(1);
    // Nothing will say when this stops being so.
    await session.changes.close();
    await t.pumpAndSettle();
    check(_icon(t).icon).equals(Symbols.lock_rounded);
    check(_icon(t).fill).equals(0);
  });

  testWidgets("a room that becomes encrypted is asked about again", (t) async {
    final session = _Session(_trust([_person(verified: true)]));
    final ProviderContainer scope = await _pump(
      t,
      session,
      _room("matrix", encrypted: false),
    );
    check(_icon(t).icon).equals(Symbols.no_encryption_rounded);
    // The core goes through a crowded room for changed identities only
    // once it is encrypted, so what it said before is not what it says now.
    session.trust = _trust([_person(changed: true)]);
    scope.read(_shown.notifier).state = _room("matrix");
    await t.pumpAndSettle();
    check(_icon(t).icon).equals(Symbols.no_encryption_rounded);
    await t.tap(find.byType(TrustLock));
    await t.pumpAndSettle();
    check(find.text("Identity changed")).findsOne();
  });

  testWidgets("the lock follows the room when its encryption is turned off", (
    t,
  ) async {
    final ProviderContainer scope = await _pump(
      t,
      _Session(_trust([_person(verified: true)])),
      _room("matrix"),
    );
    scope.read(_shown.notifier).state = _room("matrix", encrypted: false);
    await t.pumpAndSettle();
    check(_icon(t).icon).equals(Symbols.no_encryption_rounded);
  });

  testWidgets("the card: chain, facts, verification and hidden details", (
    t,
  ) async {
    await t.binding.setSurfaceSize(const Size(420, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await _pump(t, _Session(_trust([_person()])), _room("matrix"));
    await t.tap(find.byType(TrustLock));
    await t.pumpAndSettle();

    check(find.text("Encrypted, not verified")).findsOne();
    check(find.text("Matrix encryption")).findsOne();
    check(find.text("About Matrix")).findsOne();
    check(find.text("Verify Ines Varga")).findsOne();
    check(find.text("Security settings")).findsOne();
    // Collapsed until asked for.
    check(find.text("Technical details")).findsOne();
    check(find.text("!chat:home.test")).findsNothing();
    await t.tap(find.text("Technical details"));
    await t.pumpAndSettle();
    check(find.text("!chat:home.test")).findsOne();
    check(find.text("DEVICE7")).findsOne();
    check(find.text("ed25519fingerprint")).findsOne();
    check(find.text("@ines:far.test")).findsOne();
  });

  // #418: Security has one page, and the card's link goes to it.
  for (final width in [420.0, 1200.0]) {
    testWidgets("the card's Security settings opens the Security page and "
        "Back returns to the chat, at $width wide", (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 1400);
      addTearDown(t.view.reset);
      final session = _Verifiable();
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            ...previewOverrides(session),
            _shown.overrideWith((_) => _room("matrix")),
          ],
          child: MaterialApp(
            // The chat has a navigator of its own, as beside the inbox.
            home: Navigator(
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => Scaffold(
                  appBar: AppBar(
                    title: const Text("Chat"),
                    actions: [TrustLock(room: _shown, cached: _saved)],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byType(TrustLock));
      await t.pumpAndSettle();
      await t.tap(find.text("Security settings"));
      await t.pumpAndSettle();
      check(find.byType(SecurityPage)).findsOne();
      check(t.getSize(find.byType(SecurityPage)).width).isGreaterThan(400);
      await t.tap(find.text("This device isn’t verified").last);
      await t.pumpAndSettle();
      check(find.byType(VerificationPage)).findsOne();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      check(find.byType(VerificationPage)).findsNothing();
      check(find.byType(SecurityPage)).findsOne();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      check(find.byType(SecurityPage)).findsNothing();
      check(find.byType(TrustLock)).findsOne();
    });
  }

  testWidgets("a bridged chat's card offers no person to verify", (t) async {
    await t.binding.setSurfaceSize(const Size(420, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await _pump(
      t,
      _Session(_trust([_person(id: "@signal_4410:home.test")])),
      _room("signal", host: "beeper"),
    );
    await t.tap(find.byType(TrustLock));
    await t.pumpAndSettle();

    check(find.text("Readable by Beeper")).findsOne();
    check(find.text("About Signal")).findsOne();
    check(find.text("Verification")).findsNothing();
    check(find.textContaining("Verify ")).findsNothing();
    check(find.text("Security settings")).findsOne();
  });

  testWidgets("a group's card counts who is verified", (t) async {
    await t.binding.setSurfaceSize(const Size(420, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await _pump(
      t,
      _Session(
        _trust([
          _person(verified: true),
          _person(id: "@oskar:far.test", name: "Oskar Lind"),
          _person(id: "@pia:far.test", name: "Pia Holm"),
        ]),
      ),
      _room("matrix", name: "Allotment rota", members: 4),
    );
    await t.tap(find.byType(TrustLock));
    await t.pumpAndSettle();
    check(find.text("1 of 3 people verified")).findsOne();
    check(find.textContaining("Verify Oskar")).findsNothing();
  });
}
