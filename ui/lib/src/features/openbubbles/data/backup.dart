import "dart:async";
import "dart:convert";

import "package:flutter/foundation.dart";
import "package:freezed_annotation/freezed_annotation.dart";

part "backup.freezed.dart";

@Freezed(makeCollectionsUnmodifiable: false)
abstract class Backup with _$Backup {
  const factory({required List<BackupChat> chats, required int skipped}) =
      _Backup;
}

@Freezed(makeCollectionsUnmodifiable: false)
abstract class BackupChat with _$BackupChat {
  const factory({
    required String id,
    required String title,
    required List<BackupMessage> messages,
  }) = _BackupChat;
}

@Freezed(makeCollectionsUnmodifiable: false)
abstract class BackupMessage with _$BackupMessage {
  const factory({
    required String id,
    required String sender,
    required String text,
    required bool mine,
    required DateTime time,
    required bool hasAttachments,

    /// The ID of the message this one answers.
    String? replyTo,
  }) = _BackupMessage;
}

const _invalid = FormatException("Choose a complete OpenBubbles chat backup.");
const _tooLarge = FormatException("This backup is too large to preview.");

// OpenBubbles eed1b633: big-endian length + JSON, followed by one length
// and binary payload per bytes_id. The .json extension is misleading.
// Retain only the projected history. No data is published until EOF.
Future<Backup> readBackup(Stream<List<int>> bytes) async {
  final reader = _Frames(StreamIterator(bytes));
  try {
    final int size = await reader.length();
    if (size > 32 * 1024 * 1024) throw _tooLarge;
    final json = Uint8List(size);
    await reader.consume(size, into: json);
    final (Backup backup, int attachments) = await compute(_project, json);
    int total = size + 4;
    for (var index = 0; index < attachments; index++) {
      final int length = await reader.length();
      total += length + 4;
      if (length > 0xffffff || total > 8 * 1024 * 1024 * 1024) throw _tooLarge;
      await reader.consume(length);
    }
    if (await reader.hasBytes()) throw _invalid;
    return backup;
  } finally {
    await reader.source.cancel();
  }
}

// Avoid buffering a copy of any embedded attachment, even across chunk splits.
class _Frames {
  new(this.source);
  final StreamIterator<List<int>> source;
  List<int> _chunk = const [];
  int _offset = 0;

  Future<bool> hasBytes() async {
    while (_offset == _chunk.length) {
      if (!await source.moveNext()) return false;
      _chunk = source.current;
      _offset = 0;
    }
    return true;
  }

  Future<int> length() async {
    final header = ByteData(4);
    await consume(4, into: header.buffer.asUint8List());
    return header.getUint32(0);
  }

  Future<void> consume(int size, {Uint8List? into}) async {
    var written = 0;
    while (written < size) {
      if (!await hasBytes()) throw _invalid;
      final int count = (_chunk.length - _offset).clamp(0, size - written);
      into?.setRange(written, written + count, _chunk, _offset);
      written += count;
      _offset += count;
    }
  }
}

typedef _Row = Map<String, Object?>;

Iterable<_Row> _rows(Object? section, int limit) sync* {
  if (section is! List<Object?>) throw _invalid;
  if (section.length > limit) throw _tooLarge;
  for (final Object? row in section) {
    if (row is! _Row) throw _invalid;
    yield row;
  }
}

