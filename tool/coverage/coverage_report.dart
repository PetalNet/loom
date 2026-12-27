/// Readies coverage reports for Codecov, in place: every path starts at the
/// repository's root.
///
///     dart tool/coverage/coverage_report.dart REPORT=FOLDER...
///
/// Each lcov REPORT has paths that are absolute or start at FOLDER. Runs in
/// CI's coverage job, which has no `pub get`, so this imports nothing outside
/// the SDK.
library;

import "dart:io";

void main(List<String> args) {
  final Uri root = Directory.current.uri;
  for (final arg in args) {
    final [String report, String folder] = arg.split("=");
    final file = File(report);
    final String tidied = tidy(
      file.readAsStringSync(),
      root: root,
      folder: folder,
    );
    if (!tidied.contains("DA:")) throw StateError("$report covers nothing");
    file.writeAsStringSync(tidied);
  }
}

/// [report] with its paths from [root].
String tidy(String report, {required Uri root, required String folder}) {
  String fromRoot(String file) {
    final String path = root
        .resolve("$folder/")
        .resolveUri(Uri.file(file))
        .path;
    if (!path.startsWith(root.path)) {
      throw StateError("$path is outside the repository");
    }
    return Uri.decodeComponent(path.substring(root.path.length));
  }

  return [
    for (final String line in report.split("\n"))
      if (line.startsWith("SF:")) "SF:${fromRoot(line.substring(3))}" else line,
  ].join("\n");
}
