import "dart:convert";

import "package:flutter_rust_bridge_hooks/flutter_rust_bridge_hooks.dart";

import "remap_paths.dart";

void main(List<String> args) async {
  await build(args, (input, output) async {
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
        // Android only, which ships. Cargo joins these with other flags for the
        // target, and tests on this machine keep its own configuration.
        "--config",
        "target.'cfg(target_os = \"android\")'.rustflags=${jsonEncode(flags)}",
      ],
    ).run(input: input, output: output);
  });
}
