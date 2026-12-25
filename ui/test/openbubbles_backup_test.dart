import "dart:convert";
import "dart:typed_data";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/openbubbles/data/backup.dart";

List<int> _header(int n) => (ByteData(4)..setUint32(0, n)).buffer.asUint8List();
List<int> _frame(List<int> bytes) => [..._header(bytes.length), ...bytes];

const _dm = "iMessage;-;sam@example.test";
const _group = "iMessage;+;chat123";
const _message = <String, Object?>{
  "guid": "a",
  "chat": _dm,
  "dateCreated": 1000,
  "isFromMe": false,
  "handle": {"address": "sam@example.test"},
  "text": "Hi 👋",
};

List<int> _archive({
  List<Object?> messages = const [_message],
  List<Object?> atts = const [],
}) => _frame(
  utf8.encode(
    jsonEncode({
      "chats": [
        {
          "guid": _dm,
          "participants": [
            {"address": "sam@example.test"},
          ],
        },
        {"guid": _group, "displayName": "Book club"},
        {"guid": "SMS;-;123"},
      ],
      "messages": messages,
      "atts": atts,
    }),
  ),
);

Future<Backup> _read(List<int> bytes) => readBackup(Stream.value(bytes));

void main() {
  test("opaque conversation IDs require iMessage participants", () async {
    final List<Map<String, Object>> rows = [
      for (final service in ["iMessage", "SMS", null])
        {
          "guid": "opaque-$service",
          "isRpSms": false,
          "participants": [
            {"service": service, "address": "a@example.com"},
          ],
        },
    ];
    final Backup result = await _read(
      _frame(
        utf8.encode(
          jsonEncode({
            "chats": rows,
            "messages": [
              for (final row in rows) {..._message, "chat": row["guid"]},
            ],
            "atts": <Object?>[],
          }),
        ),
      ),
    );
    check(result.chats.single.id).equals("opaque-iMessage");
    check(result.skipped).equals(2);
  });

  test("streams split headers, JSON and attachments, then orders chats and messages", () async {
    final List<int> bytes = [
      ..._archive(
        messages: [
          {
            ..._message,
            "guid": "b",
            "threadOriginatorGuid": "a",
            "dateCreated": 2000,
            "isFromMe": true,
            "text": null,
            "subject": "News",
            "attributedBody": [
              {"string": "Part "},
              {"string": "two"},
            ],
          },
          _message,
          {
            ..._message,
            "guid": "c",
            "chat": _group,
            "dateCreated": 3000,
            "text": "\uFFFC",
            "hasAttachments": true,
          },
        ],
        atts: [
          {"bytes_id": 1},
          {"guid": "no embedded data"},
          {"bytes_id": 0},
        ],
      ),
      ..._frame([0, 255]),
      ..._frame([1]),
    ];
    final Backup backup = await readBackup(
      Stream.fromIterable([
        <int>[],
        for (final byte in bytes) [byte],
        <int>[],
      ]),
    );
    check(backup.skipped).equals(0);
    final BackupChat group = backup.chats.first;
    check(group.title).equals("Book club");
    check(group.messages.single.hasAttachments).isTrue();
    check(group.messages.single.text).isEmpty();
    final BackupChat dm = backup.chats.last;
    check(dm.title).equals("sam@example.test");
    check(dm.messages.first.sender).equals(dm.title);
    check(dm.messages.first.text).equals("Hi 👋");
    check(dm.messages.last.mine).isTrue();
    check(dm.messages.last.replyTo).equals("a");
    check(dm.messages.first.replyTo).isNull();
    check(dm.messages.last.text).equals("News\nPart two");
    check(dm.messages.last.time.millisecondsSinceEpoch).equals(2000);
  });

  test("counts duplicate, orphan, non-iMessage and unsupported rows", () async {
    final Backup result = await _read(
      _archive(
        messages: [
          _message,
          _message,
          {..._message, "guid": "b", "chat": "SMS;-;123"},
          {..._message, "guid": "c", "chat": "missing"},
          {..._message, "guid": "d", "dateDeleted": 1500},
          {..._message, "guid": "e", "dateCreated": -1},
          {..._message, "guid": "f", "verificationFailed": true},
          {
            ..._message,
            "guid": "g",
            "associatedMessageType": "love",
            "associatedMessageGuid": "a",
          },
          {..._message, "guid": "h", "itemType": 1},
        ],
      ),
    );
    check(result.skipped).equals(8);
    check(result.chats.single.messages.single.id).equals("a");
  });

  test(
    "rejects broken frame boundaries, invalid indices and oversized frames",
    () async {
      final List<int> media = _archive(
        atts: [
          {"bytes_id": 0},
        ],
      );
      for (final List<int> bad in [
        <int>[],
        [0, 1, 2],
        _header(0xffffffff),
        _frame(utf8.encode('{"chats":[],"messages":[]}')),
        _archive(
          atts: [
            {"bytes_id": 1},
          ],
        ),
        _archive(
          atts: [
            {"bytes_id": 0},
            {"bytes_id": 0},
          ],
        ),
        [..._archive(), 0],
        [
          ..._archive(),
          ..._frame([1]),
        ],
        media,
        [...media, ..._header(0x1000000)],
        [...media, ..._header(3), 0, 1],
      ]) {
        await check(_read(bad)).throws<FormatException>();
      }
    },
  );

  test("invalid JSON never exposes source text", () async {
    try {
      await _read(_frame(utf8.encode('{"private":"secret"}!')));
      fail("Malformed input was accepted");
    } on FormatException catch (error) {
      check(error.source).isNull();
      check(error.toString()).not((it) => it.contains("secret"));
    }
  });
}
