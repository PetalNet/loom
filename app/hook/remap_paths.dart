import "dart:io";

/// rustc flags that replace this machine's paths in the core with fixed ones,
/// so it comes out the same wherever it is built. Panic messages name source
/// files by path. [repository] is this checkout, and [toolchain] the sysroot
/// when it compiles the standard library too.
List<String> remapPaths({required String repository, String? toolchain}) {
  final env = Platform.environment;
  final cargo =
      env["CARGO_HOME"] ?? "${env["HOME"] ?? env["USERPROFILE"]}/.cargo";
  return [
    "--remap-path-prefix=$repository=/loom",
    "--remap-path-prefix=$cargo=/cargo",
    if (toolchain != null) "--remap-path-prefix=$toolchain=/rust",
  ];
}
