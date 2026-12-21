import "dart:convert";

import "package:loom_openbubbles_engine/loom_openbubbles_bridge.dart";

enum HistorySection { chats, attachments, messages }

enum HistoryOutcome { record, tombstone, rejected }

/// Local-only projection. A tombstone and a rejected record are distinct:
/// a decoding failure must never delete an earlier record.
class HistoryEntry {
  const HistoryEntry._(this.sourceId, this.outcome, this.fields);
  final String sourceId;
  final HistoryOutcome outcome;
  final Map<String, Object?> fields;
}

class HistoryCheckpoint {
  const HistoryCheckpoint({
    required this.scope,
    required this.section,
    required this.cursor,
    required this.complete,
  });
  final String scope;
  final HistorySection section;
  final String cursor;
  final bool complete;
}

/// Store records and their continuation in one account-scoped local transaction.
/// The implementation must reject stale accounts and changed prior checkpoints
/// at commit time. Never expose cursors or rows to the public UI or logging.
abstract interface class HistoryJournal {
  Future<HistoryCheckpoint?> load(String scope, HistorySection section);
  Future<void> commit({
    required HistoryCheckpoint? previous,
    required HistoryCheckpoint next,
    required List<HistoryEntry> records,
  });
}

enum HistoryFailure {
  inactive,
  busy,
  unavailable,
  trustRequired,
  invalidPage,
  commit,
}

/// A single private borrower per registered runtime. Construction is inert.
/// Call close and await it before replacing the account or its runtime.
class HistoryReader {
  HistoryReader({
    required this.scope,
    required this.isCurrent,
    required this.journal,
    required Future<OpenBubblesCloudHistory> Function() open,
    required Future<void> Function() release,
  }) : _open = open,
       _release = release {
    if (!RegExp(r"^[0-9a-f]{32}$").hasMatch(scope))
      throw HistoryFailure.inactive;
  }

  factory HistoryReader.forRuntime({
    required String scope,
    required bool Function(String) isCurrent,
    required HistoryJournal journal,
    required OpenBubblesRuntime runtime,
  }) => HistoryReader(
    scope: scope,
    isCurrent: isCurrent,
    journal: journal,
    open: runtime.openCloudHistory,
    release: runtime.closeCloudHistory,
  );

  final String scope;
  final bool Function(String) isCurrent;
  final HistoryJournal journal;
  final Future<OpenBubblesCloudHistory> Function() _open;
  final Future<void> Function() _release;
  Future<OpenBubblesCloudHistory>? _owner;
  Future<bool>? _pending;
  Future<void>? _closing;
  bool _closed = false;

  void _check() {
    if (_closed || !isCurrent(scope)) throw HistoryFailure.inactive;
  }

  /// Explicitly fetch at most one page. The caller chooses when to resume.
  /// Only a successful local commit supplies the cursor for the next call.
  Future<bool> readNext(HistorySection section) {
    if (_pending != null) return Future.error(HistoryFailure.busy);
    if (_closed) return Future.error(HistoryFailure.inactive);
    return _pending = _read(section).whenComplete(() => _pending = null);
  }

  Future<bool> _read(HistorySection section) async {
    try {
      _check();
      final previous = await journal.load(scope, section);
      _check();
      if (previous != null) {
        if (previous.scope != scope || previous.section != section) {
          throw HistoryFailure.inactive;
        }
        if (previous.complete) return true;
        _validateCursor(previous.cursor, false);
      }
      final history = await (_owner ??= _open());
      _check();
      final trusted = await history.inClique();
      _check();
      if (!trusted) throw HistoryFailure.trustRequired;
      final page = await history.fetch(section.name, previous?.cursor);
      _check();
      _validateCursor(page.cursor, page.complete);
      if (!page.complete && page.cursor == previous?.cursor) {
        throw HistoryFailure.invalidPage;
      }
      final rows = _records(section, page.records);
      _check();
      try {
        await journal.commit(
          previous: previous,
          next: HistoryCheckpoint(
            scope: scope,
            section: section,
            cursor: page.cursor,
            complete: page.complete,
          ),
          records: rows,
        );
      } on Object {
        throw HistoryFailure.commit;
      }
      _check();
      return page.complete;
    } on HistoryFailure {
      rethrow;
    } on Object {
      throw HistoryFailure.unavailable;
    }
  }

  Future<void> close() {
    _closed = true;
    return _closing ??= _close();
  }

  Future<void> _close() async {
    try {
      await _pending;
    } on Object {
      // The caller of readNext owns its failure. Always release the borrow.
    }
    if (_owner != null) {
      _owner = null;
      try {
        await _release();
      } on Object {
        throw HistoryFailure.unavailable;
      }
    }
  }
}

void _validateCursor(String cursor, bool complete) {
  if (cursor.length > 64 * 1024 || (!complete && cursor.isEmpty)) {
    throw HistoryFailure.invalidPage;
  }
  try {
    if (base64Encode(base64Decode(cursor)) != cursor)
      throw HistoryFailure.invalidPage;
  } on FormatException {
    throw HistoryFailure.invalidPage;
  }
}

// Restrict the normalized native wire before handing records to local storage.
// Opaque sourceBytes, payload data, paths and transfer credentials stay out.
List<HistoryEntry> _records(
  HistorySection section,
  List<Map<String, Object?>> page,
) {
  if (page.length > 512) throw HistoryFailure.invalidPage;
  final seen = <String>{};
  final entries = <HistoryEntry>[];
  var total = 0;
  for (final row in page) {
    final size = utf8.encode(jsonEncode(row)).length;
    total += size;
    if (size > 256 * 1024 || total > 8 * 1024 * 1024)
      throw HistoryFailure.invalidPage;
    final id = row["sourceRecordId"];
    final outcome = row["outcome"];
    if (id is! String ||
        id.trim().isEmpty ||
        utf8.encode(id).length > 512 ||
        !seen.add(id) ||
        outcome is! Map<String, Object?>)
      throw HistoryFailure.invalidPage;
    final kind = switch (outcome["kind"]) {
      "record" => HistoryOutcome.record,
      "rejected" => HistoryOutcome.rejected,
      "tombstone" => HistoryOutcome.tombstone,
      _ => throw HistoryFailure.invalidPage,
    };
    final fields = <String, Object?>{};
    if (kind == HistoryOutcome.record) {
      final source = outcome["fields"];
      if (source is! Map<String, Object?> ||
          source["guid"] is! String ||
          (source["guid"]! as String).isEmpty)
        throw HistoryFailure.invalidPage;
      final keys = switch (section) {
        HistorySection.chats => const ["guid", "displayName", "style"],
        HistorySection.attachments => const [
          "guid",
          "mimeType",
          "totalBytes",
          "transferName",
        ],
        HistorySection.messages => const [
          "guid",
          "chat",
          "text",
          "subject",
          "dateCreated",
          "isFromMe",
          "hasAttachments",
          "threadOriginatorGuid",
          "associatedMessageType",
        ],
      };
      for (final key in keys) {
        final value = source[key];
        if (value is String || value is bool || value is int)
          fields[key] = value;
      }
      if (section == HistorySection.messages) {
        final handle = source["handle"];
        if (handle is String) {
          fields["sender"] = handle;
        } else if (handle is Map<String, Object?> &&
            handle["address"] is String) {
          fields["sender"] = handle["address"];
        }
      }
    }
    entries.add(HistoryEntry._(id, kind, Map.unmodifiable(fields)));
  }
  return List.unmodifiable(entries);
}
