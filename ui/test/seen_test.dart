import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/conversation/application/seen.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";

// The rule for when a chat counts as read (#236), as docs/threads.md has it.
void main() {
  const room = "!garden:example.org";
  const me = "@me:example.org";
  const ThreadRef tools = (room: room, root: r"$tools");
  const ThreadRef seeds = (room: room, root: r"$seeds");

  /// A message sent at [ts], with the latest reply of its thread at [reply].
  Event message(String id, int ts, {int? reply, String by = "@pell:x.org"}) =>
      Event(
        id: id,
        eventId: "\$$id",
        roomId: room,
        time: DateTime.fromMillisecondsSinceEpoch(ts),
        body: id,
        delivery: Delivery.received,
        thread: reply == null
            ? null
            : ThreadSummary(
                count: 1,
                people: const [],
                latest: ThreadReply(
                  eventId: "\$$id-$reply",
                  sender: by,
                  body: "",
                  ts: BigInt.from(reply),
                ),
              ),
      );

  test("a chat is read once its messages and every thread were seen", () {
    final seen = SeenUpTo.of(MockLoom())..readChat(room, 20, r"$seeds");
    int? now(List<Event> events) => seen.unmarked(room, events, me);
    check(now([message("tools", 10, reply: 15), message("seeds", 20)]))
        .isNull();
    // Two threads have something new.
    final List<Event> events = [
      message("tools", 10, reply: 30),
      message("seeds", 20, reply: 40),
    ];
    seen.seeThread(tools, 30);
    check(now(events)).isNull();
    seen.seeThread(seeds, 40);
    check(now(events)).equals(40);
    // A message nobody saw, whatever its time says.
    check(now([...events, message("late", 5)])).isNull();
    // Marked read, there is nothing left to mark.
    seen.readChat(room, 40, r"$seeds");
    check(now(events)).isNull();
    // An answer of one's own needs no seeing.
    check(now([message("tools", 10, reply: 50, by: me), events.last])).isNull();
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
