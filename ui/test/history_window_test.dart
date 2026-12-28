import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/conversation/domain/history_window.dart";

void main() {
  DateTime day(int d) => DateTime.utc(2026, 3, d);
  RoomReach room({
    DateTime? oldest,
    DateTime? latest,
    bool atStart = false,
    bool failed = false,
  }) => (
    room: "!r:x",
    oldest: oldest,
    latest: latest,
    atStart: atStart,
    failed: failed,
  );

  test("the edge is the newest of the oldest loaded events", () {
    check(historyEdge([room(oldest: day(9)), room(oldest: day(2))]))
        .equals(day(9));
  });

  test("a room read to its start holds nothing back", () {
    check(
      historyEdge([room(oldest: day(9), atStart: true), room(oldest: day(2))]),
    ).equals(day(2));
  });

  test("a room that failed holds nothing back", () {
    check(
      historyEdge([room(oldest: day(9), failed: true), room(oldest: day(2))]),
    ).equals(day(2));
  });

  test("a quiet room not loaded stops history at its newest message", () {
    check(
      historyEdge([room(oldest: day(2)), room(latest: day(5))], shown: day(9)),
    ).equals(day(5));
  });

  test("a recent room not loaded takes back nothing that shows", () {
    check(
      historyEdge([room(oldest: day(5)), room(latest: day(20))], shown: day(5)),
    ).equals(day(5));
  });

  test("the edge does not move forward under someone reading", () {
    check(historyEdge([room(oldest: day(9))], shown: day(4), reading: true))
        .equals(day(4));
    check(historyEdge([room(oldest: day(9))], shown: day(4))).equals(day(9));
  });

  test("a room holds the edge until it has loaded past it", () {
    check(holdsEdge(room(oldest: day(9)), day(9))).isTrue();
    check(holdsEdge(room(oldest: day(2)), day(9))).isFalse();
    check(holdsEdge(room(latest: day(2)), day(9))).isFalse();
    check(holdsEdge(room(), day(9))).isTrue();
    check(holdsEdge(room(oldest: day(9), atStart: true), day(9))).isFalse();
  });
}
