import "dart:async";
import "dart:convert";

import "package:clock/clock.dart";
import "package:crypto/crypto.dart";
import "package:flutter/foundation.dart";
import "package:flutter/services.dart";
import "package:hooks_riverpod/legacy.dart";

import "../../push/application/matrix_delivery.dart"
    show matrixDeliveryIdentity, matrixDeliveryScope;
import "../../session/application/account.dart";
import "../../session/data/live_session.dart";
import "../../session/domain/session.dart";

/// The Android receiver hands a wake to this queue when the app is alive.
/// A cold engine has exclusive ownership until its single dispatch finishes.
final ChangeNotifierProviderFamily<ScheduledMessages, LoomSession>
scheduledProvider = ChangeNotifierProvider.autoDispose
    .family<ScheduledMessages, LoomSession>((ref, session) {
      final queue = ScheduledMessages(
        session,
        host:
            !kIsWeb &&
                defaultTargetPlatform == TargetPlatform.android &&
                session is LiveSession
            ? _AndroidWake(session)
            : null,
        current: () =>
            ref.mounted && identical(ref.read(accountProvider).value, session),
      );
      unawaited(queue.load());
      return queue;
    });

typedef ScheduledText = ({String room, String body, DateTime at, bool claimed});

/// The native owner receives deadlines and generic review status only.
abstract interface class ScheduleHost {
  Future<bool> attach(Future<void> Function() wake);
  Future<bool> authorized();
  Future<void> arm(DateTime? at, {required DateTime? issue});
  void detach();
}

class ScheduledMessages extends ChangeNotifier {
  new(
    this.session, {
    required this.current,
    this.host,
    this.background = false,
  });
  final ScheduleHost? host;
  final bool background;
  Completer<void>? _idle = Completer<void>();
  final _blocked = <ScheduledText>{};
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
      if (host != null && !await host!.attach(wake)) {
        failed = true;
        return;
      }
      if (_closed || !current()) return;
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
      await _finish();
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
    _idle = Completer<void>();
    _next?.cancel();
    notifyListeners();
    try {
      await _save([..._items.where((m) => m != remove), ?add]);
      failed = false;
      _blocked.remove(remove);
      return true;
    } on Object {
      failed = true;
      return false;
    } finally {
      await _finish();
    }
  }

  static bool missed(ScheduledText m) =>
      clock.now().difference(m.at) >= const Duration(minutes: 1);

  ScheduledText? get _nextPending => _items
      .where((m) => !m.claimed && !missed(m) && !_blocked.contains(m))
      .firstOrNull;

  Future<void> _finish() async {
    _items.sort((a, b) => a.at.compareTo(b.at));
    final ScheduledText? next = _nextPending;
    if (!_closed && current() && _loaded && _snapshot != null && host != null) {
      try {
        final DateTime? issue =
            _blocked.lastOrNull?.at ??
            _items.where((m) => m.claimed || missed(m)).lastOrNull?.at;
        await host!.arm(next?.at, issue: issue);
      } on Object {
        failed = true;
      }
    }
    busy = false;
    _idle?.complete();
    _idle = null;
    if (_closed) return;
    if (next != null && !background && current()) {
      _next = Timer(next.at.difference(clock.now()), () => unawaited(wake()));
    }
    notifyListeners();
  }

  /// A platform wake and the ordinary Dart timer can arrive together.
  /// Re-read the queue after each write and process an entire due batch.
  Future<void> wake() async {
    while (!_closed && current()) {
      if (_idle case final idle?) {
        await idle.future;
        continue;
      }
      _next?.cancel();
      if (!_loaded || host != null && _snapshot == null) {
        throw StateError("Schedule unavailable");
      }
      final ScheduledText? m = _nextPending;
      if (m == null || m.at.isAfter(clock.now())) {
        busy = true;
        _idle = Completer<void>();
        await _finish();
        return;
      }
      await _dispatch(m);
      final ScheduledText? pending = _nextPending;
      if (pending == null || pending.at.isAfter(clock.now())) return;
    }
  }

  Future<void> _dispatch(ScheduledText m) async {
    if (_closed || !current()) return;
    busy = true;
    _idle = Completer<void>();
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
      if (host != null && !await host!.authorized()) {
        _blocked.add(m);
        failed = true;
        return;
      }
      await _save([..._items.where((item) => item != m), claimed]);
      if (host != null && !await host!.authorized()) return;
      if (_closed || !current() || missed(m)) return;
      try {
        // A stalled hand-off is ambiguous. Keep the durable claim and
        // leave time to arm the next wake before Android ends this one.
        await session
            .sendText(roomId: m.room, body: m.body)
            .timeout(const Duration(seconds: 5));
      } on Object {
        return;
      }
      await _save([..._items.where((item) => item != claimed)]);
    } on Object {
      _blocked.add(m);
      failed = true;
    } finally {
      await _finish();
    }
  }

  @override
  void dispose() {
    _closed = true;
    host?.detach();
    _next?.cancel();
    super.dispose();
  }
}

