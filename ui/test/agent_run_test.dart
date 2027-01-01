import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/conversation/domain/agent_run.dart";
import "package:loom_ui_shell/src/features/conversation/domain/room_events.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";

void main() {
  const agent = "@marquee:example.org";
  bool trusted(String id) => id == agent;
  Event message(String raw) => Event(
    id: "a",
    eventId: r"$a",
    roomId: "!room:example.org",
    time: DateTime.utc(2026),
    delivery: Delivery.received,
    body: "Readable fallback",
    sender: agent,
    agentJson: raw,
  );
  const working =
      r'{"v":1,"run":"$request","state":"working","step":"Run\u202etests","steps":3,"progress":0.6}';
  const done = r'{"v":1,"run":"$request","state":"done"}';
  const prompt =
      r'{"v":1,"run":"$request","state":"waiting","choices":[{"key":"✅","label":"Allow"}]}';

  test(
    "a trusted status carries the reported count, never an inferred total",
    () {
      final Event e = message(working);
      final AgentRun run = AgentRun.read(e, trusted)!;
      check(run.step).equals("Runtests");
      check(run.label).equals("Running · 3 steps · 60%");
      check(AgentRun.read(e, (_) => false)).isNull();
      check(AgentRun.read(e.copyWith(kind: "redacted"), trusted)).isNull();
      check(AgentRun.read(e.copyWith(delivery: Delivery.sent), trusted))
          .isNull();
      for (final raw in [
        "{",
        '{"v":2,"state":"working"}',
        '{"v":1,"state":"other"}',
      ]) {
        check(AgentRun.read(message(raw), trusted)).isNull();
      }
    },
  );
  test("an open prompt wins until the sender closes it", () {
    final Event question = message(prompt).copyWith(id: "b", eventId: r"$b");
    final AgentRun run = activeRun([message(done), question], trusted)!;
    check(run.label).equals("Waiting on you");
    check(run.event.eventId).equals(r"$b");
    check(run.choices.single.key).equals("✅");
    check(
      activeRun([message(done), question.copyWith(agentJson: done)], trusted),
    ).isNull();
    check(activeRun([message(done), message(working)], trusted)).isNull();
    check(
      activeRun([
        message(done),
        message(working).copyWith(roomId: "!other:example.org"),
      ], trusted),
    ).isNotNull();
  });
  test("an ambiguous choice list stays a readable message", () {
    final Event e = message(
      '{"v":1,"state":"waiting","choices":[{"key":"a","label":"Allow"},{"key":"b","label":"Allow"}]}',
    );
    check(AgentRun.read(e, trusted)!.choices).isEmpty();
    final Event clipped = message(
      prompt.replaceFirst("Allow", "${"a" * 161} once"),
    );
    check(AgentRun.read(clipped, trusted)!.choices).isEmpty();
  });

  test("an edit changing only the extension invalidates the cached event", () {
    final events = RoomEvents("@me:x", "!room:x");
    TimelineEntry edit(String status) => TimelineEntry(
      id: "row",
      eventId: r"$event",
      sender: agent,
      body: "Same fallback",
      ts: BigInt.one,
      isOwn: false,
      kind: "notice",
      edited: true,
      reactions: {},
      myReactions: [],
      reactionStates: {},
      reactionBridge: {},
      tapbacks: {},
      readBy: [],
      readReceipts: [],
      agentJson: status,
    );
    check(activeRun(events([edit(working)]), trusted)?.label)
        .equals("Running · 3 steps · 60%");
    check(activeRun(events([edit(prompt)]), trusted)?.label)
        .equals("Waiting on you");
    check(activeRun(events([edit(done)]), trusted)).isNull();
  });
}
