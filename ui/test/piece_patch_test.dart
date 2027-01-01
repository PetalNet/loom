import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/conversation/domain/piece_patch.dart";

void main() {
  test(
    "updates resolve escaped pointers, copy by value and move after removal",
    () {
      const original = {
        "a/b": {
          "~": [1, 2, 3],
        },
      };
      final Map<String, dynamic> updated = patchPiece(original, [
        {
          "op": "test",
          "path": "/a~1b/~0",
          "value": [1, 2, 3],
        },
        {"op": "copy", "from": "/a~1b", "path": "/backup"},
        {"op": "move", "from": "/a~1b/~0/0", "path": "/a~1b/~0/2"},
        {"op": "replace", "path": "/a~1b/~0/0", "value": 8},
        {"op": "add", "path": "/a~1b/~0/-", "value": 5},
        {"op": "remove", "path": "/a~1b/~0/1"},
      ]);
      check(updated).deepEquals({
        "a/b": {
          "~": [8, 1, 5],
        },
        "backup": {
          "~": [1, 2, 3],
        },
      });
      check(original).deepEquals({
        "a/b": {
          "~": [1, 2, 3],
        },
      });
    },
  );

  test("bad updates never change a previous revision", () {
    final original = {
      "rows": [1, 2, 3],
    };
    for (final Map<String, Object> operation in [
      {"op": "test", "path": "/rows/0", "value": 0},
      {"op": "move", "from": "/rows", "path": "/rows/0"},
      {"op": "remove", "path": "/rows/01"},
      {"op": "add", "path": "/rows/9", "value": 1},
      {"op": "replace", "path": "/missing", "value": 1},
      {"op": "replace", "path": "/rows/0"},
      {"op": "remove", "path": "/rows/-"},
      {"op": "add", "path": "/~2", "value": <int>[]},
    ]) {
      check(
        () => patchPiece(original, [
          {"op": "remove", "path": "/rows/0"},
          operation,
        ]),
      ).throws<FormatException>();
      check(original).deepEquals({
        "rows": [1, 2, 3],
      });
    }
  });
}
