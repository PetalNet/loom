/// Builds the Rust core for the web dev server into web/pkg, where a build
/// without LOOM_CORE_REV loads it from. Does nothing while the last build is
/// newer than everything the core is built from. Releases use build_web.dart
/// instead.
///
///     dart tool/build_web_core.dart
library;

import "dart:io";

const ci = ".github/workflows/ci.yml";

Future<void> main() async {
  // The repository root.
  Directory.current = Directory.fromUri(Platform.script.resolve("../.."));
  final built = File("ui/web/pkg/.built");
  if (built.existsSync()) {
    final time = built.lastModifiedSync();
    final inputs = [
      ...sources(Directory("vendor")),
      ...sources(Directory("core/src")),
      ...sources(Directory("core/rust")),
      File("core/Cargo.toml"),
      File("Cargo.toml"),
      File("Cargo.lock"),
      File(ci),
      File("ui/tool/build_web_core.dart"),
    ];
    if (!inputs.any((file) => file.lastModifiedSync().isAfter(time))) {
      stdout.writeln("The web core is up to date");
      return;
    }
  }
  // Edits made during the build must count as newer than it.
  final started = DateTime.now();

  // What flutter_rust_bridge_codegen build-web runs in build_web.dart, tuned
  // for rebuild time over download size: parallel codegen units and no
  // wasm-opt, which takes longer than the compile.
  final wasmPack = await Process.start(
    "wasm-pack",
    [
      ...["build", "-t", "no-modules"],
      ...["-d", "${Directory.current.path}/ui/web/pkg"],
      ...["--no-typescript", "--no-opt", "--out-name", "rust_lib_loom_spike"],
      ...["core/rust", "--", "--locked", "-Z", "build-std=std,panic_abort"],
    ],
    environment: {
      "RUSTUP_TOOLCHAIN": wasmToolchain(),
      "RUSTFLAGS": "-C target-feature=+bulk-memory,+mutable-globals",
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

/// The nightly that CI pins for the core's wasm.
String wasmToolchain() =>
    RegExp(
          r"^ *LOOM_WASM_TOOLCHAIN: (.*)$",
          multiLine: true,
        )
        .firstMatch(
          File.fromUri(Platform.script.resolve("../../$ci")).readAsStringSync(),
        )!
        .group(1)!;

/// The files under [directory], without Cargo's build output.
Iterable<File> sources(Directory directory) sync* {
  for (final entry in directory.listSync(followLinks: false)) {
    if (entry.path.endsWith("/target")) continue;
    if (entry is File) yield entry;
    if (entry is Directory) yield* sources(entry);
  }
}
