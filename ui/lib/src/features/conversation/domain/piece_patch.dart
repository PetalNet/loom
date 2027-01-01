import "dart:convert";

import "package:collection/collection.dart";

typedef _Map = Map<String, dynamic>;

Never _bad() => throw const FormatException("Invalid widget update");

List<String> _pointer(Object? path) {
  if (path == "") return [];
  if (path is! String ||
      !path.startsWith("/") ||
      RegExp("~(?![01])").hasMatch(path)) {
    _bad();
  }
  final List<String> tokens = path.substring(1).split("/");
  if (tokens.length > 32) _bad();
  return [
    for (final token in tokens)
      token.replaceAll("~1", "/").replaceAll("~0", "~"),
  ];
}

int _index(String token, int length, {bool insert = false}) {
  if (insert && token == "-") return length;
  if (!RegExp(r"^(0|[1-9][0-9]{0,7})$").hasMatch(token)) _bad();
  final int index = int.parse(token);
  if (index >= length && !(insert && index == length)) _bad();
  return index;
}

Object? _read(Object? root, Iterable<String> path) {
  var value = root;
  for (final token in path) {
    if (value is _Map && value.containsKey(token)) {
      value = value[token];
    } else if (value is List<Object?>) {
      value = value[_index(token, value.length)];
    } else {
      _bad();
    }
  }
  return value;
}

Object? _write(Object? root, List<String> path, String op, Object? value) {
  if (path.isEmpty) return op == "remove" ? null : value;
  final Object? parent = _read(root, path.take(path.length - 1));
  final String key = path.last;
  if (parent is _Map) {
    if (op != "add" && !parent.containsKey(key)) _bad();
    if (op == "remove") {
      parent.remove(key);
    } else {
      parent[key] = value;
    }
  } else if (parent is List<Object?>) {
    final int index = _index(key, parent.length, insert: op == "add");
    switch (op) {
      case "add":
        parent.insert(index, value);
      case "remove":
        parent.removeAt(index);
      default:
        parent[index] = value;
    }
  } else {
    _bad();
  }
  return root;
}

void _bound(Object? value, [int depth = 0]) {
  if (depth > 32) _bad();
  if (value is List<Object?>) {
    for (final Object? item in value) {
      _bound(item, depth + 1);
    }
  } else if (value is _Map) {
    for (final Object? item in value.values) {
      _bound(item, depth + 1);
    }
  } else if (value is num && !value.isFinite) {
    _bad();
  }
}

/// Apply a bounded RFC 6902 transaction to a private copy. Check size after
/// every operation because copy can double the document repeatedly.
Map<String, dynamic> patchPiece(Map<String, dynamic> data, Object? patch) {
  if (patch is! List<Object?> || patch.length > 64) _bad();
  _bound(data);
  _bound(patch);
  Object? root = jsonDecode(jsonEncode(data));
  for (final Object? operation in patch) {
    if (operation is! _Map) _bad();
    final List<String> path = _pointer(operation["path"]);
    final Object? op = operation["op"];
    switch (op) {
      case "move" || "copy":
        final List<String> from = _pointer(operation["from"]);
        final Object? source = _read(root, from);
        if (op == "move") {
          if (path.length > from.length &&
              const ListEquality<String>().equals(
                from,
                path.take(from.length).toList(),
              )) {
            _bad();
          }
          root = _write(root, from, "remove", null);
        }
        root = _write(root, path, "add", jsonDecode(jsonEncode(source)));
      case "remove":
        root = _write(root, path, "remove", null);
      case "test":
        if (!operation.containsKey("value") ||
            !const DeepCollectionEquality().equals(
              _read(root, path),
              operation["value"],
            )) {
          _bad();
        }
      case "add" || "replace":
        if (!operation.containsKey("value")) _bad();
        root = _write(
          root,
          path,
          op! as String,
          jsonDecode(jsonEncode(operation["value"])),
        );
      default:
        _bad();
    }
    _bound(root);
    if (jsonEncode(root).length > 49152) _bad();
  }
  if (root is! _Map) _bad();
  return root;
}
