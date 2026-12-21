# Export Messages on a Mac for Loom

This offline helper reads iMessages already present on your Mac. It cannot fetch missing iCloud history, export OpenBubbles on Android, or establish a live messaging connection. It uses Python 3.9 or newer and only the standard library. No Apple login is needed.

## Use the dialogs

1. Check that Messages on this Mac already contains the history you want. Keep `export.py` beside **Export for Loom.command**. The launcher opens Terminal for the duration of the export. No commands are needed. If Python isn't installed, install [Python 3 for macOS](https://www.python.org/downloads/macos/) first.
2. Double-click **Export for Loom.command**. Choose **Use Messages** for this Mac or **Choose database…** for an existing, consistent SQLite snapshot. The helper requests read-only database access. If macOS denies access, you can decline to proceed. Granting Terminal Full Disk Access affects every command run through Terminal. If you choose that route, quit other Terminal sessions first, grant access under System Settings → Privacy & Security → Full Disk Access, relaunch Terminal, and remove the permission afterward.
3. Choose a **new, local file** outside synced folders. Existing files cannot be overwritten. The result is plaintext and includes private message text, sender addresses, identifiers and timestamps. Keep it off cloud storage.
4. Transfer it to your Android phone locally. In Loom, open Settings → Chat accounts → local iMessage → Local backup → **Import chat backup**. If Loom says **Replace backup**, continuing will replace the existing imported snapshot. Keep a safe copy of any original backup you still need.
5. Check the history in Loom. Delete the plaintext transfer copies from your phone and Mac when done.

## What comes across

- The helper preserves chat and message GUIDs, sender information, timestamps, subjects, plain text, and attachment indicators. It includes no attachment files. SMS, RCS, reactions, system events and known retracted rows are excluded.
- Some modern Messages databases store text only in archived attributed strings. The helper recognizes a limited inline UTF-8 NSString representation. It skips unsupported bodies and reports their number. It never runs an Objective-C object unarchiver. A message with an unsupported body may still appear if it has a subject or attachment.
- The output has a four-byte big-endian length followed by UTF-8 JSON, matching Loom’s legacy backup reader. Despite the extension it is not a standalone JSON document. Do not edit it in a text editor.
- Loom limits the JSON payload to 32 MiB. If necessary choose one shorter date range. Dates use UTC and exclude the end date. **Multiple snapshots do not combine** in Loom’s legacy import.
- This helper is experimental. Tests use synthetic databases only. macOS schema and archive variants may omit messages or prevent an export. The helper does not change the source message records.

## Optional command line

From this directory, supply both paths explicitly.

```sh
python3 export.py --input /path/to/chat.db --output /private/local/history.json
python3 export.py --input /path/to/chat.db --output /private/local/january.json --since 2026-01-01 --before 2026-02-01
python3 -B -m unittest discover -s .
```

The connection uses SQLite read-only mode and a single read transaction. Prefer the original database or a consistent SQLite snapshot. Copying only a live chat.db file can omit recent transactions in its write-ahead log.
