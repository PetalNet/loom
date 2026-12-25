// What a chat's lock says (#414): who can read the chat, worked out only
// from what the core vouches for. The room's encryption state is the SDK's,
// a person is verified when the SDK's identity says so, and who runs a
// bridge is the core's `bridgeHost`, which a room member cannot set. A name,
// a topic or a bridge's own label never counts. That a room is bridged at
// all is something any member with the power to send state can claim, so
// without a `bridgeHost` the claim takes no Matrix warning away: such a room
// still warns when it is unencrypted or when a verified identity changed.
// Before a room is joined all of its state is the inviter's word, so an
// invitation earns nothing. A room read from the list saved on the device
// is what an earlier run, maybe an older build, believed: it is not known
// yet. Nor is what the core's own store kept from an earlier run: until this
// run has synced, once a sync is refused, and at the latest 90 seconds after
// the last sync that ended well was asked for, the core says its answer is
// not `current`, and nothing but a warning is read from it. Anything unknown
// or still loading gives the weaker answer, and says it was not checked.
//
// This account's own identity being replaced is a warning in every encrypted
// chat, whoever is in it: whoever holds the new one can add sessions here.
// A verification that no longer holds is put on nobody, since a change on
// either side ends it.
//
// The words claim what was checked and no more. Verifying someone compares
// identity keys, so a verified chat names the Matrix ID that was compared,
// not only a display name its owner can change, and a name is cleaned and
// cut short before it goes into a sentence. Loom sends a room's keys to
// every session a homeserver lists, so "verified" describes the sessions
// there are now and says that a new one would lower the lock; it promises
// nothing about the future. On-device iMessage takes its keys from Apple
// with nothing compared, so it is not the verified lock. Nothing here says a
// homeserver "cannot" read a chat: with unverified people it could swap
// their keys, and Loom has no view of the keys other people's apps use for
// this account.
import "../../../shared/shown_id.dart";
import "../../../shared/untrusted_text.dart";
import "../../openbubbles/application/contacts.dart" show isLocalRoom;
import "../../openbubbles/application/unified_rooms.dart" show isArchive;
import "../../session/domain/session.dart";

/// The four states of the lock, strongest first.
enum TrustLevel {
  /// End to end with the keys checked: an encrypted Matrix chat whose
  /// people are all verified and have only sessions their identity signed.
  verified,

  /// Encrypted, and readable only inside what the user runs or has not
  /// checked: an encrypted Matrix chat with unverified people, a bridge
  /// the user hosts to a network that is itself end-to-end encrypted, a
  /// chat with that bridge's own bot, or iMessage run on this device, whose
  /// keys Apple hands out.
  own,

  /// Someone else can read it: a bridge another company hosts, a bridge
  /// whose host is unknown, or a network that is not end-to-end encrypted.
  thirdParty,

  /// An unencrypted Matrix room (one that only says it is bridged is still
  /// one), or a verified person whose identity has changed. The only state
  /// drawn in a warning tint.
  exposed,
}

/// Whether a network encrypts end to end between its own users.
enum NetworkSeal { always, sometimes, never, unknown }

/// The plain facts about one network, for the card.
typedef NetworkPrivacy = ({NetworkSeal seal, String fact});

/// One party in the chain from this device to the other person.
typedef TrustNode = ({String name, String? detail});

/// The hop between two parties. `sealed` means the party before and the
/// party after are the only ones holding the keys for it.
typedef TrustLink = ({bool sealed, String label});

/// What the lock and its card show for one chat.
class ChatTrust {
  const new({
    required this.level,
    required this.title,
    required this.summary,
    required this.nodes,
    required this.links,
    required this.privacy,
    this.matrix = false,
    this.changed = const [],
    this.people = const [],
    this.complete = false,
  });
  final TrustLevel level;
  final String title;
  final String summary;

  /// The parties, from this device to the other end. One more than [links].
  final List<TrustNode> nodes;
  final List<TrustLink> links;

  /// Null for imported history, which is on no network any more.
  final NetworkPrivacy? privacy;

  /// A Matrix chat with no bridge, where people can be verified. Bridge
  /// puppets have no identity of their own to verify. Also set for any
  /// chat with a person whose verification no longer holds.
  final bool matrix;

