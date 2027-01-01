import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:clock/clock.dart";
import "package:flutter/services.dart" show rootBundle;
import "package:http/http.dart" as http;
import "package:loom_contacts/loom_contacts.dart";

import "../../auth/application/sign_in.dart";
import "../../people/domain/agents.dart";
import "../../session/domain/session.dart";
import "mock_shares.dart";

/// The offline preview's sign-in: the emailed-code screen with the fixed
/// code 123456. Nothing is sent, and it opens a fresh fixture account.
final class MockSignIn implements SignIn {
  String? _request;

  @override
  bool get passwords => false;

  @override
  String? note({required bool codeSent}) => codeSent
      ? "Use 123456 in this preview."
      : "UI preview. No email will be sent.";

  @override
  Future<SignInServer> discover({
    required String user,
    String homeserver = "",
  }) async => throw UnsupportedError("The preview has no homeserver.");

  @override
  Future<LoomSession> browser({
    required String homeserver,
    required String shown,
    String? provider,
  }) async => throw UnsupportedError("The preview has no homeserver.");

  @override
  void cancelBrowser() {}

  @override
  Future<bool> browserCutOff() async => false;

  @override
  Future<LoomSession> password({
    required String homeserver,
    required String user,
    required String password,
  }) async => throw UnsupportedError("The preview has no passwords.");

  @override
  Future<String> requestCode(String email) async =>
      _request = "preview-${clock.now().microsecondsSinceEpoch}";

  @override
  Future<LoomSession> code({
    required String request,
    required String code,
  }) async {
    if (request != _request || code != "123456") {
      throw const FormatException("Use preview code 123456.");
    }
    _request = null;
    return MockLoom(
      agents: true,
      typingDemo: true,
      longMessages: true,
      invites: previewInvites,
      codes: previewCodes,
    );
  }
}

/// An invite in the offline preview: a room or a space, the name it gives
/// itself and the full Matrix ID of whoever sent it, when it says.
typedef MockInvite = ({
  String roomId,
  String name,
  String? inviter,
  bool space,
});

/// The invite the offline preview opens with, so its Invites view, the
/// envelope beside the switcher and the Accept and Decline bar can be tried.
const previewInvites = <MockInvite>[
  (
    roomId: "!allotment:example.org",
    name: "Allotment rota",
    inviter: "@juno:example.org",
    space: false,
  ),
];

/// A room of the offline preview that can be looked up by its address, and
/// joined or asked to let this account in.
typedef MockRoom = ({String address, FoundRoom room});

const previewRooms = <MockRoom>[
  (
    address: "#seed-swap:example.org",
    room: FoundRoom(
      roomId: "!seedswap:example.org",
      via: ["example.org"],
      name: "Seed swap",
      topic: "Spare seeds, cuttings and pots",
      isSpace: false,
      entry: RoomEntry.join,
    ),
  ),
  (
    address: "#darkroom:example.org",
    room: FoundRoom(
      roomId: "!darkroom:example.org",
      via: ["example.org"],
      name: "Darkroom bookings",
      isSpace: false,
      entry: RoomEntry.ask,
    ),
  ),
];

/// A sign-in code in the offline preview (#443): the number it came from,
/// which nobody has named, its text, and how long ago it arrived.
typedef MockCode = ({String number, String body, Duration ago});

/// The codes the offline preview opens with: a new one to copy, and one
/// old enough to have left Recent for the Codes view.
const previewCodes = <MockCode>[
  (
    number: "+1 555 0142",
    body:
        "Your Fernhill verification code is 482913. It expires in 10 minutes.",
    ago: Duration(minutes: 3),
  ),
  (
    number: "55501",
    body: "731405 is your Tidepool sign-in code. Don't share it.",
    ago: Duration(days: 2),
  ),
];

