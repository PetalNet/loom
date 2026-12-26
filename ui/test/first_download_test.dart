// What the web build downloads before its first screen (#73) is everything
// main.dart reaches without a `deferred as` import. A single ordinary import
// of a screen that waits puts it, and all it needs, back in there, and
// nothing else would say so. This reads the imports themselves.
import "dart:io";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";

const _entry = "lib/main.dart";
const _screens = "lib/src/app/screens.dart";
const _features = "lib/src/features";

/// The screens that must wait. What screens.dart defers, and what those files
/// export, is added to them.
const _waiting = [
  "$_features/people/presentation/contact_edit_page.dart",
  "$_features/people/presentation/contact_link_page.dart",
  "$_features/people/presentation/contact_media_viewer.dart",
  "$_features/people/presentation/new_group_page.dart",
  "$_features/people/presentation/room_settings_page.dart",
  "$_features/push/presentation/notification_settings.dart",
  "$_features/settings/presentation/route_settings_page.dart",
  "$_features/verification/presentation/verification_page.dart",
];

typedef _Edge = ({String to, bool deferred, bool exported});

final _comments = RegExp(r"^\s*//[^\n]*$|/\*[\s\S]*?\*/", multiLine: true);
final _directive = RegExp(
  r"^(?:import|export|part)\s+(?!of\b)([^;]*);",
  multiLine: true,
);
final _uri = RegExp("""["']([^"']+)["']""");
final _deferred = RegExp(r"\bdeferred\s+as\b");

/// The files of this package that [source], the file at [path], names, on
/// every platform: each side of a conditional import counts.
Iterable<_Edge> _edges(String path, String source) sync* {
  final String code = source.replaceAll(_comments, "");
  for (final Match directive in _directive.allMatches(code)) {
    final String text = directive[1]!;
    for (final Match uri in _uri.allMatches(text)) {
      final Uri to = Uri.parse(path).resolve(uri[1]!);
      final String? file = switch (to) {
        Uri(scheme: "") => to.path,
        Uri(
          scheme: "package",
          pathSegments: ["loom_ui_shell", ...final rest],
        ) =>
          "lib/${rest.join("/")}",
        _ => null,
      };
      if (file != null) {
        yield (
          to: file,
          deferred: _deferred.hasMatch(text),
          exported: directive[0]!.startsWith("export"),
        );
      }
    }
  }
}

/// How the entrypoint reaches each file it needs at once: the file, and the
/// one that imports it.
Map<String, String?> _eager(String Function(String path) read) {
  final Map<String, String?> from = {_entry: null};
  final List<String> left = [_entry];
  while (left.isNotEmpty) {
    final String path = left.removeLast();
    for (final _Edge edge in _edges(path, read(path))) {
      if (edge.deferred || from.containsKey(edge.to)) continue;
      from[edge.to] = path;
      left.add(edge.to);
    }
  }
  return from;
}

String _onDisk(String path) => File(path).readAsStringSync();

/// The import path to each of the waiting screens that has one.
List<String> _leaks(String Function(String path) read) {
  final Map<String, String?> eager = _eager(read);
  final List<String> deferred = [
    for (final _Edge edge in _edges(_screens, read(_screens)))
      if (edge.deferred) ...[
        edge.to,
        for (final _Edge part in _edges(edge.to, read(edge.to)))
          if (part.exported) part.to,
      ],
  ];
  return [
    for (final screen in {..._waiting, ...deferred})
      if (eager.containsKey(screen))
        [for (String? at = screen; at != null; at = eager[at]) at].reversed
            .join(" > "),
  ];
}

void main() {
  test("no ordinary import reaches a screen that is downloaded later", () {
    check(_leaks(_onDisk)).isEmpty();
  });

  test("the screens that wait are there, and the app reads past them", () {
    check(_waiting.where((screen) => !File(screen).existsSync())).isEmpty();
    final Map<String, String?> eager = _eager(_onDisk);
    // Verification is needed from the start, so this follows the imports as
    // far as there.
    check(eager)
      ..containsKey("$_features/verification/presentation/onboarding.dart")
      ..containsKey("$_features/verification/presentation/verify_sheet.dart")
      ..containsKey("$_features/people/presentation/contact_profile.dart");
  });

  test("one ordinary import of any of them is found", () {
    const home = "$_features/conversation/presentation/trust_lock.dart";
    // The app's files, with [directive] put at the top of [home].
    String Function(String path) having(String directive) =>
        (path) => path == home
        ? "$directive\n${_onDisk(path)}"
        : path.endsWith("/none.dart")
        ? ""
        : _onDisk(path);
    for (final String screen in _waiting) {
      final up = "../../../../../$screen";
      for (final directive in [
        'import "package:loom_ui_shell/${screen.substring(4)}";',
        'import "$up"\n    show Nothing;',
        'export "$up";',
        'import "none.dart"\n    if (dart.library.js_interop) "$up";',
      ]) {
        final List<String> leaks = _leaks(having(directive));
        check(because: directive, leaks).any(
          (path) => path
            ..endsWith(screen)
            ..contains("$home > "),
        );
      }
    }
    // One that is deferred or commented out is none.
    check(
      _leaks(
        having(
          'import "../../../../../${_waiting.first}"\n    deferred as later;\n'
          '// import "../../../../../${_waiting.last}";',
        ),
      ),
    ).isEmpty();
  });
}
