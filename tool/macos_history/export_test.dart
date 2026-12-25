import "dart:convert";
import "dart:io";
import "dart:typed_data";

import "package:test/test.dart";

import "export.dart";

/// A typedstream attributed string, up to the length of its text.
final List<int> prefix = latin1.encode(
  "\x04\x0bstreamtyped\x81\xe8\x03\x84\x01@\x84\x84\x84\x12NSAttributedString\x00"
  "\x84\x84\x08NSObject\x00\x85\x92\x84\x84\x84\x08NSString\x01\x94\x84\x01+",
);

String hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, "0")).join();

void main() {
  late File source;
  late File destination;

  setUp(() {
    final Directory folder = Directory.systemTemp.createTempSync(
      "export-test-",
    );
    addTearDown(() => folder.deleteSync(recursive: true));
    source = File("${folder.path}/chat ?#.db");
    destination = File("${folder.path}/out.json");
    final ProcessResult created = Process.runSync("sqlite3", [
      "-bail",
      source.path,
      """
      CREATE TABLE message(guid, service, date, text, handle_id, is_from_me,
              attributedBody, associated_message_type DEFAULT 0, date_retracted DEFAULT 0,
              thread_originator_guid);
      CREATE TABLE chat(guid, display_name);
      CREATE TABLE chat_message_join(chat_id, message_id);
      CREATE TABLE handle(id);
      CREATE TABLE message_attachment_join(message_id, attachment_id);
      INSERT INTO handle VALUES ('person@example.test');
      INSERT INTO chat VALUES ('iMessage;+;group', 'Group'), ('SMS;-;123', NULL);
      INSERT INTO message(guid,service,date,text,handle_id,is_from_me) VALUES
          ('a','iMessage',700000000,'Hi' || char(10) || '🌷',1,0),
          ('b','iMessage',700000001000000000,NULL,NULL,1),
          ('c','SMS',700000000,'private',1,0),
          ('d','iMessage',700000000,'private',1,0),
          ('e','iMessage',700000000,'private',1,0),
          ('f','iMessage',700000000,NULL,1,0),
          ('g','iMessage',700000000,NULL,1,0);
      UPDATE message SET thread_originator_guid='a' WHERE guid='b';
      UPDATE message SET date_retracted=1 WHERE guid='d';
      UPDATE message SET associated_message_type=2001 WHERE guid='e';
      INSERT INTO chat_message_join SELECT 1, rowid FROM message;
      INSERT INTO chat_message_join VALUES (2,1), (1,1);
      INSERT INTO message_attachment_join VALUES (6,99);
      UPDATE message SET attributedBody=x'${hex([...prefix, 2, ...utf8.encode("OK"), 0x86])}' WHERE guid='b';
      UPDATE message SET attributedBody=x'${hex(utf8.encode("private"))}' WHERE guid='g';
      """,
    ]);
    expect(created.exitCode, 0, reason: created.stderr as String);
  });

  test("exports iMessages to a new private file", () async {
    final Uint8List original = source.readAsBytesSync();
    expect(await export(source, destination), (
      chats: 1,
      messages: 3,
      skipped: 1,
      unsupported: 1,
    ));
    expect(source.readAsBytesSync(), original);
    expect(destination.statSync().mode & 0x1ff, 0x180); // rw-------
    final Uint8List data = destination.readAsBytesSync();
    expect(ByteData.sublistView(data).getUint32(0), data.length - 4);
    final String text = utf8.decode(data.sublist(4));
    expect(text, isNot(contains("private")));
    expect(jsonDecode(text), {
      "messages": [
        {
          "chat": "iMessage;+;group",
          "guid": "a",
          "dateCreated": 1678307200000,
          "isFromMe": false,
          "text": "Hi\n🌷",
          "handle": {"address": "person@example.test"},
        },
        {
          "chat": "iMessage;+;group",
          "guid": "b",
          "dateCreated": 1678307201000,
          "isFromMe": true,
          "text": "OK",
          "threadOriginatorGuid": "a",
        },
        {
          "chat": "iMessage;+;group",
          "guid": "f",
          "dateCreated": 1678307200000,
          "isFromMe": false,
          "text": null,
          "hasAttachments": true,
          "handle": {"address": "person@example.test"},
        },
      ],
      "atts": <Object>[],
      "chats": [
        {"guid": "iMessage;+;group", "displayName": "Group"},
      ],
    });
    await expectLater(
      export(source, destination),
      throwsA(isA<PathExistsException>()),
    );
    expect(destination.readAsBytesSync(), data);
  });

  test("keeps to the size limit and the dates", () async {
    await expectLater(
      export(source, destination, maxBytes: 16),
      throwsA(isA<TooLargeException>()),
    );
    expect(destination.existsSync(), isFalse);
    final Stats stats = await export(
      source,
      destination,
      since: 1678307201000,
      before: 1678307201001,
    );
    expect(stats.messages, 1);
  });

  test("reads only inline strings from attributed bodies", () {
    String? read(List<int> bytes) => attributedText(Uint8List.fromList(bytes));
    final String text = "🌷" * 50;
    expect(
      read([...prefix, 0x81, 0xc8, 0x00, ...utf8.encode(text), 0x86]),
      text,
    );
    for (final List<int> invalid in [
      prefix,
      [...prefix, 5, ...utf8.encode("abc"), 0x86],
      [...prefix, 1, 0xff, 0x86],
      utf8.encode("NSString metadata"),
    ]) {
      expect(read(invalid), isNull);
    }
  });

  test("takes only real YYYY-MM-DD dates", () {
    expect(
      midnight("2026-01-02"),
      DateTime.utc(2026, 1, 2).millisecondsSinceEpoch,
    );
    for (final invalid in ["2026-02-30", "2026-1-2", "20260102", ""]) {
      expect(() => midnight(invalid), throwsFormatException);
    }
  });
}
