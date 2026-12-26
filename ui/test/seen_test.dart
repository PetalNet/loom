import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/conversation/application/seen.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";

// The rule for when a chat counts as read (#236), as docs/threads.md has it.
void main() {
  const room = "!garden:example.org";
  const me = "@me:example.org";

  /// A message sent at [ts], with the latest reply of its thread at [reply].
  Event message(String name, int ts, {int? reply, String? id, int count = 1}) =>
      Event(
        id: name,
        eventId: "\$$name",
        roomId: room,
        time: DateTime.fromMillisecondsSinceEpoch(ts),
        body: name,
        delivery: Delivery.received,
        thread: reply == null
            ? null
            : ThreadSummary(
                count: count,
                people: const [],
                latest: ThreadReply(
                  eventId: "\$${id ?? "$name-$reply"}",
                  sender: "@pell:x.org",
                  body: "",
                  ts: BigInt.from(reply),
                ),
              ),
      );

  final Event late = message("tools", 10, reply: 12, id: "late", count: 2);

  test("a chat is read once its messages and every thread were seen", () {
    final seen = SeenUpTo.of(MockLoom());
    bool now(List<Event> events) => seen.unmarked(room, events, me);
    final List<Event> before = [
      message("tools", 10, reply: 15),
      message("seeds", 20),
    ];
    seen.openChat(room, 20, before, all: true);
    check(now(before)).isFalse();
    // Two threads have something new.
    final List<Event> events = [
      message("tools", 10, reply: 30),
      message("seeds", 20, reply: 40),
    ];
    final [ThreadNews tools, ThreadNews seeds] = threadNews(
      events,
      me,
    ).toList();
    seen.seeThread(tools);
    check(now(events)).isFalse();
    seen.seeThread(seeds);
    check(now(events)).isTrue();
    // A message nobody saw, whatever its time says.
    check(now([...events, message("late", 5)])).isFalse();
    // Marked read, there is nothing left to mark.
    seen.readChat(room, events, me);
    check(now(events)).isFalse();
  });

  test("a reply is told by its ID, and one uncovered by a deletion is old", () {
    final seen = SeenUpTo.of(MockLoom())
      ..openChat(room, 20, [message("tools", 10, reply: 15)], all: true);
    ThreadNews of(Event e) => threadNews([e], me).single;
    check(seen.saw(of(message("tools", 10, reply: 15)))).isTrue();
    check(seen.saw(of(late))).isFalse();
    check(seen.saw(of(message("tools", 10, reply: 12, id: "older")))).isTrue();
  });

  test("what was seen under Ghost Mode alone holds the chat back", () {
    final seen = SeenUpTo.of(MockLoom());
    final List<Event> before = [message("tools", 10), message("seeds", 20)];
    seen.openChat(room, 20, before, all: true);
    final List<Event> events = [
      message("tools", 10, reply: 30),
      message("seeds", 20, reply: 40),
    ];
    final [ThreadNews tools, ThreadNews seeds] = threadNews(
      events,
      me,
    ).toList();
    seen
      ..peekThread(seeds)
      ..peekChat(room, events, me)
      ..seeThread(tools);
    check(seen.unmarked(room, events, me)).isFalse();
    check(seen.fresh(room, events, me)).isFalse();
    check(seen.fresh(room, [...events, message("new", 50)], me)).isTrue();
    seen.release(room);
    check(seen.peekedReply(seeds)).isFalse();
  });

  test("a late reply is new though a deletion made room for it", () {
    final List<Event> two = [message("tools", 10, reply: 15, count: 2)];
    final seen = SeenUpTo.of(MockLoom())
      ..openChat(room, 20, two, all: true)
      ..seeThread(threadNews(two, me).single);
    bool saw(Event e) {
      seen.follow([e]);
      return seen.saw(threadNews([e], me).single);
    }

    check(saw(message("tools", 10, reply: 11, id: "older"))).isTrue();
    check(saw(late)).isFalse();
  });

  test("a chat not known to be read yet has nothing new after a peek", () {
    final seen = SeenUpTo.of(MockLoom());
    final List<Event> events = [
      message("tools", 10, reply: 30),
      message("seeds", 20),
    ];
    seen.peekThread(threadNews(events, me).single);
    check(seen.fresh(room, events, me)).isFalse();
    check(seen.fresh(room, events, me)).isFalse();
    check(seen.fresh(room, [...events, message("new", 50)], me)).isTrue();
  });

  test("reading the chat does not move what was there at a peek", () {
    final List<Event> before = [message("tools", 10, reply: 30)];
    final seen = SeenUpTo.of(MockLoom())
      ..openChat(room, 40, before, all: true)
      ..peekThread(threadNews(before, me).single);
    final List<Event> after = [...before, message("new", 50)];
    seen.readChat(room, after, me);
    check(seen.fresh(room, after, me)).isTrue();
  });

  test("how far a chat was read, from the marker or by counting back", () {
    final List<Event> events = [
      message("tools", 10, reply: 35),
      message("seeds", 20, reply: 25),
      message("last", 30),
    ];
    int at(int unread, [ReadMarker? marker]) =>
        readAtOpening(events, room, me, unread: unread, marker: marker);
    check(at(0)).equals(35);
    check(at(1, (eventId: r"$seeds", time: null))).equals(20);
    check(at(1, (eventId: r"$seeds-25", time: null))).equals(25);
    check(at(1, (eventId: r"$else", time: DateTime(2026))))
        .equals(DateTime(2026).millisecondsSinceEpoch);
    check(at(2)).equals(25);
    check(at(9)).equals(9);
  });
}
