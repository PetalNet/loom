/// Reads a local Messages database and writes Loom's length-prefixed import.
///
///     dart export.dart --input chat.db --output new.json [--since YYYY-MM-DD] [--before YYYY-MM-DD]
///     dart export.dart --dialogs
///
/// Imports nothing outside the SDK, so it runs without `pub get`. It reads the
/// database through the sqlite3 command, which is part of macOS.
library;

import "dart:convert";
import "dart:ffi";
import "dart:io";
import "dart:typed_data";

const int maxJsonBytes = 32 * 1024 * 1024;
const appleEpochMs = 978307200000;
const maxMs = 253402300799999;

/// Only content-free messages are suitable for the CLI.
class ExportException implements Exception {
  new(this.message);

  final String message;
}

class TooLargeException extends ExportException {
  new() : super("Import too large. Select a shorter date interval.");
}

typedef Stats = ({int chats, int messages, int skipped, int unsupported});

/// Recognizes one inline UTF-8 NSString in a typedstream attributed string.
///
/// Does not unarchive Objective-C objects, search for printable substrings or
/// interpret attribute dictionaries and URLs as message text.
String? attributedText(Uint8List bytes) {
  // One character per byte, for the string searches.
  final String blob = latin1.decode(bytes);
  if (!blob.startsWith("\x04\x0bstreamtyped")) return null;
  const marker = "\x84\x84\x08NSString\x01";
  int pos = blob.indexOf(marker);
  if (pos < 0 ||
      pos + marker.length > 256 ||
      !blob.substring(0, pos).contains("\x84\x84\x12NSAttributedString\x00")) {
    return null;
  }
  pos += marker.length;
  // The superclass is either a shared reference or an inline NSObject.
  const parent = "\x84\x84\x08NSObject\x00\x85";
  if (blob.startsWith(parent, pos)) {
    pos += parent.length;
  } else if (pos < bytes.length && bytes[pos] >= 0x92) {
    pos += 1;
  } else {
    return null;
  }
  if (bytes.length <= pos + 3 || !blob.startsWith("\x84\x01+", pos)) {
    return null;
  }
  int size = bytes[pos + 3];
  pos += 4;
  if (size == 0x81 || size == 0x82) {
    final width = size == 0x81 ? 2 : 4;
    if (bytes.length < pos + width) return null;
    final data = ByteData.sublistView(bytes, pos, pos + width);
    size = width == 2
        ? data.getInt16(0, Endian.little)
        : data.getInt32(0, Endian.little);
    pos += width;
  } else if (size > 127) {
    return null;
  }
  final int end = pos + size;
  if (size <= 0 || end >= bytes.length || bytes[end] != 0x86) return null;
  try {
    final String text = utf8.decode(Uint8List.sublistView(bytes, pos, end));
    return text.contains("\x00") ? null : text;
  } on FormatException {
    return null;
  }
}

/// An Apple timestamp as milliseconds since 1970.
int? milliseconds(Object? value) {
  if (value is! int || value <= 0) return null;
  // Apple stores seconds in older databases and nanoseconds in recent ones.
  final int delta;
  if (value < 10000000000) {
    delta = value * 1000;
  } else if (value >= 1000000000000000) {
    delta = value ~/ 1000000;
  } else {
    return null;
  }
  final int ms = delta + appleEpochMs;
  return ms <= maxMs ? ms : null;
}

/// Runs [sql] on [database], read-only, and yields each row's JSON array.
Stream<List<dynamic>> query(String database, String sql) async* {
  final Process sqlite = await Process.start("sqlite3", [
    ...["-batch", "-bail", "-readonly", "-init", "/dev/null"],
    ...["-cmd", ".timeout 5000", database],
    "PRAGMA query_only=ON; PRAGMA trusted_schema=OFF; PRAGMA temp_store=MEMORY; $sql",
  ]);
  try {
    // Its errors may quote the database, so they are not shown.
    final Future<void> errors = sqlite.stderr.drain<void>();
    await sqlite.stdin.close();
    yield* sqlite.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .map((line) => jsonDecode(line) as List<dynamic>);
    await errors;
    if (await sqlite.exitCode != 0) {
      throw const FileSystemException("sqlite3 failed");
    }
  } finally {
    sqlite.kill();
  }
}

