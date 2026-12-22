import "dart:collection";

import "dart:convert";
import "dart:math";

import "package:uuid/uuid.dart";

/// Portable per-field registers. Unlink and unpin are retained as explicit
/// values so merging a stale replica cannot restore a deleted association.
class ContactStore {
  new({int Function()? clock})
    : _clock = clock ?? (() => DateTime.now().microsecondsSinceEpoch);
  final int Function() _clock;
  final String _device = const Uuid().v4();
  int _tick = 0;
  final _fields = <String, List<Object?>>{};
  int revision = 0;
  static String id() => const Uuid().v4();
  static String key(String login, String source) =>
      const Uuid().v5(Namespace.url.value, jsonEncode(["loom", login, source]));

  String encode() => jsonEncode({
    "version": 1,
    "fields": SplayTreeMap<String, List<Object?>>.of(_fields),
  });
  void merge(String encoded) {
    final map = jsonDecode(encoded) as Map<String, dynamic>;
    if (map["version"] != 1) {
      throw const FormatException("Unknown address book version");
    }
    final incoming = (map["fields"] as Map).cast<String, List<dynamic>>();
    for (final entry in incoming.entries) {
      final next = entry.value;
      final ts = next[0] as int;
      final previous = _fields[entry.key];
      _tick = max(_tick, ts);
      if (previous == null ||
          ts > (previous[0]! as int) ||
          ts == previous[0] &&
              (next[1] as String).compareTo(previous[1]! as String) > 0) {
        _fields[entry.key] = next;
        revision++;
      }
    }
  }

  Object? get(String field) => _fields[field]?[2];
  bool has(String field) => _fields.containsKey(field);
  void put(String field, Object? value) {
    if (has(field) && get(field) == value) return;
    _tick = max(_tick + 1, _clock());
    _fields[field] = [_tick, _device, value];
    revision++;
  }

  Iterable<String> ids(String field) => _fields.keys
      .where((k) => k.startsWith("$field/"))
      .map((k) => k.substring(field.length + 1));
  bool saved(String id) => get("saved/$id") == true;
  void save(String id) => put("saved/$id", true);

  String root(String source) {
    var id = source;
    final seen = <String>{};
    while (true) {
      final parent = get("parent/$id");
      if (parent is! String) break;
      if (!seen.add(id)) return (seen.toList()..sort()).first;
      id = parent;
    }
    return id;
  }

  void link(String a, String b) {
    final main = root(a);
    final child = root(b);
    if (main == child) return;
    if (pinned(child)) {
      final rank = pinned(main)
          ? min(position(main), position(child))
          : position(child);
      pin(child, false);
      pin(main, true);
      put("order/$main", rank);
    }
    // Keep the graph flat when joining existing clusters. Detaching a
    // single account must not take its former siblings with it.
    for (final member in ids(
      "parent",
    ).where((id) => root(id) == child).toList()) {
      put("parent/$member", main);
    }
    put("parent/$child", main);
    save(main);
  }

  void unlink(String id) {
    put("parent/$id", null);
    put("apart/$id", true);
  }

  bool pinned(String id) => get("pin/$id") == true;
  double position(String id) => (get("order/$id") as num?)?.toDouble() ?? 0;
  List<String> get pins =>
      ids("pin").where(pinned).where((id) => root(id) == id).toList()
        ..sort((a, b) {
          final byPosition = position(a).compareTo(position(b));
          return byPosition == 0 ? a.compareTo(b) : byPosition;
        });
  void pin(String id, bool on) {
    if (on && !pinned(id)) {
      final last = pins.lastOrNull;
      put("order/$id", last == null ? 0.0 : position(last) + 1);
      save(id);
    }
    put("pin/$id", on);
  }

  void move(String id, int index) {
    final others = pins;
    if (!others.remove(id) || others.isEmpty) return;
    final i = index.clamp(0, others.length);
    final left = i == 0 ? position(others.first) - 2 : position(others[i - 1]);
    final right = i == others.length ? left + 2 : position(others[i]);
    final middle = (left + right) / 2;
    if (middle <= left || middle >= right) {
      others.insert(i, id);
      for (final (j, key) in others.indexed) {
        put("order/$key", j.toDouble());
      }
    } else {
      put("order/$id", middle);
    }
  }

  void importPins(Iterable<String> ordered) {
    if (has("imported")) return;
    for (final id in ordered.map(root).toSet()) {
      if (!has("pin/$id")) pin(id, true);
    }
    put("imported", true);
  }

  /// Native lookup keys and local route IDs live in a separate device index.
  /// The synced profile contains only user-facing contact fields.
  void phone(String id, String name, List<String> handles, {String? photo}) {
    if (get("saved/$id") == false) return;
    save(id);
    put("phone/$id", name);
    put("handles/$id", jsonEncode(handles));
    if (photo != null || has("photo/$id")) put("photo/$id", photo);
  }

  List<String> handles(String id) =>
      (jsonDecode(get("handles/$id") as String? ?? "[]") as List)
          .cast<String>();
}
