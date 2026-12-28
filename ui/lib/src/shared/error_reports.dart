// Opt-in error reports (#96): where Loom broke, sent to the project's
// GlitchTip. Off until turned on in Settings, and absent, setting and all,
// from a build with no address compiled in, which is every build but the
// project's own CI.
//
// A report is made only of what is compiled into the app: the kind of
// error, and the functions, files and lines it passed through. An error's
// own text is never read. It quotes whatever the code was handling (a
// message, a name, a Matrix or room ID, a token), and no pattern can tell
// a name from a word, so nothing is "cleaned" and sent: it is left out.
import "dart:async";
import "dart:convert";
import "dart:math";

import "package:flutter/foundation.dart";
import "package:flutter/services.dart" show appBuildName;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show ProviderException;
import "package:http/http.dart" as http;
import "package:shared_preferences/shared_preferences.dart";
import "package:stack_trace/stack_trace.dart";

import "fault_store_stub.dart" if (dart.library.io) "fault_store.dart";
import "kept_faults.dart";
import "storage.dart";

/// Where reports go: `--dart-define=LOOM_REPORT_DSN=…`, which
/// tool/build_web.dart and tool/build_apk.dart pass from the environment
/// variable of that name. CI sets it from a secret; it is empty in a local
/// build or a fork's, and the app then has no reports and no setting.
const reportDsn = String.fromEnvironment("LOOM_REPORT_DSN");
const _commit = String.fromEnvironment("GIT_SHA");

/// The device setting that turns reports on. Unset means off.
const errorReportsKey = "preferences.errorReports";

/// One place in the Rust core that warned, failed or panicked.
typedef CoreFault = ({String level, String target, String file, int line});

/// The envelope address for a Sentry-style DSN
/// (`https://<key>@<host>/<project>`), or null if [dsn] isn't one. Only
/// HTTPS: a report never crosses the network in the clear.
Uri? reportEndpoint(String dsn) {
  final Uri? from = Uri.tryParse(dsn.trim());
  if (from == null || from.scheme != "https" || from.host.isEmpty) return null;
  final String key = from.userInfo.split(":").first;
  final List<String> path = from.pathSegments
      .where((s) => s.isNotEmpty)
      .toList();
  if (key.isEmpty || path.isEmpty) return null;
  final String project = path.removeLast();
  // The key rides in the query, as browsers' SDKs send it: with a plain
  // text body that needs no preflight request. It is the project's public
  // write-only key, the same in every copy of the app.
  return Uri(
    scheme: "https",
    host: from.host,
    port: from.hasPort ? from.port : null,
    pathSegments: [...path, "api", project, "envelope", ""],
    queryParameters: {"sentry_key": key, "sentry_version": "7"},
  );
}

final _notCode = RegExp(r"[^A-Za-z0-9_.<>$:/ -]");

/// [s] cut down to what a name in code is made of. Everything that reaches
/// a report passes through here, so a value that isn't a code name after
/// all still can't carry a Matrix ID, an email address or a sentence.
String _code(String s, [int max = 120]) {
  final String clean = s.replaceAll(_notCode, "");
  return clean.length > max ? clean.substring(0, max) : clean;
}

/// A frame's file without where it was built or served from: a package or
/// SDK path as it is, anything else (a site's URL, a folder on the build
/// machine) by its file name alone.
String _file(Uri uri) => switch (uri.scheme) {
  "package" || "dart" => _code("$uri"),
  _ => _code(uri.pathSegments.lastOrNull ?? ""),
};

List<Map<String, Object?>> _frames(StackTrace? stack) {
  if (stack == null) return const [];
  try {
    return [
      // Sentry's order: the failing call last.
      for (final f in Trace.from(stack).frames.take(40).toList().reversed)
        if (f is! UnparsedFrame)
          {
            "function": _code(f.member ?? ""),
            "filename": _file(f.uri),
            "lineno": ?f.line,
            "colno": ?f.column,
            "in_app": !f.isCore,
          },
    ];
  } on Object {
    // A trace in a shape this can't read is sent as none.
    return const [];
  }
}

/// The report for a Dart [error]: its type and where it was thrown.
/// [library] is Flutter's name for the part that caught it.
Map<String, Object?> dartReport(
  Object error,
  StackTrace? stack, {
  String? library,
}) {
  // A failing provider reaches its readers wrapped. The wrapper's type and
  // stack are the same for every such failure; what is inside says where.
  var thrown = error;
  var at = stack;
  while (thrown is ProviderException) {
    at = thrown.stackTrace;
    thrown = thrown.exception;
  }
  return {
    "platform": "other",
    "level": "error",
    "logger": "flutter",
    "tags": {if (library != null) "caught_by": _code(library, 40)},
    "exception": {
      "values": [
        {
          "type": _code("${thrown.runtimeType}", 80),
          "stacktrace": {"frames": _frames(at)},
        },
      ],
    },
  };
}

