import "package:flutter_test/flutter_test.dart";
import "package:loom_openbubbles_private/call_operations.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_bridge.dart";

const me = "mailto:caller@example.test";
const peer = "tel:+15555550111";
const id = "88997a50-662e-432f-a36c-cbd1410990a1";
const other = "55779e52-ad11-4432-a36c-cbd1410990a1";
const invitation = "https://facetime.apple.com/join#v=1&p=abc&k=def";

CallInfo info(String guid, String owner) =>
    CallInfo(guid, [owner], propped: false, maybeRinging: true);

class _Backend implements CallBackend {
  final calls = <String>[];
  final rows = <CallInfo>[];
  var registered = [me];
  var valid = [peer];
  var switchAccount = false;
  var fail = false;
  var link = invitation;

  @override
  Future<List<String>> handles() async => registered;
  @override
  Future<List<CallInfo>> sessions() async => rows;
  @override
  Future<String> createLink() async {
    calls.add("link");
    if (switchAccount) registered = [peer];
    return link;
  }

  @override
  Future<List<String>> validate(String sender, List<String> targets) async {
    calls.add("validate $sender ${targets.join()}");
    if (switchAccount) registered = [peer];
    return valid;
  }

  @override
  Future<void> place(String guid, String sender, List<String> targets) async {
    calls.add("place $guid $sender ${targets.join()}");
    if (fail) throw StateError(invitation);
    rows.add(info(guid, sender));
  }

  @override
  Future<void> cancel(String guid) async => calls.add("cancel $guid");
  @override
  Future<void> decline(String guid) async => calls.add("decline $guid");
}

void main() {
  late _Backend backend;
  late CallSession calls;
  setUp(() {
    backend = _Backend();
    calls = CallSession(backend);
  });

  test(
    "signaling requires active scope and explicit unique confirmation",
    () async {
      final worker = CallOperations(calls, "current");
      final args = {
        "type": "facetime.link",
        "scope": "current",
        "requestId": id,
      };
      await expectLater(
        worker.dispatch({...args, "scope": "stale", "confirmed": true}),
        throwsA(CallError.unavailable),
      );
      await expectLater(worker.dispatch(args), throwsA(CallError.invalidId));
      expect(backend.calls, isEmpty);
      final command = {...args, "confirmed": true};
      expect(await worker.dispatch(command), {"url": invitation});
      await expectLater(
        worker.dispatch(command),
        throwsA(CallError.duplicateId),
      );
      expect(backend.calls, ["link"]);
    },
  );

  test("only sessions owned by the current account can be declined", () async {
    backend.rows.addAll([info(id, me), info(other, peer), info("?", me)]);
    expect((await calls.sessions()).single.id, id);
    await expectLater(calls.decline(other), throwsA(CallError.unknownSession));
    await expectLater(calls.cancel("bad"), throwsA(CallError.invalidId));
    await calls.decline(id);
    expect(backend.calls, ["decline $id"]);
  });

  test(
    "link creation requires registration and a valid standalone link",
    () async {
      backend.registered = [];
      await expectLater(calls.createLink(), throwsA(CallError.unavailable));
      expect(backend.calls, isEmpty);
      backend.registered = [me];
      expect((await calls.createLink()).toString(), invitation);
      backend.link = "go $invitation";
      await expectLater(calls.createLink(), throwsA(CallError.invalidLink));
      backend.switchAccount = true;
      await expectLater(calls.createLink(), throwsA(CallError.invalidSender));
    },
  );

  test(
    "place validates a frozen target list and cancel uses native casing",
    () async {
      final targets = [peer];
      final pending = calls.place(id, sender: me, targets: targets);
      targets.add(me);
      await expectLater(calls.createLink(), throwsA(CallError.busy));
      await pending;
      await calls.cancel(id);
      final upper = id.toUpperCase();
      expect(backend.calls, [
        "validate $me $peer",
        "place $upper $me $peer",
        "cancel $upper",
      ]);
      await expectLater(
        calls.place(id, sender: me, targets: [peer]),
        throwsA(CallError.duplicateId),
      );
    },
  );

  test(
    "invalid IDs, sender, duplicate, malformed and own targets stay local",
    () async {
      await expectLater(
        calls.place("bad", sender: me, targets: [peer]),
        throwsA(CallError.invalidId),
      );
      await expectLater(
        calls.place(id, sender: peer, targets: [peer]),
        throwsA(CallError.invalidSender),
      );
      for (final targets in [
        <String>[],
        [me],
        [peer, peer],
        ["tel:0"],
        ["mailto:x"],
        ["tel:+123456\n"],
      ]) {
        await expectLater(
          calls.place(id, sender: me, targets: targets),
          throwsA(CallError.invalidTargets),
        );
      }
      expect(backend.calls, isEmpty);
    },
  );

  test(
    "partial validation and account changes both prevent submission",
    () async {
      await expectLater(
        calls.place(id, sender: me, targets: [peer, "tel:+15555550112"]),
        throwsA(CallError.unreachableTargets),
      );
      backend.switchAccount = true;
      await expectLater(
        calls.place(id, sender: me, targets: [peer]),
        throwsA(CallError.invalidSender),
      );
      expect(backend.calls.every((op) => op.startsWith("validate ")), isTrue);
    },
  );

  test("uncertain dispatch is sanitized and never retried", () async {
    backend.fail = true;
    await expectLater(
      calls.place(id, sender: me, targets: [peer]),
      throwsA(CallError.submissionUncertain),
    );
    expect(backend.calls.length, 2);
  });
}
