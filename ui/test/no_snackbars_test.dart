import "dart:io";

import "package:flutter_test/flutter_test.dart";

/// #56: Loom never uses snackbars or toasts. A result is shown where it
/// happened (on the row, the field or the button), so nothing in the app
/// source may raise one.
void main() {
  test("no screen raises a snackbar or a toast", () {
    final banned = RegExp(
      r"showSnackBar|\bSnackBar\(|ScaffoldMessenger|fluttertoast|Fluttertoast|showToast",
    );
    final hits = <String>[];
    for (final FileSystemEntity file in Directory(
      "lib",
    ).listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith(".dart")) continue;
      final List<String> lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final String line = lines[i];
        if (line.trimLeft().startsWith("//")) continue;
        if (banned.hasMatch(line)) hits.add("${file.path}:${i + 1}: $line");
      }
    }
    expect(hits, isEmpty, reason: hits.join("\n"));
  });
}