final _rustPath = RegExp(r"^[A-Za-z0-9_:]{0,120}$");
final _rustFile = RegExp(r"^[A-Za-z0-9_./-]{1,160}$");

/// The report for a place in the Rust core, or null if [fault] is anything
/// but a level, a module path, a source file and a line. The core sends
/// nothing else; this is the second lock on that door.
Map<String, Object?>? coreReport(CoreFault fault) {
  final (:level, :target, :file, line: _) = fault;
  if (!const {"warning", "error", "fatal"}.contains(level) ||
      !_rustPath.hasMatch(target) ||
      !_rustFile.hasMatch(file)) {
    return null;
  }
  return {
    "platform": "other",
    "level": level,
    "logger": "rust",
    "tags": const <String, Object?>{},
    "exception": {
      "values": [
        {
          "type": target.isEmpty ? "panic" : target,
          "value": "$level at $file:${fault.line}",
          "stacktrace": {
            "frames": [
              {
                "module": target,
                "filename": file,
                "lineno": fault.line,
                "in_app": true,
              },
            ],
          },
        },
      ],
    },
  };
}

/// What the `:openbubbles` process writes down for a Dart [error]: the same
/// shape as LoomApplication.kt's crashes, for [androidReport] to read.
Map<String, Object?> workerFault(Object error, StackTrace? stack) {
  final Map<String, Object?> report = dartReport(error, stack);
  final value = ((report["exception"]! as Map)["values"] as List).single as Map;
  return {
    "version": appBuildName ?? "dev",
    "process": "openbubbles",
    "level": "error",
    "causes": [
      {
        "type": value["type"],
        "frames": [
          for (final Object? f
              in (value["stacktrace"] as Map)["frames"] as List)
            if (f case {
              "function": final String function,
              "filename": final String filename,
            })
              {
                "function": function,
                "filename": filename,
                "lineno": f["lineno"] ?? 0,
              },
        ],
      },
    ],
  };
}

/// The report for a fault written down on Android, or null if [crash] isn't
/// one. A Java crash or a Dart error holds classes and frames; a native crash
/// only its signal. None holds a message.
Map<String, Object?>? androidReport(Object? crash) {
  if (crash case {
    "version": final String version,
    "causes": final List<Object?> causes,
  }) {
    final values = <Map<String, Object?>>[
      for (final Object? cause in causes)
        if (cause case {
          "type": final String type,
          "frames": final List<Object?> frames,
        })
          {
            "type": _code(type, 160),
            "stacktrace": {
              "frames": [
                for (final Object? f in frames)
                  if (f case {
                    "function": final String function,
                    "filename": final String filename,
                    "lineno": final int line,
                  })
                    {
                      "function": _code(function, 200),
                      "filename": _code(filename),
                      "lineno": line,
                    },
              ],
            },
          },
    ];
    if (values.isEmpty) return null;
    if (crash case {"signal": final int signal}) {
      values.last["value"] = "signal $signal";
    }
    return {
      "platform": "other",
      "level": crash["level"] == "error" ? "error" : "fatal",
      "logger": "android",
      "release": "loom@${_code(version, 40)}",
      "tags": {
        if (crash["process"] case final String process)
          "process": _code(process, 40),
      },
      "exception": {"values": values},
    };
  }
  return null;
}

/// Sends reports while [enabled], and does nothing at all otherwise.
final class ErrorReporter {
  new({
    String dsn = reportDsn,
    http.Client Function() client = http.Client.new,
    String? release,
    String? os,
    this._store = const FaultStore(),
  }) : _endpoint = reportEndpoint(dsn),
       _newClient = client,
       _release =
           release ??
           "loom@${appBuildName ?? "dev"}"
               "${_commit.length < 7 ? "" : "+${_commit.substring(0, 7)}"}",
       _os = os ?? (kIsWeb ? "web" : defaultTargetPlatform.name);

  /// The most reports one run sends. A fault that repeats is one report,
  /// and a run that keeps finding new ones has said enough.
  static const limit = 30;

  final KeptFaults _store;
  final Uri? _endpoint;
  final http.Client Function() _newClient;
  final String _release;
  final String _os;
  http.Client? _client;
  final _sent = <String>{};
  bool _on = false;
  ({Stream<CoreFault> Function() listen, Future<void> Function() stop})? _core;
  StreamSubscription<CoreFault>? _faults;

  /// Whether this build has somewhere to send reports. The setting is
  /// shown only then.
  bool get available => _endpoint != null;

  /// Whether reports are sent: the person's choice, in a build that can.
  bool get enabled => available && _on;
  set enabled(bool on) {
    _on = on;
    _followCore();
  }

  /// Asked again just before a report leaves. A background isolate has no
  /// way to hear that the setting was turned off.
  Future<bool> Function()? _stillChosen;

