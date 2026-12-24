import "dart:typed_data";

import "package:flutter_test/flutter_test.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_bridge.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_engine_generated.dart"
    as n;
import "package:loom_openbubbles_private/media_message.dart";
import "package:loom_openbubbles_private/adapter.dart";

const id = "88997a50-662e-432f-a36c-cbd1410990a1";
const thread = "22456789-662e-432f-a36c-cbd1410990a1";
const me = "mailto:me@example.test";
const peer = "tel:+15555550111";

OpenBubblesUploadedPhoto upload({String operation = id, String? caption}) =>
    OpenBubblesUploadedPhoto(
      OpenBubblesOutgoingPhoto.fromJson({
        "schema": 1,
        "operationId": operation,
        "mime": "image/jpeg",
        "name": "one.jpg",
        "length": 12,
        "caption": caption,
        "sha256": "0" * 64,
      }),
      "trusted fixture",
    );

n.Attachment attachment({
  bool audio = false,
  int size = 12,
  bool inline = false,
}) => n.Attachment(
  aType: inline
      ? n.AttachmentType.inline(Uint8List(size))
      : n.AttachmentType.mmcs(
          n.MMCSFile(
            signature: Uint8List(20),
            object: "fixture",
            url: "https://example.test",
            key: Uint8List(32),
            size: size,
          ),
        ),
  part_: 0,
  iris: false,
  mime: audio ? "audio/x-caf" : "image/jpeg",
  utiType: audio ? "com.apple.coreaudio-format" : "public.jpeg",
  name: audio ? "voice.caf" : "one.jpg",
);

Matcher fails(String code) => throwsA(
  isA<OpenBubblesSessionException>().having((e) => e.code, "code", code),
);

