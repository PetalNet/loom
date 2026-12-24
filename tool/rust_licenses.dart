/// Writes the Rust crates Loom ships, with their licences, for the app's
/// licences screen (#113): ui/assets/licenses/rust.json.
///
/// The list is what `cargo tree` says core/rust is built from on any platform.
/// `cargo metadata` fetches those crates' sources, so the licence texts are the
/// ones the crates publish (LICENSE*, LICENCE*, COPYING*, NOTICE*). Identical texts are stored
/// once. A crate that ships no licence file gets the standard text of each
/// licence it declares, where one is known (Apache-2.0, and MIT without
/// anyone's copyright line). Path crates are left out, except the third-party
/// ones Loom patches under vendor/.
///
///     dart tool/rust_licenses.dart          # rewrite the file
///     dart tool/rust_licenses.dart --check  # fail when it is out of date
library;

import "dart:convert";
import "dart:io";

final String root = Directory.fromUri(Platform.script.resolve(".."))
    .absolute
    .path;
final vendor = "${root}vendor/";
final manifest = "${root}core/rust/Cargo.toml";
const outName = "ui/assets/licenses/rust.json";
final licenseFile = RegExp("^(license|licence|copying|notice)");

typedef Crate = ({
  String name,
  String version,
  String license,
  List<int> texts,
});

/// [value] as JSON in ASCII, so the file reads the same in any encoding.
String ascii(Object value) => jsonEncode(value).replaceAllMapped(
  RegExp(r"[^\x00-\x7f]"),
  (match) => "\\u${match[0]!.codeUnitAt(0).toRadixString(16).padLeft(4, "0")}",
);

String readText(File file) => utf8
    .decode(file.readAsBytesSync(), allowMalformed: true)
    .replaceAll("\r\n", "\n")
    .replaceAll("\r", "\n")
    .trim();

String cargo(List<String> args) {
  final ProcessResult result = Process.runSync(
    "cargo",
    [...args, "--locked", "--manifest-path", manifest],
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
  if (result.exitCode != 0) {
    throw ProcessException(
      "cargo",
      args,
      result.stderr as String,
      result.exitCode,
    );
  }
  return result.stdout as String;
}

String build() {
  final meta = jsonDecode(
    cargo(["metadata", "--format-version", "1"]),
  ) as Map<String, dynamic>;
  final List<Map<String, dynamic>> packages =
      (meta["packages"] as List).cast<Map<String, dynamic>>()
        ..sort((a, b) => (a["id"] as String).compareTo(b["id"] as String));
  // The metadata covers the whole workspace, with the features its tests turn
  // on, so ask cargo which crates the app's own build resolves to.
  final String tree = cargo([
    ...["tree", "--edges", "normal,build"],
    ...["--target", "all", "--prefix", "none"],
  ]);
  final Set<String> shipped = {
    for (final line in const LineSplitter().convert(tree))
      line.split(" ").take(2).join(" "),
  };

  // Each text's index in the file, in order of first use.
  final texts = <String, int>{};
  int add(String text) => texts.putIfAbsent(text, () => texts.length);

  // Standard texts, from the crates that ship them as LICENSE-APACHE or
  // LICENSE-MIT: the most common wording wins.
  final standard = {"Apache-2.0": <String, int>{}, "MIT": <String, int>{}};
  void count(String spdx, String text) =>
      standard[spdx]!.update(text, (n) => n + 1, ifAbsent: () => 1);

  final crates = <Crate>[];
  for (final p in packages) {
    if (!shipped.contains("${p["name"]} v${p["version"]}")) continue;
    final Directory folder = File(p["manifest_path"] as String).parent;
    if (p["source"] == null && !folder.path.startsWith(vendor)) continue;
    final List<({File file, String name})> files = [
      for (final file in folder.listSync().whereType<File>())
        (name: file.uri.pathSegments.last.toLowerCase(), file: file),
    ]..sort((a, b) => a.name.compareTo(b.name));
    final found = <int>[];
    for (final (:name, :file) in files) {
      if (!name.startsWith(licenseFile)) continue;
      final String text = readText(file);
      if (text.isEmpty) continue;
      found.add(add(text));
      if (name.startsWith(RegExp("licen[sc]e-apache"))) {
        count("Apache-2.0", text);
      } else if (name.startsWith(RegExp("licen[sc]e-mit"))) {
        final String body = const LineSplitter()
            .convert(text)
            .where((l) => !l.trim().toLowerCase().startsWith("copyright"))
            .join("\n");
        count("MIT", body.trim());
      }
    }
    crates.add((
      name: p["name"] as String,
      version: p["version"] as String,
      license: p["license"] as String? ?? "",
      texts: found,
    ));
  }
  for (final Crate crate in crates.where((c) => c.texts.isEmpty)) {
    for (final RegExpMatch spdx in RegExp(
      "[A-Za-z0-9.+-]+",
    ).allMatches(crate.license)) {
      final Map<String, int>? wordings = standard[spdx[0]];
      if (wordings == null || wordings.isEmpty) continue;
      // The first of equally common wordings, so the result is stable.
      final MapEntry<String, int> common = wordings.entries.reduce(
        (a, b) => b.value > a.value ? b : a,
      );
      crate.texts.add(add(common.key));
    }
  }
  crates.sort((a, b) {
    final int byName = a.name.compareTo(b.name);
    return byName != 0 ? byName : a.version.compareTo(b.version);
  });
  // One crate per line keeps diffs readable.
  final Iterable<String> lines = crates.map(
    (c) =>
        "[${ascii(c.name)}, ${ascii(c.version)}, ${ascii(c.license)}, ${c.texts}]",
  );
  return '{"crates": [\n${lines.join(",\n")}\n'
      '], "texts": [${texts.keys.map(ascii).join(", ")}]}\n';
}

void main(List<String> args) {
  final String fresh = build();
  final out = File("$root$outName");
  if (args.contains("--check")) {
    if (!out.existsSync() || out.readAsStringSync() != fresh) {
      stdout.writeln(
        "$outName is out of date; run dart tool/rust_licenses.dart",
      );
      exitCode = 1;
    }
    return;
  }
  out
    ..createSync(recursive: true)
    ..writeAsStringSync(fresh);
}
