import json
from pathlib import Path
import sqlite3
import tempfile
import unittest
from unittest.mock import patch

import export

PREFIX = (b"\x04\x0bstreamtyped\x81\xe8\x03\x84\x01@\x84\x84\x84\x12NSAttributedString\x00"
          b"\x84\x84\x08NSObject\x00\x85\x92\x84\x84\x84\x08NSString\x01\x94\x84\x01+")


class TestExport(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.source = Path(folder.name, "chat ?#.db")
        self.dest = Path(folder.name, "out.json")
        db = sqlite3.connect(self.source)
        db.executescript("""
            CREATE TABLE message(guid, service, date, text, handle_id, is_from_me,
                    attributedBody, associated_message_type DEFAULT 0, date_retracted DEFAULT 0);
            CREATE TABLE chat(guid, display_name);
            CREATE TABLE chat_message_join(chat_id, message_id);
            CREATE TABLE handle(id);
            CREATE TABLE message_attachment_join(message_id, attachment_id);
            INSERT INTO handle VALUES ('person@example.test');
            INSERT INTO chat VALUES ('iMessage;+;group', 'Group'), ('SMS;-;123', NULL);
            INSERT INTO message(guid,service,date,text,handle_id,is_from_me) VALUES
                ('a','iMessage',700000000,'Hi',1,0),
                ('b','iMessage',700000001000000000,NULL,NULL,1),
                ('c','SMS',700000000,'private',1,0),
                ('d','iMessage',700000000,'private',1,0),
                ('e','iMessage',700000000,'private',1,0),
                ('f','iMessage',700000000,NULL,1,0),
                ('g','iMessage',700000000,NULL,1,0);
            UPDATE message SET date_retracted=1 WHERE guid='d';
            UPDATE message SET associated_message_type=2001 WHERE guid='e';
            INSERT INTO chat_message_join SELECT 1, rowid FROM message;
            INSERT INTO chat_message_join VALUES (2,1), (1,1);
            INSERT INTO message_attachment_join VALUES (6,99);
        """)
        db.execute("UPDATE message SET attributedBody=? WHERE guid='b'", (PREFIX+b"\x02OK\x86",))
        db.execute("UPDATE message SET attributedBody=? WHERE guid='g'", (b"private",))
        db.commit()
        db.close()

    def test_export(self):
        original = self.source.read_bytes()
        self.assertEqual(export.export(self.source, self.dest), (1, 3, 1, 1))
        self.assertEqual(self.source.read_bytes(), original)
        self.assertEqual(self.dest.stat().st_mode & 0o777, 0o600)
        data = self.dest.read_bytes()
        self.assertEqual(int.from_bytes(data[:4], "big"), len(data)-4)
        self.assertNotIn(b"private", data)
        obj = json.loads(data[4:])
        self.assertEqual(obj["atts"], [])
        self.assertEqual(obj["chats"], [{"guid": "iMessage;+;group", "displayName": "Group"}])
        a, b, f = obj["messages"]
        self.assertEqual(a["handle"]["address"], "person@example.test")
        self.assertIs(b["isFromMe"], True)
        self.assertEqual(b["text"], "OK")
        self.assertEqual(b["dateCreated"], 1678307201000)
        self.assertIs(f["hasAttachments"], True)
        with self.assertRaises(FileExistsError):
            export.export(self.source, self.dest)
        self.assertEqual(self.dest.read_bytes(), data)

    def test_bounds(self):
        with patch.object(export, "MAX_JSON", 16), self.assertRaises(export.ExportError):
            export.export(self.source, self.dest)
        self.assertFalse(self.dest.exists())
        self.assertEqual(export.export(self.source, self.dest, 1678307201000, 1678307201001)[1], 1)

    def test_inline_string(self):
        text = "🌷" * 50
        self.assertEqual(export.attributed_text(PREFIX+b"\x81\xc8\x00"+text.encode()+b"\x86"), text)
        for invalid in [PREFIX, PREFIX+b"\x05abc\x86", PREFIX+b"\x01\xff\x86", b"NSString metadata"]:
            self.assertIsNone(export.attributed_text(invalid))


if __name__ == "__main__":
    unittest.main()
