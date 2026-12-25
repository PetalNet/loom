import "dart:convert";

import "package:code_assets/code_assets.dart";
import "package:flutter_rust_bridge_hooks/flutter_rust_bridge_hooks.dart";

import "remap_paths.dart";

void main(List<String> args) async {
  await build(args, (input, output) async {
    // Only Android loads this library: the web has its own build, and
    // `flutter test` runs this hook for a host whose tests never call the core.
    // A new native platform has to be let through here.
    if (!input.config.buildCodeAssets ||
        input.config.code.targetOS != OS.android) {
      return;
    }
    final Uri repository = input.packageRoot.resolve("../");
    // Cargo's dep-info lists the path dependency's sources, not its manifest
    // or the workspace's, which holds the release profile and the patches.
    output.dependencies
      ..add(input.packageRoot.resolve("Cargo.toml"))
      ..add(repository.resolve("Cargo.toml"));
    final String root = repository.toFilePath();
    final List<String> flags = remapPaths(
      repository: root.substring(0, root.length - 1),
    );
    await FlutterRustBridgeNativeAssetsBuilder(
      extraCargoBuildArgs: [
        "--locked",
        // Cargo joins these with other flags for the target, and build scripts
        // keep this machine's own configuration.
        "--config",
        "target.'cfg(target_os = \"android\")'.rustflags=${jsonEncode(flags)}",
      ],
    ).run(input: input, output: output);
  });
}
