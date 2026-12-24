import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/shared/untrusted_text.dart";

// Text a stranger wrote, shown as a name or an ID. Every one is made up.
void main() {
  test("an ID that hides something looks like it does", () {
    check(visibleId("@juno:else.example")).equals("@juno:else.example");
    check(visibleId("@ju\u200Bno:else.example"))
        .equals("@ju\uFFFDno:else.example");
    check(visibleId("@juno\u202Eelpmaxe.sdneirf:else.example"))
        .equals("@juno\uFFFDelpmaxe.sdneirf:else.example");
    check(visibleId("@a\nb:else.example")).equals("@a\uFFFDb:else.example");
    check(visibleId("@juno\uFE0F:else.example"))
        .equals("@juno\uFFFD:else.example");
  });

  test("a name is one line that reads the way it is written", () {
    check(plainName("Allotment\n  rota")).equals("Allotment rota");
    check(plainName("\u202EMilo\u200B Reyes\u2066")).equals("Milo Reyes");
    check(plainName("\u200B\u3164 ")).equals("");
    check(plainName("a" * 200).length).equals(81);
    check(plainName("a" * 200, max: 40)).equals("${"a" * 40}…");
    check(plainName("Zoë ❤️ 李")).equals("Zoë ❤️ 李");
  });

  test("a name that hides something does not read as the name without it", () {
    for (final hidden in ["\u200B", "\u3164", "\u00AD", "\u{E0041}"]) {
      check(plainName("Mi${hidden}lo")).equals("Mi lo");
    }
  });

  test("a name of letters that are drawn as nothing is no name", () {
    for (final blank in [
      "\u3164",
      "\u115F\u1160",
      "\uFFA0",
      "\u2800\u2800",
      "\u034F",
      "\u17B4\u17B5",
      "\u180B",
      "\u2065",
      "\uFFF0",
      "\u{1D159}",
      "\u{E0041}",
      "\u{E0100}",
      "\uFE0F",
    ]) {
      check(
        because: blank.runes.first.toRadixString(16),
        plainName(blank),
      ).isEmpty();
    }
  });
}
