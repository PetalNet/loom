import "package:flutter_test/flutter_test.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_engine_generated.dart"
    as native;
import "package:loom_openbubbles_private/adapter.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_bridge.dart";
import "package:loom_openbubbles_private/capabilities.dart";

const a = "mailto:person@example.test";
const b = "tel:+15555550000";
const c = "tel:+15555550111";
const id = "88997a50-662e-432f-a36c-cbd1410990a1";
const url = "https://facetime.apple.com/join#v=1&p=person_1&k=demo-key";

void main() {
  var time = 10000;
  late DirectMessages local, peer;
  setUp(() {
    time = 10000;
    local = DirectMessages(now: () => time)..handles = [a];
    peer = DirectMessages(now: () => time)..handles = [b];
  });

  test("offline capabilities offer no actions", () {
    expect(localCapabilities(connected: false)["commands"], isEmpty);
    expect(
      localCapabilities(connected: true)["commands"],
      contains("reaction"),
    );
    expect(localCapabilities(connected: true)["automaticSendRetry"], false);
  });
  test("media and registration refresh need a connected login scope", () {
    for (final command in ["reregister", "sendMedia"]) {
      expect(
        localCapabilities(connected: true, scoped: true)["commands"],
        contains(command),
      );
      expect(
        localCapabilities(connected: true)["commands"],
        isNot(contains(command)),
      );
      expect(
        localCapabilities(connected: false, scoped: true)["commands"],
        isNot(contains(command)),
      );
    }
  });
  test("typing requires explicit fresh consent and expires without writing history", () {
    final action = {
      "type": "typing",
      "active": true,
      "id": id,
      "sender": a,
      "recipient": b,
      "at": time,
    };
    expect(local.prepareControl(action), isNull);
    final command = {...action, "share": true};
    final event = local.prepareControl(command)!;
    peer.receive(event);
    expect(peer.typing.single["peer"], a);
    expect(peer.rows, isEmpty);
    expect(local.rows, isEmpty);
    time += 7000;
    expect(local.prepareControl(command), isNull);
    expect(peer.typing, isEmpty);
    peer.receive(event);
    expect(peer.typing, isEmpty);
  });
  test(
    "read is scoped to original conversation and cannot regress or be spoofed",
    () {
      final text = local.prepare({
        "sender": a,
        "recipient": b,
        "text": "Hello",
        "id": id,
      });
      local.confirm(id, true);
      final command = {
        "type": "read",
        "sender": b,
        "recipient": a,
        "targetId": id,
        "at": time,
        "share": true,
      };
      expect(peer.prepareControl(command), isNull);
      peer.receive(text);
      expect(peer.prepareControl({...command, "recipient": c}), isNull);
      final read = peer.prepareControl(command)!;
      read.sender = c;
      local.receive(read);
      expect(local.rows.single["receipt"], isNull);
      read.sender = b;
      read.verificationFailed = true;
      local.receive(read);
      expect(local.rows.single["receipt"], isNull);
      read.verificationFailed = false;
      local.receive(read);
      expect(local.rows.single["receipt"], "read");
      read.message = const native.Message.delivered();
      local.receive(read);
      expect(local.rows.single["receipt"], "read");
      peer.clearHistory();
      expect(peer.prepareControl(command), isNull);
    },
  );
  test("only direct Apple invitations retain a FaceTime marker", () {
    expect(faceTimeLink("Call me\n$url")?.toString(), url);
    for (final invalid in [
      "$url $url",
      url.replaceFirst("https:", "http:"),
      url.replaceFirst(".com/", ".com.evil.example/"),
      url.replaceFirst(".com/", ".com@evil.example/"),
      url.replaceFirst("k=demo-key", "k="),
      "https://example.com/?target=$url",
    ]) {
      expect(faceTimeLink(invalid), isNull);
    }
    peer.receive(
      local.prepare({"sender": a, "recipient": b, "text": url, "id": id}),
    );
    expect(peer.rows.single["faceTimeInvitation"], true);
  });
}
