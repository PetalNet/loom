import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/conversation/domain/sms_reactions.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";

void main() {
  const who = "@ann:example.org";
  const heart = "\u200a\u200b❤️\u200b to “\u200aMeet at six\u200a”\u200a";
  Event message(String id, String body) => Event(
    id: id,
    eventId: id,
    roomId: "!voice:example.org",
    body: body,
    delivery: .received,
    sender: who,
    time: DateTime.utc(2027, 1, 1, 0, 0, int.parse(id)),
  );
  final Event original = message(
    "1",
    "Meet at six",
  ).copyWith(delivery: .sent, sender: "@me:example.org");
  final Event sms = message("3", heart);
  List<Event> show(List<Event> events) => hydrateSmsReactions(.voice, events);
  test(
    "Google Voice restores the sender and leaves the stored messages alone",
    () {
      final List<Event> result = show([original, sms]);
      check(result.single.reactions["❤️"]).isNotNull().deepEquals([who]);
      check(original.reactions).isEmpty();
    },
  );
  test("a native reaction is never counted twice", () {
    final Event reacted = original.copyWith(
      reactions: {
        "❤️": [who],
      },
    );
    check(show([reacted, sms]).single.reactions["❤️"])
        .isNotNull()
        .deepEquals([who]);
  });
  test("an empty quote needs an explicit target", () {
    final Event empty = sms.copyWith(body: "\u200a\u200b❤️\u200b to “\u200a”");
    check(show([original, empty])).length.equals(2);
    final Event reply = empty.copyWith(
      reply: const ReplyQuote(
        eventId: "1",
        sender: "@me:example.org",
        body: "Meet at six",
      ),
    );
    check(show([original, reply]).single.reactions["❤️"])
        .isNotNull()
        .deepEquals([who]);
  });
  test("duplicate quotes, missing targets and other networks stay visible", () {
    check(show([original, original.copyWith(id: "2", eventId: "2"), sms]))
        .length
        .equals(3);
    check(show([sms, original])).length.equals(2);
    check(hydrateSmsReactions(.matrix, [original, sms])).length.equals(2);
    check(show([original, sms.copyWith(roomId: "!elsewhere:example.org")]))
        .length
        .equals(2);
    check(
      show([
        original,
        sms.copyWith(
          reply: const ReplyQuote(
            eventId: "9",
            sender: who,
            body: "Meet at six",
          ),
        ),
      ]),
    ).length.equals(2);
  });
  test("Apple tapbacks can change and be removed without touching native reactions", () {
    final Event liked = message("2", 'Liked "Meet at six"');
    final Event loved = message("3", "Loved “Meet at six”");
    final Event removed = message("4", "Removed a heart from “Meet at six”");
    final Event target = original.copyWith(
      reactions: {
        "🔥": [who],
      },
    );
    check(show([target, liked, loved]).single.reactions).deepEquals({
      "🔥": [who],
      "❤️": [who],
    });
    check(show([target, liked, loved, removed]).single.reactions)
        .deepEquals(target.reactions);
  });
  test("ordinary prose, extra text and multiple emoji stay visible", () {
    for (final body in [
      "Back to “Meet at six”",
      "❤️❤️ to “Meet at six”",
      "$heart too",
      "Loved “Meet at six” yesterday",
    ]) {
      check(show([original, sms.copyWith(body: body)])).length.equals(2);
    }
  });
  test("joined emoji and multiline quotes survive intact", () {
    check(
      show([
        original.copyWith(body: "a\nb"),
        sms.copyWith(body: "👩🏽‍🚀 to “a\nb”"),
      ]).single.reactions["👩🏽‍🚀"],
    ).isNotNull().deepEquals([who]);
  });
}
