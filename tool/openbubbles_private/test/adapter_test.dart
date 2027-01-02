import "dart:convert";
import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_bridge.dart";
import "package:loom_openbubbles_private/adapter.dart";

const mine = "mailto:example@example.test";
const peer = "tel:+15555550000";
const id = "88997a50-662e-432f-a36c-cbd1410990a1";
const command = {"sender": mine, "recipient": peer, "text": "hi 👋", "id": id};

class _Session implements OpenBubblesSession {
  final calls = <String>[];
  OpenBubblesAuthSnapshot snapshot = const OpenBubblesAuthSnapshot();
  @override
  Future<void> restoreHardware() async {
    calls.add("restore");
  }

  @override
  Future<void> configureValidatedHardware(List<int> hardware) async {
    calls.add("configure");
    expect(hardware, [1, 2, 3]);
    snapshot = const OpenBubblesAuthSnapshot(
      hardware: OpenBubblesHardware("Mac", "OS"),
    );
  }

  @override
  Future<void> start() async {
    calls.add("start");
  }

  @override
  Future<void> signIn(String username, String password) async {
    calls.add("sign_in");
    snapshot = const OpenBubblesAuthSnapshot(
      hardware: OpenBubblesHardware("Mac", "OS"),
      stage: "trusted_device_code",
      challengeId: "challenge",
    );
  }

  @override
  Future<void> submitCode(String challengeId, String code) async {
    calls.add("verify");
    throw StateError("secret");
  }

  @override
  Future<void> dispose() async {
    calls.add("dispose");
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FailedLogin extends _Session {
  _FailedLogin(this.scope);
  final HistoryScope scope;
  bool? cleared;
  @override
  Future<void> signIn(String username, String password) async {
    cleared = await scope.registered(newLogin: false) == null;
    throw const OpenBubblesSessionException("login_failed");
  }
}

void main() {
  test("background restore cannot initialize an unapproved account", () async {
    var opened = false;
    final adapter = OpenBubblesAdapter(
      backgroundAllowed: () async => false,
      open: () async {
        opened = true;
        throw StateError("must not open");
      },
    );
    final result = jsonDecode(
      await adapter.request('{"type":"restore_background"}'),
    ) as Json;
    expect(result["errorCode"], "background_disabled");
    expect(opened, isFalse);
  });
  test("an unreadable login marker cannot be replaced on reconnect", () async {
    final directory = await Directory.systemTemp.createTemp("loom-scope-");
    addTearDown(() => directory.delete(recursive: true));
    final scope = HistoryScope(directory.path);
    final marker = File("${directory.path}/loom-history-scope");
    await marker.writeAsString("partial");
    expect(await scope.registered(newLogin: false), isNull);
    expect(await scope.registered(newLogin: true), isNull);
    expect(await marker.readAsString(), "partial");
  });

  test("reset clears staging before replacing the account scope", () async {
    final directory = await Directory.systemTemp.createTemp("loom-staging-");
    addTearDown(() => directory.delete(recursive: true));
    final scope = HistoryScope(directory.path);
    final previous = await scope.registered(newLogin: true);
    var invoked = false;
    final guarded = HistoryScope(
      directory.path,
      clearStaging: (value) async {
        invoked = true;
        expect(value, previous);
        expect(await scope.registered(newLogin: false), value);
        throw StateError("unavailable");
      },
    );
    await expectLater(
      guarded.reset(),
      throwsA(isA<OpenBubblesSessionException>()),
    );
    expect(invoked, true);
    expect(await scope.registered(newLogin: false), previous);
  });

  test("failed login cannot restore the previous account's history", () async {
    final directory = await Directory.systemTemp.createTemp("loom-login-");
    addTearDown(() => directory.delete(recursive: true));
    final scope = HistoryScope(directory.path);
    final previous = await scope.registered(newLogin: true);
    final session = _FailedLogin(scope);
    final worker = OpenBubblesAdapter(open: () async => session, scope: scope);
    await worker.request('{"type":"configure","hardware":"AQID"}');
    final reply = await worker.request(
      '{"type":"sign_in","username":"example","password":"example"}',
    );
    expect(session.cleared, true);
    expect(reply, isNot(contains(previous!)));
    expect(jsonDecode(reply)["errorCode"], "login_failed");
    expect(await scope.registered(newLogin: false), isNull);
    await worker.request('{"type":"stop"}');
  });
  test(
    "offline hardware, explicit login, challenge fencing, serialized stop",
    () async {
      final session = _Session();
      final worker = OpenBubblesAdapter(open: () async => session);
      Future<Json> call(String type, [Json args = const {}]) async =>
          jsonDecode(await worker.request(jsonEncode({"type": type, ...args})))
              as Json;
      expect((await call("poll"))["stage"], "needs_hardware");
      expect((await call("send", command))["errorCode"], "offline");
      expect(session.calls, isEmpty);
      expect(
        (await call("configure", {"hardware": "AQID"}))["stage"],
        "needs_login",
      );
      expect(session.calls, ["restore", "configure"]);
      final result = await call("sign_in", {
        "username": "secret",
        "password": "secret",
      });
      expect(result["stage"], "trusted_device_code");
      expect(jsonEncode(result), isNot(contains("secret")));
      expect(
        (await call("verify_code", {
          "challengeId": "old",
          "code": "123456",
        }))["errorCode"],
        "invalid_challenge",
      );
      final attempts = await Future.wait([
        call("verify_code", {"challengeId": "challenge", "code": "123456"}),
        call("stop"),
        call("poll"),
      ]);
      expect(attempts.first["errorCode"], "worker_error");
      expect(jsonEncode(attempts), isNot(contains("secret")));
      expect(attempts.last["errorCode"], "worker_stopped");
      expect(session.calls, [
        "restore",
        "configure",
        "start",
        "sign_in",
        "verify",
        "dispose",
      ]);
    },
  );
  test("real native message types, no duplicate send, confirmation is not delivery", () {
    final book = DirectMessages()..handles = [mine];
    final msg = book.prepare(command);
    expect(msg.conversation!.participants, [peer, mine]);
    expect(book.rows.single["status"], "sending");
    book.confirm(id.toUpperCase(), true);
    expect(book.rows.single["status"], "submitted");
    expect(
      () => book.prepare(command),
      throwsA(isA<OpenBubblesSessionException>()),
    );
    final alerts = <Map<String, Object?>>[];
    final remote = DirectMessages(onIncoming: alerts.add)..handles = [peer];
    remote
      ..receive(msg)
      ..receive(msg);
    expect(remote.rows.single["mine"], false);
    expect(remote.rows.single["text"], "hi 👋");
    remote.clear();
    remote.handles = [peer];
    msg.verificationFailed = true;
    remote.receive(msg);
    msg.verificationFailed = false;
    msg.conversation!.participants.add("tel:+15555551111");
    remote.receive(msg);
    expect(remote.rows, isEmpty);
    expect(alerts.single["id"], id);
    expect(alerts.single["local"], peer);
    expect(alerts.single["chat"], mine);
    expect(alerts.single["text"], "hi 👋");
  });
  test("sender must be registered and destination must be remote", () {
    final book = DirectMessages()..handles = [peer];
    expect(
      () => book.prepare(command),
      throwsA(isA<OpenBubblesSessionException>()),
    );
    book.handles = [peer, mine];
    expect(
      () => book.prepare(command),
      throwsA(isA<OpenBubblesSessionException>()),
    );
    expect(book.rows, isEmpty);
  });
}