/// The query for iMessage rows, using the columns this [database] has.
Future<String> messagesQuery(String database) async {
  final Set<(String, String)> columns = {
    await for (final [table as String, name as String] in query(database, """
      SELECT json_array(t.value, c.name)
      FROM json_each('["message","chat","message_attachment_join"]') t
      JOIN pragma_table_info(t.value) c;
    """))
      (table, name),
  };
  bool has(String table, String name) => columns.contains((table, name));

  // JSON has no blobs. A blob in one of these columns is not usable text.
  String plain(String column) =>
      "CASE WHEN typeof($column) <> 'blob' THEN $column END";
  String optional(String name) =>
      has("message", name) ? plain("m.$name") : "NULL";

  final List<String> filters = [
    "m.service = 'iMessage'",
    "c.guid GLOB 'iMessage;*'",
    for (final flag in [
      ...["item_type", "associated_message_type", "date_retracted"],
      ...["date_deleted", "is_deleted", "is_spam", "is_system_message"],
      ...["is_service_message", "is_corrupt", "is_expirable"],
      "is_audio_message",
    ])
      if (has("message", flag)) "coalesce(m.$flag, 0) = 0",
    if (has("message", "associated_message_guid"))
      "coalesce(m.associated_message_guid, '') = ''",
    if (has("chat", "service_name")) "c.service_name = 'iMessage'",
  ];
  final media = columns.any((c) => c.$1 == "message_attachment_join")
      ? "EXISTS(SELECT 1 FROM message_attachment_join a WHERE a.message_id=m.rowid)"
      : "0";
  final List<String> fields = [
    plain("c.guid"),
    if (has("chat", "display_name")) plain("c.display_name") else "NULL",
    ...["m.guid", "m.date", "m.text", "m.is_from_me", "h.id"].map(plain),
    optional("subject"),
    if (has("message", "attributedBody")) "hex(m.attributedBody)" else "''",
    optional("cache_has_attachments"),
    optional("thread_originator_guid"),
    media,
  ];
  return """
    SELECT json_array(${fields.join(", ")})
    FROM message m
    JOIN chat_message_join j ON j.message_id=m.rowid
    JOIN chat c ON c.rowid=j.chat_id
    LEFT JOIN handle h ON h.rowid=m.handle_id
    WHERE ${filters.join(" AND ")}
    ORDER BY m.rowid;
  """;
}