const _channel = MethodChannel("dev.petalnet.loom/scheduled");

class _AndroidWake implements ScheduleHost {
  new(this.session, {this.scope, this.headless = false});
  final LiveSession session;
  String? scope;
  final bool headless;
  bool closed = false;
  static _AndroidWake? _owner;

  @override
  Future<bool> attach(Future<void> Function() wake) async {
    final String device = (await (await session.ready).savedAs()).device;
    final String expected = matrixDeliveryScope(session.userId(), device);
    if (headless) return expected == scope && await authorized();
    if ((await matrixDeliveryIdentity())?.scope != expected || closed) {
      return false;
    }
    scope = expected;
    _owner = this;
    _channel.setMethodCallHandler((call) async {
      if (call.method != "wake") throw MissingPluginException();
      if (call.arguments != scope || !await authorized()) return false;
      await wake();
      return !closed;
    });
    return await _channel.invokeMethod<bool>("attach", scope) == true &&
        !closed;
  }

  @override
  Future<bool> authorized() async {
    final ({String scope, String user})? id = await matrixDeliveryIdentity();
    return !closed &&
        id != null &&
        id.scope == scope &&
        id.user == session.userId() &&
        await _channel.invokeMethod<bool>("owns", scope) == true;
  }

  @override
  Future<void> arm(DateTime? at, {required DateTime? issue}) async {
    if (closed) return;
    if (await _channel.invokeMethod<bool>("arm", {
          "scope": scope,
          "at": at?.millisecondsSinceEpoch,
          "issue": issue?.millisecondsSinceEpoch,
        }) !=
        true) {
      throw StateError("Android schedule unavailable");
    }
  }

  @override
  void detach() {
    closed = true;
    if (identical(_owner, this)) {
      _owner = null;
      _channel.setMethodCallHandler(null);
      unawaited(
        _channel.invokeMethod<void>("detach", scope).catchError((Object _) {}),
      );
    }
  }
}

/// Android's one-shot receiver starts this engine only when no UI owns the
/// queue. It never opens an online presence window or starts a sync loop.
Future<void> runScheduledWake() async {
  var ok = false;
  ScheduledMessages? queue;
  try {
    final String? scope = await _channel.invokeMethod<String>("ready");
    if (scope == null || (await matrixDeliveryIdentity())?.scope != scope) {
      return;
    }
    final LiveSession? session = await LiveSession.restore();
    if (session == null) return;
    final host = _AndroidWake(session, scope: scope, headless: true);
    queue = ScheduledMessages(
      session,
      current: () => !host.closed,
      host: host,
      background: true,
    );
    await queue.load();
    if (!queue._loaded || queue._snapshot == null) return;
    await queue.wake();
    ok = !queue.failed;
  } on Object {
    // The native owner posts a content-free review notification.
  } finally {
    queue?.dispose();
    await _channel.invokeMethod<void>("done", ok);
  }
}
