import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_bridge.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_engine_generated.dart"
    as native;
import "package:loom_openbubbles_private/adapter.dart";

const me = "mailto:me@example.test",
    peer = "tel:+15555550000",
    other = "tel:+15555551111";
const start = 1797828123000;
String uuid(int n) =>
    "88997a50-662e-432f-a36c-${n.toString().padLeft(12, "0")}";
Json command(
  int n,
  String type, {
  bool reverse = false,
  String text = "hello",
  String reaction = "heart",
  bool enable = true,
}) => {
  "id": uuid(n),
  "type": type,
  "sender": reverse ? peer : me,
  "recipient": reverse ? me : peer,
  if (type == "send" || type == "edit") "text": text,
  if (type != "send") "targetId": uuid(1),
  if (type == "reaction") ...{"reaction": reaction, "enable": enable},
};

void main() {
  late DirectMessages local, remote;
  late int time;
  late native.MessageInst first;
  final rejects = throwsA(isA<OpenBubblesSessionException>());
  setUp(() {
    time = start;
    local = DirectMessages(now: () => time)..handles = [me];
    remote = DirectMessages(now: () => time)..handles = [peer];
    first = local.prepare(command(1, "send"));
    local.confirm(first.id, true);
    remote.receive(first);
    time++;
  });

  test("retraction during native preparation blocks dispatch", () {
    final reply = remote.prepare({
      ...command(2, "send", reverse: true),
      "replyTo": first.id,
    });
    expect(remote.authorize(reply.id, peer, me), true);
    remote.receive(local.prepare(command(3, "unsend")));
    expect(remote.authorize(reply.id, peer, me), false);
  });

  test("verified direct reply links only to a matching received message", () {
    final reply = remote.prepare({
      ...command(2, "send", reverse: true),
      "replyTo": first.id.toUpperCase(),
    });
    final body = (reply.message as native.Message_Message).field0;
    expect(body.replyGuid, first.id);
    expect(body.replyPart, "0");
    expect(remote.authorize(reply.id, peer, me), true);
    expect(remote.rows.last["replyTo"], first.id);
    local.receive(reply);
    expect(local.rows.last["replyTo"], first.id);
    reply.id = uuid(3);
    reply.sender = other;
    reply.conversation!.participants = [me, other];
    local.receive(reply);
    expect(local.rows.last["replyTo"], isNull);
    expect(
      () => local.prepare({
        ...command(4, "send"),
        "recipient": other,
        "replyTo": first.id,
      }),
      rejects,
    );
    expect(
      () => local.prepare({...command(4, "send"), "replyTo": uuid(999)}),
      rejects,
    );
  });

  test(
    "a reply keeps its link to the words it answers and to older messages",
    () {
      native.MessageInst reply(int n, String to, String part) {
        final sent = remote.prepare(command(n, "send", reverse: true));
        (sent.message as native.Message_Message).field0
          ..replyGuid = to
          ..replyPart = part;
        return sent;
      }

      local.receive(reply(2, first.id.toUpperCase(), "0:0:5"));
      expect(local.rows.last["replyTo"], first.id);
      // Sent before the worker started: the app may still have it.
      local.receive(reply(3, uuid(999), "1:0:5"));
      expect(local.rows.last["replyTo"], uuid(999));
      local.receive(reply(4, "not a message", "0"));
      expect(local.rows.last.containsKey("replyTo"), false);
    },
  );

  test(
    "six native reactions replace by actor and remove only the matching value",
    () {
      int n = 2;
      for (final name in [
        "heart",
        "like",
        "dislike",
        "laugh",
        "emphasize",
        "question",
      ]) {
        final reaction = remote.prepare(
          command(n++, "reaction", reverse: true, reaction: name),
        );
        final payload = (reaction.message as native.Message_React).field0;
        expect(payload.toText, "hello");
        expect(payload.toUuid, first.id);
        expect(payload.toPart, 0);
        expect(remote.rows.single["pendingAction"], "reaction");
        remote.confirm(reaction.id.toUpperCase(), true);
        local.receive(reaction);
        expect(local.rows.single["reactions"], {peer: name});
        expect(remote.rows.single["reactions"], {peer: name});
        time++;
      }
      final own = local.prepare(command(n++, "reaction"));
      local.confirm(own.id, true);
      remote.receive(own);
      final removal = remote.prepare(
        command(
          n++,
          "reaction",
          reverse: true,
          reaction: "question",
          enable: false,
        ),
      );
      local.receive(removal);
      remote.confirm(removal.id, true);
      expect(local.rows.single["reactions"], {me: "heart"});
      expect(remote.rows.single["reactions"], {me: "heart"});
    },
  );

  test("edits and unsend update the original only after confirmation", () {
    final edit = local.prepare(command(2, "edit", text: "new"));
    expect(local.rows.single["text"], "hello");
    expect(local.authorize(edit.id, me, peer), true);
    expect(() => local.prepare(command(3, "unsend")), rejects);
    remote
      ..receive(edit)
      ..receive(edit);
    local.confirm(edit.id, true);
    local.confirm(edit.id, false);
    for (final book in [local, remote]) {
      expect(book.rows.single["text"], "new");
      expect(book.rows.single["edited"], true);
      expect(book.rows.single["editCount"], 1);
    }
    final undo = local.prepare(command(3, "unsend"));
    remote.receive(undo);
    local.confirm(undo.id, true);
    for (final book in [local, remote]) {
      expect(book.rows.single["text"], "Message unsent");
      expect(book.rows.single["unsent"], true);
      expect(book.rows.single["actionable"], false);
    }
    expect(() => local.prepare(command(4, "edit")), rejects);
  });

  test("no foreign, unverified, group, non-owner or wrong-part mutation", () {
    for (final kind in ["edit", "unsend"]) {
      expect(() => remote.prepare(command(2, kind, reverse: true)), rejects);
    }
    expect(
      () => local.prepare({...command(2, "reaction"), "recipient": other}),
      rejects,
    );
    final forged = local.prepare(command(2, "edit", text: "forged"));
    forged.verificationFailed = true;
    remote.receive(forged);
    forged.verificationFailed = false;
    forged.conversation!.participants.add(other);
    remote.receive(forged);
    forged.conversation!.participants = [me, other];
    remote.receive(forged);
    forged.conversation!.participants = [me, peer];
    forged.sender = peer;
    remote.receive(forged);
    forged.id = uuid(3);
    forged.sender = me;
    forged.message = native.Message.unsend(
      native.UnsendMessage(tuuid: first.id, editPart: 1),
    );
    remote.receive(forged);
    expect(remote.rows.single["text"], "hello");
    expect(remote.rows.single["unsent"], isNull);
  });

  test(
    "the native dispatch gate rechecks epoch millisecond limits and handles",
    () {
      time = start + 119999;
      final undo = local.prepare(command(2, "unsend"));
      expect(local.authorize(undo.id, me, peer), true);
      time++;
      expect(local.authorize(undo.id, me, peer), false);
      final book = DirectMessages(now: () => time)
        ..handles = [me]
        ..receive(first);
      expect(() => book.prepare(command(3, "unsend")), rejects);
      time = start + 899999;
      final edit = book.prepare(command(4, "edit"));
      expect(book.authorize(edit.id, me, peer), true);
      book.handles = [me, peer];
      expect(book.authorize(edit.id, me, peer), false);
      book.handles = [me];
      time++;
      expect(book.authorize(edit.id, me, peer), false);
      final expired = DirectMessages(now: () => time)
        ..handles = [me]
        ..receive(first);
      expect(() => expired.prepare(command(5, "edit")), rejects);
    },
  );

  test("five edits, stale confirms, duplicate IDs and uncertain actions are fenced", () {
    for (var i = 2; i < 7; i++) {
      final edit = local.prepare(command(i, "edit", text: "edit $i"));
      local.confirm(edit.id, true);
    }
    expect(() => local.prepare(command(7, "edit")), rejects);
    expect(() => local.prepare(command(6, "unsend")), rejects);
    final action = local.prepare(command(8, "unsend"));
    local
      ..confirm(action.id, false)
      ..confirm(action.id, true);
    expect(local.rows.single["text"], "edit 6");
    expect(local.rows.single["actionError"], "send_uncertain");
    expect(() => local.prepare(command(9, "unsend")), rejects);
  });

  test(
    "clear retains replay fences, drops pending authorization and late echoes",
    () {
      final edit = local.prepare(command(2, "edit"));
      local.clearHistory();
      expect(local.authorize(edit.id, me, peer), false);
      local
        ..confirm(edit.id, true)
        ..receive(first);
      remote
        ..clearHistory()
        ..receive(first)
        ..receive(edit);
      expect(local.rows, isEmpty);
      expect(remote.rows, isEmpty);
      expect(() => local.prepare(command(1, "send")), rejects);
    },
  );

  test("opaque per-login namespace restores, resets before replacement and rotates", () async {
    final directory = await Directory.systemTemp.createTemp("loom-scope-");
    addTearDown(() => directory.delete(recursive: true));
    final scope = HistoryScope(directory.path);
    expect(await scope.registered(newLogin: false), isNull);
    await scope.reset();
    final id = await scope.registered(newLogin: true);
    expect(id, matches(RegExp(r"^[0-9a-f]{32}$")));
    final restored = HistoryScope(directory.path);
    expect(await restored.registered(newLogin: false), id);
    await restored.reset();
    expect(await scope.registered(newLogin: false), isNull);
    expect(await scope.registered(newLogin: true), isNot(id));
  });
}
