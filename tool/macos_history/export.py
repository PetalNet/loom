"""Read a local Messages database and write Loom's length-prefixed import."""
import argparse
import datetime as dt
import json
import os
from pathlib import Path
import sqlite3
import struct
import sys
from contextlib import closing

MAX_JSON = 32 * 1024 * 1024
APPLE_EPOCH_MS = 978307200000
MAX_MS = 253402300799999


class ExportError(Exception):
    """Only content-free messages are suitable for the CLI."""


def attributed_text(blob):
    """Recognize one inline UTF-8 NSString in a typedstream attributed string.

    Do not unarchive Objective-C objects, search for printable substrings or
    interpret attribute dictionaries and URLs as message text.
    """
    if not isinstance(blob, bytes) or not blob.startswith(b"\x04\x0bstreamtyped"):
        return None
    marker = b"\x84\x84\x08NSString\x01"
    pos = blob.find(marker, 0, 256)
    if pos < 0 or b"\x84\x84\x12NSAttributedString\x00" not in blob[:pos]:
        return None
    pos += len(marker)
    # The superclass is either a shared reference or an inline NSObject.
    parent = b"\x84\x84\x08NSObject\x00\x85"
    if blob.startswith(parent, pos):
        pos += len(parent)
    elif pos < len(blob) and 0x92 <= blob[pos] <= 0xff:
        pos += 1
    else:
        return None
    if not blob.startswith(b"\x84\x01+", pos) or len(blob) <= pos + 3:
        return None
    size = blob[pos + 3]
    pos += 4
    if size in (0x81, 0x82):
        width = 2 if size == 0x81 else 4
        size = int.from_bytes(blob[pos:pos + width], "little", signed=True)
        pos += width
    elif size > 127:
        return None
    if size <= 0 or blob[pos + size:pos + size + 1] != b"\x86":
        return None
    try:
        text = blob[pos:pos + size].decode("utf-8")
    except UnicodeDecodeError:
        return None
    return None if "\x00" in text else text


def milliseconds(value):
    if type(value) is not int or value <= 0:
        return None
    # Apple stores seconds in older databases and nanoseconds in recent ones.
    if value < 10**10:
        delta = value * 1000
    elif value >= 10**15:
        delta = value // 1000000
    else:
        return None
    ms = delta + APPLE_EPOCH_MS
    return ms if ms <= MAX_MS else None


def rows(db):
    def columns(table):
        return {r[1] for r in db.execute(f"PRAGMA table_info({table})")}

    fields = columns("message")
    optional = ["subject", "attributedBody", "cache_has_attachments"]
    extras = [f"m.{name}" if name in fields else f"NULL AS {name}" for name in optional]
    title = "c.display_name" if "display_name" in columns("chat") else "NULL"
    filters = ["m.service = 'iMessage'", "c.guid GLOB 'iMessage;*'"]
    for flag in ("item_type", "associated_message_type", "date_retracted",
                 "date_deleted", "is_deleted", "is_spam", "is_system_message",
                 "is_service_message", "is_corrupt", "is_expirable", "is_audio_message"):
        if flag in fields:
            filters.append(f"coalesce(m.{flag}, 0) = 0")
    if "associated_message_guid" in fields:
        filters.append("coalesce(m.associated_message_guid, '') = ''")
    if "service_name" in columns("chat"):
        filters.append("c.service_name = 'iMessage'")
    if columns("message_attachment_join"):
        extras.append("EXISTS(SELECT 1 FROM message_attachment_join a WHERE a.message_id=m.rowid) AS media")
    else:
        extras.append("0 AS media")
    return db.execute(f"""
        SELECT c.guid AS chat, {title} AS title, m.guid, m.date, m.text,
               m.is_from_me, h.id AS sender, {', '.join(extras)}
        FROM message m
        JOIN chat_message_join j ON j.message_id=m.rowid
        JOIN chat c ON c.rowid=j.chat_id
        LEFT JOIN handle h ON h.rowid=m.handle_id
        WHERE {' AND '.join(filters)}
        ORDER BY m.rowid
    """)