class MockLoom
    implements
        LoomSession,
        EventAnnotations,
        RoomControl,
        PresenceSource,
        RoomInvites,
        RoomJoiner,
        AccountAlerts,
        BridgeBots,
        ReadMarkers,
        Threads,
        Forwarding {
  new({
    DateTime? now,
    this.typingDemo = false,
    this.replyLines = false,
    this.longMessages = false,
    this.spaces = const {},
    this.placed = const {},
    this.avatars = const {},
    this.roomMembers = const {},
    this.dmUsers = const {},
    this.memberCounts = const {},
    this.agents = false,
    List<MockInvite> invites = const [],
    List<MockCode> codes = const [],
  }) : _invites = [...invites] {
    final DateTime base = now ?? clock.now();
    day = DateTime(base.year, base.month, base.day);
    void add(
      String id,
      String name,
      List<Network> nets,
      String last,
      int mins,
      int unread, [
      Kind kind = Kind.chats,
    ]) {
      final List<Endpoint> routes = nets
          .map(
            (n) => Endpoint(
              roomId: "!$id-${n.name}:example.org",
              network: n,
              handle: switch (n) {
                Network.matrix => "@$id:example.org",
                Network.chat => "$id@example.org",
                Network.discord => "@$id.studio",
                _ => id,
              },
            ),
          )
          .toList();
      _people.add(Contact(id: id, name: name, routes: routes, kind: kind));
      _unread[id] = unread;
      _events[id] = [
        Event(
          id: "$id-0",
          roomId: routes.first.roomId,
          body: last,
          time: day.add(Duration(minutes: mins)),
          delivery: Delivery.received,
        ),
      ];
    }

    add(
      "ines",
      "Inés Park",
      [Network.chat, Network.discord],
      "See you by the west doors.",
      582,
      3,
    );
    add("milo", "Milo Reyes", [Network.discord], "Found it!", 573, 1);
    add("theo", "Theo Ellis", [Network.matrix], "Recorder’s ready.", 555, 0);
    add(
      "iris",
      "Iris Hall",
      [Network.discord],
      "The new sleeve looks beautiful.",
      548,
      1,
    );
    add(
      "studio",
      "Studio radio",
      [Network.discord],
      "June: Putting this one on repeat. The live version sounds so different.",
      548,
      6,
      Kind.channels,
    );
    add(
      "june",
      "June Ito",
      [Network.chat],
      "Can you send the contact sheet? I’d love to see how the last roll turned out.",
      550,
      2,
    );
    add(
      "sage",
      "Sage Walker",
      [Network.matrix, Network.chat],
      "There’s a print fair on Sunday.",
      510,
      0,
    );
    add(
      "dispatch",
      "Dispatch",
      [Network.matrix],
      "Your morning digest is ready.",
      461,
      0,
      Kind.agents,
    );
    add(
      "darkroom",
      "Darkroom",
      [Network.discord],
      "Remy: The new test strips are on the drying rack.",
      515,
      2,
      Kind.channels,
    );
    add(
      "weekenders",
      "Weekend walks",
      [Network.matrix],
      "Theo: Meet at the west gate at ten?",
      478,
      0,
      Kind.channels,
    );
    add(
      "printroom",
      "Print room",
      [Network.chat],
      "Nora: I booked the risograph for Friday.",
      -392,
      0,
      Kind.channels,
    );
    add(
      "marquee",
      "Marquee",
      [Network.discord],
      "Two seats opened up for the late screening.",
      449,
      1,
      Kind.agents,
    );
    add(
      "courier",
      "Parcel tracker",
      [Network.matrix],
      "Your film mailer arrived at the lab.",
      -482,
      0,
      Kind.agents,
    );
    for (final (id, name, net, body, minute) in const [
      (
        "gear",
        "Gear swap",
        Network.discord,
        "Ash: Does anyone need a spare light meter?",
        485,
      ),
      (
        "screenings",
        "Screenings",
        Network.chat,
        "Lev: The archive print is here.",
        461,
      ),
      (
        "listening",
        "Listening room",
        Network.matrix,
        "Milo: Side B starts in five minutes.",
        454,
      ),
      (
        "edits",
        "Edit suite",
        Network.discord,
        "June: Version three is up for review.",
        420,
      ),
      (
        "crew",
        "Studio crew",
        Network.chat,
        "Nora: Sunday’s rota is on the board.",
        -360,
      ),
    ]) {
      add(id, name, [net], body, minute, 0, Kind.channels);
    }
    for (final (id, name, net, body, minute) in const [
      (
        "weather",
        "Weather",
        Network.matrix,
        "Clear skies for the walk to the studio.",
        512,
      ),
      (
        "calendar",
        "Daybook",
        Network.chat,
        "Listening session at ten today.",
        503,
      ),
      (
        "relay",
        "Relay",
        Network.discord,
        "All three bridges are connected.",
        421,
      ),
      (
        "library",
        "Library",
        Network.matrix,
        "Your reserved catalogue is ready.",
        410,
      ),
      (
        "metronome",
        "Metronome",
        Network.discord,
        "Last rehearsal: 92 BPM.",
        399,
      ),
      (
        "proofs",
        "Proof reader",
        Network.chat,
        "The contact sheets finished exporting.",
        -240,
      ),
    ]) {
      add(id, name, [net], body, minute, 0, Kind.agents);
    }
    add(
      "rowan",
      "Rowan Chen",
      [Network.chat],
      "Thank you for the scans.",
      -650,
      0,
    );
    add(
      "alex",
      "Alex Bell",
      [Network.discord],
      "Let’s pick this up next week.",
      -1040,
      0,
    );
    final List<Endpoint> routes = _people.first.routes;
    add(
      "lev",
      "Lev Novak",
      [Network.discord],
      "Here’s the track I meant.",
      449,
      1,
    );
    add("remy", "Remy Diaz", [Network.chat], "We saved you a seat.", 430, 0);
    add(
      "nora",
      "Nora James",
      [Network.chat],
      "I can drop the prints off tomorrow.",
      -552,
      0,
    );
    add("ash", "Ash Chen", [Network.discord], "Tuesday works for me.", -648, 0);
    add(
      "ruth",
      "Ruth Finn",
      [Network.chat],
      "Just sent the invitation.",
      -702,
      0,
    );
    // Two photos in June's chat, so the offline preview shows the
    // lightbox's count, strip and page dots.
    _events["june"]!.insertAll(0, [
      for (final (i, (photo, mins)) in [
        ("camera", 540),
        ("brick", 545),
      ].indexed)
        Event(
          id: "june-photo$i",
          roomId: _people.firstWhere((p) => p.id == "june").routes.first.roomId,
          time: day.add(Duration(minutes: mins)),
          body: photos[photo]!,
          delivery: Delivery.received,
          media: MediaInfo(
            source: photo,
            filename: "$photo.jpg",
            mimetype: "image/jpeg",
            width: 512,
            height: 512,
            size: BigInt.from(photo == "camera" ? 45416 : 31605),
          ),
        ),
    ]);
    // A video, so the preview demos playback in the lightbox (lightbox2).
    _events["june"]!.insert(
      2,
      Event(
        id: "june-video",
        roomId: _people.firstWhere((p) => p.id == "june").routes.first.roomId,
        time: day.add(const Duration(minutes: 547)),
        body: "Launch reel",
        delivery: Delivery.received,
        media: MediaInfo(
          source: "launch.webm",
          thumbnail: "launch",
          filename: "launch.webm",
          mimetype: "video/webm",
          width: 640,
          height: 360,
          size: BigInt.from(582843),
          durationMs: BigInt.from(6000),
        ),
      ),
    );
    // A shared article, so the preview demos the link card (#172).
    _events["june"]!.insert(
      _events["june"]!.length - 1,
      Event(
        id: "june-link",
        roomId: _people.firstWhere((p) => p.id == "june").routes.first.roomId,
        time: day.add(const Duration(minutes: 549)),
        body: "https://www.androidauthority.com/google-messages-web-new-ui-rcs-group-controls-3742511/?utm_source=share&utm_medium=social&fbclid=IwAR0x",
        delivery: Delivery.received,
      ),
    );
    final prior = [
      (0, 535, false, "Did you see the listening room is open again?"),
      (0, 536, false, "They kept the old speakers."),
      (0, 538, true, "The ones from the archive? I thought those were gone."),
      (0, 540, false, "They had them in storage while they fixed the roof."),
      (0, 541, false, "First record on the list is Blue Train."),
      (0, 544, true, "That settles it. What time do the doors open?"),
      (1, 567, false, "Ten. I saved us a spot for the first session."),
      (1, 570, true, "Perfect. I’ll get there a little early."),
      (1, 571, true, "I can grab coffee on the way."),
    ];
    _events["ines"]!.insertAll(
      0,
      prior.indexed.map(
        (v) => Event(
          id: "ines-p${v.$1}",
          roomId: routes[v.$2.$1].roomId,
          time: day.add(Duration(minutes: v.$2.$2)),
          body: v.$2.$4,
          delivery: v.$2.$3 ? Delivery.read : Delivery.received,
          readAt: v.$2.$3 ? day.add(Duration(minutes: v.$2.$2 + 1)) : null,
        ),
      ),
    );
    // A group run, so the preview shows names and faces (stock2, 5-7).
    final Endpoint walk = _people
        .firstWhere((p) => p.id == "weekenders")
        .routes
        .first;
    _events["weekenders"]!.insertAll(0, [
      for (final (n, (who, name, face, mins, body, quote)) in [
        (
          "theo",
          "Theo Ellis",
          "grass",
          462,
          "Anyone up for the river path?",
          null,
        ),
        (
          "theo",
          "Theo Ellis",
          "grass",
          463,
          "It should be dry by Saturday.",
          null,
        ),
        // A reply to the message right above it, as bridges send them.
        (
          "remy",
          "Remy Diaz",
          null,
          464,
          "Same. I’ll bring the thermos.",
          const ReplyQuote(
            eventId: "walk-1",
            sender: "@theo:example.org",
            senderName: "Theo Ellis",
            body: "It should be dry by Saturday.",
          ),
        ),
        (null, null, null, 466, "I’m in.", null),
      ].indexed)
        Event(
          id: "walk-$n",
          roomId: walk.roomId,
          time: day.add(Duration(minutes: mins)),
          body: body,
          delivery: who == null ? Delivery.read : Delivery.received,
          reply: quote,
          sender: who == null ? null : "@$who:example.org",
          senderName: name,
          senderAvatar: face,
        ),
    ]);
    final Event last = _events["weekenders"]!.removeLast();
    _events["weekenders"]!.add(
      Event(
        id: last.id,
        roomId: last.roomId,
        time: last.time,
        body: "Meet at the west gate at ten?",
        delivery: last.delivery,
        sender: "@theo:example.org",
        senderName: "Theo Ellis",
        senderAvatar: "grass",
      ),
    );
    if (replyLines) _addReplyLines(add);
    if (longMessages) _addLongMessages(add);
    // A received location, so the preview shows the incoming card too.
    _events["ines"]!.insert(
      7,
      Event(
        id: "ines-geo",
        roomId: routes[1].roomId,
        time: day.add(const Duration(minutes: 568)),
        body: "Location: 38.64880, -90.31080",
        delivery: Delivery.received,
        geo: "geo:38.6488,-90.3108;u=20",
      ),
    );
    for (final code in codes) {
      final String id = code.number.replaceAll(RegExp(r"\D"), "");
      final roomId = "!sms-$id:example.org";
      _people.add(
        Contact(
          id: id,
          name: code.number,
          routes: [
            Endpoint(
              roomId: roomId,
              network: Network.messages,
              handle: code.number,
            ),
          ],
          kind: Kind.chats,
        ),
      );
      _unread[id] = code.ago < const Duration(days: 1) ? 1 : 0;
      _events[id] = [
        Event(
          id: "$id-0",
          roomId: roomId,
          body: code.body,
          time: base.subtract(code.ago),
          delivery: Delivery.received,
        ),
      ];
    }
    // A pin is a pin to Chats, so no agent starts with one there.
    _pins.removeAll([
      for (final p in _people)
        if (p.kind == Kind.agents) p.id,
    ]);
    if (!agents) _people.removeWhere((p) => p.kind == Kind.agents);
  }

  /// A message arrives in [roomId] at [at], as from the other side.
  void receive(
    String roomId,
    String body,
    DateTime at, {
    String? sender,
    String? agentJson,
    String? agentParts,
  }) {
    final Contact p = _people.singleWhere(
      (p) => p.routes.any((r) => r.roomId == roomId),
    );
    _events[p.id]!.add(
      Event(
        id: "in-${_sequence++}",
        sender: sender,
        agentJson: agentJson,
        agentParts: agentParts,
        roomId: roomId,
        body: body,
        time: at,
        delivery: Delivery.received,
      ),
    );
    _unread[p.id] = _unread[p.id]! + 1;
    _updates.add(null);
  }

  /// The preview shows Inés typing; tests leave it off so frames settle.
  final bool typingDemo;

  /// Adds [replyLinesChat], the group the reply-line comparison draws (#350).
  final bool replyLines;

  /// The group chat with every kind of reply: to the message right above,
  /// to one further up, to yours, from you, and one reply answering another.
  static const replyLinesChat = "printswap";

  void _addReplyLines(
    void Function(String, String, List<Network>, String, int, int, [Kind]) add,
  ) {
    add(
      replyLinesChat,
      "Print swap",
      [Network.matrix],
      "Ash: Thanks, all.",
      612,
      0,
      Kind.channels,
    );
    final List<Event> events = _events[replyLinesChat]!;
    final String room = events.single.roomId;
    const people = {"nora": "Nora Vale", "lev": "Lev Ortiz", "ash": "Ash Chen"};
    const List<(String?, String, int?)> lines = [
      ("nora", "Who still has the 50mm from the loan shelf?", null),
      ("lev", "I do. It goes back on Friday.", 0),
      ("ash", "Is the darkroom free on Thursday night?", null),
      (null, "I booked it until nine.", 2),
      ("nora", "Friday works. Leave it in the blue case.", 1),
      ("lev", "Bring the spare reels too.", null),
      ("ash", "Nine is fine. I only need an hour.", 3),
      (null, "The enlarger bulb is new, so go easy on it.", null),
      ("nora", "Which shelf are the reels on?", 5),
      ("lev", "Top one, next to the trays.", 8),
      (null, "I can carry the case over.", 4),
      ("ash", "Thanks, all.", null),
    ];
    Event at(int n) {
      final (String? who, String body, int? target) = lines[n];
      return Event(
        id: "swap-$n",
        roomId: room,
        time: day.add(Duration(minutes: 600 + n)),
        body: body,
        delivery: who == null ? Delivery.read : Delivery.received,
        reply: target == null
            ? null
            : ReplyQuote(
                eventId: "swap-$target",
                sender: switch (lines[target].$1) {
                  final String id? => "@$id:example.org",
                  null => userId(),
                },
                senderName: people[lines[target].$1],
                body: lines[target].$2,
              ),
        sender: who == null ? null : "@$who:example.org",
        senderName: people[who],
      );
    }

    events
      ..clear()
      ..addAll([for (var n = 0; n < lines.length; n++) at(n)]);
  }

  /// Adds [longMessagesChat] to the offline preview (#31).
  final bool longMessages;

  /// A chat where everything runs long, to see where each kind is cut off: a
  /// plain message, one long link, a code block, a reply with a long original
  /// and a long answer, a photo with a long caption, and a long run of
  /// replies to one message. Each is long enough to be cut off in a wide
  /// desktop window too, where a bubble holds far more on a line.
  static const longMessagesChat = "odile";

  void _addLongMessages(
    void Function(String, String, List<Network>, String, int, int, [Kind]) add,
  ) {
    add(
      longMessagesChat,
      "Odile Marsh",
      [Network.matrix],
      "Short version: yes.",
      590,
      0,
    );
    final List<Event> events = _events[longMessagesChat]!;
    final String room = events.single.roomId;
    final String plain = [
      "Notes from the zine meeting, before I forget any of it.",
      for (final (n, note) in const [
        "The cover stays two colours. Teal and the warm red, no black plate.",
        "Page count is twenty-four, so six sheets folded once and stapled.",
        "Pell wants the centre spread for the map of the old tram lines.",
        "The interview runs long. We cut the part about the ferry strike.",
        "Captions go under the photos, never over them, in the small serif.",
        "Print run is two hundred. Forty are held back for the library sale.",
        "The riso drum needs cleaning before we touch the red again.",
        "Someone has to proofread the back page. It still says last spring.",
        "Launch is the second Saturday, upstairs, with the windows open.",
      ].indexed)
        "${n + 1}. $note",
      "Tell me if I missed anything and I will add it tonight.",
    ].join("\n\n");
    final link =
        "The printer sent the proof as one link and it is a monster: "
        "https://proofs.example.org/jobs/zine-issue-four/review?"
        "${[for (var page = 1; page <= 24; page++) "page$page=approved-with-notes-from-the-second-reader-and-held-for-${page.isEven ? "the-red-plate" : "the-teal-plate"}-until-the-drum-is-clean"].join("&")}"
        "&paper=recycled-cream-120gsm&ink=teal-and-warm-red"
        "&trim=148x210&staples=2&copies=200&deliver=upstairs-studio";
    const code = r'''
#!/bin/sh
# Fold the scans into print order, six sheets of four pages.
set -eu

pages=24
sheets=$((pages / 4))
out=imposed
mkdir -p "$out"

sheet=1
while [ "$sheet" -le "$sheets" ]; do
  first=$((sheet * 2 - 1))
  second=$((sheet * 2))
  third=$((pages - sheet * 2 + 1))
  last=$((pages - sheet * 2 + 2))
  echo "sheet $sheet: $last $first | $second $third"
  join-pages "scan-$last.tif" "scan-$first.tif" \
    --gutter 6mm --out "$out/sheet-$sheet-front.tif"
  join-pages "scan-$second.tif" "scan-$third.tif" \
    --gutter 6mm --out "$out/sheet-$sheet-back.tif"
  sheet=$((sheet + 1))
done

echo "$sheets sheets written to $out"''';
    final block =
        "<pre><code>"
        "${const HtmlEscape(HtmlEscapeMode.element).convert(code)}"
        "</code></pre>";
    const answer =
        "Nothing missing, but a few things I would change.\n\n"
        "The centre spread should not be the map. It folds badly across the "
        "staples and the tram lines are the whole point of it, so give it "
        "the inside back cover where it lies flat.\n\n"
        "Two hundred is too many for a first run with a new drum. Print one "
        "hundred and twenty, see how the red holds up, and run the rest "
        "the week after if the launch goes well.\n\n"
        "And keep the ferry strike. Cut the long answer about the print shop "
        "instead. Everybody has heard that story and nobody has heard the "
        "ferry one.\n\n"
        "The small serif is too small under the photos.\n\n"
        "Go up one size.\n\n"
        "Leave the back page alone until the date is fixed.\n\n"
        "Forty for the library sale is right.\n\n"
        "Clean the drum before the red, not after.\n\n"
        "Open windows upstairs means the stacks need weights.\n\n"
        "Bring the brass ones from the bindery.\n\n"
        "I can do the proofread on Thursday evening if somebody leaves me a "
        "copy at the desk.";
    final caption =
        "The wall behind the old tram depot, this morning. "
        "${[
          for (final row in const ["bottom", "second", "third", "fourth", "fifth", "sixth", "seventh", "top"]) "The $row course is stretchers in the dark red, with one header every fourth brick and a pale joint that somebody repointed badly.",
        ].join(" ")} "
        "I think this is the texture for the cover, printed in the warm red "
        "alone and let run off all four edges.";
    Event at(
      int n,
      String body, {
      bool own = false,
      String? html,
      MediaInfo? media,
      (int, String)? reply,
      // The message whose thread this is in.
      int? thread,
      // Whose message [reply] answers: the other side's, unless said.
      bool? toMine,
    }) => Event(
      id: "long-$n",
      roomId: room,
      time: day.add(Duration(minutes: 584 + n)),
      body: body,
      delivery: own ? Delivery.read : Delivery.received,
      media: media,
      reply: switch (reply) {
        (final target, final quoted) => ReplyQuote(
          eventId: "long-$target",
          sender: toMine ?? !own ? userId() : "@$longMessagesChat:example.org",
          body: quoted,
        ),
        null => null,
      },
      html: html,
      threadRoot: thread == null ? null : "long-$thread",
    );
    // The first message after both threads.
    final int after = 8 + _threadReplies.length;
    events
      ..clear()
      ..addAll([
        at(0, plain, own: true),
        at(1, link),
        // Not right under the plain message, so it shows a copy of it.
        at(2, answer, reply: (0, plain)),
        at(
          3,
          "This puts the scans in print order:\n$code",
          own: true,
          html: "<p>This puts the scans in print order:</p>$block",
        ),
        at(
          4,
          photos["brick"]!,
          media: MediaInfo(
            source: "brick",
            filename: "brick.jpg",
            mimetype: "image/jpeg",
            width: 512,
            height: 512,
            size: BigInt.from(31605),
            caption: caption,
          ),
        ),
        // A long run of replies in one message's thread, which the chat window
        // shows as a summary under that message.
        at(5, _threadAsk),
        for (final (n, line) in _threadReplies.indexed)
          at(6 + n, line, own: n.isOdd, thread: 5),
        // A thread whose latest reply runs long: its summary stays short.
        at(after - 2, "Did Pell say anything about the interview?"),
        at(after - 1, _longReply, thread: after - 2),
        at(after, "Short version: yes.", reply: (3, code)),
      ]);
  }

  static const _longReply =
      "She did, at length. She wants the first page as it is, the second "
      "page cut by half, and the whole of the ferry strike back in.\n\n"
      "She also thinks the photos of the print shop should go beside the "
      "text and not after it, that the captions repeat what the text has "
      "already said, and that the last answer is the best line in the piece "
      "and belongs at the top.\n\n"
      "I said we would try all of it on paper before anybody decides. If it "
      "reads better, we keep it, and if it does not, we go back to the "
      "version from last week and only put the ferry strike back.";
  static const _threadAsk =
      "If the run comes in over budget, what do we cut first?";
  static const _threadReplies = [
    "The second colour on the inside pages.",
    "Not the colour. Cut the heavier cover stock first.",
    "The cover is what people pick it up for.",
    "Then four pages. Twenty is still five sheets.",
    "Which four, though? Nobody will give theirs up.",
    "The listings. They are out of date by the launch anyway.",
    "Fine by me. The listings go on a loose slip instead.",
    "A slip costs almost nothing on the offcuts.",
    "Agreed. Listings out, slip in, colour and cover stay.",
    "I will tell Pell before the meeting.",
    "Tell the printer too. The sheet count changes the quote.",
    "Already drafted. It goes out tonight.",
  ];

  /// The Matrix space or bridged community each of these rooms sits in, by
  /// room. That alone leaves it a chat, as a WhatsApp community's group is
  /// until it is sent to Channels by hand (#436).
  final Map<String, String> spaces;

  /// Chats' rooms that the core calls channels by itself, as it does a named
  /// Matrix space's room and a Telegram broadcast channel (#42), each with
  /// the network it is on.
  final Map<String, Network> placed;

  /// Room photos by room ID, as `mediaBytes` sources.
  final Map<String, String> avatars;

  static const servers = {
    "!studio-discord:example.org": "Field Notes",
    "!darkroom-discord:example.org": "Field Notes",
    "!gear-discord:example.org": "Field Notes",
    "!edits-discord:example.org": "Cutting Room",
  };
  // Shared media fixtures are distinct from device photos and unsent drafts.
  static const photos = {
    "coffee": "Coffee at the counter",
    "camera": "Contact sheet",
    "rocket": "Evening launch",
    "chelsea": "Studio visitor",
    "hubble_deep_field": "Deep field",
    "brick": "Brickwork study",
    "astronaut": "From the space archive",
    "grass": "Garden texture",
  };
  List<String> sharedPhotos(String personId) => switch (personId) {
    "ines" => photos.keys.toList(),
    "june" => ["camera", "brick"],
    "studio" => ["rocket", "hubble_deep_field"],
    _ => [],
  };
  final _reactions = <(String, String), String>{
    ("!ines-chat:example.org", "ines-p4"): "❤️",
  };

  static const _me = "@avery:example.org";
  static const _ines = "@ines:example.org";
  static const _theo = "@theo:example.org";

  /// Tapback #5 in each state for the preview: everyone's counts, and
  /// this account's tapbacks with their receipt step.
  static const _tapbackDemo =
      <String, (Map<String, List<String>>, Map<String, Tapback>)>{
        "ines-p0": (
          {
            "❤️": [_ines],
          },
          {},
        ),
        "ines-p1": (
          {
            "👍": [_me],
            "😂": [_ines, _theo],
          },
          {"👍": Tapback(step: "seen", retry: false)},
        ),
        "ines-p2": (
          {
            "‼️": [_me],
          },
          {"‼️": Tapback(step: "sending", retry: false)},
        ),
        "ines-p3": (
          {
            "❓": [_me],
          },
          {"❓": Tapback(step: "delivered", retry: false)},
        ),
        "ines-p5": (
          {
            "👎": [_me],
          },
          {"👎": Tapback(step: "failed", retry: false)},
        ),
        "ines-p6": (
          {
            "❤️": [_ines],
            "👍": [_me],
          },
          {"👍": Tapback(step: "sent", retry: false)},
        ),
        "ines-p8": (
          {
            "❤️": [_me],
          },
          {"❤️": Tapback(step: "sent", reason: "Bridge busy", retry: true)},
        ),
      };

  /// This account's votes, by the poll's room and item.
  final _votes = <(String, String), List<String>>{};
  @override
  Future<void> vote({
    required String roomId,
    required String itemId,
    required List<String> answers,
  }) async {
    _votes[(roomId, itemId)] = answers;
    _updates.add(null);
  }

  /// The polls ended here, by room and item.
  final _ended = <(String, String)>{};
  @override
  Future<void> endPoll({required String roomId, required String itemId}) async {
    _ended.add((roomId, itemId));
    _updates.add(null);
  }

  /// [poll] as it reads once it has [ended]: with everyone's votes.
  Poll _closed(Poll poll, {required bool ended}) => !ended
      ? poll
      : Poll(
          question: poll.question,
          answers: poll.answers,
          maxSelections: poll.maxSelections,
          revealed: true,
          ended: true,
        );

  /// [poll] with this account's vote, if it has cast one here.
  Poll _voted(Poll poll, List<String>? mine) => mine == null
      ? poll
      : Poll(
          question: poll.question,
          answers: [
            for (final a in poll.answers)
              PollAnswer(
                id: a.id,
                text: a.text,
                voters: [
                  for (final v in a.voters)
                    if (v != userId()) v,
                  if (poll.revealed && mine.contains(a.id)) userId(),
                ],
                mine: mine.contains(a.id),
              ),
          ],
          maxSelections: poll.maxSelections,
          revealed: poll.revealed,
          ended: poll.ended,
        );

  @override
  Future<void> react({
    required String roomId,
    required String itemId,
    required String key,
  }) async {
    final target = (roomId, itemId);
    if (_reactions[target] == key) {
      _reactions.remove(target);
    } else {
      _reactions[target] = key;
    }
    _updates.add(null);
  }

  /// Where each room was read up to, as another device left it (#250).
  /// Empty unless a demo or a test sets it: the preview opens all read.
  final readUpTo = <String, ReadMarker>{};

  /// The messages that show as not sent.
  final unsent = <String>{};

  @override
  Future<ReadMarker?> fullyRead({required String roomId}) async =>
      readUpTo[roomId];

  @override
  DateTime? readTime(String room, String event) => _events.values
      .expand((v) => v)
      .where((e) => e.roomId == room && e.id == event)
      .firstOrNull
      ?.readAt;
  final _updates = StreamController<void>.broadcast(sync: true);
  final _people = <Contact>[];
  final _events = <String, List<Event>>{};
  final _unread = <String, int>{};
  int _sequence = 0;
  final _pins = {
    "ines",
    "milo",
    "theo",
    "june",
    "iris",
    "sage",
    "studio",
    "darkroom",
    "weekenders",
    "printroom",
    "gear",
    "screenings",
    "dispatch",
    "marquee",
    "courier",
    "weather",
    "calendar",
    "relay",
  };
  late final DateTime day;
  Stream<T> _watch<T>(T Function() snapshot) => Stream.multi((sink) {
    final StreamSubscription<void> sub = _updates.stream.listen((_) {
      sink.add(snapshot());
    });
    sink
      ..onCancel = sub.cancel
      ..add(snapshot());
  });
  final _folders = <String, Folder>{
    "alex": Folder.archive,
    "rowan": Folder.low,
  };
  final _muted = <String>{};

  /// Who else is in a room, by room ID, as far as agents go.
  final Map<String, List<String>> roomMembers;

  /// Whether the agents are in the preview (#439). Without them it is the
  /// account of someone who has none.
  final bool agents;

  /// The other person's account in a direct chat, by room ID.
  final Map<String, String> dmUsers;

  /// How many have joined a room, by room ID, where it is not the two of a
  /// direct chat.
  final Map<String, int> memberCounts;

  /// What [watchAgents] was last asked for.
  ({List<String> rules, List<String> users}) watchedAgents = (
    rules: const [],
    users: const [],
  );

  @override
  Future<void> watchAgents({
    required List<String> rules,
    required List<String> users,
  }) async {
    watchedAgents = (rules: rules, users: users);
    _updates.add(null);
  }

  /// The members of [room] the core would name.
  List<String> _agentMembers(String room) => [
    // The other person in a direct chat is in it.
    for (final String user in roomMembers[room] ?? [?dmUsers[room]])
      if (watchedAgents.users.contains(user) ||
          watchedAgents.rules.any((r) => matchesAgentRule(r, user)))
        user,
  ];

  /// The people the preview is made of, before the address book has them.
  ({List<Contact> contacts, Set<String> pins, Map<String, Folder> folders})
  get book => (contacts: _people, pins: _pins, folders: _folders);

  /// Adds Robin, whose Instagram and Messenger chats hold made-up shares
  /// ([madeUpShares]).
  void addShares() {
    final List<Endpoint> routes = [
      for (final n in [Network.instagram, Network.messenger])
        Endpoint(
          roomId: "!robin-${n.name}:example.org",
          network: n,
          handle: "robin",
        ),
    ];
    _people.add(
      Contact(id: "robin", name: "Robin", routes: routes, kind: Kind.chats),
    );
    _unread["robin"] = 0;
    _events["robin"] = madeUpShares(routes.first, routes.last, day);
    _updates.add(null);
  }

  /// The address book this account starts with: who each chat belongs to. It
  /// names and pins them from the rooms, as it does for a real account.
  String? get addressBook {
    final store = ContactStore(clock: () => 0);
    final sources = <String, String>{};
    for (final Contact p in _people) {
      for (final (int i, Endpoint r) in p.routes.indexed) {
        final String id = i == 0 ? p.id : "${p.id}.${r.network.name}";
        sources[r.roomId] = id;
        store.put("profile/$id", p.name);
        if (p.kind == Kind.agents) store.put("agentMark/$id", true);
        if (i > 0) store.link(p.id, id);
      }
    }
    return jsonEncode({
      "store": store.encode(),
      "local": sources,
      "pending": false,
    });
  }

  String _person(String roomId) =>
      _people.firstWhere((p) => p.routes.any((r) => r.roomId == roomId)).id;
  @override
  Future<void> setLowPriority({
    required String roomId,
    required bool on,
  }) async {
    final String id = _person(roomId);
    on ? _folders[id] = Folder.low : _folders.remove(id);
    _updates.add(null);
  }

  @override
  Future<String> peopleLinks() async => "{}";

  /// What the account holds, as every device signed in to it would see.
  final accountDrafts = <String, String>{};
  @override
  Future<String?> readDraft({required String roomId}) async =>
      accountDrafts[roomId];
  @override
  Future<void> writeDraft({
    required String roomId,
    required String data,
  }) async => accountDrafts[roomId] = data;
  @override
  Future<String?> fetchDraft({required String roomId}) async =>
      accountDrafts[roomId];
  @override
  Future<bool> identityIsPublished() async => true;

  @override
  Future<ReplyQuote?> quotedMessage({
    required String roomId,
    required String eventId,
  }) async {
    final Event? e = _events.values
        .expand((events) => events)
        .where((e) => e.roomId == roomId && (e.eventId ?? e.id) == eventId)
        .firstOrNull;
    return e == null
        ? null
        : ReplyQuote(
            eventId: eventId,
            sender: e.sender,
            senderName: e.senderName,
            body: e.body,
            media: e.media,
          );
  }

  /// What a sync says of [accountDrafts].
  final draftNews = StreamController<String?>.broadcast();
  @override
  Stream<String?> draftChanges() => draftNews.stream;

  @override
  Future<void> setArchived({required String roomId, required bool on}) async {
    final String id = _person(roomId);
    on ? _folders[id] = Folder.archive : _folders.remove(id);
    _updates.add(null);
  }

  /// Whoever can be mentioned, and this account.
  @override
  Future<List<Typer>> roomPeople({required String roomId}) async => [
    ...await mentionCandidates(roomId: roomId),
    Typer(userId: userId(), name: "Me"),
  ];

  /// A group can be called on as a whole.
  @override
  Future<bool> canMentionRoom({required String roomId}) async =>
      (await mentionCandidates(roomId: roomId)).length > 1;

  /// The chat's person, then whoever else has written in it.
  @override
  Future<List<Typer>> mentionCandidates({required String roomId}) async {
    final Contact contact = _people.firstWhere(
      (p) => p.routes.any((r) => r.roomId == roomId),
    );
    final people = <String, Typer>{
      "@${contact.id}:example.org": Typer(
        userId: "@${contact.id}:example.org",
        name: contact.name,
      ),
    };
    for (final Event e in _events[contact.id] ?? const <Event>[]) {
      if (e.sender case final id? when e.delivery == Delivery.received) {
        people.putIfAbsent(
          id,
          () => Typer(userId: id, name: e.senderName ?? id),
        );
      }
    }
    return people.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  }

  /// The preview's typing demo: Inés in her DM, Theo and Remy (who has no
  /// photo) in Weekend walks.
  @override
  Stream<List<Typer>> typing({required String roomId}) => Stream.value(
    !typingDemo || !_isFirstRoute(roomId)
        ? const <Typer>[]
        : switch (_person(roomId)) {
            "ines" => const [Typer(userId: "@ines:example.org", name: "Inés")],
            "weekenders" => const [
              Typer(
                userId: "@theo:example.org",
                name: "Theo Ellis",
                avatar: "grass",
              ),
              Typer(userId: "@remy:example.org", name: "Remy Diaz"),
            ],
            _ => const <Typer>[],
          },
  );

  bool _own(Event e) => e.delivery != Delivery.received;

  bool _isFirstRoute(String roomId) =>
      _people.any((p) => p.routes.first.roomId == roomId);

  var _alerts = const AlertRules(
    direct: AlertLevel.all,
    groups: AlertLevel.all,
    keywords: [],
  );
  final _mentionsOnly = <String, bool>{};

  /// What [setQuietSenders] was last asked for.
  List<String> quietSenders = const [];

  /// How often [setQuietSenders] was called.
  int quietAsked = 0;

  @override
  Future<void> setQuietSenders(List<String> senders) async {
    quietAsked++;
    quietSenders = senders;
  }

  @override
  Future<AlertRules> alertRules() async => _alerts;

  @override
  Future<AlertRules> setDefaultAlerts({
    required bool direct,
    required AlertLevel level,
  }) async => _alerts = AlertRules(
    direct: direct ? level : _alerts.direct,
    groups: direct ? _alerts.groups : level,
    keywords: _alerts.keywords,
  );

  // The newest keyword leads, as a homeserver orders a new rule.
  @override
  Future<AlertRules> addAlertKeyword(String word) => _keywords([
    word.trim(),
    ..._alerts.keywords.where((w) => w != word.trim()),
  ]);

  @override
  Future<AlertRules> removeAlertKeyword(String word) =>
      _keywords([..._alerts.keywords.where((w) => w != word)]);

  Future<AlertRules> _keywords(List<String> words) async =>
      _alerts = AlertRules(
        direct: _alerts.direct,
        groups: _alerts.groups,
        keywords: words,
      );

  @override
  Future<bool?> mentionsOnly({required String roomId}) async =>
      _mentionsOnly[roomId];

  @override
  Future<void> setMentionsOnly({
    required String roomId,
    required bool? on,
  }) async => on == null
      ? _mentionsOnly.remove(roomId)
      : _mentionsOnly[roomId] = on;

  @override
  Future<void> setMuted({required String roomId, required bool on}) async {
    final String id = _person(roomId);
    on ? _muted.add(id) : _muted.remove(id);
    // As on the account: muting replaces the chat's own rule, and
    // unmuting leaves it with none.
    _mentionsOnly.remove(roomId);
    _updates.add(null);
  }

  @override
  Future<void> markUnread({required String roomId}) async {
    final String id = _person(roomId);
    _unread[id] = (_unread[id] ?? 0) == 0 ? 1 : _unread[id]!;
    _updates.add(null);
  }

  @override
  String userId() => _me;
  @override
  Stream<String> startSync() async* {
    yield "running";
    yield "synced";
  }

  /// Invites nobody has answered, and the rooms of the accepted ones.
  final List<MockInvite> _invites;
  final _accepted = <MockInvite>[];

  @override
  Future<void> acceptInvite({required String roomId}) async {
    final MockInvite invite = _invites.firstWhere((i) => i.roomId == roomId);
    _invites.remove(invite);
    _accepted.add(invite);
    _updates.add(null);
  }

  @override
  Future<void> declineInvite({required String roomId}) async {
    _invites.removeWhere((i) => i.roomId == roomId);
    _left.add(roomId);
    _updates.add(null);
  }

  /// What was joined without a tap, and from whom.
  final autoJoined = <({String roomId, String inviter})>[];

  /// Makes [autoJoin] fail, as a server that can't take this account in does.
  bool joinsFail = false;
  int joinTries = 0;

  @override
  Future<bool> autoJoin({
    required String roomId,
    required String inviter,
  }) async {
    final MockInvite? invite = _invites
        .where((i) => i.roomId == roomId)
        .firstOrNull;
    if (invite == null ||
        invite.inviter != inviter ||
        _ignored.contains(inviter) ||
        _left.contains(roomId)) {
      return false;
    }
    joinTries++;
    if (joinsFail) throw StateError("The server did not let this account in");
    autoJoined.add((roomId: roomId, inviter: inviter));
    _joinedFrom[roomId] = inviter;
    await acceptInvite(roomId: roomId);
    return true;
  }

  final _left = <String>{};
  final _joinedFrom = <String, String>{};

  @override
  Stream<List<String>> leftRooms() => _watch(() => _left.toList()..sort());

  /// An invite arrives.
  void invite(MockInvite invite) {
    _accepted.removeWhere((i) => i.roomId == invite.roomId);
    _invites
      ..removeWhere((i) => i.roomId == invite.roomId)
      ..add(invite);
    _updates.add(null);
  }

  /// Someone else removes this account from a room it joined by an invite.
  void remove(String roomId) {
    _accepted.removeWhere((i) => i.roomId == roomId);
    _updates.add(null);
  }

  /// This account leaves or declines [roomId] in another client.
  void declinedElsewhere(String roomId) {
    _invites.removeWhere((i) => i.roomId == roomId);
    _accepted.removeWhere((i) => i.roomId == roomId);
    _left.add(roomId);
    _updates.add(null);
  }

  /// The rooms an address leads to, and the requests nobody has answered.
  final List<MockRoom> joinable = [...previewRooms];
  final _asked = <FoundRoom>[];

  @override
  Future<FoundRoom> findRoom({
    required String address,
    required List<String> via,
  }) async =>
      joinable
          .where((r) => r.address == address || r.room.roomId == address)
          .firstOrNull
          ?.room ??
      (throw const RoomRefused(JoinRefusal.notFound));

  MockInvite _found(FoundRoom r) =>
      (roomId: r.roomId, name: r.name ?? "", inviter: null, space: r.isSpace);

  @override
  Future<void> joinRoom({
    required String roomId,
    required List<String> via,
  }) async {
    final FoundRoom room = await findRoom(address: roomId, via: via);
    if (!_accepted.any((r) => r.roomId == roomId)) _accepted.add(_found(room));
    _updates.add(null);
  }

  @override
  Future<void> askToJoin({
    required String roomId,
    required List<String> via,
    String? reason,
  }) async {
    final FoundRoom room = await findRoom(address: roomId, via: via);
    if (!_asked.contains(room)) _asked.add(room);
    _updates.add(null);
  }

  @override
  Future<void> withdrawRequest({required String roomId}) async {
    _asked.removeWhere((r) => r.roomId == roomId);
    _updates.add(null);
  }

  @override
  Future<bool> hiddenInvite({required String roomId}) async =>
      _invites.any((i) => i.roomId == roomId && _ignored.contains(i.inviter));

  /// Someone in the room answers this account's request: with an invite
  /// from [inviter], or by turning it down.
  void answerRequest(String roomId, {String? inviter}) {
    final FoundRoom room = _asked.firstWhere((r) => r.roomId == roomId);
    _asked.remove(room);
    if (inviter != null) {
      _invites.add((
        roomId: roomId,
        name: room.name ?? "",
        inviter: inviter,
        space: room.isSpace,
      ));
    }
    _updates.add(null);
  }

  RoomSummary _invited(
    MockInvite i, {
    required bool pending,
    bool asked = false,
    List<String>? agentMembers,
  }) => RoomSummary(
    id: i.roomId,
    agentMembers: agentMembers,
    name: i.name,
    encrypted: true,
    unread: BigInt.zero,
    lastMessage: pending ? "Invite" : null,
    lastTs: BigInt.from(
      day.add(const Duration(hours: 9)).millisecondsSinceEpoch,
    ),
    lastRead: false,
    previewSettled: true,
    network: "matrix",
    dmIdentifiers: const [],
    isDirect: false,
    markedUnread: false,
    invite: pending,
    asked: asked,
    inviter: pending ? i.inviter : null,
    isSpace: i.space,
    isChannel: false,
    isBridgeBot: false,
    favourite: false,
    lowPriority: false,
    muted: false,
    archived: false,
    faces: const [],
    reactions: true,
  );

  @override
  Stream<List<RoomSummary>> rooms() => _watch(() {
    final rows = <RoomSummary>[
      for (final i in _invites)
        if (!_ignored.contains(i.inviter)) _invited(i, pending: true),
      for (final i in _accepted)
        _invited(
          i,
          pending: false,
          agentMembers: [
            if (_joinedFrom[i.roomId] case final String by
                when watchedAgents.users.contains(by) ||
                    watchedAgents.rules.any((r) => matchesAgentRule(r, by)))
              by,
          ],
        ),
      for (final r in _asked) _invited(_found(r), pending: true, asked: true),
    ];
    for (final Contact p in _people) {
      for (final Endpoint r in p.routes) {
        final Event? e = _events[p.id]
            ?.where((e) => e.roomId == r.roomId)
            .lastOrNull;
        rows.add(
          RoomSummary(
            id: r.roomId,
            name: p.name,
            encrypted: true,
            unread: BigInt.from(r == p.routes.first ? _unread[p.id] ?? 0 : 0),
            lastSender: e == null
                ? null
                : e.delivery == Delivery.received
                ? r.handle
                : userId(),
            // Group previews lead with the sender, as the seeds do.
            lastMessage: e?.senderName != null && !_own(e!)
                ? "${e.senderName!.split(" ").first}: ${e.body}"
                : e?.body,
            lastTs: e == null
                ? null
                : BigInt.from(e.time.millisecondsSinceEpoch),
            lastRead: e?.delivery == Delivery.read,
            previewSettled: true,
            network: switch (placed[r.roomId] ?? r.network) {
              Network.chat => "googlechat",
              final Network n => n.name,
            },
            dmIdentifiers: [r.handle],
            isDirect: p.kind != Kind.channels && !placed.containsKey(r.roomId),
            dmUser: dmUsers[r.roomId],
            agentMembers: _agentMembers(r.roomId),
            agentUpdates: [
              for (final event in _events[p.id]?.reversed ?? const <Event>[])
                if (event.roomId == r.roomId &&
                    event.agentJson != null &&
                    event.sender != null)
                  AgentUpdate(
                    sender: event.sender!,
                    eventId: event.eventId ?? "\$${event.id}",
                    ts: BigInt.from(event.time.millisecondsSinceEpoch),
                    claim: event.agentJson!,
                  ),
            ],
            memberCount:
                memberCounts[r.roomId] ??
                (p.kind != Kind.channels && !placed.containsKey(r.roomId)
                    ? 2
                    : null),
            markedUnread: false,
            invite: false,
            isSpace: false,
            isChannel: p.kind == Kind.channels || placed.containsKey(r.roomId),
            server: servers[r.roomId] ?? spaces[r.roomId],
            avatar: avatars[r.roomId],
            isBridgeBot: false,
            favourite: _pins.contains(p.id),
            pinOrder: _pins.contains(p.id)
                ? _pins.toList().indexOf(p.id).toDouble()
                : null,
            // The summary carries the folder, as live ones do, so the room
            // list changes and every inbox view recomputes.
            lowPriority: _folders[p.id] == Folder.low,
            muted: _muted.contains(p.id),
            archived: _folders[p.id] == Folder.archive,
            faces: const [],
            reactions: true,
          ),
        );
      }
    }
    return rows..sort(
      (a, b) => (b.lastTs ?? BigInt.zero).compareTo(a.lastTs ?? BigInt.zero),
    );
  });
  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) =>
      _timeline(roomId);

  /// The messages of [thread], or without one those of the chat.
  Stream<List<TimelineEntry>> _timeline(String roomId, [String? thread]) =>
      _watch(
        () => _events.values
            .expand((v) => v)
            .where((e) => e.roomId == roomId)
            .where(
              (e) => thread == null
                  ? e.threadRoot == null
                  : e.threadRoot == thread || (e.eventId ?? e.id) == thread,
            )
            .map(
              (e) => TimelineEntry(
                edited: false,
                readBy: e.readAt == null ? [] : ["@reader:example.org"],
                reactions: {
                  ...?_tapbackDemo[e.id]?.$1,
                  ?_reactions[(roomId, e.id)]: [userId()],
                },
                myReactions: [
                  ...?_tapbackDemo[e.id]?.$2.keys,
                  ?_reactions[(roomId, e.id)],
                ],
                reactionStates: {
                  for (final MapEntry(:key, :value)
                      in _tapbackDemo[e.id]?.$2.entries ??
                          <MapEntry<String, Tapback>>[])
                    key: value.step,
                  ?_reactions[(roomId, e.id)]: "sent",
                },
                reactionBridge: const {},
                tapbacks: _tapbackDemo[e.id]?.$2 ?? const {},
                delivery:
                    e.delivery == Delivery.received || unsent.contains(e.id)
                    ? null
                    : "sent",
                readReceipts: [
                  if (e.readAt case final t?)
                    ReadReceipt(
                      userId: "@reader:example.org",
                      ts: BigInt.from(t.millisecondsSinceEpoch),
                    ),
                ],
                id: e.id,
                sender: e.delivery != Delivery.received
                    ? userId()
                    : e.sender ?? '@${e.id.split('-').first}:example.org',
                senderName: e.senderName,
                senderAvatar: e.senderAvatar,
                body: e.body,
                ts: BigInt.from(e.time.millisecondsSinceEpoch),
                written: switch (e.written?.millisecondsSinceEpoch) {
                  final int ts? => BigInt.from(ts),
                  null => null,
                },
                isOwn: e.delivery != Delivery.received,
                agentJson: e.agentJson,
                agentParts: e.agentParts,
                poll: switch (e.poll) {
                  final Poll poll? => _voted(
                    _closed(poll, ended: _ended.contains((roomId, e.id))),
                    _votes[(roomId, e.id)],
                  ),
                  null => null,
                },
                kind: e.poll != null
                    ? "poll"
                    : e.geo != null
                    ? "location"
                    : e.media != null
                    ? ((e.media!.mimetype ?? "").startsWith("video/")
                          ? "video"
                          : "image")
                    : "text",
                media: e.media,
                share: e.share,
                eventId: e.eventId ?? e.id,
                replyTo: e.reply?.eventId,
                reply: e.reply,
                geoUri: e.geo,
                html: e.html,
                sendState: unsent.contains(e.id)
                    ? "failed"
                    : e.delivery != Delivery.received
                    ? "sent"
                    : null,
                threadRoot: e.threadRoot,
                thread: thread == null ? _summary(e) : null,
              ),
            )
            .where((t) => t.isOwn || !_ignored.contains(t.sender))
            .toList(),
      );

  /// The thread under [root], when it has replies.
  ThreadSummary? _summary(Event root) {
    final List<Event> replies = [
      for (final e in _events.values.expand((v) => v))
        if (e.roomId == root.roomId &&
            e.threadRoot == (root.eventId ?? root.id))
          e,
    ];
    if (replies.isEmpty) return null;
    final String other = _people
        .firstWhere((p) => p.routes.any((r) => r.roomId == root.roomId))
        .name;
    String sender(Event e) => _own(e)
        ? userId()
        : e.sender ?? "@${e.id.split("-").first}:example.org";
    String name(Event e) => _own(e) ? "Avery" : e.senderName ?? other;
    final Event last = replies.last;
    return ThreadSummary(
      count: replies.length,
      people: {
        for (final e in replies)
          sender(e): Typer(
            userId: sender(e),
            name: name(e),
            avatar: e.senderAvatar,
          ),
      }.values.take(3).toList(),
      latest: ThreadReply(
        eventId: last.eventId ?? last.id,
        sender: sender(last),
        senderName: name(last),
        body: last.media == null ? last.body : last.media!.caption ?? "Photo",
        ts: BigInt.from(last.time.millisecondsSinceEpoch),
      ),
    );
  }

  @override
  RoomMessages inThread(String root) => MockThread(this, root);

  @override
  Future<String?> threadOf({
    required String roomId,
    required String eventId,
  }) async => _events.values
      .expand((v) => v)
      .where((e) => e.roomId == roomId && (e.eventId ?? e.id) == eventId)
      .firstOrNull
      ?.threadRoot;

  /// Every read receipt sent for a thread: its room and root, and whether the
  /// receipt was private.
  final threadReads = <(String, String, bool)>[];

  @override
  Future<bool> paginateBack({
    required String roomId,
    required int count,
  }) async => true;
  @override
  Future<void> fillPreviews() async {}
  // Every preview chat is encrypted, so none is the server's to search.
  @override
  Future<MessageSearchPage> searchMessages({
    required List<String> rooms,
    required String term,
    String? nextBatch,
  }) async => const MessageSearchPage(hits: [], rooms: []);
  @override
  Future<void> recover({required String recoveryKey}) async =>
      throw UnsupportedError("Recovery is unavailable in preview.");
  @override
  Future<String?> ownAvatar() async => null;
  @override
  Future<E2eeStatus> e2EeStatus() async => const E2eeStatus(
    deviceId: "PREVIEW",
    recovery: "unknown",
    backup: "unknown",
    crossSigningComplete: false,
    deviceVerified: false,
    hasIdentity: true,
  );
  @override
  Stream<KeyUpload> keyUpload() =>
      Stream.value(const KeyUpload(state: KeyUploadState.done, left: 0));
  @override
  Future<RecoverySetup> setupRecovery({
    String? password,
    bool approved = false,
  }) async => throw UnsupportedError("Recovery is unavailable in preview.");
  // The preview has no other devices, no pushes, nothing kept on the device,
  // no history to recover, no sync to hold back and nothing to notify about.
  @override
  DeviceVerification? get verification => null;
  @override
  RoomStarter? get roomStarter => null;
  @override
  BridgeBots get bridgeBots => this;
  @override
  Future<List<OwnBridgeBot>> ownBridgeBots() async => const [];

  /// The networks whose bridge is down.
  List<BridgeDown> downBridges = const [];
  @override
  Future<List<BridgeDown>> bridgesDown() async => downBridges;
  @override
  Future<bool> onlyBotIn({
    required String roomId,
    required String userId,
  }) async => true;
  @override
  Future<String> botChat({required String userId}) async =>
      throw UnsupportedError("The preview has no homeserver.");
  @override
  Future<BotCommand> sendBotCommand({
    required String roomId,
    required String userId,
    required String command,
    required bool encrypted,
  }) async {
    await sendText(roomId: roomId, body: command);
    return BotCommand.sent;
  }

  @override
  RoomModerator? get moderator => null;
  @override
  bool get receivesPushes => false;
  @override
  bool get storesOnDevice => false;
  @override
  Future<List<int>?> historyProgress() async => null;
  @override
  void resumeAfterPaint() {}
  @override
  Stream<InAppNotice> get notices => const Stream.empty();
  @override
  Future<void> sendTyping({
    required String roomId,
    required bool typing,
  }) async {}
  @override
  Future<String?> newestEvent({required String roomId}) async => null;
  @override
  Future<void> markRead({
    required String roomId,
    bool private = false,
    String? upTo,
  }) async {
    for (final Contact p in _people) {
      if (p.routes.any((r) => r.roomId == roomId)) _unread[p.id] = 0;
    }
    _updates.add(null);
  }

  @override
  Future<void> reply({
    required String roomId,
    required String itemId,
    required String body,
  }) => sendText(roomId: roomId, body: body);
  @override
  Future<void> redact({required String roomId, required String itemId}) =>
      edit(roomId: roomId, itemId: itemId, body: "Message removed");
  final _ignored = <String>{};

  @override
  Stream<List<String>> ignoredUsers() =>
      _watch(() => _ignored.toList()..sort());

  @override
  Future<void> setIgnored({required String userId, required bool on}) async {
    on ? _ignored.add(userId) : _ignored.remove(userId);
    _updates.add(null);
  }

  /// What the preview's groups say about themselves.
  static const topics = {
    "!weekenders-matrix:example.org":
        "Saturday loops around the reservoir. Bring water.",
  };

  /// The topics as they are now; one taken away is empty.
  final _topics = <String, String>{...topics};

  /// Who was invited where, for tests: `(room, user)`.
  final invited = <(String, String)>[];

  /// A group can be renamed, given a topic and invited to. The preview's
  /// photos are bundled pictures, so it has no room photo to change, and
  /// all its chats are encrypted already.
  @override
  Future<RoomDetails> roomDetails({required String roomId}) async {
    final bool group = _people.any(
      (p) => p.kind != Kind.chats && p.routes.any((r) => r.roomId == roomId),
    );
    final String? topic = switch (_topics[roomId]) {
      null || "" => null,
      final String text => text,
    };
    return RoomDetails(
      topic: topic,
      topicText: group ? topic : null,
      canRename: group,
      canSetAvatar: false,
      canInvite: group,
      canSetTopic: group,
      canEncrypt: false,
    );
  }

  @override
  Stream<void> roomChanges({required String roomId}) => _watch(() {});

  @override
  Future<String?> setRoomTopic({
    required String roomId,
    required String topic,
    required String was,
  }) async {
    _topics[roomId] = topic;
    _updates.add(null);
    return null;
  }

  @override
  Future<void> enableEncryption({required String roomId}) =>
      throw UnsupportedError("The preview's chats are encrypted already");

  @override
  Future<String?> setRoomName({
    required String roomId,
    required String name,
    required String was,
  }) async {
    final int i = _people.indexWhere(
      (p) => p.routes.any((r) => r.roomId == roomId),
    );
    final Contact p = _people[i];
    _people[i] = p.copyWith(name: name.trim());
    _updates.add(null);
    return null;
  }

  @override
  Future<void> setRoomAvatar({
    required String roomId,
    required List<int> bytes,
  }) => throw UnsupportedError("The preview has no room photos");

  @override
  Future<void> inviteToRoom({
    required String roomId,
    required String userId,
  }) async => invited.add((roomId, userId));

  /// What is pinned in each room, by event ID, in the order pinned.
  final _pinnedIn = <String, List<String>>{};

  /// Anyone may pin in a group; a chat between two people has no use for it.
  @override
  Stream<RoomPins> pins({required String roomId}) => _watch(() {
    final List<String> pinned = _pinnedIn[roomId] ?? const <String>[];
    final List<PinnedMessage> messages = [
      for (final e in _events.values.expand((v) => v))
        if (e.roomId == roomId && pinned.contains(e.eventId ?? e.id))
          PinnedMessage(
            eventId: e.eventId ?? e.id,
            sender: e.delivery != Delivery.received
                ? userId()
                : e.sender ?? "@${e.id.split("-").first}:example.org",
            senderName: e.senderName,
            isOwn: e.delivery != Delivery.received,
            body: e.media != null ? "Photo" : e.body,
            text: e.media != null ? null : e.body,
            ts: BigInt.from(e.time.millisecondsSinceEpoch),
          ),
    ]..sort((a, b) => a.ts.compareTo(b.ts));
    return RoomPins(
      messages: messages,
      canPin: _people.any(
        (p) => p.kind != Kind.chats && p.routes.any((r) => r.roomId == roomId),
      ),
    );
  });

  @override
  Future<void> setPinned({
    required String roomId,
    required String eventId,
    required bool on,
  }) async {
    final List<String> pinned = _pinnedIn.putIfAbsent(roomId, () => [])
      ..remove(eventId);
    if (on) pinned.add(eventId);
    _updates.add(null);
  }

  /// What each person's server says of them. The preview has none.
  final _presence = <String, PersonPresence>{};

  /// Sets what [userId]'s server says of them, or takes it away.
  void setPresence(String userId, PersonPresence? presence) {
    presence == null ? _presence.remove(userId) : _presence[userId] = presence;
    _updates.add(null);
  }

  /// Someone this account ignores has no presence, as in the core.
  @override
  Stream<PersonPresence?> presence({required String userId}) =>
      _watch(() => _ignored.contains(userId) ? null : _presence[userId]);

  /// Rooms that were upgraded, old to new. The preview has none of its own.
  final _movedTo = <String, String>{};

  /// The upgraded rooms whose new room was joined, for tests.
  final followed = <String>[];

  /// The chat that joining an upgraded room's new one brings, for tests.
  Contact? arriving;

  /// Upgraded rooms whose new room does not say it replaced them, for tests.
  final unconfirmed = <String>{};

  /// Upgrades [roomId] to the room [to], as its admin would.
  void moveRoom(String roomId, {required String to}) {
    _movedTo[roomId] = to;
    _updates.add(null);
  }

  @override
  Stream<RoomMove?> roomMove({required String roomId}) =>
      _watch(() => _moveOf(roomId));

  RoomMove? _moveOf(String roomId) {
    final String? to = _movedTo[roomId];
    if (to == null) return null;
    final bool joined =
        followed.contains(roomId) ||
        _people.any((p) => p.routes.any((r) => r.roomId == to));
    return RoomMove(
      successor: to,
      joined: joined,
      linked: joined && !unconfirmed.contains(roomId),
    );
  }

  @override
  Future<String> joinSuccessor({
    required String roomId,
    required String confirmed,
  }) async {
    final RoomMove? now = _moveOf(roomId);
    if (now == null) throw StateError("This chat has not moved");
    final String to = now.successor;
    if (to != confirmed) throw SuccessorChanged(now);
    followed.add(roomId);
    if (arriving case final chat?) {
      _people.add(chat);
      _events[chat.id] = [];
      _unread[chat.id] = 0;
    }
    _updates.add(null);
    return to;
  }

  @override
  Future<void> leaveRoom({required String roomId}) async {
    _left.add(roomId);
    final int i = _people.indexWhere(
      (p) => p.routes.any((r) => r.roomId == roomId),
    );
    final Contact p = _people[i];
    final List<Endpoint> rest = [
      for (final r in p.routes)
        if (r.roomId != roomId) r,
    ];
    if (rest.isEmpty) {
      _people.removeAt(i);
    } else {
      _people[i] = p.copyWith(routes: rest);
    }
    _updates.add(null);
  }

  @override
  Future<void> hideForMe({
    required String roomId,
    required String itemId,
  }) async {
    for (final List<Event> events in _events.values) {
      events.removeWhere((e) => e.roomId == roomId && e.id == itemId);
    }
    _updates.add(null);
  }

  @override
  Future<void> retry({required String roomId, required String itemId}) async {}
  @override
  Future<void> retryReaction({
    required String roomId,
    required String itemId,
    required String key,
  }) async {}
  @override
  Future<void> sendMedia({
    required String roomId,
    required List<int> bytes,
    required String filename,
    required String mimetype,
    String? caption,
    int? width,
    int? height,
    int? durationMs,
    List<double>? waveform,
    MediaThumbnail? thumbnail,
    String? replyTo,
  }) async =>
      throw UnsupportedError("Media sending is unavailable in preview.");

  /// Previews for the demo articles; anything else has none.
  @override
  Future<LinkPreview?> linkPreview({
    required http.Client client,
    required String url,
    String? shown,
  }) async {
    final Uri uri = Uri.parse(url);
    if (uri.host != "www.androidauthority.com") return null;
    return LinkPreview(
      url: Uri.parse(url.split("?").first),
      removed: [...uri.queryParameters.keys],
      title:
          "Google Messages for web could get a new UI, RCS group "
          "controls, and mentions",
      siteName: "Android Authority",
      image: Uint8List.fromList(await mediaBytes(source: "launch")),
    );
  }

  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) async => (await rootBundle.load(
    "assets/media/${source.contains(".") ? source : "$source.jpg"}",
  )).buffer.asUint8List();

  @override
  Future<void> edit({
    required String roomId,
    required String itemId,
    required String body,
  }) async {
    for (final List<Event> events in _events.values) {
      final int i = events.indexWhere(
        (e) => e.roomId == roomId && e.id == itemId,
      );
      if (i < 0) continue;
      final Event e = events[i];
      events[i] = e.copyWith(body: body.trim(), kind: "text", edited: false);
    }
    _updates.add(null);
  }

  @override
  Future<void> sendText({required String roomId, required String body}) async =>
      post(roomId, body);

  @override
  Future<void> sendLocation({
    required String roomId,
    required String body,
    required String geoUri,
  }) async => post(roomId, body, geo: geoUri);

  @override
  Future<void> sendPoll({
    required String roomId,
    required PollDraft poll,
  }) async => post(roomId, poll.question, poll: _pollOf(poll));

  @override
  Future<void> forward({
    required String roomId,
    required String itemId,
    required String toRoom,
  }) async {
    final Event e = _events.values
        .expand((events) => events)
        .firstWhere((e) => e.roomId == roomId && e.id == itemId);
    post(toRoom, e.body, geo: e.geo, media: e.media);
  }

  /// Adds a message to the room, or to the [thread] in it: this account's, or
  /// the other person's when not [own]. Returns its ID.
  String post(
    String roomId,
    String body, {
    String? geo,
    Poll? poll,
    MediaInfo? media,
    String? thread,
    ReplyQuote? quote,
    DateTime? time,
    bool own = true,
  }) {
    final Contact p = _people.singleWhere(
      (p) => p.routes.any((e) => e.roomId == roomId),
    );
    if (body.trim().isEmpty && media == null) return "";
    // Activity brings an archived chat back, as in Beeper.
    if (_folders[p.id] == Folder.archive) _folders.remove(p.id);
    final transactionId = "preview-${_sequence++}";
    // Fixtures run on a 09:42 demo clock, so new messages always follow the seed.
    final DateTime last = _events.values
        .map((v) => v.last.time)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    _events[p.id]!.add(
      Event(
        id: transactionId,
        roomId: roomId,
        time: time ?? last.add(const Duration(minutes: 1)),
        body: body.trim(),
        delivery: own ? Delivery.sent : Delivery.received,
        sender: own ? null : "@${p.id}:example.org",
        geo: geo,
        poll: poll,
        media: media,
        reply: quote,
        threadRoot: thread,
      ),
    );
    _updates.add(null);
    return transactionId;
  }
}

