import "dart:async";
import "dart:convert";

import "package:clock/clock.dart";
import "package:flutter/foundation.dart";
import "package:hooks_riverpod/experimental/persist.dart";
import "package:riverpod_annotation/riverpod_annotation.dart";
import "package:shared_preferences/shared_preferences.dart";

part "storage.g.dart";

@Riverpod(keepAlive: true)
SharedPreferences? deviceSettings(Ref ref) => null;

/// For each reload under way, the last texts [savePref] saved that it may not
/// have seen, or null for one that was removed.
final _reloads = <Map<String, String?>>[];

/// Saves [value] under [key], or removes it when null, for a text that may
/// change during a [reloadPrefs].
Future<void> savePref(
  SharedPreferences prefs,
  String key,
  String? value,
) async {
  for (final Map<String, String?> since in _reloads) {
    since[key] = value;
  }
  value == null ? await prefs.remove(key) : await prefs.setString(key, value);
}

/// Drops the texts of those keys [erased] is true for, which no reload is to
/// put back.
void forgetPrefs(bool Function(String key) erased) {
  for (final Map<String, String?> since in _reloads) {
    since.removeWhere((key, _) => erased(key));
  }
}

/// Reads device settings again without losing what is typed meanwhile (#447).
///
/// A reload replaces this window's whole copy with what was saved when it was
/// asked for. A text saved after that is on the device, but the copy would
/// hold the one before it until the next reload.
Future<void> reloadPrefs(SharedPreferences prefs) async {
  final since = <String, String?>{};
  _reloads.add(since);
  try {
    await prefs.reload();
  } finally {
    _reloads.removeWhere((other) => identical(other, since));
  }
  for (final MapEntry(:key, :value) in since.entries) {
    if (prefs.getString(key) != value) unawaited(savePref(prefs, key, value));
  }
}

/// The web's offline caches, encrypted: anything on the page's origin can
/// read localStorage, so cached message text is stored only sealed (#13).
final class CacheSeal {
  new(this.opened, this.seal);

  /// Plaintext by storage key: decrypted at start, then kept current.
  final Map<String, String> opened;
  final Future<String> Function(String name, String plain) seal;
}

/// Null on native, and on a web browser that couldn't make a key.
@Riverpod(keepAlive: true)
CacheSeal? cacheSeal(Ref ref) => null;

/// How long `persist` keeps the rooms, people and timeline caches.
const offlineCache = StorageOptions(
  cacheTime: StorageCacheTime(Duration(days: 14)),
);

typedef _WrittenKey = ({String value, String? destroyKey});
typedef _PendingWrite = ({String value, StorageOptions options});

/// Offline cache for Riverpod's `persist`. SharedPreferences is synchronous
/// after start-up, so cached rooms and timelines paint in the first frame;
/// on the web it is the page's localStorage, and [seal] encrypts what it
/// holds.
///
/// Identical writes to the same key are skipped. When [coalesce] is positive,
/// rapid writes to high-frequency cache keys (`rooms`, `rooms.*`,
/// `timeline.*`, `address.*`, `links.*`) write on the leading edge and
/// coalesce subsequent updates into one trailing write after [coalesce], or
/// immediately when [flush] is called.
final class PrefsStorage extends Storage<String, String> {
  new(this.prefs, {this.seal, this.coalesce = Duration.zero});
  final SharedPreferences prefs;
  final CacheSeal? seal;
  final Duration coalesce;
  static const _prefix = "cache.";

  final _persisted = <String, _WrittenKey>{};
  final _lastFlush = <String, DateTime>{};
  final _pending = <String, _PendingWrite>{};
  final _timers = <String, Timer>{};

  static bool _shouldCoalesce(String key) =>
      key == "rooms" ||
      key.startsWith("rooms.") ||
      key.startsWith("timeline.") ||
      key.startsWith("address.") ||
      key.startsWith("links.");

  @override
  void deleteOutOfDate() {
    final int now = clock.now().millisecondsSinceEpoch;
    for (final String key in prefs.getKeys().where(
      (k) => k.startsWith(_prefix),
    )) {
      final Object? expires = (jsonDecode(
        prefs.getString(key) ?? "{}",
      ) as Map<String, Object?>)["x"];
      if (expires is int && expires < now) {
        final String logical = key.substring(_prefix.length);
        if (!_pending.containsKey(logical)) {
          _persisted.remove(logical);
          _lastFlush.remove(logical);
        }
        unawaited(prefs.remove(key));
      }
    }
  }

