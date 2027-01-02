import "dart:async";
import "dart:convert";

import "package:clock/clock.dart";
import "package:crypto/crypto.dart";
import "package:flutter/foundation.dart";
import "package:hooks_riverpod/legacy.dart";

import "../../session/application/account.dart";
import "../../session/domain/session.dart";

/// One owner per signed-in app, never a second sender in a push engine or
/// another browser tab. The foreground app can outlive an individual chat.
final ChangeNotifierProviderFamily<ScheduledMessages, LoomSession>
scheduledProvider = ChangeNotifierProvider.autoDispose
    .family<ScheduledMessages, LoomSession>((ref, session) {
      final queue = ScheduledMessages(
        session,
        current: () =>
            ref.mounted && identical(ref.read(accountProvider).value, session),
      );
      unawaited(queue.load());
      return queue;
    });

typedef ScheduledText = ({String room, String body, DateTime at, bool claimed});

class ScheduledMessages extends ChangeNotifier {
  new(this.session, {required this.current});
  final LoomSession session;
  final bool Function() current;
  final _items = <ScheduledText>[];
  Timer? _next;
  bool _closed = false;
  bool busy = true;
  bool failed = false;
  bool _loaded = false;
  String? _snapshot;

  Iterable<ScheduledText> inRoom(String room) =>
      _items.where((m) => m.room == room);

  // A separate authenticated key in the account's device-only encrypted
  // state store. Never write the queue to shared preferences or account data.
  late final String _key = sha256
      .convert(utf8.encode(jsonEncode(["loom.schedule.v1", session.userId()])))
      .toString();
  PieceStorage get _store => session as PieceStorage;

  Future<void> load() async {
    try {
      final String? raw = await _store.pieceState(_key);
      if (raw != null) {
        final items = <ScheduledText>[];
        for (final List<Object?> row
            in (jsonDecode(raw) as List).cast<List<Object?>>()) {
          items.add((
            room: row[0]! as String,
            body: row[1]! as String,
            at: DateTime.fromMillisecondsSinceEpoch(row[2]! as int),
            claimed: row[3]! as bool,
          ));
        }
        _items.addAll(items);
      }
      _loaded = true;
      _snapshot = raw;
    } on Object {
      failed = true;
    } finally {
      _finish();
    }
  }

  Future<void> _save(List<ScheduledText> items) async {
    final String data = jsonEncode([
      for (final m in items)
        [m.room, m.body, m.at.millisecondsSinceEpoch, m.claimed],
    ]);
    if (await _store.pieceState(_key) != _snapshot || _closed || !current()) {
      throw StateError("Schedule changed");
    }
    await _store.pieceState(_key, update: data);
    // An unverified device can decline storage without throwing.
    if (await _store.pieceState(_key) != data) {
      throw StateError("Schedule unavailable");
    }
    _snapshot = data;
    _items
      ..clear()
      ..addAll(items);
  }

  Future<bool> change({ScheduledText? remove, ScheduledText? add}) async {
    if (!_loaded ||
        busy ||
        _closed ||
        !current() ||
        remove != null && !_items.contains(remove) ||
        add != null &&
            (add.claimed ||
                !add.at.isAfter(clock.now()) ||
                _items.contains(add))) {
      return false;
    }
    busy = true;
    _next?.cancel();
    notifyListeners();
    try {
      await _save([..._items.where((m) => m != remove), ?add]);
      failed = false;
      return true;
    } on Object {
      failed = true;
      return false;
    } finally {
      _finish();
    }
  }

  static bool missed(ScheduledText m) =>
      clock.now().difference(m.at) >= const Duration(minutes: 1);

  void _finish() {
    busy = false;
    if (_closed) return;
    _items.sort((a, b) => a.at.compareTo(b.at));
    final ScheduledText? next = _items
        .where((m) => !m.claimed && !missed(m))
        .firstOrNull;
    if (next != null && (!failed || next.at.isAfter(clock.now()))) {
      _next = Timer(
        next.at.difference(clock.now()),
        () => unawaited(_dispatch(next)),
      );
    }
    notifyListeners();
  }

  Future<void> _dispatch(ScheduledText m) async {
    if (_closed || !current()) return;
    if (clock.now().isBefore(m.at) || missed(m)) return _finish();
    busy = true;
    notifyListeners();
    try {
      // Persist a claim before the irreversible send. On a crash or an
      // ambiguous transport failure, leave it for review, never auto-retry.
      final ScheduledText claimed = (
        room: m.room,
        body: m.body,
        at: m.at,
        claimed: true,
      );
      await _save([..._items.where((item) => item != m), claimed]);
      if (_closed || !current() || missed(m)) return;
      try {
        await session.sendText(roomId: m.room, body: m.body);
      } on Object {
        return;
      }
      await _save([..._items.where((item) => item != claimed)]);
    } on Object {
      failed = true;
    } finally {
      _finish();
    }
  }

  @override
  void dispose() {
    _closed = true;
    _next?.cancel();
    super.dispose();
  }
}