def clean(value):
    return value if isinstance(value, str) and value.strip() else None


def encode(value):
    return json.dumps(value, ensure_ascii=False, separators=(",", ":")).encode("utf-8")


def project(db, since, before):
    db.row_factory = sqlite3.Row
    seen, chats = set(), {}
    data = bytearray(b'{"messages":[')
    skipped = unsupported = 0
    too_large = ExportError("Import too large. Select a shorter date interval.")
    for row in rows(db):
        date = milliseconds(row["date"])
        guid = clean(row["guid"])
        chat = clean(row["chat"])
        if not date or not guid or not chat or row["is_from_me"] not in (0, 1):
            skipped += 1
            continue
        if not since <= date < before or (chat, guid) in seen:
            continue
        body = clean(row["text"])
        if not body and row["attributedBody"]:
            body = clean(attributed_text(row["attributedBody"]))
            if not body:
                unsupported += 1
        media = bool(row["media"] or row["cache_has_attachments"])
        subject = clean(row["subject"])
        if not media and not clean(((subject or "") + (body or "")).replace("\ufffc", "")):
            skipped += 1
            continue
        if seen:
            data.extend(b",")
        seen.add((chat, guid))
        chats.setdefault(chat, {"guid": chat, "displayName": clean(row["title"])})
        message = {"chat": chat, "guid": guid, "dateCreated": date,
                   "isFromMe": bool(row["is_from_me"]), "text": body}
        if media:
            message["hasAttachments"] = True
        if subject:
            message["subject"] = subject
        if not message["isFromMe"] and clean(row["sender"]):
            message["handle"] = {"address": row["sender"]}
        data.extend(encode(message))
        if len(data) > MAX_JSON or len(chats) > 100000 or len(seen) > 2000000:
            raise too_large
    if not seen:
        raise ExportError(f"No importable messages. Unsupported bodies: {unsupported}.")
    data.extend(b'],"atts":[],"chats":')
    data.extend(encode(list(chats.values())))
    data.extend(b"}")
    if len(data) > MAX_JSON:
        raise too_large
    return data, (len(chats), len(seen), skipped, unsupported)


def export(source, destination, since=0, before=MAX_MS + 1):
    if since >= before:
        raise ExportError("The end date must be later than the start date.")
    uri = source.resolve(strict=True).as_uri() + "?mode=ro"
    with closing(sqlite3.connect(uri, uri=True)) as db:
        db.execute("PRAGMA query_only=ON")
        db.execute("PRAGMA trusted_schema=OFF")
        db.execute("PRAGMA temp_store=MEMORY")
        db.execute("BEGIN")
        data, stats = project(db, since, before)
    fd = os.open(destination, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    try:
        with os.fdopen(fd, "wb") as output:
            output.write(struct.pack(">I", len(data)))
            output.write(data)
            output.flush()
            os.fsync(output.fileno())
    except BaseException:
        destination.unlink(missing_ok=True)
        raise
    return stats


def midnight(value):
    day = dt.date.fromisoformat(value)
    return (day - dt.date(1970, 1, 1)).days * 86400000


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", type=Path, required=True, help="local Messages chat.db")
    parser.add_argument("--output", type=Path, required=True, help="new private plaintext archive")
    parser.add_argument("--since", type=midnight, default=0, help="inclusive UTC date YYYY-MM-DD")
    parser.add_argument("--before", type=midnight, default=MAX_MS + 1, help="exclusive UTC date YYYY-MM-DD")
    args = parser.parse_args()
    try:
        stats = export(args.input, args.output, args.since, args.before)
    except ExportError as exc:
        print(exc, file=sys.stderr)
        return 1
    except FileExistsError:
        print("Choose a new output file.", file=sys.stderr)
        return 1
    except (sqlite3.Error, OSError, UnicodeError):
        print("Check input access, Messages schema and output location.", file=sys.stderr)
        return 1
    print("Chats: %d. Messages: %d. Skipped rows: %d. Unsupported bodies: %d." % stats)
    print("This archive contains plaintext. Keep it private.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
