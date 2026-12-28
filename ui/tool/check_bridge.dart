/// Every bridge function must be async. On the web FRB runs any other on a
/// thread pool, which panics without cross-origin isolation, as on GitHub
/// Pages: error reports' subscription to the core did (#96).
///
///     dart tool/check_bridge.dart
library;

import "dart:io";

void main() {
  final String generated = File.fromUri(
    Platform.script.resolve("../../core/rust/src/frb_generated.rs"),
  ).readAsStringSync();
  final List<String> names = RegExp(
    r'wrap_(?:normal|sync)::<[^(]*\(\s*flutter_rust_bridge::for_generated::TaskInfo \{\s*debug_name: "(\w+)"',
  ).allMatches(generated).map((m) => m[1]!).toList();
  final int blocking = RegExp(r"\.wrap_(?:normal|sync)::<")
      .allMatches(generated)
      .length;
  if (!generated.contains(".wrap_async::<")) {
    stderr.writeln("No bridge functions found: has the generated code moved?");
    exitCode = 1;
  } else if (blocking > 0) {
    stderr.writeln(
      "$blocking bridge function(s) are not async, which panics on the web: "
      "${names.join(", ")}",
    );
    exitCode = 1;
  }
}
