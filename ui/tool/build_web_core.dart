/// Builds the Rust core for the web dev server into web/pkg, where a build
/// without LOOM_CORE_REV loads it from. Does nothing while the last build is
/// newer than everything the core is built from. Releases use build_web.dart
/// instead.
///
///     dart tool/build_web_core.dart
library;

import "dart:io";

Future<void> main() async {
  // The repository root.
  Directory.current = Directory.fromUri(Platform.script.resolve("../.."));
  final built = File("ui/web/pkg/.built");
  if (built.existsSync()) {
    final DateTime time = built.lastModifiedSync();
    final List<File> inputs = [
      ...sources(Directory("vendor")),
      ...sources(Directory("core/src")),
      ...sources(Directory("core/rust")),
      File("core/Cargo.toml"),
      File("Cargo.toml"),
      File("Cargo.lock"),
      File("ui/tool/build_web_core.dart"),
    ];
    if (!inputs.any((file) => file.lastModifiedSync().isAfter(time))) {
      stdout.writeln("The web core is up to date");
      return;
    }
  }
  // Edits made during the build must count as newer than it.
  final started = DateTime.now();

  // Tuned for rebuild time over the core's speed and download size: little
  // optimization, parallel codegen units, reuse of the last build's unchanged
  // ones, and no wasm-opt, which takes longer than the compile.
  final Process wasmPack = await Process.start(
    "wasm-pack",
    wasmPackArgs("${Directory.current.path}/ui/web/pkg", optimize: false),
    workingDirectory: "core/rust",
    environment: {
      "RUSTFLAGS": wasmFeatures,
      "CARGO_PROFILE_RELEASE_OPT_LEVEL": "1",
      "CARGO_PROFILE_RELEASE_INCREMENTAL": "true",
      "CARGO_PROFILE_RELEASE_LTO": "false",
      "CARGO_PROFILE_RELEASE_CODEGEN_UNITS": "16",
    },
    mode: ProcessStartMode.inheritStdio,
  );
  exitCode = await wasmPack.exitCode;
  if (exitCode != 0) return;
  built
    ..createSync()
    ..setLastModifiedSync(started);
}

/// rustc flags for the core's single-threaded wasm.
const wasmFeatures = "-C target-feature=+bulk-memory,+mutable-globals";

/// wasm-pack's arguments to build the core into [output], an absolute path.
/// Run it in core/rust, whose rust-toolchain.toml picks the toolchain.
///
/// flutter_rust_bridge's own build-web always rebuilds the standard library,
/// which takes a nightly. Only threaded wasm needs that.
List<String> wasmPackArgs(String output, {bool optimize = true}) => [
  ...["build", "-t", "no-modules", "-d", output],
  ...["--no-typescript", "--out-name", "rust_lib_loom_spike"],
  if (!optimize) "--no-opt",
  ...[".", "--", "--locked"],
];

/// The files under [directory], without Cargo's build output.
Iterable<File> sources(Directory directory) sync* {
  for (final FileSystemEntity entry in directory.listSync(followLinks: false)) {
    if (entry.path.endsWith("/target")) continue;
    if (entry is File) yield entry;
    if (entry is Directory) yield* sources(entry);
  }
}