  @override
  PersistedData<String>? read(String key) {
    if (_pending[key] case final pending?) {
      final Duration? ttl = pending.options.cacheTime.duration;
      return PersistedData(
        pending.value,
        destroyKey: pending.options.destroyKey,
        expireAt: ttl == null ? null : clock.now().add(ttl),
      );
    }
    final String? raw = prefs.getString("$_prefix$key");
    if (raw == null) return null;
    final m = jsonDecode(raw) as Map<String, Object?>;
    final expires = m["x"] as int?;
    var data = m["d"]! as String;
    if (seal case final seal?) {
      // Plaintext from an older build, or a key this browser lost.
      final String? opened = seal.opened["$_prefix$key"];
      if (opened == null) {
        unawaited(prefs.remove("$_prefix$key"));
        return null;
      }
      data = opened;
    }
    return PersistedData(
      data,
      destroyKey: m["k"] as String?,
      expireAt: expires == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(expires),
    );
  }

  @override
  Future<void> write(String key, String value, StorageOptions options) async {
    final _WrittenKey next = (value: value, destroyKey: options.destroyKey);
    final _PendingWrite? queued = _pending[key];
    if (queued != null &&
        queued.value == value &&
        queued.options.destroyKey == options.destroyKey) {
      return;
    }
    if (_persisted[key] == next) {
      if (queued != null) {
        _timers.remove(key)?.cancel();
        _pending.remove(key);
        if (seal case final seal?) seal.opened["$_prefix$key"] = value;
      }
      return;
    }
    if (coalesce > Duration.zero && _shouldCoalesce(key)) {
      final DateTime now = clock.now();
      final DateTime? last = _lastFlush[key];
      if (last != null) {
        final Duration elapsed = now.difference(last);
        if (elapsed >= Duration.zero && elapsed < coalesce) {
          _pending[key] = (value: value, options: options);
          if (seal case final seal?) seal.opened["$_prefix$key"] = value;
          _timers[key] ??= Timer(
            coalesce - elapsed,
            () => unawaited(_flushKey(key)),
          );
          return;
        }
      }
    }
    _timers.remove(key)?.cancel();
    _pending.remove(key);
    _lastFlush[key] = clock.now();
    _persisted[key] = next;
    try {
      await _writeNow(key, value, options);
    } on Object {
      if (_persisted[key] == next) _persisted.remove(key);
      rethrow;
    }
  }

  Future<void> _flushKey(String key) async {
    _timers.remove(key)?.cancel();
    final _PendingWrite? pending = _pending.remove(key);
    if (pending == null) return;
    final _WrittenKey next = (
      value: pending.value,
      destroyKey: pending.options.destroyKey,
    );
    if (_persisted[key] == next) return;
    _lastFlush[key] = clock.now();
    _persisted[key] = next;
    try {
      await _writeNow(key, pending.value, pending.options);
    } on Object {
      if (_persisted[key] == next) _persisted.remove(key);
      rethrow;
    }
  }

  Future<void> _writeNow(
    String key,
    String value,
    StorageOptions options,
  ) async {
    final name = "$_prefix$key";
    var data = value;
    if (seal case final seal?) {
      seal.opened[name] = value;
      data = await seal.seal(name, value);
      // A newer write or a delete came in while this one was encrypting.
      if (seal.opened[name] != value) return;
    }
    await prefs.setString(
      name,
      jsonEncode({
        "d": data,
        "k": options.destroyKey,
        "x": switch (options.cacheTime.duration) {
          final Duration d? => clock.now().add(d).millisecondsSinceEpoch,
          null => null,
        },
      }),
    );
  }

  /// Writes all coalesced cache entries immediately.
  Future<void> flush() async {
    if (_pending.isEmpty) return;
    final List<String> keys = _pending.keys.toList();
    for (final key in keys) {
      _timers.remove(key)?.cancel();
    }
    await [for (final key in keys) _flushKey(key)].wait;
  }

  @override
  Future<void> delete(String key) {
    _timers.remove(key)?.cancel();
    _pending.remove(key);
    _persisted.remove(key);
    _lastFlush.remove(key);
    seal?.opened.remove("$_prefix$key");
    return prefs.remove("$_prefix$key");
  }
}

/// Null when no device settings are injected (tests), or on a web browser
/// without a [CacheSeal]: nothing is persisted.
@Riverpod(keepAlive: true)
Storage<String, String>? cacheStorage(Ref ref) =>
    switch ((ref.watch(deviceSettingsProvider), ref.watch(cacheSealProvider))) {
      (null, _) => null,
      (_, null) when kIsWeb => null,
      (final SharedPreferences prefs?, final CacheSeal? seal) => () {
        final storage = PrefsStorage(
          prefs,
          seal: seal,
          coalesce: const Duration(milliseconds: 1500),
        );
        ref.onDispose(() => unawaited(storage.flush()));
        return storage;
      }(),
    };