String? clean(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : null;

Uint8List unhex(String text) => Uint8List.fromList([
  for (var i = 0; i < text.length; i += 2)
    int.parse(text.substring(i, i + 2), radix: 16),
]);

/// The import's JSON for the messages in [database] from [since] until
/// [before].
Future<(Uint8List, Stats)> project(
  String database,
  int since,
  int before,
  int maxBytes,
) async {
  final seen = <(String, String)>{};
  final chats = <String, Map<String, Object?>>{};
  final data = BytesBuilder(copy: false);
  void write(String text) => data.add(utf8.encode(text));
  var skipped = 0;
  var unsupported = 0;

  write('{"messages":[');
  await for (final List<dynamic> row in query(
    database,
    await messagesQuery(database),
  )) {
    final [
      chatGuid,
      title,
      messageGuid,
      rawDate,
      rawText,
      fromMe,
      sender,
      rawSubject,
      attributed as String,
      hasAttachments,
      answered,
      joined,
    ] = row;
    final int? date = milliseconds(rawDate);
    final String? guid = clean(messageGuid);
    final String? chat = clean(chatGuid);
    if (date == null ||
        guid == null ||
        chat == null ||
        (fromMe != 0 && fromMe != 1)) {
      skipped++;
      continue;
    }
    if (date < since || date >= before || seen.contains((chat, guid))) continue;
    String? body = clean(rawText);
    if (body == null && attributed.isNotEmpty) {
      body = clean(attributedText(unhex(attributed)));
      if (body == null) unsupported++;
    }
    final bool media = joined != 0 || (hasAttachments ?? 0) != 0;
    final String? subject = clean(rawSubject);
    // U+FFFC stands where an attachment was.
    final String visible = "${subject ?? ""}${body ?? ""}".replaceAll(
      "\ufffc",
      "",
    );
    if (!media && clean(visible) == null) {
      skipped++;
      continue;
    }
    if (seen.isNotEmpty) write(",");
    seen.add((chat, guid));
    chats.putIfAbsent(chat, () => {"guid": chat, "displayName": clean(title)});
    final String? handle = fromMe == 1 ? null : clean(sender);
    write(
      jsonEncode({
        "chat": chat,
        "guid": guid,
        "dateCreated": date,
        "isFromMe": fromMe == 1,
        "text": body,
        if (media) "hasAttachments": true,
        "subject": ?subject,
        "threadOriginatorGuid": ?clean(answered),
        if (handle != null) "handle": {"address": handle},
      }),
    );
    if (data.length > maxBytes ||
        chats.length > 100000 ||
        seen.length > 2000000) {
      throw TooLargeException();
    }
  }
  if (seen.isEmpty) {
    throw ExportException(
      "No importable messages. Unsupported bodies: $unsupported.",
    );
  }
  write('],"atts":[],"chats":${jsonEncode(chats.values.toList())}}');
  if (data.length > maxBytes) throw TooLargeException();
  final ({int chats, int messages, int skipped, int unsupported}) stats = (
    chats: chats.length,
    messages: seen.length,
    skipped: skipped,
    unsupported: unsupported,
  );
  return (data.takeBytes(), stats);
}

/// Exports [source] to [destination], a file only its owner can read. Throws
/// [PathExistsException] rather than replace a file.
Future<Stats> export(
  File source,
  File destination, {
  int since = 0,
  int before = maxMs + 1,
  int maxBytes = maxJsonBytes,
}) async {
  if (since >= before) {
    throw ExportException("The end date must be later than the start date.");
  }
  final String database = source.resolveSymbolicLinksSync();
  final (Uint8List data, Stats stats) = await project(
    database,
    since,
    before,
    maxBytes,
  );
  // Dart cannot create a file with a given mode, and the plaintext must never
  // be readable by others, not even until a chmod.
  DynamicLibrary.process()
      .lookupFunction<UnsignedInt Function(UnsignedInt), int Function(int)>(
        "umask",
      )(0x3f); // 077
  destination.createSync(exclusive: true);
  try {
    final size = ByteData(4)..setUint32(0, data.length);
    destination.writeAsBytesSync([
      ...size.buffer.asUint8List(),
      ...data,
    ], flush: true);
  } on Object {
    destination.deleteSync();
    rethrow;
  }
  return stats;
}

/// The start of the UTC day [value], a YYYY-MM-DD date.
int midnight(String value) {
  final DateTime? date = RegExp(r"^\d{4}-\d{2}-\d{2}$").hasMatch(value)
      ? DateTime.parse("${value}T00:00:00Z")
      : null;
  // DateTime rolls 2026-02-30 over into March.
  if (date == null || !date.toIso8601String().startsWith(value)) {
    throw FormatException("Expected YYYY-MM-DD", value);
  }
  return date.millisecondsSinceEpoch;
}

/// The person closed a dialog.
class Cancelled implements Exception;

/// Runs an AppleScript and returns its result.
Future<String> dialog(String script, [List<String> values = const []]) async {
  final Process process = await Process.start("/usr/bin/osascript", [
    "-",
    ...values,
  ]);
  final Future<void> errors = process.stderr.drain<void>();
  process.stdin.write(script);
  await process.stdin.close();
  final String result = await process.stdout.transform(utf8.decoder).join();
  await errors;
  if (await process.exitCode != 0) throw Cancelled();
  return result.endsWith("\n")
      ? result.substring(0, result.length - 1)
      : result;
}

Future<void> alert(String title, String detail) => dialog(
  """
on run argv
    display alert (item 1 of argv) message (item 2 of argv)
end run""",
  [title, detail],
);

Future<int> runDialogs() async {
  final String choice = await dialog("""
    display dialog "This reads iMessage text and attachment indicators on this Mac. The new file is unencrypted. Choose a private folder outside iCloud Drive and other sync services." with title "Export for Loom" buttons {"Cancel", "Choose database…", "Use Messages"} default button "Use Messages" cancel button "Cancel"
    return button returned of result
""");
  final source = File(
    choice == "Use Messages"
        ? "${Platform.environment["HOME"]}/Library/Messages/chat.db"
        : await dialog(
            'return POSIX path of (choose file with prompt "Select a Messages chat.db")',
          ),
  );
  var since = 0;
  int before = maxMs + 1;
  while (true) {
    final destination = File(
      await dialog(
        'return POSIX path of (choose file name with prompt "Choose a new local file. Existing files will never be replaced." default name "Loom-history.json" default location (path to downloads folder))',
      ),
    );
    try {
      final Stats stats = await export(
        source,
        destination,
        since: since,
        before: before,
      );
      await alert(
        "Export saved",
        "${stats.messages} messages in ${stats.chats} chats. ${stats.skipped} skipped rows. ${stats.unsupported} unsupported bodies.\n\nTransfer the file locally to your phone, import it in Loom’s iMessage settings and delete both plaintext copies after checking your chats.",
      );
      return 0;
    } on PathExistsException {
      await alert("Choose a different name", "This file already exists.");
    } on TooLargeException {
      try {
        since = midnight(
          await dialog(
            'return text returned of (display dialog "This history exceeds Loom’s limit. Start date in UTC (YYYY-MM-DD)" default answer "")',
          ),
        );
        before = midnight(
          await dialog(
            'return text returned of (display dialog "End date in UTC, not included (YYYY-MM-DD)" default answer "")',
          ),
        );
      } on FormatException {
        await alert("Invalid date", "Enter dates as YYYY-MM-DD.");
        return 1;
      }
    } on ExportException catch (error) {
      await alert("No export created", error.message);
      return 1;
    } on Cancelled {
      rethrow;
    } on Exception {
      await alert(
        "Could not create the export",
        "Check the database and destination. For live Messages, macOS may require Full Disk Access for Terminal. See the included guide.",
      );
      return 1;
    }
  }
}

const usage =
    "Usage: dart export.dart --input chat.db --output new.json [--since YYYY-MM-DD] [--before YYYY-MM-DD]\n"
    "       dart export.dart --dialogs\n"
    "Dates are UTC; --before is exclusive. The output is a new private plaintext archive.";

Future<int> runCommand(List<String> args) async {
  final options = <String, String>{};
  for (var i = 0; i + 1 < args.length; i += 2) {
    options[args[i]] = args[i + 1];
  }
  final String? input = options.remove("--input");
  final String? output = options.remove("--output");
  final int since;
  final int before;
  try {
    since = switch (options.remove("--since")) {
      final String date? => midnight(date),
      null => 0,
    };
    before = switch (options.remove("--before")) {
      final String date? => midnight(date),
      null => maxMs + 1,
    };
  } on FormatException catch (error) {
    stderr.writeln("${error.message}: ${error.source}");
    return 2;
  }
  if (input == null ||
      output == null ||
      options.isNotEmpty ||
      args.length.isOdd) {
    stderr.writeln(usage);
    return 2;
  }
  try {
    final Stats stats = await export(
      File(input),
      File(output),
      since: since,
      before: before,
    );
    stdout
      ..writeln(
        "Chats: ${stats.chats}. Messages: ${stats.messages}. Skipped rows: ${stats.skipped}. Unsupported bodies: ${stats.unsupported}.",
      )
      ..writeln("This archive contains plaintext. Keep it private.");
    return 0;
  } on ExportException catch (error) {
    stderr.writeln(error.message);
  } on PathExistsException {
    stderr.writeln("Choose a new output file.");
  } on Exception {
    stderr.writeln("Check input access, Messages schema and output location.");
  }
  return 1;
}

Future<void> main(List<String> args) async {
  try {
    exitCode = args.length == 1 && args.single == "--dialogs"
        ? await runDialogs()
        : await runCommand(args);
  } on Cancelled {
    exitCode = 1;
  }
}