  /// The people whose verification no longer holds: their identity or this
  /// account's changed after it.
  final List<PersonTrust> changed;

  /// Everyone else in a native Matrix chat, as far as the SDK knows.
  final List<PersonTrust> people;

  /// [people] is everyone in the chat.
  final bool complete;

  int get verifiedCount => people.where((p) => p.verified).length;

  /// The one other person of a direct chat, when that is certain.
  PersonTrust? get only =>
      complete && people.length == 1 ? people.single : null;
}

String _server(String userId) {
  final int at = userId.indexOf(":");
  return at < 0 ? "your homeserver" : userId.substring(at + 1);
}

/// The most of a name a sentence carries.
const _nameLength = 40;

String personName(PersonTrust p) =>
    switch (plainName(p.name ?? "", max: _nameLength)) {
      final String name when name.isNotEmpty => name,
      _ => shownId(p.userId),
    };

/// A person as what was verified: their Matrix ID, beside the name they
/// chose when they have one.
String _whoWasVerified(PersonTrust p) {
  final String name = personName(p);
  final String id = shownId(p.userId);
  return name == id ? name : "$name ($id)";
}

/// [people] by name and Matrix ID. Past two, the rest are counted: the
/// card's technical details list them.
String _names(List<PersonTrust> people) {
  final List<String> names = [for (final p in people) _whoWasVerified(p)];
  return switch (names) {
    [final one] => one,
    [final a, final b] => "$a and $b",
    _ => "${names.first} and ${names.length - 1} others",
  };
}

/// The people in [ids], whose member events cannot be read, by the ID the
/// event gives. Past two, the rest are counted.
String unreadableNames(List<String> ids) {
  final List<String> names = [
    for (final id in ids)
      switch (shownId(id)) {
        "" => "someone with no Matrix ID",
        final String shown => shown,
      },
  ];
  return switch (names) {
    [final one] => one,
    [final a, final b] => "$a and $b",
    _ => "${names.first} and ${names.length - 1} others",
  };
}

/// The plain facts about [n]. A network Loom has no facts for counts as not
/// end-to-end encrypted.
NetworkPrivacy networkPrivacy(Network n) => switch (n) {
  Network.matrix => (
    seal: NetworkSeal.sometimes,
    fact:
        "Encrypted Matrix rooms are end-to-end encrypted. Homeservers can "
        "still see who is in a room and when messages are sent. Rooms "
        "without encryption can be read by every homeserver in them.",
  ),
  Network.signal => (
    seal: NetworkSeal.always,
    fact:
        "Signal is end-to-end encrypted. Signal's servers keep very little "
        "about who messages whom.",
  ),
  Network.imessage => (
    seal: NetworkSeal.always,
    fact:
        "iMessage is end-to-end encrypted. Apple can see who you message "
        "and when. Messages kept in iCloud Backup can be read by Apple "
        "unless Advanced Data Protection is on.",
  ),
  Network.whatsapp => (
    seal: NetworkSeal.always,
    fact:
        "WhatsApp is end-to-end encrypted. Meta can see who you message, "
        "when, and your contact list.",
  ),
  Network.messages => (
    seal: NetworkSeal.sometimes,
    fact:
        "Google Messages is end-to-end encrypted for RCS chats. A chat "
        "that falls back to SMS or MMS is not encrypted, and carriers can "
        "read it.",
  ),
  Network.voice => (
    seal: NetworkSeal.never,
    fact:
        "Google Voice texts are SMS. They are not end-to-end encrypted, "
        "and Google and the carriers can read them.",
  ),
  Network.twilio => (
    seal: NetworkSeal.never,
    fact:
        "Twilio texts are SMS. They are not end-to-end encrypted, and "
        "Twilio and the carriers can read them.",
  ),
  Network.telegram => (
    seal: NetworkSeal.never,
    fact:
        "Standard Telegram chats are not end-to-end encrypted, and "
        "Telegram can read them. Secret chats are, and are not bridged.",
  ),
  Network.instagram || Network.snapchat || Network.discord || Network.slack => (
    seal: NetworkSeal.never,
    fact:
        "${n.label} is not end-to-end encrypted. ${n.label} can read "
        "messages sent through it.",
  ),
  _ => (
    seal: NetworkSeal.unknown,
    fact:
        "Loom has no confirmed facts about encryption on ${n.label}. Assume "
        "${n.label} can read messages sent through it.",
  ),
};

