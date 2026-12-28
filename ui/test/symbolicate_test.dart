import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:source_maps/source_maps.dart";
import "package:source_span/source_span.dart";

import "../tool/symbolicate.dart";

void main() {
  // One made-up function, compiled to offset 40 of the only line.
  final String map = jsonEncode(
    (SourceMapBuilder()..addLocation(
          SourceLocation(0, sourceUrl: "loom:///ui/a.dart", line: 11),
          SourceLocation(40, line: 0, column: 40),
          "openChat",
        ))
        .build("main.dart.wasm"),
  );

  List<String> frames(List<Map<String, Object>> of) => symbolicate(
    jsonDecode(
      jsonEncode({
        "entries": [
          {
            "data": {
              "values": [
                {
                  "stacktrace": {"frames": of},
                },
              ],
            },
          },
        ],
      }),
    ) as Object,
    (name) => name == "main.dart.wasm" ? map : null,
  );

  test("a frame is named by its build's source map", () {
    check(
      frames([
        {
          "function": "M",
          "filename": "main.dart.wasm",
          "lineNo": 1,
          "colNo": 41,
        },
      ]),
    ).deepEquals(["openChat loom:///ui/a.dart:12"]);
  });

  test("a frame of a file with no map stays as it was", () {
    check(
      frames([
        {
          "function": "sG",
          "filename": "main.dart.mjs",
          "lineNo": 3,
          "colNo": 28,
        },
      ]),
    ).deepEquals(["sG main.dart.mjs:3:28"]);
  });
}
