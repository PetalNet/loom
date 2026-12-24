import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/app/theme.dart";
import "package:loom_ui_shell/src/features/conversation/domain/room_events.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/tapback.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

void main() {
  const me = "@me:example.org";
  const ines = "@ines:example.org";
  const theo = "@theo:example.org";
  final cs = theme(night: true).colorScheme;

  Event on({
    required bool own,
    String id = "e",
    String roomId = "room",
    String? sender,
    Map<String, List<String>> reactions = const {},
    Map<String, String> mine = const {},
    List<ReadReceipt> readers = const [],
  }) => (
    roomId: roomId,
    id: id,
    eventId: id,
    body: "",
    time: DateTime(2026),
    delivery: own ? Delivery.sent : Delivery.received,
    written: null,
    uploadPercent: null,
    readAt: null,
    reactions: reactions,
    media: null,
    reply: null,
    readers: readers,
    rejected: null,
    myReactions: mine,
    tapbacks: {},
    geo: null,
    html: null,
    sender: sender ?? (own ? me : ines),
    senderName: null,
    senderAvatar: null,
    kind: "text",
    edited: false,
  );

  Color fill(Event e, String key) =>
      tapbackFill(cs, tapbacksOf(e).firstWhere((t) => t.key == key));

  test("someone else's reaction uses neutral tonal surface, never mine", () {
    final e = on(
      own: true,
      reactions: {
        "❤️": [ines],
      },
    );
    check(fill(e, "❤️")).equals(cs.surfaceContainerHigh);
    check(fill(e, "❤️")).not((it) => it.equals(cs.primary));
    check(fill(e, "❤️")).not((it) => it.equals(cs.primaryContainer));
  });

  test("my reaction uses primaryContainer, failed uses errorContainer", () {
    final ok = on(
      own: false,
      reactions: {
        "👍": [me],
      },
      mine: {"👍": "sent"},
    );
    check(fill(ok, "👍")).equals(cs.primaryContainer);

    final bad = on(
      own: false,
      reactions: {
        "👍": [me],
      },
      mine: {"👍": "failed_permanent"},
    );
    check(fill(bad, "👍")).equals(cs.errorContainer);
  });

  test("several reactors stay neutral until mine is among them", () {
    final e = on(
      own: true,
      reactions: {
        "😂": [theo, ines],
        "👍": [ines, me],
      },
      mine: {"👍": "sent"},
    );
    check(fill(e, "😂")).equals(cs.surfaceContainerHigh);
    check(fill(e, "👍")).equals(cs.primaryContainer);
  });

  test(
    "group seenAt attaches receipts to incoming messages & skips sender/self",
    () {
      final list = [
        on(
          own: false,
          id: "m1",
          roomId: "grp",
          sender: ines,
          readers: [
            ReadReceipt(userId: ines, ts: BigInt.from(10)),
            ReadReceipt(userId: theo, ts: BigInt.from(11)),
            ReadReceipt(userId: me, ts: BigInt.from(12)),
          ],
        ),
        on(
          own: false,
          id: "m2",
          roomId: "grp",
          sender: theo,
          readers: [
            ReadReceipt(userId: ines, ts: BigInt.from(20)),
            ReadReceipt(userId: theo, ts: BigInt.from(21)),
            ReadReceipt(userId: "@cora:example.org", ts: BigInt.from(22)),
          ],
        ),
      ];

      final at = seenAt(list, groupRooms: const {"grp"}, self: me);
      check(
        at[("grp", "m1")]?.map((r) => r.userId).toList(),
      ).isNotNull().deepEquals([theo]);
      check(
        at[("grp", "m2")]?.map((r) => r.userId).toList(),
      ).isNotNull().deepEquals([ines, "@cora:example.org"]);
    },
  );
}
