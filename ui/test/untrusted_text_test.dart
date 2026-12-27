import "dart:convert";
import "dart:io";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/shared/shown_id.dart";
import "package:loom_ui_shell/src/shared/untrusted_text.dart";

// Text a stranger wrote, shown as a name or an ID. Every one is made up, and
// the core's tests in `pins.rs` read the same table.
void main() {
  final table = jsonDecode(
    File("../core/testdata/shown_text.json").readAsStringSync(),
  ) as Map<String, Object?>;
  List<List<String>> pairs(Object? rows) => [
    for (final Object? row in rows! as List<Object?>)
      (row! as List<Object?>).cast<String>(),
  ];

  test("a name is shown as the core would give it", () {
    final List<List<String>> names = pairs(table["names"]);
    check(names).isNotEmpty();
    for (final [raw, shown] in names) {
      check(because: jsonEncode(raw), plainName(raw)).equals(shown);
      // What the core cleaned is cleaned again here.
      check(because: jsonEncode(raw), plainName(shown)).equals(shown);
    }
  });

  test("an ID is spelled as the core spells it", () {
    final List<List<String>> ids = pairs(table["ids"]);
    check(ids).isNotEmpty();
    for (final [raw, shown] in ids) {
      check(because: jsonEncode(raw), shownId(raw)).equals(shown);
    }
  });

  test("every character is kept, dropped or a gap as in the core", () {
    final characters = table["characters"]! as Map<String, Object?>;
    final found = <String, List<List<int>>>{
      "gone": [],
      "gap": [],
      "unseen": [],
    };
    for (var c = 0; c <= 0xE0FFF; c++) {
      // No characters: surrogates, and planes with nothing in them.
      if (c == 0xD800) c = 0xE000;
      if (c == 0x40000) c = 0xE0000;
      final char = String.fromCharCode(c);
      final String? kind = switch (plainName("a${char}b")) {
        "ab" => "gone",
        "a b" => "gap",
        _ => plainName(char).isEmpty ? "unseen" : null,
      };
      if (kind == null) continue;
      final List<List<int>> ranges = found[kind]!;
      if (ranges.isNotEmpty && ranges.last[1] == c - 1) {
        ranges.last[1] = c;
      } else {
        ranges.add([c, c]);
      }
    }
    for (final MapEntry(:key, value: ranges) in found.entries) {
      check(because: key, [
        for (final [a, b] in ranges)
          "${a.toRadixString(16)}-${b.toRadixString(16)}".toUpperCase(),
      ]).deepEquals([for (final [a, b] in pairs(characters[key])) "$a-$b"]);
    }
  });

  test("a sentence can carry less of a name", () {
    check(plainName("a" * 200, max: 40)).equals("${"a" * 40}…");
  });

  test("a quoted name can't close its quotation marks", () {
    for (final String mark in '"“”„‟«»＂〝〞〟❝❞'.split("")) {
      check(because: mark, quotedName("a$mark b")).equals("“a' b”");
    }
    check(quotedName("Nana's")).equals("“Nana's”");
    check(quotedName(" \u202e ")).equals("");
  });
}
