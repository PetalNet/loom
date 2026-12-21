import "dart:convert";

import "package:flutter/services.dart";

import "history_reader.dart";

/// Private-worker channel only. Page contents and checkpoints are sealed in
/// Android Keystore-backed files. No rows cross the public UI channel here.
final class EncryptedHistoryJournal implements HistoryJournal {
  EncryptedHistoryJournal({required this.scope, required this.isCurrent});

  final String scope;
  final bool Function(String) isCurrent;
  static const _channel = MethodChannel("dev.petalcat.loom/openbubbles");

  void _check() {
    if (!isCurrent(scope)) throw HistoryFailure.inactive;
  }

  Future<T?> _invoke<T>(
    String method, [
    HistorySection? section,
    Map<String, Object?> data = const {},
  ]) async {
    _check();
    final result = await _channel.invokeMethod<T>(method, {
      "scope": scope,
      if (section != null) "section": section.name,
      ...data,
    });
    _check();
    return result;
  }

  Future<Map<Object?, Object?>?> _head(HistorySection section) =>
      _invoke<Map<Object?, Object?>>("historyHead", section);

  @override
  Future<HistoryCheckpoint?> load(String scope, HistorySection section) async {
    if (this.scope != scope) throw HistoryFailure.inactive;
    final head = await _head(section);
    if (head == null) return null;
    return HistoryCheckpoint(
      scope: scope,
      section: section,
      cursor: head["cursor"] as String,
      complete: head["complete"] as bool,
    );
  }

  Future<int> count(HistorySection section) async =>
      (await _head(section))?["count"] as int? ?? 0;

  Future<int> skipped(HistorySection section) async =>
      (await _head(section))?["skipped"] as int? ?? 0;

  Future<void> clear() => _invoke<void>("historyClear");

  @override
  Future<void> commit({
    required HistoryCheckpoint? previous,
    required HistoryCheckpoint next,
    required List<HistoryEntry> records,
  }) async {
    if (next.scope != scope ||
        previous != null &&
            (previous.scope != scope ||
                previous.section != next.section ||
                previous.complete)) {
      throw HistoryFailure.inactive;
    }
    final bytes = utf8.encode(
      jsonEncode([
        for (final record in records)
          {
            "sourceId": record.sourceId,
            "outcome": record.outcome.name,
            "fields": record.fields,
          },
      ]),
    );
    try {
      await _invoke<void>("historyCommit", next.section, {
        "previous": previous?.cursor,
        "cursor": next.cursor,
        "complete": next.complete,
        "count": records.length,
        "skipped": records
            .where((entry) => entry.outcome != HistoryOutcome.record)
            .length,
        "bytes": bytes,
      });
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  /// Offset includes tombstones and rejections, so clients can advance past
  /// rows they cannot render. Seek by cumulative page end, then stream pages.
  Stream<Map<String, Object?>> records(
    HistorySection section, {
    int offset = 0,
  }) async* {
    RangeError.checkNotNegative(offset, "offset");
    final head = await _head(section);
    if (head == null || offset >= (head["count"] as int)) return;
    final pages = head["pages"] as int;
    var start = 0;
    var lo = 0;
    var hi = pages;
    while (offset > 0 && lo < hi) {
      final mid = (lo + hi) ~/ 2;
      final end = (await _invoke<int>("historyEnd", section, {"index": mid}))!;
      if (end <= offset) {
        lo = mid + 1;
        start = end;
      } else {
        hi = mid;
      }
    }
    for (var index = lo; index < pages; index++) {
      final bytes = (await _invoke<Uint8List>("historyPage", section, {
        "index": index,
      }))!;
      final List<Object?> rows;
      try {
        rows = jsonDecode(utf8.decode(bytes)) as List<Object?>;
      } finally {
        bytes.fillRange(0, bytes.length, 0);
      }
      for (final row in rows) {
        if (start++ < offset) continue;
        _check();
        yield row! as Map<String, Object?>;
      }
    }
  }
}
