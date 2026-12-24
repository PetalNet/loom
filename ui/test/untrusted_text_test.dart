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
  });

  test("a name is one line that reads the way it is written", () {
    check(plainName("Allotment\n  rota")).equals("Allotment rota");
    check(plainName("\u202EMilo\u200B Reyes\u2066")).equals("Milo Reyes");
    check(plainName("\u200B\u3164 ")).equals("");
    check(plainName("a" * 200).length).equals(81);
  });
}
