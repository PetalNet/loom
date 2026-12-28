/// Runs the UI's tests from a few entry points instead of one for each file,
/// which each take seconds to load. From ui/:
///
///     dart tool/test_bundled.dart BUNDLES [flutter test options]
///
/// The bundles run at once, so make one for each core: each more costs its own
/// load. The files in one share a process: what a test leaves behind reaches
/// the next ("Share nothing" in docs/testing.md). To run one file, use
/// `flutter test`.
library;

import "dart:io";

Future<void> main(List<String> args) async {
  final int count = int.parse(args.first);
  final List<String> files = [
    for (final FileSystemEntity file in Directory("test").listSync())
      if (file.path.endsWith("_test.dart") && !_isBundle(file.path))
        file.uri.pathSegments.last,
  ]..sort();
  for (final name in files) {
    _mustBundle(name, File("test/$name").readAsStringSync());
  }

  // Beside the tests, for their goldens and flutter_test_config.dart.
  final List<File> bundles = [
    for (var i = 0; i < count; i++) File("test/bundle_${i}_test.dart"),
  ];
  try {
    for (final (int i, File bundle) in bundles.indexed) {
      bundle.writeAsStringSync(
        _bundle([for (var f = i; f < files.length; f += count) files[f]]),
      );
    }
    final Process tests = await Process.start("flutter", [
      "test",
      "--concurrency=$count",
      ...args.skip(1),
      for (final bundle in bundles) bundle.path,
    ], mode: ProcessStartMode.inheritStdio);
    exitCode = await tests.exitCode;
  } finally {
    for (final bundle in bundles) {
      if (bundle.existsSync()) bundle.deleteSync();
    }
  }
}

bool _isBundle(String path) => RegExp(r"bundle_\d+_test\.dart$").hasMatch(path);

/// Refuses a file whose tests a bundle would skip or run otherwise.
void _mustBundle(String name, String source) {
  if (!RegExp(r"^void main\(\) (\{|=>)", multiLine: true).hasMatch(source)) {
    throw FormatException("$name needs a plain `void main()`");
  }
  if (RegExp(
    r"^@(Tags|TestOn|Timeout|Skip|Retry|OnPlatform)\(",
    multiLine: true,
  ).hasMatch(source)) {
    throw FormatException("$name has an annotation that a bundle would drop");
  }
}

String _bundle(List<String> files) {
  final imports = StringBuffer(
    'import "package:flutter_test/flutter_test.dart";\n',
  );
  final groups = StringBuffer();
  for (final (int i, String name) in files.indexed) {
    imports.writeln('import "$name" as t$i;');
    groups.writeln('  group("$name", t$i.main);');
  }
  return "$imports\nvoid main() {\n$groups}\n";
}
