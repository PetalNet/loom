import "dart:async";

import "package:flutter_test/flutter_test.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_bridge.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_engine_generated.dart"
    as native;
import "package:loom_openbubbles_private/group_chat.dart";

const owner = "mailto:example@example.test",
    a = "tel:+15555551111",
    b = "tel:+15555552222",
    c = "tel:+15555553333";
const group = "88997a50-662e-432f-a36c-cbd1410990a1";
const op = "88997a50-662e-432f-a36c-cbd1410990a2";
const second = "88997a50-662e-432f-a36c-cbd1410990a3";

GroupChat snapshot({
  List<String> roster = const [a, b, owner],
  int version = 4,
}) => GroupChat(
  groupId: group,
  owner: owner,
  participants: roster,
  name: "Team",
  version: version,
);

void main() {
  late GroupChat current;
  late GroupPlanner planner;
  late List<String> handles;
  late List<String> validations;
  late int nativeCalls;
  Future<List<String>> Function(String)? validate;
  Future<void> Function()? beforeReturn;

  setUp(() {
    current = snapshot();
    handles = [owner];
    validations = [];
    nativeCalls = 0;
    validate = null;
    beforeReturn = null;
    planner = GroupPlanner(
      current: () => current,
      handles: () => handles,
      validateTarget: (sender, target) async {
        expect(sender, owner);
        validations.add(target);
        return await (validate?.call(target) ?? Future.value([target]));
      },
      createMessage:
          ({required sender, required conversation, required message}) async {
            nativeCalls++;
            await beforeReturn?.call();
            return native.MessageInst(
              id: second,
              sender: sender,
              conversation: conversation,
              message: message,
              sentTimestamp: 123456,
              sendDelivered: true,
              verificationFailed: false,
            );
          },
    );
  });
  Future<GroupPlan> prepare(
    GroupCommand action, {
    String id = op,
    String chat = group,
    int version = 4,
  }) => planner.prepare(
    operationId: id,
    groupId: chat,
    expectedVersion: version,
    command: action,
  );
  final rejected = throwsA(isA<OpenBubblesSessionException>());

  test("verified snapshot requires one owner, two peers and distinct valid addresses", () {
    for (final members in [
      [a, b, c],
      [owner, a],
      [owner, a, a],
      [owner, a, owner.toUpperCase()],
      [owner, a, "invalid"],
    ]) {
      expect(() => snapshot(roster: members), rejected);
    }
    final roster = [a, b, owner];
    final copy = snapshot(roster: roster);
    roster.clear();
    expect(copy.participants, [a, b, owner]);
    expect(() => copy.participants.clear(), throwsUnsupportedError);
  });

  test(
    "group texts hand the full roster to the ordinary runtime constructor",
    () async {
      final plan = await prepare(const GroupText("Hello"));
      expect(nativeCalls, 0);
      expect(plan.message.sender, owner);
      expect(plan.message.id, op.toUpperCase());
      expect(plan.message.conversation!.participants, [a, b, owner]);
      expect(plan.message.conversation!.senderGuid, group);
      final normal = (plan.message.message as native.Message_Message).field0;
      expect(normal.service, isA<native.MessageType_IMessage>());
      expect(
        (normal.parts.field0.single.part_ as native.MessagePart_Text).field0,
        "Hello",
      );
      expect(planner.authorized(plan), true);
      expect(planner.finish(plan, submitted: true), same(current));
      expect(planner.authorized(plan), false);
      await expectLater(prepare(const GroupText("replay")), rejected);
    },
  );

  test("rename preserves old title in envelope and increments no membership version", () async {
    final plan = await prepare(const RenameGroup("Friends"));
    expect(nativeCalls, 1);
    expect(plan.message.conversation!.cvName, "Team");
    expect(plan.message.sendDelivered, true);
    expect(
      (plan.message.message as native.Message_RenameMessage).field0.newName,
      "Friends",
    );
    await expectLater(
      prepare(const GroupText("overlap"), id: second),
      rejected,
    );
    final next = planner.finish(plan, submitted: true)!;
    expect(next.name, "Friends");
    expect(next.version, 4);
    await expectLater(
      prepare(const GroupText("old title"), id: second),
      rejected,
    );
    current = next;
    expect(
      (await prepare(
        const GroupText("new title"),
        id: second,
      )).message.conversation!.cvName,
      "Friends",
    );
  });

  test(
    "change uses previous envelope, immutable new roster and next version",
    () async {
      final plan = await prepare(const ChangeMember.add(c));
      expect(validations, [c]);
      expect(plan.message.conversation!.participants, [a, b, owner]);
      final body =
          (plan.message.message as native.Message_ChangeParticipants).field0;
      expect(body.newParticipants, [a, b, owner, c]);
      expect(body.groupVersion, 5);
      current = planner.finish(plan, submitted: true)!;
      await expectLater(
        prepare(const ChangeMember.remove(c), id: second),
        rejected,
      );
      final remove = await prepare(
        const ChangeMember.remove(c),
        id: second,
        version: 5,
      );
      expect(remove.message.conversation!.participants, [a, b, owner, c]);
      final updated = planner.finish(remove, submitted: true)!;
      expect(updated.participants, [a, b, owner]);
      expect(updated.version, 6);
      expect(validations, [c]);
    },
  );

  test("wrong group, stale version, self-removal, alias and unvalidated additions fail closed", () async {
    await expectLater(prepare(const RenameGroup("x"), chat: second), rejected);
    await expectLater(prepare(const GroupText("x"), version: 3), rejected);
    await expectLater(prepare(const ChangeMember.remove(owner)), rejected);
    await expectLater(
      prepare(const ChangeMember.remove(a), id: second),
      rejected,
    );
    expect(nativeCalls, 0);
  });

  test("unregistered targets cannot be added", () async {
    validate = (_) => Future.value([a]);
    await expectLater(prepare(const ChangeMember.add(c)), rejected);
    handles.add(c);
    await expectLater(prepare(const ChangeMember.add(c), id: second), rejected);
    expect(validations, [c]);
    expect(nativeCalls, 0);
  });

  test(
    "target lookup serializes work and rejects a replaced snapshot",
    () async {
      final gate = Completer<List<String>>();
      validate = (_) => gate.future;
      final adding = prepare(const ChangeMember.add(c));
      await expectLater(
        prepare(const GroupText("overlap"), id: second),
        rejected,
      );
      current = snapshot(version: 5);
      gate.complete([c]);
      await expectLater(adding, rejected);
      expect(nativeCalls, 0);
    },
  );

  test("membership drift during native preparation or before dispatch prevents sending", () async {
    beforeReturn = () async {
      current = snapshot();
    };
    await expectLater(prepare(const RenameGroup("New")), rejected);
    beforeReturn = null;
    final plan = await prepare(const ChangeMember.add(c), id: second);
    expect(planner.authorized(plan), true);
    handles.clear();
    expect(planner.authorized(plan), false);
    expect(planner.finish(plan, submitted: true), isNull);
  });

  test(
    "uncertain rename retires its snapshot until a fresh verified one exists",
    () async {
      final plan = await prepare(const RenameGroup("Revised"));
      expect(planner.finish(plan, submitted: false), isNull);
      expect(planner.finish(plan, submitted: true), isNull);
      await expectLater(prepare(const GroupText("x"), id: second), rejected);
      current = snapshot();
      expect(
        planner.authorized(await prepare(const GroupText("x"), id: second)),
        true,
      );
    },
  );

  test("post-validation changes to native routing block dispatch", () async {
    final plan = await prepare(const GroupText("Hello"));
    plan.message.conversation!.participants[0] = c;
    expect(planner.authorized(plan), false);
    expect(planner.finish(plan, submitted: true), isNull);
  });
}