void main() {
  late MediaOperation op;
  MediaOperation? current;
  late List<String> handles;
  MediaOperation reserve({String recipient = peer}) => MediaOperation(
    id: id,
    sender: me,
    peer: recipient,
    thread: thread,
    current: () => current,
    handles: () => handles,
  );

  setUp(() {
    handles = [me];
    op = reserve();
    current = op;
  });

  test(
    "live attachment projection exposes metadata and an opaque source only",
    () async {
      final remote = DirectMessages()..handles = [peer];
      final prepared = await op.photo(
        upload(caption: "caption"),
        restore: (_) => attachment(),
      );
      await prepared.submit((message, {required authorize}) async {
        expect(await authorize(), isTrue);
        remote.receive(message);
        final media = remote.rows.single["media"]! as Json;
        expect(
          media["source"],
          matches(RegExp(r"^loom-imessage:[A-Za-z0-9_-]{32}$")),
        );
        expect(remote.rows.single["actionable"], isTrue);
        expect(media["filename"], "one.jpg");
        expect(media["size"], 12);
        expect(media["caption"], "caption");
        expect(media["mimetype"], "image/jpeg");
        expect(remote.rows.toString(), isNot(contains("https://example.test")));
        remote.clearHistory();
        expect(remote.rows, isEmpty);
      });
    },
  );

  test(
    "caption follows attachment, runtime owns receipts and retains operation",
    () async {
      const caption = "  📷\nsecond line  ";
      final prepared = await op.photo(
        upload(caption: caption),
        restore: (xml) {
          expect(xml, "trusted fixture");
          return attachment();
        },
      );
      await prepared.submit((source, {required authorize}) async {
        expect(source.id, id);
        expect(source.sendDelivered, isFalse);
        expect(source.target, isNull);
        expect(source.certifiedContext, isNull);
        expect(source.sender, me);
        expect(source.conversation!.participants, [peer, me]);
        expect(source.conversation!.senderGuid, thread);
        final normal = (source.message as n.Message_Message).field0;
        expect(normal.voice, isFalse);
        final parts = normal.parts.field0;
        expect(parts.map((p) => p.idx), [0, 1]);
        expect(parts.first.part_, isA<n.MessagePart_Attachment>());
        expect((parts.last.part_ as n.MessagePart_Text).field0, caption);
        final outbound = await prepareOpenBubblesControlSend(
          source,
          authorize: () async => await authorize() ? "send" : "skip",
          createMessage:
              ({
                required sender,
                required conversation,
                required message,
              }) async => n.MessageInst(
                id: thread,
                sender: sender,
                conversation: conversation,
                message: message,
                sentTimestamp: 1,
                sendDelivered: true,
                verificationFailed: false,
              ),
        );
        expect(outbound!.id, id.toUpperCase());
        expect(outbound.sendDelivered, isTrue);
        expect(await authorize(), isFalse);
      });
      await expectLater(
        prepared.submit((_, {required authorize}) async => fail("replay")),
        fails("invalid_media"),
      );
      await expectLater(op.photo(upload()), fails("invalid_media"));
    },
  );

  test(
    "unowned sender, own peer and wrong ticket fail before restore",
    () async {
      await expectLater(
        op.photo(upload(operation: thread)),
        fails("invalid_media"),
      );
      handles = [me, peer];
      await expectLater(op.photo(upload()), fails("stale_media"));
      handles = [];
      await expectLater(op.photo(upload()), fails("stale_media"));
      expect(() => reserve(recipient: "tel:123"), fails("invalid_media"));
    },
  );

  test(
    "new reservation for the same route invalidates a pending restore",
    () async {
      await expectLater(
        op.photo(
          upload(),
          restore: (_) async {
            current = reserve();
            return attachment();
          },
        ),
        fails("stale_media"),
      );
    },
  );

  test("loss of ownership at dispatch blocks a captionless message", () async {
    final prepared = await op.photo(upload(), restore: (_) => attachment());
    await prepared.submit((source, {required authorize}) async {
      final normal = (source.message as n.Message_Message).field0;
      expect(normal.parts.field0, hasLength(1));
      handles.clear();
      expect(await authorize(), isFalse);
    });
  });

  test("voice uses separate MMCS audio metadata and no caption", () async {
    final voice = op.voice(
      operationId: id,
      attachment: attachment(audio: true),
      length: 12,
    );
    await voice.submit((source, {required authorize}) async {
      expect(await authorize(), isTrue);
      final normal = (source.message as n.Message_Message).field0;
      expect(normal.voice, isTrue);
      expect(normal.parts.field0.single.part_, isA<n.MessagePart_Attachment>());
    });
  });

  test(
    "a received voice note is named and stays an audio attachment",
    () async {
      final alerts = <Json>[];
      final kept = <String>[];
      final forgotten = <String>[];
      final remote = DirectMessages(
        onIncoming: alerts.add,
        onAttachment: (source, file) {
          expect(file.mime, "audio/x-caf");
          kept.add(source);
        },
        onForget: forgotten.add,
      )..handles = [peer];
      final voice = op.voice(
        operationId: id,
        attachment: attachment(audio: true),
        length: 12,
      );
      late n.MessageInst sent;
      await voice.submit(
        (message, {required authorize}) async => sent = message,
      );
      remote.receive(sent);
      final row = remote.rows.single;
      final media = row["media"]! as Json;
      expect(row["text"], "Voice message");
      expect(alerts.single["text"], "Voice message");
      expect(media["voice"], isTrue);
      expect(media["mimetype"], "audio/x-caf");
      expect(kept, [media["source"]]);

      remote.receive(
        n.MessageInst(
          id: thread,
          sender: me,
          sentTimestamp: sent.sentTimestamp + 1,
          sendDelivered: false,
          verificationFailed: false,
          conversation: sent.conversation,
          message: const n.Message.unsend(
            n.UnsendMessage(tuuid: id, editPart: 0),
          ),
        ),
      );
      expect(remote.rows.single["unsent"], isTrue);
      expect(remote.rows.single["media"], isNull);
      expect(forgotten, kept);
    },
  );

  test("photo cannot be marked as voice", () {
    expect(
      () => op.voice(operationId: id, attachment: attachment(), length: 12),
      fails("invalid_media"),
    );
  });

  test("rejected restores never surface descriptor contents", () async {
    for (final restore in <RestoreAttachment>[
      (_) => attachment(inline: true),
      (_) => attachment(size: 11),
      (_) => attachment(audio: true),
      (xml) => throw StateError(xml),
    ]) {
      op = reserve();
      current = op;
      await expectLater(
        op.photo(upload(), restore: restore),
        fails("invalid_media"),
      );
    }
  });
}
