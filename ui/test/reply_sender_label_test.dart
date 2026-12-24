import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/domain/sender_label.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/contacts.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

Event _event(
  String id, {
  required String roomId,
  String? sender,
  String? senderName,
  bool own = false,
  ReplyQuote? reply,
}) => (
  id: id,
  roomId: roomId,
  eventId: id,
  body: id,
  time: DateTime(2026),
  delivery: own ? Delivery.sent : Delivery.received,
  written: null,
  uploadPercent: null,
  readAt: null,
  media: null,
  geo: null,
  html: null,
  reply: reply,
  sender: sender,
  senderName: senderName,
  senderAvatar: null,
  kind: "text",
  edited: false,
  readers: const [],
  reactions: const {},
  myReactions: const {},
  tapbacks: const {},
  rejected: null,
);

void main() {
  test(
    "formatSenderId never strips tel: or mailto: handles to their scheme",
    () {
      check(formatSenderId("tel:+15551234567")).equals("+15551234567");
      check(formatSenderId("TEL:+15551234567")).equals("+15551234567");
      check(formatSenderId("mailto:alice@example.org"))
          .equals("alice@example.org");
      check(formatSenderId("MAILTO:alice@example.org"))
          .equals("alice@example.org");
      check(formatSenderId("@theo:example.org")).equals("theo");
      check(formatSenderId("tel:")).equals("");
      check(formatSenderId("mailto:")).equals("");
      check(formatSenderId(null)).equals("");
    },
  );

  test("eventSenderLabel preserves display names and cleans raw handles", () {
    check(
      eventSenderLabel(
        _event("a", roomId: "!r", sender: "tel:+15551234567"),
      ),
    ).equals("+15551234567");
    check(
      eventSenderLabel(
        _event("b", roomId: "!r", sender: "mailto:alice@example.org"),
      ),
    ).equals("alice@example.org");
    check(
      eventSenderLabel(
        _event(
          "c",
          roomId: "!r",
          sender: "tel:+15551234567",
          senderName: "tel:+15551234567",
        ),
      ),
    ).equals("+15551234567");
    check(
      eventSenderLabel(
        _event(
          "d",
          roomId: "!r",
          sender: "@parker:example.org",
          senderName: "@parker",
        ),
      ),
    ).equals("@parker");
  });

  test(
    "replyQuoteSenderName resolves contact names, cleaned handles, and self",
    () {
      const me = "@me:example.org";
      const telQuote = ReplyQuote(
        eventId: "m1",
        sender: "tel:+15551234567",
        body: "I'm doing cross stitch",
      );
      const mailtoQuote = ReplyQuote(
        eventId: "m2",
        sender: "mailto:alex@example.org",
        body: "See you soon",
      );

      // 1:1 DM with a saved contact resolves to their display name.
      check(
        replyQuoteSenderName(
          telQuote,
          me: me,
          groupRoom: false,
          peerName: "Maya Chen",
        ),
      ).equals("Maya Chen");

      // 1:1 DM without a contact name falls back to the cleaned phone/email,
      // never "tel" or "mailto".
      check(
        replyQuoteSenderName(
          telQuote,
          me: me,
          groupRoom: false,
        ),
      ).equals("+15551234567");
      check(
        replyQuoteSenderName(
          mailtoQuote,
          me: me,
          groupRoom: false,
        ),
      ).equals("alex@example.org");

      // Own messages omit the sender header (aligned as yours).
      check(
        replyQuoteSenderName(
          const ReplyQuote(eventId: "m3", sender: me, body: "Mine"),
          me: me,
          groupRoom: false,
          peerName: "Maya Chen",
        ),
      ).isNull();

      // Group chats never substitute the group's title for a member.
      check(
        replyQuoteSenderName(
          telQuote,
          me: me,
          groupRoom: true,
          peerName: "Weekenders",
        ),
      ).equals("+15551234567");
      check(
        replyQuoteSenderName(
          telQuote,
          me: me,
          groupRoom: true,
          original: _event(
            "m1",
            roomId: "!g",
            sender: "tel:+15551234567",
            senderName: "Maya Chen",
          ),
          peerName: "Weekenders",
        ),
      ).equals("Maya Chen");
      check(
        replyQuoteSenderName(
          const ReplyQuote(
            eventId: "m4",
            sender: "@theo:example.org",
            senderName: "Theo Ellis",
            body: "Hi",
          ),
          me: me,
          groupRoom: true,
          peerName: "Weekenders",
        ),
      ).equals("Theo Ellis");
    },
  );

  test(
    "replyBarSenderName maps own to You and DM Apple handles to contact name",
    () {
      check(
        replyBarSenderName(
          _event("own", roomId: "!dm", sender: "@me:example.org", own: true),
          groupRoom: false,
          peerName: "Maya Chen",
        ),
      ).equals("You");
      check(
        replyBarSenderName(
          _event(
            "peer",
            roomId: "!dm",
            sender: "tel:+15551234567",
            senderName: "+15551234567",
          ),
          groupRoom: false,
          peerName: "Maya Chen",
        ),
      ).equals("Maya Chen");
      check(
        replyBarSenderName(
          _event("nameless", roomId: "!dm"),
          groupRoom: false,
          peerName: "Maya Chen",
        ),
      ).isNull();
      check(
        replyBarSenderName(
          _event(
            "group",
            roomId: "!g",
            sender: "tel:+15551234567",
            senderName: "+15551234567",
          ),
          groupRoom: true,
          peerName: "Weekenders",
        ),
      ).equals("+15551234567");
    },
  );

  test(
    "OpenBubbles localEvents populates reply senderName without tel:/mailto:",
    () {
      const me = "@me:example.org";
      const phoneRoute = (
        sender: "mailto:me@example.org",
        peer: "tel:+15551234567",
      );
      const emailRoute = (
        sender: "mailto:me@example.org",
        peer: "mailto:alex@example.org",
      );
      final rows = <String, Wire>{
        "peer-msg": {
          "mine": false,
          "time": 1,
          "text": "I'm doing cross stitch",
        },
        "own-msg": {
          "mine": true,
          "time": 2,
          "text": "Nice!",
        },
        "reply-to-peer": {
          "mine": true,
          "time": 3,
          "text": "Show me!",
          "replyTo": "peer-msg",
        },
        "reply-to-own": {
          "mine": false,
          "time": 4,
          "text": "Thanks!",
          "replyTo": "own-msg",
        },
      };

      final phoneEvents = localEvents(
        me,
        localRoomId(phoneRoute, null),
        phoneRoute,
        rows,
      );
      check(phoneEvents[2].reply!.sender).equals("tel:+15551234567");
      check(phoneEvents[2].reply!.senderName).equals("+15551234567");
      check(phoneEvents[3].reply!.sender).equals(me);
      check(phoneEvents[3].reply!.senderName).isNull();

      final emailEvents = localEvents(
        me,
        localRoomId(emailRoute, null),
        emailRoute,
        rows,
      );
      check(emailEvents[2].reply!.sender).equals("mailto:alex@example.org");
      check(emailEvents[2].reply!.senderName).equals("alex@example.org");
    },
  );

  testWidgets("iMessage tel: reply quote shows contact name, never 'tel'", (
    t,
  ) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    final session = MockLoom();
    final person = session.book.contacts.firstWhere((p) => p.id == "ines");
    final room = person.routes.first.roomId;
    final events = [
      _event(
        "orig",
        roomId: room,
        sender: "tel:+15551234567",
        senderName: "+15551234567",
      ),
      _event("between", roomId: room, sender: session.userId(), own: true),
      _event(
        "reply",
        roomId: room,
        sender: session.userId(),
        own: true,
        reply: const ReplyQuote(
          eventId: "orig",
          sender: "tel:+15551234567",
          body: "I'm doing cross stitch",
        ),
      ),
    ];

    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(session),
          mergedConversationProvider(
            session,
            person.id,
          ).overrideWithValue(AsyncData(events.toIList())),
        ],
        child: MaterialApp(
          home: Conversation(
            session: session,
            person: person,
            initialRoom: room,
            tick: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();

    final quote = find.byType(ReplyQuoteView);
    check(quote).findsOne();
    check(
      find.descendant(of: quote, matching: find.text("I'm doing cross stitch")),
    ).findsOne();
    check(
      find.descendant(of: quote, matching: find.text(person.name)),
    ).findsOne();
    check(find.descendant(of: quote, matching: find.text("tel")))
        .findsNothing();
  });
}
