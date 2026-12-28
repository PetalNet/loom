/// Checks the repository's own files for what a unit test can't: these are
/// rules about assets and documents, not about what the app does. Rules about
/// Dart source are in tool/loom_lints. CI's analyze job runs this. From ui/:
///
///     dart tool/check_assets.dart
library;

import "dart:convert";
import "dart:io";

import "package:crypto/crypto.dart";

final _failures = <String>[];

void _must(bool holds, String problem) {
  if (!holds) _failures.add(problem);
}

String _read(String path) => File(path).readAsStringSync();

void main() {
  _marks();
  _manifest();
  _signIn();
  _vector();
  if (_failures.isEmpty) return;
  _failures.forEach(stderr.writeln);
  exitCode = 1;
}

/// Every mark is used and has its source recorded, and is plain shapes:
/// flutter_svg draws no picture inside a pattern, and art from elsewhere must
/// bring nothing but shapes.
void _marks() {
  final String sources = _read("assets/SOURCES.md");
  final String session = _read("lib/src/features/session/domain/session.dart");
  final unsafe = RegExp(
    r"<image|<script|<pattern|<foreignobject|href\s*=|\son\w+=",
  );
  for (final File file in [
    ...Directory("assets/badges").listSync().whereType<File>(),
    ...Directory("assets/bridges").listSync().whereType<File>(),
    File("assets/element.svg"),
  ]) {
    final String name = file.uri.pathSegments.last;
    _must(
      sources.contains("| `$name` |"),
      "${file.path}: no row in assets/SOURCES.md",
    );
    if (file.path.contains("badges/")) {
      _must(
        session.contains(RegExp('["/]${RegExp.escape(name)}"')),
        "${file.path}: no network or app uses it",
      );
    }
    if (!name.endsWith(".svg")) continue;
    _must(
      !file.readAsStringSync().toLowerCase().contains(unsafe),
      "${file.path}: has more than plain shapes",
    );
  }
}

/// Only Loom itself may send a notification's actions.
void _manifest() {
  const receiver =
      "com.dexterous.flutterlocalnotifications.ActionBroadcastReceiver";
  const path = "android/app/src/main/AndroidManifest.xml";
  final List<String> found = [
    for (final Match m in RegExp("<receiver[^>]*>").allMatches(_read(path)))
      if (m[0]!.contains(receiver)) m[0]!,
  ];
  _must(
    found.length == 1 && found.single.contains('android:exported="false"'),
    "$path: needs one $receiver, not exported",
  );
}

/// The page a sign-in comes back to runs its own script and nothing else.
void _signIn() {
  const path = "web/signin.html";
  final String page = _read(path);
  final String policy = RegExp(
    'http-equiv="Content-Security-Policy" content="([^"]+)"',
  ).firstMatch(page)![1]!;
  _must(policy.contains("default-src 'none'"), "$path: allows by default");
  for (final kind in ["script", "style"]) {
    final String text = RegExp("<$kind>([^]*?)</$kind>").firstMatch(page)![1]!;
    final String hash = base64.encode(sha256.convert(utf8.encode(text)).bytes);
    _must(
      policy.contains("$kind-src 'sha256-$hash';"),
      "$path: its policy's $kind-src should be 'sha256-$hash'",
    );
  }
  _must(
    !page.contains(
      RegExp(r"<script[^>]+src=|https?:|innerHTML|postMessage\([^)]*,"),
    ),
    "$path: reaches outside itself",
  );
}

/// The draft proposal shows the test vector the core is held to.
void _vector() {
  const path = "../docs/draft-sync-msc.md";
  final String doc = _read(path);
  final vector = jsonDecode(
    _read("../core/testdata/draft_vector.json"),
  ) as Map<String, Object?>;
  for (final MapEntry(key: name, :value) in vector.entries) {
    final String? shown = RegExp(
      "<!-- vector $name -->\\s*```\\w*\n([^`]*)\n```",
    ).firstMatch(doc)?[1];
    _must(
      shown != null &&
          (value is String
              ? shown == value
              : jsonEncode(jsonDecode(shown)) == jsonEncode(value)),
      "$path: its vector $name isn't core/testdata/draft_vector.json's",
    );
  }
}
