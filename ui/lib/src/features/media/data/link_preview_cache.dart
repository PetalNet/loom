import "dart:async";
import "dart:convert";

import "package:clock/clock.dart";
import "package:flutter/foundation.dart";
import "package:hooks_riverpod/experimental/persist.dart";

import "../../../components/small_image.dart";
import "../../../shared/storage.dart";
import "../../session/domain/session.dart";
import "media_thumbnail.dart" show ThumbnailRenderer;
import "media_thumbnail_native.dart"
    if (dart.library.js_interop) "media_thumbnail_web.dart"
    as platform;

/// Where an account's previews are kept. The entry with this name lists the
/// others, which are numbered: a key is readable, a link in it would be too.
String linkPreviewsKey(String user) => "links.$user";
String _entryKey(String user, int id) => "${linkPreviewsKey(user)}.#$id";

/// Whether a storage key of the offline cache holds link previews of [user].
bool isLinkPreviewKey(String key, String user) =>
    key == linkPreviewsKey(user) ||
    key.startsWith("${linkPreviewsKey(user)}.#");

/// How much text the previews may take together. They share the web's 5 MB
/// of localStorage with the room list and timelines, and are all read at
/// start.
const int linkPreviewsLimit = 1 << 20;

/// A picture larger than this is scaled to a card's size before it is kept,
/// and left out if that doesn't bring it under [_pictureLimit].
const int _keptAsIs = 48 << 10;
const int _pictureLimit = 128 << 10;

/// Link previews already shown, on this device (#463). Holds the latest
/// ones, up to [linkPreviewsLimit], each for as long as the other offline
/// caches.
class LinkPreviewCache {
  new(
    this._storage,
    this._user, {
    this.limit = linkPreviewsLimit,
    this._render = platform.renderThumbnail,
  });
  final Storage<String, String> _storage;
  final String _user;
  final int limit;
  final ThumbnailRenderer _render;

  /// Each link's entry and how long it is, oldest first.
  Map<String, ({int id, int size})>? _entries;

  /// Changes to the list wait for each other.
  Future<void> _tail = Future.value();

  static String _link(String url, String? shown) => jsonEncode([url, shown]);

  Future<Map<String, ({int id, int size})>> _list() async {
    if (_entries case final entries?) return entries;
    final Object? saved = await _read(linkPreviewsKey(_user));
    return _entries ??= {
      for (final e in saved as List<Object?>? ?? const [])
        if (e case [final String link, final int id, final int size])
          link: (id: id, size: size),
    };
  }

  Future<Object?> _read(String key) async {
    final PersistedData<String>? saved = await _storage.read(key);
    if (saved == null) return null;
    if (saved.expireAt case final end? when end.isBefore(clock.now())) {
      return null;
    }
    return jsonDecode(saved.data);
  }

  /// The preview kept for a link, and when it was fetched.
  Future<({LinkPreview preview, DateTime at})?> read(
    String url,
    String? shown,
  ) async {
    try {
      final ({int id, int size})? entry = (await _list())[_link(url, shown)];
      if (entry == null) return null;
      final Object? m = await _read(_entryKey(_user, entry.id));
      if (m is! Map<String, Object?>) return null;
      Uint8List? picture(String key) => switch (m[key]) {
        final String data => base64Decode(data),
        _ => null,
      };
      return (
        at: DateTime.fromMillisecondsSinceEpoch(m["at"]! as int),
        preview: LinkPreview(
          url: Uri.parse(m["url"]! as String),
          removed: (m["rm"]! as List<Object?>).cast<String>(),
          lookalike: m["like"] as String?,
          title: m["title"] as String?,
          siteName: m["site"] as String?,
          image: picture("image"),
          icon: picture("icon"),
        ),
      );
    } on Object {
      return null;
    }
  }

  /// Keeps [preview] for the link, or forgets the one it had. Failing to is
  /// no reason to fail the preview, so this never throws.
  Future<void> write(String url, String? shown, LinkPreview? preview) async {
    try {
      final String? kept = preview == null ? null : await _encode(preview);
      final Future<void> change = _tail.then(
        (_) => _replace(_link(url, shown), kept),
      );
      _tail = change.catchError((Object _) {});
      await change;
    } on Object {
      // Fetched again next time.
    }
  }

  Future<void> _replace(String link, String? kept) async {
    final Map<String, ({int id, int size})> entries = await _list();
    final List<({int id, int size})> dropped = [?entries.remove(link)];
    if (kept == null && dropped.isEmpty) return;
    if (kept != null && kept.length <= limit) {
      int total = entries.values.fold(kept.length, (n, e) => n + e.size);
      while (total > limit) {
        final ({int id, int size}) oldest = entries.remove(entries.keys.first)!;
        total -= oldest.size;
        dropped.add(oldest);
      }
      final List<int> ids = [
        for (final e in [...entries.values, ...dropped]) e.id,
      ];
      final int id = ids.fold(0, (a, b) => a > b ? a : b) + 1;
      entries[link] = (id: id, size: kept.length);
      await _storage.write(_entryKey(_user, id), kept, offlineCache);
    }
    for (final e in dropped) {
      await _storage.delete(_entryKey(_user, e.id));
    }
    await _storage.write(
      linkPreviewsKey(_user),
      jsonEncode([
        for (final MapEntry(:key, value: (:id, :size)) in entries.entries)
          [key, id, size],
      ]),
      offlineCache,
    );
  }

  Future<String> _encode(LinkPreview p) async {
    final (Uint8List? image, Uint8List? icon) = await (
      _shrink(p.image, "image/jpeg", 688, 360),
      _shrink(p.icon, "image/png", 64, 64),
    ).wait;
    return jsonEncode({
      "at": clock.now().millisecondsSinceEpoch,
      "url": "${p.url}",
      "rm": p.removed,
      "like": p.lookalike,
      "title": p.title,
      "site": p.siteName,
      "image": image == null ? null : base64Encode(image),
      "icon": icon == null ? null : base64Encode(icon),
    });
  }

  Future<Uint8List?> _shrink(
    Uint8List? bytes,
    String output,
    int maxWidth,
    int maxHeight,
  ) async {
    if (bytes == null || bytes.length <= _keptAsIs) return bytes;
    try {
      // Any site chooses this picture, and the renderer may decode it whole.
      await checkPicture(bytes);
    } on PictureTooLarge {
      // The card doesn't show it either.
      return null;
    } on Object {
      // Left to the renderer.
    }
    Uint8List? small;
    try {
      final (Uint8List, int, int)? made = await _render(
        bytes,
        "",
        "preview",
        video: false,
        output: output,
        maxWidth: maxWidth,
        maxHeight: maxHeight,
      ).timeout(const Duration(seconds: 8));
      small = made?.$1;
    } on Object {
      // The original may still do.
    }
    final Uint8List best = small != null && small.length < bytes.length
        ? small
        : bytes;
    return best.length <= _pictureLimit ? best : null;
  }
}