  /// Turns reports on or off as the device's stored choice says. Every start
  /// calls this: the app's, and those for push, background delivery and
  /// notification actions, which run no UI. Also sends what Android wrote
  /// down, or drops it if reports are off.
  Future<void> followStoredChoice() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      enabled = prefs.getBool(errorReportsKey) ?? false;
      _stillChosen = () async {
        await reloadPrefs(prefs);
        return prefs.getBool(errorReportsKey) ?? false;
      };
      await _store.mark(on: enabled);
      await sendStored();
    } on Object {
      // Reporting must never be what breaks a start.
    }
  }

  /// Sends what a crash or the `:openbubbles` process left behind. Taken
  /// either way: what happened while reports were off is never sent.
  Future<void> sendStored() async {
    try {
      for (final String kept in await _store.take()) {
        if (!enabled) continue;
        try {
          final Map<String, Object?>? report = androidReport(jsonDecode(kept));
          if (report != null) _send(kept, report);
        } on FormatException {
          // A half-written file is not a report.
        }
      }
    } on Object {
      // As above.
    }
  }

  /// The person turned reports on or off. Anything written down meanwhile is
  /// dropped, so none of it can go out later.
  Future<void> choose({required bool on}) async {
    enabled = on;
    try {
      await _store.mark(on: false);
      await _store.take();
      if (on) await _store.mark(on: true);
    } on Object {
      // The setting holds whatever becomes of the files.
    }
  }

  /// Runs a background task, reporting what it throws.
  Future<void> watch(Future<void> Function() task) async {
    try {
      await task();
    } on Object catch (error, stack) {
      capture(error, stack);
      rethrow;
    }
  }

  /// Called once the Rust core is running, with how to hear its faults.
  /// Nothing is asked of the core unless reports are on.
  void coreStarted({
    required Stream<CoreFault> Function() listen,
    required Future<void> Function() stop,
  }) {
    _core = (listen: listen, stop: stop);
    _followCore();
  }

  void _followCore() {
    final ({Stream<CoreFault> Function() listen, Future<void> Function() stop})?
    core = _core;
    if (core == null) return;
    if (enabled && _faults == null) {
      _faults = core.listen().listen(coreFault, onError: (Object _) {});
    } else if (!enabled && _faults != null) {
      unawaited(_faults?.cancel());
      _faults = null;
      unawaited(core.stop().catchError((Object _) {}));
    }
  }

  /// Reports an error Flutter caught, unless it was only noted in passing.
  void flutterError(FlutterErrorDetails details) {
    if (details.silent) return;
    capture(details.exception, details.stack, library: details.library);
  }

  /// Reports an uncaught Dart [error].
  void capture(Object error, StackTrace? stack, {String? library}) {
    if (!enabled) return;
    try {
      final Map<String, Object?> report = dartReport(
        error,
        stack,
        library: library,
      );
      _send(jsonEncode(report["exception"]), report);
    } on Object {
      // Reporting must never be what breaks.
    }
  }

  /// Reports a place in the Rust core.
  void coreFault(CoreFault fault) {
    if (!enabled) return;
    try {
      final Map<String, Object?>? report = coreReport(fault);
      if (report != null) _send("${fault.file}:${fault.line}", report);
    } on Object {
      // As above.
    }
  }

  void _send(String same, Map<String, Object?> report) {
    final Uri? to = _endpoint;
    if (to == null || _sent.length >= limit || !_sent.add(same)) return;
    final random = Random.secure();
    final String id = [
      for (var i = 0; i < 16; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, "0"),
    ].join();
    final String event = jsonEncode({
      "event_id": id,
      "release": _release,
      ...report,
      "tags": {...report["tags"]! as Map<String, Object?>, "os": _os},
    });
    final envelope =
        "${jsonEncode({"event_id": id})}\n"
        "${jsonEncode({"type": "event", "length": utf8.encode(event).length})}\n"
        "$event\n";
    unawaited(
      Future(() async {
        if (await _stillChosen?.call() == false) return;
        await (_client ??= _newClient()).post(
          to,
          headers: const {"content-type": "text/plain;charset=UTF-8"},
          body: envelope,
        );
      }).catchError((Object _) {}),
    );
  }
}

/// The app's reporter. `main` hands it uncaught errors from the first
/// line; it drops them until the stored choice is read and says yes.
final reports = ErrorReporter();

final errorReporterProvider = Provider<ErrorReporter>((_) => reports);

/// Whether the person has turned error reports on. Off until they do.
final errorReportsProvider = NotifierProvider<ErrorReportsChoice, bool>(
  ErrorReportsChoice.new,
);

class ErrorReportsChoice extends Notifier<bool> {
  @override
  bool build() =>
      ref.watch(deviceSettingsProvider)?.getBool(errorReportsKey) ?? false;

  Future<void> change({required bool enabled}) async {
    state = enabled;
    final Future<void> followed = ref
        .read(errorReporterProvider)
        .choose(on: enabled);
    await ref.read(deviceSettingsProvider)?.setBool(errorReportsKey, enabled);
    await followed;
  }
}