/// Whether a chat on [network], the core's ID for it, is SMS and nothing
/// else, whatever its network's own app can do (#102). mautrix-imessage says
/// `imessage-sms` or `android-sms` of such a chat, and calls its Android
/// bridge `androidsms`; mautrix-gmessages says `gmessages-sms`. Plain `sms`
/// is only another name for a Google Messages bridge, whose chats can be RCS.
bool _onlyTexts(String network) {
  final String id = network.toLowerCase();
  return const [
    "imessage-sms",
    "android-sms",
    "androidsms",
    "gmessages-sms",
  ].any(id.contains);
}

/// The facts about the far side of a bridge to [network], the core's ID for
/// it. A bridged chat can take a way that the network's own app would mark:
/// some bridges only send SMS, iMessage bridges fall back to it, and
/// WhatsApp's Cloud API ends at a service Meta runs.
NetworkPrivacy bridgedPrivacy(String network) => switch (networkOf(network)) {
  _ when _onlyTexts(network) => (
    seal: NetworkSeal.never,
    fact:
        "This bridge sends SMS. Texts are not end-to-end encrypted, and "
        "carriers can read them.",
  ),
  Network.imessage => (
    seal: NetworkSeal.sometimes,
    fact:
        "iMessage is end-to-end encrypted, and Apple can see who you message "
        "and when. A bridged chat that falls back to SMS is not encrypted, "
        "and carriers can read it.",
  ),
  Network.whatsapp when network.toLowerCase().contains("whatsapp-cloud") => (
    seal: NetworkSeal.sometimes,
    fact:
        "This bridge uses WhatsApp's Cloud API. Messages are encrypted "
        "between the other person and a service Meta runs, which reads "
        "them to pass them on.",
  ),
  final Network n => networkPrivacy(n),
};

