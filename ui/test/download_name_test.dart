import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/media/data/download_name.dart";

void main() {
  test("attachment save names preserve extensions at the UTF-8 byte limit", () {
    final fit = "${"a" * 251}.pdf";
    check(downloadName(fit)).equals(fit);
    final String long = downloadName("${"📷" * 100}.jpeg");
    check(long).equals("${"📷" * 62}.jpeg");
    check(utf8.encode(long).length <= 255).isTrue();
    check(downloadName("a" * 260)).equals("a" * 255);
  });
}