Poll _pollOf(PollDraft poll) => Poll(
  question: poll.question,
  answers: [
    for (final (i, text) in poll.answers.indexed)
      PollAnswer(id: "${i + 1}", text: text, voters: const [], mine: false),
  ],
  maxSelections: poll.maxSelections,
  revealed: poll.disclosed,
  ended: false,
);

/// One thread of a [MockLoom] (#236). Its messages are the session's own, so
/// what acts on one of them goes there.
class MockThread implements RoomMessages, Forwarding {
  const new(this.loom, this.root);
  final MockLoom loom;
  final String root;

  @override
  Future<void> forward({
    required String roomId,
    required String itemId,
    required String toRoom,
  }) => loom.forward(roomId: roomId, itemId: itemId, toRoom: toRoom);

  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) =>
      loom._timeline(roomId, root);

  @override
  Future<bool> paginateBack({
    required String roomId,
    required int count,
  }) async => true;

  @override
  Future<void> sendText({required String roomId, required String body}) async =>
      loom.post(roomId, body, thread: root);

  @override
  Future<void> sendLocation({
    required String roomId,
    required String body,
    required String geoUri,
  }) async => loom.post(roomId, body, geo: geoUri, thread: root);

  @override
  Future<void> sendPoll({
    required String roomId,
    required PollDraft poll,
  }) async =>
      loom.post(roomId, poll.question, poll: _pollOf(poll), thread: root);

  @override
  Future<void> reply({
    required String roomId,
    required String itemId,
    required String body,
  }) => sendText(roomId: roomId, body: body);

  @override
  Future<void> sendMedia({
    required String roomId,
    required List<int> bytes,
    required String filename,
    required String mimetype,
    String? caption,
    int? width,
    int? height,
    int? durationMs,
    List<double>? waveform,
    MediaThumbnail? thumbnail,
    String? replyTo,
  }) => loom.sendMedia(
    roomId: roomId,
    bytes: bytes,
    filename: filename,
    mimetype: mimetype,
  );

  @override
  Future<void> markRead({
    required String roomId,
    bool private = false,
    String? upTo,
  }) async => loom.threadReads.add((roomId, root, private));

  @override
  Future<void> react({
    required String roomId,
    required String itemId,
    required String key,
  }) => loom.react(roomId: roomId, itemId: itemId, key: key);

  @override
  Future<void> edit({
    required String roomId,
    required String itemId,
    required String body,
  }) => loom.edit(roomId: roomId, itemId: itemId, body: body);

  @override
  Future<void> vote({
    required String roomId,
    required String itemId,
    required List<String> answers,
  }) => loom.vote(roomId: roomId, itemId: itemId, answers: answers);

  @override
  Future<void> endPoll({required String roomId, required String itemId}) =>
      loom.endPoll(roomId: roomId, itemId: itemId);

  @override
  Future<void> hideForMe({required String roomId, required String itemId}) =>
      loom.hideForMe(roomId: roomId, itemId: itemId);

  @override
  Future<void> redact({required String roomId, required String itemId}) =>
      loom.redact(roomId: roomId, itemId: itemId);

  @override
  Future<void> retry({required String roomId, required String itemId}) =>
      loom.retry(roomId: roomId, itemId: itemId);

  @override
  Future<void> retryReaction({
    required String roomId,
    required String itemId,
    required String key,
  }) => loom.retryReaction(roomId: roomId, itemId: itemId, key: key);
}
