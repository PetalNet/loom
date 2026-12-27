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

/// Offline cache for Riverpod's `persist`. SharedPreferences is synchronous
/// after start-up, so cached rooms and timelines paint in the first frame;
/// on the web it is the page's localStorage, and [seal] encrypts what it
/// holds.
final class PrefsStorage extends Storage<String, String> {
  new(this.prefs, {this.seal});
  final SharedPreferences prefs;
  final CacheSeal? seal;
  static const _prefix = "cache.";

  @override
  void deleteOutOfDate() {
    final int now = clock.now().millisecondsSinceEpoch;
    for (final String key in prefs.getKeys().where(
      (k) => k.startsWith(_prefix),
    )) {
      final Object? expires = (jsonDecode(
        prefs.getString(key) ?? "{}",
      ) as Map<String, Object?>)["x"];
      if (expires is int && expires < now) unawaited(prefs.remove(key));
    }
  }

  @override
  PersistedData<String>? read(String key) {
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

  @override
  Future<void> delete(String key) {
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
      (final SharedPreferences prefs?, final CacheSeal? seal) => PrefsStorage(
        prefs,
        seal: seal,
      ),
    };