String? _string(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : null;

(Backup, int) _project(Uint8List data) {
  final Object? root;
  try {
    root = jsonDecode(utf8.decode(data));
  } on FormatException {
    // The original exception may retain private chat content.
    throw _invalid;
  }
  if (root is! _Row || root.length > 64) throw _invalid;
  final indices = <int>{};
  for (final _Row attachment in _rows(root["atts"], 250000)) {
    if (!attachment.containsKey("bytes_id")) continue;
    final Object? id = attachment["bytes_id"];
    if (id is! int || id < 0 || !indices.add(id)) throw _invalid;
  }
  if (indices.any((i) => i >= indices.length)) throw _invalid;

  final titles = <String, String>{};
  for (final _Row chat in _rows(root["chats"], 100000)) {
    final String? id = _string(chat["guid"]);
    // 1.15 exports also use opaque conversation IDs. Keep the exact ID
    // for joins and require explicit iMessage participant metadata.
    final Object? members = chat["participants"];
    final bool opaque =
        id != null &&
        !id.contains(";") &&
        chat["isRpSms"] == false &&
        members is List<Object?> &&
        members.isNotEmpty &&
        members.every((m) => m is _Row && m["service"] == "iMessage");
    if (id == null ||
        (!id.startsWith("iMessage;") && !opaque) ||
        chat["isRpSms"] == true) {
      continue;
    }
    if (titles.containsKey(id)) throw _invalid;
    final Object? participants = chat["participants"];
    final names = <String>[];
    if (participants is List<Object?>) {
      for (final _Row person in participants.whereType<_Row>()) {
        if (_string(person["address"]) case final name?) names.add(name);
      }
    }
    titles[id] =
        _string(chat["displayName"]) ??
        (names.isEmpty ? id.split(";").last : names.join(", "));
  }

  var skipped = 0;
  final messages = <String, List<BackupMessage>>{};
  final seen = <(String, String)>{};
  for (final _Row row in _rows(root["messages"], 2000000)) {
    final String? chat = _string(row["chat"]);
    final BackupMessage? message = _message(row);
    if (chat == null ||
        !titles.containsKey(chat) ||
        message == null ||
        !seen.add((chat, message.id))) {
      skipped++;
      continue;
    }
    (messages[chat] ??= []).add(message);
  }
  final chats = <BackupChat>[];
  for (final MapEntry<String, List<BackupMessage>> entry in messages.entries) {
    // Preserve export order for messages sharing a timestamp.
    mergeSort(entry.value, compare: (a, b) => a.time.compareTo(b.time));
    chats.add(
      BackupChat(
        id: entry.key,
        title: titles[entry.key]!,
        messages: List.unmodifiable(entry.value),
      ),
    );
  }
  chats.sort((a, b) => b.messages.last.time.compareTo(a.messages.last.time));
  return (
    Backup(chats: List.unmodifiable(chats), skipped: skipped),
    indices.length,
  );
}

BackupMessage? _message(_Row row) {
  final String? id = _string(row["guid"]);
  final Object? mine = row["isFromMe"];
  final Object? ms = row["dateCreated"];
  if (id == null ||
      mine is! bool ||
      ms is! int ||
      ms <= 0 ||
      ms > 253402300799999 ||
      row["verificationFailed"] == true ||
      (row["dateDeleted"] ?? 0) != 0 ||
      (row["itemType"] ?? 0) != 0 ||
      (_string(row["associatedMessageType"]) != null &&
          _string(row["associatedMessageGuid"]) != null)) {
    return null;
  }
  final Object? handle = row["handle"];
  final String? address = handle is _Row ? _string(handle["address"]) : null;
  final Object? attachments = row["attachments"];
  final bool media =
      row["hasAttachments"] == true ||
      (attachments is List<Object?> && attachments.isNotEmpty);
  final Object? parts = row["attributedBody"];
  String? body = _string(row["text"]);
  if (body == null && parts is List<Object?>) {
    body = _string(
      parts
          .whereType<_Row>()
          .map((p) => p["string"])
          .whereType<String>()
          .join(),
    );
  }
  final String text = [
    ?_string(row["subject"]),
    ?body,
  ].join("\n").replaceAll("\uFFFC", "");
  if (text.isEmpty && !media) return null;
  return BackupMessage(
    id: id,
    sender: mine ? "You" : address ?? "Unknown sender",
    text: text,
    mine: mine,
    time: DateTime.fromMillisecondsSinceEpoch(ms),
    hasAttachments: media,
    replyTo: _string(row["threadOriginatorGuid"]),
  );
}
