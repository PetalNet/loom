/// Packages both halves of the bridge under a URL tied to their exact bytes.
///
///     dart tool/build_web.dart
library;

import "dart:convert";
import "dart:io";

import "package:crypto/crypto.dart";

import "../../core/hook/remap_paths.dart";
import "../../tool/fdroid/version.dart" show releaseName;
import "build_web_core.dart" show wasmFeatures, wasmPackArgs;

const stem = "rust_lib_loom_spike";
const pair = ["$stem.js", "${stem}_bg.wasm"];

/// The site Flutter builds. Everything here runs from ui/.
const site = "build/web";

class BuildFailure implements Exception {
  new(this.message);

  final String message;
}

Future<void> main() async {
  Directory.current = Directory.fromUri(Platform.script.resolve(".."));
  final Directory stage = Directory.systemTemp.createTempSync("loom-web-");
  try {
    await build(stage.path);
  } on BuildFailure catch (failure) {
    stderr.writeln(failure.message);
    exitCode = 1;
  } finally {
    stage.deleteSync(recursive: true);
  }
}

Future<void> build(String stage) async {
  final String pkg = await corePackage(stage);
  // The worker that runs the core (web/core_worker.js) ships beside it, so its
  // bytes are part of the hash too.
  final String revision = digest([
    for (final file in pair) (file, File("$pkg/$file")),
    ("web/core_worker.js", File("web/core_worker.js")),
  ]);

  // Bake in which build this is (#10): Settings › About shows it and the app
  // compares the commit with the deployed /version.json. The version counts
  // first parents, as the Android release does. Source maps ride along under
  // the versioned path, so a console stack from the live site maps back to
  // Dart; browsers fetch them only for devtools.
  final String commit = read("git", ["rev-parse", "HEAD"]);
  final String n = read("git", [
    "rev-list",
    "--first-parent",
    "--count",
    "HEAD",
  ]);
  final String name = releaseName(int.parse(n));
  // The renderer comes from this site, not gstatic: the service worker already
  // precaches it, and a cold start needs no second connection (#13).
  await run("flutter", [
    ...["build", "web", "--release", "--wasm", "--source-maps"],
    // Settings and the photo viewer compile to modules of their own, fetched
    // after the first screen (#73; lib/src/app/screens.dart). Flutter refuses
    // this together with --web-content-hash: the modules keep plain names, so
    // they must sit in the same app/<digest>/ as the entrypoint that asks
    // for them.
    "--enable-wasm-deferred-loading",
    ...["--no-web-resources-cdn", "--dart-define=LOOM_CORE_REV=$revision"],
    ...["--build-name", name, "--build-number", n],
    "--dart-define=GIT_SHA=$commit",
    // Where opt-in error reports go (#96). Unset, the app has no reports.
    if (Platform.environment["LOOM_REPORT_DSN"] case final dsn?
        when dsn.isNotEmpty)
      "--dart-define=LOOM_REPORT_DSN=$dsn",
  ]);
  // Flutter also copies any old local web/pkg. Never ship that accidental pair.
  final shipped = Directory("$site/pkg");
  if (shipped.existsSync()) shipped.deleteSync(recursive: true);
  // Flutter's own note of its last build, by a hash of this machine's paths.
  File("$site/.last_build_id").deleteSync();
  copyPair(pkg, "$site/pkg/$revision");
  File("$site/core_worker.js").renameSync("$site/pkg/$revision/core_worker.js");

  checkSymbols();
  // Both renderers must resolve their entrypoint from the same Flutter build,
  // and each its deferred parts from beside it.
  final List<(String, File)> main = [
    for (final file in Directory(site).listSync().whereType<File>())
      if (file.uri.pathSegments.last case final name when compiled(name))
        (name, file),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  checkDeferred(main.map((entry) => entry.$1));
  checkPreviewDropped(main.map((entry) => entry.$2));
  dropUnusedFonts();
  for (final (name, file) in main) {
    if (name.endsWith(".map")) fixSources(file);
  }

  final String app = digest(main);
  Directory("$site/app/$app").createSync(recursive: true);
  for (final (name, file) in main) {
    file.renameSync("$site/app/$app/$name");
  }
  // The renderer can stay cached across Dart releases. Keep its own digest
  // under app/ so the server and worker both treat it as immutable.
  final String engine = digest([
    for (final path in filesUnder("canvaskit")) (path, File("$site/$path")),
  ]);
  Directory("$site/app/$engine").createSync(recursive: true);
  Directory("$site/canvaskit").renameSync("$site/app/$engine/canvaskit");

  replaceIn("flutter_bootstrap.js", {
    'entrypointBaseUrl: "./"':
        'entrypointBaseUrl: "app/$app/", canvasKitBaseUrl: "app/$engine/canvaskit/"',
  });
  // Let the page start compiling the core before Dart asks for it (#13).
  const attribute = HtmlEscape(HtmlEscapeMode.attribute);
  replaceIn("index.html", {
    '<meta name="loom" content="">':
        '<meta name="loom" content="pkg/$revision/$stem">',
    // The page's own error reports (#96), as the Dart ones are named.
    if (Platform.environment["LOOM_REPORT_DSN"] case final dsn?
        when dsn.isNotEmpty)
      '<meta name="loom-reports" content="" data-release="">':
          '<meta name="loom-reports" content="${attribute.convert(dsn)}" '
          'data-release="loom@$name+${commit.substring(0, 7)}">',
  });
  // flutter.js.map describes the standalone loader, not the assembled bootstrap.
  final bootstrap = File("$site/flutter_bootstrap.js");
  bootstrap.writeAsStringSync(
    bootstrap.readAsStringSync().replaceAll(
      RegExp(r"^//# sourceMappingURL=flutter\.js\.map$\n?", multiLine: true),
      "",
    ),
  );

  // Say what this build is (#10): its commit, the same one baked in as
  // GIT_SHA, and the digests the bootstrap loads. Like the bootstrap it sits at
  // the root, which the site serves no-cache; open tabs poll it for updates.
  // Its time is the commit's, so building a commit again gives the same file.
  final String time = DateTime.fromMillisecondsSinceEpoch(
    int.parse(read("git", ["log", "-1", "--format=%ct"])) * 1000,
    isUtc: true,
  ).toIso8601String();
  final String version = jsonEncode({
    "commit": commit,
    "app": app,
    "core": revision,
    "built": "${time.split(".").first}Z",
  });
  File("$site/version.json").writeAsStringSync("$version\n");
  writeServiceWorker(commit, [
    "app/$app",
    "pkg/$revision",
    "app/$engine/canvaskit",
  ]);

  // The wasm the page loads, compressed once at zstd's best level next to each
  // file, for a server set to serve precompressed files (Caddy's
  // `file_server { precompressed zstd }`). The core drops from 8.3 MB, as Caddy
  // compresses it per request, to 5.2 MB (#13). Level 19 keeps zstd's window at
  // 8 MiB, the most a browser will decode; --ultra levels exceed it.
  for (final String path in [
    ...filesUnder("pkg/$revision").where((path) => path.endsWith(".wasm")),
    ...filesUnder("app/$app").where((path) => path.endsWith(".wasm")),
    "app/$engine/canvaskit/skwasm.wasm",
  ]) {
    final file = "$site/$path";
    await run("zstd", ["-19", "-T0", "-q", "-f", file, "-o", "$file.zst"]);
  }
}

/// The directory that holds the core's wasm pair.
///
/// LOOM_CORE_PKG names it. CI restores it from cache when nothing the core
/// builds from has changed, and then nothing here compiles Rust; otherwise the
/// pair is built and left there for caching.
Future<String> corePackage(String stage) async {
  final Map<String, String> env = Platform.environment;
  final String pkg = switch (env["LOOM_CORE_PKG"]) {
    final String path? when path.isNotEmpty => path,
    _ => "$stage/out",
  };
  if (pair.every((file) {
    final built = File("$pkg/$file");
    return built.existsSync() && built.lengthSync() > 0;
  })) {
    stdout.writeln("Reusing the core's wasm from $pkg");
    return pkg;
  }
  String setting(String name, String fallback) => switch (env[name]) {
    final String value? when value.isNotEmpty => value,
    _ => fallback,
  };
  await run(
    "wasm-pack",
    wasmPackArgs("$stage/pkg"),
    workingDirectory: "../core/rust",
    // Thin LTO makes the wasm both slower to build and larger to download (on
    // an M-series Mac: core rebuild 59 s vs 33 s, gzip 10.6 MB vs 9.1 MB after
    // wasm-opt -O1). One codegen unit stops generic code being compiled once
    // per unit: 28.7 MB instead of 38.6 MB after -O1, 4.76 MB instead of
    // 5.23 MB at zstd -19 (#13). Android's .so keeps the release profile in
    // Cargo.toml.
    environment: {
      "RUSTFLAGS": [
        wasmFeatures,
        ...remapPaths(repository: Directory.current.parent.path),
      ].join(" "),
      "CARGO_BUILD_JOBS": setting("CARGO_BUILD_JOBS", "2"),
      "CARGO_PROFILE_RELEASE_LTO": "false",
      "CARGO_PROFILE_RELEASE_CODEGEN_UNITS": "1",
    },
  );
  copyPair("$stage/pkg", pkg);
  return pkg;
}

void copyPair(String from, String to) {
  Directory(to).createSync(recursive: true);
  for (final String file in pair) {
    File("$from/$file").copySync("$to/$file");
  }
}

/// Flutter loads every font in the manifest before main() and the service
/// worker precaches them all. Loom draws only the Rounded symbols (*_rounded),
/// and icon tree-shaking skips unused families, so the Outlined and Sharp ones
/// would ship whole: 19 MB on every cold start (#13).
void checkSymbols() {
  final List<String> others = [
    for (final file in Directory("lib").listSync(recursive: true))
      if (file is File && file.path.endsWith(".dart"))
        for (final symbol in RegExp(
          r"Symbols\.[a-z0-9_]+",
        ).allMatches(file.readAsStringSync()))
          if (!symbol[0]!.endsWith("_rounded")) "${file.path}: ${symbol[0]}",
  ];
  if (others.isNotEmpty) {
    throw BuildFailure(
      "${others.join("\n")}\nUse the _rounded symbols; the other families are not shipped",
    );
  }
}

/// Whether a file at the site's root is compiled Dart: an entrypoint
/// (main.dart.js, main.dart.mjs, main.dart.wasm), one of its deferred parts
/// (main.dart.js_1.part.js, main.dart_module1.wasm) or a source map of
/// either.
bool compiled(String name) =>
    name.startsWith("main.dart.") || name.startsWith("main.dart_module");

/// The deferred screens must have compiled to files of their own for both
/// compilers (#73). Without them the first download carries every screen
/// again, and nothing else would say so.
void checkDeferred(Iterable<String> names) {
  for (final (compiler, part) in [
    ("dart2wasm", RegExp(r"^main\.dart_module\d+\.wasm$")),
    ("dart2js", RegExp(r"^main\.dart\.js_\d+\.part\.js$")),
  ]) {
    if (!names.any(part.hasMatch)) {
      throw BuildFailure(
        "$compiler made no deferred parts: lib/src/app/screens.dart is no "
        "longer split from the first download",
      );
    }
  }
}

/// The offline preview and its reply-line comparison are for debug builds.
/// Their buttons and a message from the fixture account show whether the
/// compiler dropped them.
void checkPreviewDropped(Iterable<File> compiled) {
  for (final file in compiled) {
    final String text = latin1.decode(file.readAsBytesSync());
    if (text.contains("Explore offline preview") ||
        text.contains("Compare reply lines") ||
        text.contains("See you by the west doors.")) {
      throw BuildFailure(
        "The offline preview was compiled into a release build (${file.path})",
      );
    }
  }
}

/// Names the sources in a Dart source [map] by where they are in this
/// repository, the pub cache or the Flutter SDK. The compilers name them by
/// this machine's paths, which would change the app's digest.
void fixSources(File map) {
  final config = jsonDecode(
    File("../.dart_tool/package_config.json").readAsStringSync(),
  ) as Map<String, dynamic>;
  final roots = {
    Directory.current.parent.uri.toString(): "loom:///",
    "${config["pubCache"]}/": "pub-cache:///",
    "${config["flutterRoot"]}/": "flutter:///",
  };
  // dart2js writes paths relative to its output, .dart_tool/flutter_build/*/.
  // Flutter names that directory by a hash that covers this machine's paths.
  final Uri output = Directory.current.uri.resolve(
    ".dart_tool/flutter_build/_/",
  );
  final hashed = RegExp(r"(?<=/\.dart_tool/flutter_build/)[0-9a-f]+(?=/)");
  final json = jsonDecode(map.readAsStringSync()) as Map<String, dynamic>;
  json["sources"] = [
    for (final source in (json["sources"] as List).cast<String>())
      roots.entries.fold(
        output.resolve(source).toString().replaceFirst(hashed, "_"),
        (path, root) => path.startsWith(root.key)
            ? path.replaceFirst(root.key, root.value)
            : path,
      ),
  ];
  map.writeAsStringSync(jsonEncode(json));
}

List<Map<String, dynamic>> readFonts() => (jsonDecode(
  File("$site/assets/FontManifest.json").readAsStringSync(),
) as List).cast();

Iterable<String> fontAssets(Map<String, dynamic> font) =>
    (font["fonts"] as List).cast<Map<String, dynamic>>().map(
      (file) => "assets/${file["asset"]}",
    );

void dropUnusedFonts() {
  const unused = {
    "packages/material_symbols_icons/MaterialSymbolsOutlined",
    "packages/material_symbols_icons/MaterialSymbolsSharp",
  };
  final List<Map<String, dynamic>> fonts = readFonts();
  if (!fonts.map((font) => font["family"]).toSet().containsAll(unused)) {
    throw BuildFailure("material_symbols_icons renamed its families");
  }
  for (final Map<String, dynamic> font in fonts.where(
    (f) => unused.contains(f["family"]),
  )) {
    for (final String asset in fontAssets(font)) {
      File("$site/$asset").deleteSync();
    }
  }
  fonts.removeWhere((font) => unused.contains(font["family"]));
  File("$site/assets/FontManifest.json").writeAsStringSync(jsonEncode(fonts));
}

/// Loom's service worker (tool/loom_sw.js): this release's commit and the
/// files an offline reload needs first. Its own fetches add whatever else the
/// page loads (assets, splash, other renderers) once seen.
void writeServiceWorker(String commit, List<String> versioned) {
  final List<String> files = [
    for (final directory in versioned)
      ...filesUnder(directory)
          .where((path) => path.contains(RegExp(r"\.(js|mjs|wasm)$"))),
    ...filesUnder("splash", recursive: false),
    "assets/FontManifest.json",
    "assets/AssetManifest.bin",
    "assets/AssetManifest.bin.json",
    ...readFonts().expand(fontAssets),
  ];
  final Iterable<String> missing = files.where(
    (path) => !File("$site/$path").existsSync(),
  );
  if (missing.isNotEmpty) {
    throw BuildFailure("precache files missing: ${missing.join(", ")}");
  }
  // Relative to sw.js, so the site also works under a subpath (GitHub Pages).
  final urls = ["./", "flutter_bootstrap.js", ...files];
  File("../tool/loom_sw.js").copySync("$site/sw.js");
  replaceIn("sw.js", {
    "__LOOM_RELEASE__": commit,
    "__LOOM_PRECACHE__": const JsonEncoder.withIndent(" ").convert(urls),
  });
}

/// The paths of the files in the site's [directory], relative to the site, in
/// a stable order.
List<String> filesUnder(String directory, {bool recursive = true}) => [
  for (final entry in Directory(
    "$site/$directory",
  ).listSync(recursive: recursive))
    if (entry is File) entry.path.substring(site.length + 1),
]..sort();

/// One SHA-256 over the names and contents of [files]: the digest of what
/// `sha256sum` prints for them.
String digest(List<(String, File)> files) => sha256
    .convert(
      utf8.encode(
        files
            .map((f) => "${sha256.convert(f.$2.readAsBytesSync())}  ${f.$1}\n")
            .join(),
      ),
    )
    .toString();

/// Replaces each key with its value in one of the site's files, which must
/// contain them all.
void replaceIn(String path, Map<String, String> replacements) {
  final file = File("$site/$path");
  String text = file.readAsStringSync();
  for (final MapEntry(key: from, value: to) in replacements.entries) {
    if (!text.contains(from)) throw BuildFailure("$path lacks $from");
    text = text.replaceAll(from, to);
  }
  file.writeAsStringSync(text);
}

/// What a command prints.
String read(String executable, List<String> args) {
  final ProcessResult result = Process.runSync(executable, args);
  if (result.exitCode != 0) {
    throw BuildFailure("$executable ${args.join(" ")}: ${result.stderr}");
  }
  return (result.stdout as String).trim();
}

Future<void> run(
  String executable,
  List<String> args, {
  String? workingDirectory,
  Map<String, String>? environment,
}) async {
  final Process process = await Process.start(
    executable,
    args,
    workingDirectory: workingDirectory,
    environment: environment,
    mode: ProcessStartMode.inheritStdio,
  );
  final int code = await process.exitCode;
  if (code != 0) throw BuildFailure("$executable exited with $code");
}
