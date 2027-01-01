import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/conversation/domain/piece_history.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";

void main() {
  Event item(
    String event,
    int rev, {
    String sender = "@desk:x",
    String room = "!r:x",
    bool move = false,
    int? base,
  }) => Event(
    id: event,
    eventId: event,
    sender: sender,
    roomId: room,
    body: "Seats",
    time: DateTime.utc(2026),
    delivery: Delivery.received,
    agentParts: jsonEncode({
      "dev.petalnet.loom.ui": {
        "v": 1,
        "piece": "table",
        "id": "results",
        "rev": rev,
        "move": move,
        "base_rev": base,
        if (rev == 1)
          "data": {
            "rows": [1],
          }
        else
          "patch": [
            {"op": "add", "path": "/rows/-", "value": rev},
          ],
      },
    }),
  );

  test(
    "revisions stay with a trusted sender and room and only move explicitly",
    () {
      final index = PieceIndex(
        [
          item("home", 1),
          item("ignored", 1, sender: "@unknown:x"),
          item("disabled", 1, room: "!private:x"),
          item("other", 2, base: 1, sender: "@other:x"),
          item("update", 2, base: 1),
          item("stale", 3, base: 1),
          item("new", 3, base: 2, move: true),
        ],
        enabled: (r) => r == "!r:x",
        trusted: (s) => s != "@unknown:x",
      );
      final PieceHistory history = index.histories.values.single;
      check(history.home.event).equals("new");
      check(history.current.data["rows"] as List<Object?>)
          .deepEquals([1, 2, 3]);
      check(history.versions.first.data["rows"] as List<Object?>)
          .deepEquals([1]);
      check(index.links.length).equals(3);
      check(index.errors.values.toList())
          .deepEquals(["stale_update", "stale_update"]);
    },
  );
}
