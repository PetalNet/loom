/// Names the frames of a web error report (#96). A release build's stack says
/// only where in the compiled file it was; the build's source maps say which
/// Dart function, file and line that is.
///
///     dart tool/symbolicate.dart event.json maps/
///
/// `event.json` is GlitchTip's `/api/0/issues/<id>/events/latest/`. `maps/`
/// holds the `.map` files of the report's build: the deployed site's
/// `app/<app>/` (version.json names it), or `build/web/app/*/` after building
/// the report's commit again, which gives the same files.
library;

import "dart:convert";
import "dart:io";

import "package:source_maps/source_maps.dart";

void main(List<String> args) {
  if (args.length != 2) {
    stderr.writeln("usage: dart tool/symbolicate.dart <event.json> <maps dir>");
    exitCode = 64;
    return;
  }
  final event = jsonDecode(File(args[0]).readAsStringSync()) as Object;
  symbolicate(event, (name) {
    final file = File("${args[1]}/$name.map");
    return file.existsSync() ? file.readAsStringSync() : null;
  }).forEach(stdout.writeln);
}

/// The frames of [event], newest last, each mapped through the source map
/// [mapFor] has for its file, or as it was where none covers it.
List<String> symbolicate(Object event, String? Function(String) mapFor) {
  final maps = <String, Mapping?>{};
  final lines = <String>[];
  void visit(Object? node) {
    if (node case {"frames": final List<Object?> frames}) {
      for (final f in frames) {
        if (f case final Map<Object?, Object?> frame) {
          final file = "${frame["filename"]}";
          final Object? line = frame["lineNo"] ?? frame["lineno"];
          final Object? column = frame["colNo"] ?? frame["colno"];
          final Mapping? map = maps.putIfAbsent(file, () {
            final String? text = mapFor(file);
            return text == null ? null : parse(text);
          });
          // Reports count from 1, source maps from 0.
          final SourceMapSpan? at = line is int && column is int
              ? map?.spanFor(line - 1, column - 1)
              : null;
          lines.add(
            at == null
                ? "${frame["function"]} $file:$line:$column"
                : "${at.isIdentifier ? at.text : frame["function"]} "
                      "${at.sourceUrl}:${at.start.line + 1}",
          );
        }
      }
    } else if (node case final Map<Object?, Object?> map) {
      map.values.forEach(visit);
    } else if (node case final List<Object?> list) {
      list.forEach(visit);
    }
  }

  visit(event);
  return lines;
}