/// What to show for [room], with the SDK's word on its people in [trust].
/// [me] is this account's Matrix ID. A null [room] or [trust] is one that
/// has not loaded: nothing is assumed in its favour. Nor is it for a Matrix
/// room that is [cached], read from the list saved on the device before the
/// live one has arrived.
ChatTrust chatTrust(
  RoomSummary? room, {
  required String me,
  RoomTrust? trust,
  bool cached = false,
}) {
  const ({String detail, String name}) you = (
    name: "You",
    detail: "This device",
  );
  if (room == null || (cached && !isLocalRoom(room.id))) {
    return const ChatTrust(
      level: TrustLevel.thirdParty,
      title: "Encryption not known yet",
      summary:
          "Loom has not loaded this chat's encryption state, so it claims "
          "nothing about who can read it.",
      nodes: [you],
      links: [],
      privacy: null,
    );
  }
  final String roomName = switch (plainName(room.name, max: _nameLength)) {
    final String name when name.isNotEmpty => name,
    _ => "This chat",
  };
  final Network net = networkOf(room.network);
  final String? host = room.bridgeHost;
  // A bridge the core vouches for. Any other room that says it is bridged
  // may be a Matrix room one of its members dressed up.
  final bool vouched = host == "self" || host == "local" || host == "beeper";
  // A bridge's own name for a network Loom does not know is that bridge's
  // to give. In a room that only says it is bridged it is any member's
  // text, and is not repeated here.
  final String label = net == Network.bridge && vouched
      ? switch (plainName(room.bridgeName ?? "", max: _nameLength)) {
          final String name when name.isNotEmpty => name,
          _ => net.label,
        }
      : net.label;

  // iMessage that Loom runs itself. These rooms are made on this device
  // and their IDs are not Matrix room IDs, so no server can send one.
  if (isLocalRoom(room.id)) {
    if (isArchive(room.id)) {
      return const ChatTrust(
        level: TrustLevel.own,
        title: "Stored on this device",
        summary:
            "This is imported history. It is kept encrypted on this device "
            "and nothing in it is sent anywhere.",
        nodes: [you],
        links: [],
        privacy: null,
      );
    }
    // Apple's key directory says which devices a message is encrypted
    // for, and nothing compares those keys: not the verified lock.
    return ChatTrust(
      level: TrustLevel.own,
      title: "End-to-end encrypted",
      summary:
          "This device speaks iMessage itself, so no bridge or Matrix "
          "homeserver carries these messages. They are encrypted here for "
          "the devices Apple lists for "
          "${room.isDirect ? roomName : "everyone in this chat"}. Loom "
          "relies on Apple to hand out the right keys; nothing has been "
          "compared.",
      nodes: [
        you,
        (
          name: room.isDirect ? roomName : "Everyone in this chat",
          detail: "iMessage",
        ),
      ],
      links: const [(sealed: true, label: "iMessage encryption")],
      privacy: networkPrivacy(Network.imessage),
    );
  }

  final String home = _server(me);
  if (room.invite) {
    return ChatTrust(
      level: TrustLevel.thirdParty,
      title: "Not joined yet",
      summary:
          "This is an invitation. Until you join, everything Loom has about "
          "the room is what the inviting side sent, so it claims nothing "
          "about who can read it.",
      nodes: [you, (name: home, detail: "Homeserver")],
      links: const [(sealed: false, label: "Not known yet")],
      privacy: null,
    );
  }
  final native = room.network == "matrix";
  final ({String detail, String name}) others = (
    name: room.isDirect ? roomName : "Everyone in this chat",
    detail: "Matrix",
  );
  if (!room.encrypted && (native || !vouched)) {
    return ChatTrust(
      level: TrustLevel.exposed,
      title: "Not encrypted",
      summary:
          "Messages in this room are not end-to-end encrypted. $home and "
          "the homeserver of everyone else in it can read them."
          "${native ? "" : " The room says it is bridged to $label, which Loom cannot confirm."}",
      nodes: [you, (name: home, detail: "Homeserver"), others],
      links: const [
        (sealed: false, label: "Readable by the homeserver"),
        (sealed: false, label: "Readable by their homeserver"),
      ],
      privacy: networkPrivacy(Network.matrix),
      matrix: native,
    );
  }
  final List<PersonTrust> people = trust?.people ?? const <PersonTrust>[];
  final bool complete = trust?.complete ?? false;
  final List<PersonTrust> changed = [
    for (final p in people)
      if (p.changed) p,
  ];
  const List<({String label, bool sealed})> sealed = [
    (sealed: true, label: "Matrix encryption"),
  ];
  // The core's answer is about now, not what its store last knew.
  final bool current = trust?.current ?? false;
  const unchecked =
      "Loom has not been able to check who can read this chat since it last "
      "connected";
  const checking = "Loom is still checking who can read this chat.";
  // Whatever the room says it is: a bridge's puppets have no identity to
  // have verified, so this is a person, and their keys are not the ones
  // that were compared.
  final bool own = trust?.ownChanged ?? false;
  const replaced =
      "Your own identity was replaced after this device verified it. If you "
      "did not reset it, check your account.";
  if (room.encrypted && own && changed.isEmpty && !native) {
    // The chat is still what it was, with the warning in front.
    final ChatTrust bridged = chatTrust(
      room,
      me: me,
      trust: RoomTrust(
        people: people,
        complete: complete,
        unreadable: trust!.unreadable,
        current: trust.current,
        ownChanged: false,
        ownUnsignedDevices: trust.ownUnsignedDevices,
      ),
    );
    return ChatTrust(
      level: TrustLevel.exposed,
      title: "Your identity changed",
      summary: "$replaced ${bridged.summary}",
      nodes: bridged.nodes,
      links: bridged.links,
      privacy: bridged.privacy,
      people: bridged.people,
      complete: bridged.complete,
    );
  }
  if (room.encrypted && (own || changed.isNotEmpty)) {
    final String? broken = changed.isEmpty
        ? null
        : "Your verification of ${_names(changed)} no longer holds: your "
              "identity or theirs changed after it.";
    const unsure =
        "Messages are still encrypted, but Loom can no longer confirm who "
        "holds the keys. Verify again before trusting this chat.";
    return ChatTrust(
      level: TrustLevel.exposed,
      title: own ? "Your identity changed" : "Identity changed",
      summary: [if (own) replaced, ?broken, unsure].join(" "),
      nodes: [you, others],
      links: sealed,
      privacy: networkPrivacy(Network.matrix),
      matrix: true,
      changed: changed,
      people: people,
      complete: complete,
    );
  }
  if (native) {
    final NetworkPrivacy privacy = networkPrivacy(Network.matrix);
    final bool everyone =
        trust != null &&
        current &&
        complete &&
        people.isNotEmpty &&
        people.every((p) => p.verified);
    // The SDK sends the room's keys to every session a person's homeserver
    // lists. One their identity has not signed is not covered by having
    // verified them, and the same goes for this account's own sessions.
    final List<PersonTrust> loose = [
      for (final p in people)
        if (p.verified && p.unsignedDevices) p,
    ];
    final bool all = everyone && loose.isEmpty && !trust.ownUnsignedDevices;
    final (String title, String summary) = switch (null) {
      _ when !current => (
        "Encrypted, not checked",
        trust == null
            ? "Messages are end-to-end encrypted. $checking"
            : "Messages are end-to-end encrypted. $unchecked, so it claims "
                  "nothing about who holds the keys.",
      ),
      _ when all => (
        "Encrypted and verified",
        "Messages are end-to-end encrypted, and you have verified "
            "${people.length == 1 ? _whoWasVerified(people.single) : "everyone in this chat"}. "
            "Right now every session that receives what you send is signed "
            "by a verified identity or by your own. A session added later "
            "receives messages too, and until it is signed this lock stops "
            "saying verified.",
      ),
      _ when trust!.unreadable.isNotEmpty => (
        "Encrypted, not everyone checked",
        "Messages are end-to-end encrypted. Loom could not check "
            "${unreadableNames(trust.unreadable)}: what the server says of "
            "them cannot be read. They are in this chat, and Loom cannot "
            "confirm who holds their keys.",
      ),
      _ when loose.isNotEmpty => (
        "Encrypted, unverified session",
        "Messages are end-to-end encrypted. You verified ${_names(loose)}, "
            "but a session signed in as "
            "${loose.length == 1 ? "them" : "one of them"} is not signed "
            "by that identity. It receives these messages too, and Loom "
            "cannot confirm who holds it.",
      ),
      _ when everyone => (
        "Encrypted, unverified session",
        "Messages are end-to-end encrypted, and you have verified "
            "${people.length == 1 ? _whoWasVerified(people.single) : "everyone in this chat"}. "
            "One of your own sessions is not verified, and it receives "
            "these messages too. Check it in Security settings.",
      ),
      _ => (
        "Encrypted, not verified",
        "Messages are end-to-end encrypted. Loom has not confirmed that "
            "everyone here is verified, so it cannot tell that the keys "
            "belong to the people you expect: a homeserver that handed out "
            "other keys could read this chat.",
      ),
    };
    return ChatTrust(
      level: all ? TrustLevel.verified : TrustLevel.own,
      title: title,
      summary: summary,
      nodes: [you, others],
      links: sealed,
      privacy: privacy,
      matrix: true,
      people: people,
      complete: complete,
    );
  }

  // A bridge. Who runs it is the core's answer or nobody's.
  final NetworkPrivacy privacy = bridgedPrivacy(room.network);
  final bool mine = host == "self" || host == "local";
  final bool first = room.encrypted;
  // That a bridge is the user's own is also only what the store last knew.
  if (mine && first && !current) {
    return ChatTrust(
      level: TrustLevel.thirdParty,
      title: "Not checked yet",
      summary: trust == null
          ? checking
          : "$unchecked, so it claims nothing about who can.",
      nodes: const [you],
      links: const [],
      privacy: privacy,
    );
  }
  // Everyone in the room gets its keys, not only the bridge.
  final bool strangers = vouched && people.any((p) => !p.onBridge);
  final String also = switch (null) {
    _ when !first => "",
    _ when strangers =>
      " Other Matrix accounts in this chat get the keys too, and may read "
          "it as well.",
    _ when !vouched || !complete =>
      " Other Matrix accounts in this chat may be able to read it too.",
    _ => "",
  };
  final far = privacy.seal == NetworkSeal.always;
  final ({String detail, String name}) bridge = switch (host) {
    "self" => (name: "Your bridge", detail: "Self-hosted"),
    "local" => (name: "Your bridge", detail: "On one of your devices"),
    "beeper" => (name: "Beeper", detail: "Runs the bridge"),
    _ => (name: "A bridge", detail: "Loom cannot tell who runs it"),
  };
  // A chat with the bridge's own bot: what is typed there is for the
  // bridge and goes to no network, so there is no far side to speak of.
  if (room.isBridgeBot && vouched) {
    final TrustLevel level = mine && first
        ? TrustLevel.own
        : TrustLevel.thirdParty;
    final (String title, String summary) = switch (host) {
      _ when level == TrustLevel.own => (
        "Encrypted to your bridge",
        "This chat is with the bot of a bridge you run, for $label. "
            "Messages are encrypted from this device to that bridge, which "
            "passes them on to no network. Loom does not verify the "
            "bridge's keys: it relies on $home to hand out the right ones.",
      ),
      "beeper" => (
        "Readable by Beeper",
        "This chat is with the bot of the bridge to $label that Beeper "
            "runs. Beeper is able to read it.",
      ),
      _ => (
        "Readable by $home",
        "This chat is with the bot of a bridge you run, for $label, but "
            "its Matrix room is not encrypted, so $home can read it.",
      ),
    };
    return ChatTrust(
      level: level,
      title: title,
      summary: "$summary$also",
      nodes: [you, bridge],
      links: [
        (
          sealed: first,
          label: first ? "Matrix encryption" : "Readable by $home",
        ),
      ],
      privacy: privacy,
    );
  }
  final TrustLevel level = mine && first && far
      ? TrustLevel.own
      : TrustLevel.thirdParty;
  final (String title, String summary) = switch (host) {
    _ when level == TrustLevel.own => (
      "Encrypted through your bridge",
      "Messages are encrypted from this device to a bridge you run, and "
          "from there by $label. Your bridge reads them in between. Loom "
          "does not verify the bridge's keys: it relies on $home to hand "
          "out the right ones.",
    ),
    "beeper" => (
      "Readable by Beeper",
      "Beeper runs the bridge to $label. The bridge decrypts every message "
          "to pass it on, so Beeper is able to read this chat.",
    ),
    "self" || "local" when !first => (
      "Readable by $home",
      "You run the bridge to $label, but this chat's Matrix room is not "
          "encrypted, so $home can read it on the way to your bridge.",
    ),
    "self" || "local" when _onlyTexts(room.network) => (
      "Carriers can read this chat",
      "Messages are encrypted from this device to a bridge you run. Past "
          "the bridge they are SMS, which is not end-to-end encrypted.",
    ),
    "self" || "local" => (
      privacy.seal == NetworkSeal.sometimes
          ? "Not always encrypted"
          : "$label can read this chat",
      "Messages are encrypted from this device to a bridge you run. Past "
          "the bridge they are on $label, which is not end-to-end encrypted "
          "in every chat.",
    ),
    _ => (
      "Readable by a bridge",
      "This chat goes through a bridge to $label, and Loom cannot confirm "
          "who runs it. Whoever does is able to read this chat.",
    ),
  };
  return ChatTrust(
    level: level,
    title: title,
    summary: "$summary$also",
    nodes: [
      you,
      bridge,
      (name: roomName, detail: _onlyTexts(room.network) ? "SMS" : label),
    ],
    links: [
      (sealed: first, label: first ? "Matrix encryption" : "Readable by $home"),
      (
        sealed: far,
        label: switch (privacy.seal) {
          _ when _onlyTexts(room.network) => "Readable by carriers",
          NetworkSeal.always => "$label encryption",
          NetworkSeal.sometimes => "Encrypted by $label in some chats",
          NetworkSeal.never => "Readable by $label",
          NetworkSeal.unknown => "Not known to be encrypted",
        },
      ),
    ],
    privacy: privacy,
  );
}
