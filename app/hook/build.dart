import "package:flutter_rust_bridge_hooks/flutter_rust_bridge_hooks.dart";

void main(List<String> args) async {
  await build(args, (input, output) async {
    // Cargo's dep-info lists the path dependency's sources, not its manifest
    // or the workspace's, which holds the release profile and the patches.
    output.dependencies
      ..add(input.packageRoot.resolve("../core/Cargo.toml"))
      ..add(input.packageRoot.resolve("../Cargo.toml"));
    await const FlutterRustBridgeNativeAssetsBuilder(
      extraCargoBuildArgs: ["--locked"],
    ).run(input: input, output: output);
  });
}
