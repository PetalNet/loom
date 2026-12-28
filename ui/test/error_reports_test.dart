import "dart:async";
import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";
import "package:loom_ui_shell/src/components/settings_rows.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/settings/presentation/settings_page.dart";
import "package:loom_ui_shell/src/shared/error_reports.dart";
import "package:loom_ui_shell/src/shared/kept_faults.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

// All made up: nobody's name, server, message, token or key.
const dsn = "https://0123456789abcdef@reports.example.net/7";
const private = [
  "@pat.quill:example.org",
  "!kitchenTable:example.org",
  r"$eventMadeUp123",
  "#allotment:example.org",
  "Pat Quill",
  "Rowan",
  "see you at seven by the allotment gate",
  "syt_cGF0_madeUpAccessToken_1a2b3c",
  "curve25519:MADEUPKEYMATERIAL",
  "mxc://example.org/MadeUpMediaId",
  "https://example.org/_matrix/client/v3/sync",
  "pat.quill@example.com",
  "+15550100199",
  "EsTc MadE UpRe CoVe RyKe",
];
// Pieces short enough to survive a careless cleaner.
const fragments = [
  "pat",
  "quill",
  "Quill",
  "Rowan",
  "kitchen",
  "allotment",
  "example.org",
  "example.com",
  "syt_",
  "MADEUP",
  "MadeUp",
  "5550100",
  "seven",
  "@pat",
  "@example",
  "!kitchen",
  "mxc",
  "_matrix",
];

/// The files Android shares with the app, in memory.
class MadeUpStore implements KeptFaults {
  final kept = <String>[];
  bool? on;

  @override
  Future<List<String>> take() async {
    final List<String> taken = [...kept];
    kept.clear();
    return taken;
  }

  @override
  Future<void> mark({required bool on}) async => this.on = on;
}

/// An error whose every readable part is private.
class LeakyError implements Exception {
  @override
  String toString() => "LeakyError: ${private.join(" | ")}";
}

void main() {
  late List<http.Request> posted;
  late MadeUpStore files;
  ErrorReporter reporter({String address = dsn}) => ErrorReporter(
    store: files,
    dsn: address,
    client: () => MockClient((r) async {
      posted.add(r);
      return http.Response("{}", 200);
    }),
    release: "loom@0.1.1+abc1234",
    os: "android",
  );
  setUp(() {
    posted = [];
    files = MadeUpStore();
  });

  /// The event in the one envelope [r] posted.
  Map<String, Object?> event(http.Request r) {
    final List<String> lines = r.body.trimRight().split("\n");
    check(lines).length.equals(3);
    check(jsonDecode(lines[1]))
        .isA<Map<String, Object?>>()["type"]
        .equals("event");
    return jsonDecode(lines[2]) as Map<String, Object?>;
  }

  void holdsNothingPrivate(http.Request r) {
    final sent = "${r.url} ${r.headers} ${r.body}";
    for (final String secret in [...private, ...fragments]) {
      check(because: secret, sent.contains(secret)).isFalse();
    }
  }

  test("the envelope address comes from the DSN, HTTPS only", () {
    check(reportEndpoint(dsn))
        .isNotNull()
        .has((u) => "$u", "text")
        .equals(
          "https://reports.example.net/api/7/envelope/"
          "?sentry_key=0123456789abcdef&sentry_version=7",
        );
    check(reportEndpoint("https://k@reports.example.net:8443/glitch/12"))
        .isNotNull()
        .has((u) => "$u", "text")
        .equals(
          "https://reports.example.net:8443/glitch/api/12/envelope/"
          "?sentry_key=k&sentry_version=7",
        );
    for (final bad in [
      "",
      "  ",
      "not a dsn",
      "http://k@reports.example.net/7",
      "https://reports.example.net/7",
      "https://k@reports.example.net",
    ]) {
      check(because: bad, reportEndpoint(bad)).isNull();
    }
  });

  test("a failing provider reports what failed inside it", () async {
    final failing = Provider<int>((_) => throw LeakyError());
    final container = ProviderContainer.test();
    Object? thrown;
    try {
      container.read(failing);
    } on Object catch (e) {
      thrown = e;
    }
    reporter()
      ..enabled = true
      ..capture(thrown!, StackTrace.empty);
    await pumpEventQueue();
    final exception = event(posted.single)["exception"]! as Map;
    final value = (exception["values"] as List).single as Map;
    check(value["type"]).equals("LeakyError");
    check((value["stacktrace"] as Map)["frames"] as List).isNotEmpty();
    holdsNothingPrivate(posted.single);
  });

  group("a start with no UI", () {
    Future<ErrorReporter> started({required bool chosen, String? crash}) async {
      SharedPreferences.setMockInitialValues({errorReportsKey: chosen});
      final ErrorReporter r = reporter();
      files.kept.addAll([?crash]);
      await r.followStoredChoice();
      return r;
    }

    test("reports what its task throws, once opted in", () async {
      final ErrorReporter r = await started(chosen: true);
      await check(r.watch(() async => throw LeakyError())).throws<LeakyError>();
      await pumpEventQueue();
      holdsNothingPrivate(posted.single);
    });

    test("sends nothing for someone who has not opted in", () async {
      final ErrorReporter r = await started(chosen: false);
      r.capture(LeakyError(), StackTrace.current);
      await pumpEventQueue();
      check(posted).isEmpty();
    });

    test("sends nothing once the app has turned reports off", () async {
      final ErrorReporter r = await started(chosen: true);
      // Another isolate's change, which this one is not told about.
      SharedPreferences.setMockInitialValues({errorReportsKey: false});
      r.capture(LeakyError(), StackTrace.current);
      await pumpEventQueue();
      check(posted).isEmpty();
    });

    // What LoomApplication.kt writes, with private text where none belongs.
    String crash({int? signal}) => jsonEncode({
      "version": "0.1.5",
      "message": private.join(" "),
      "signal": ?signal,
      "causes": [
        {
          "type": "java.lang.IllegalStateException",
          "message": private.join(" "),
          "frames": [
            {
              "function": "dev.petalnet.loom_ui_shell.DeliveryService.start",
              "filename": "DeliveryService.kt",
              "lineno": 12,
              "locals": private,
            },
          ],
        },
      ],
    });

    test(
      "sends the Android crash left from before, without its text",
      () async {
        await started(chosen: true, crash: crash(signal: 11));
        await pumpEventQueue();
        final Map<String, Object?> report = event(posted.single);
        check(report["logger"]).equals("android");
        check(report["level"]).equals("fatal");
        check(report["release"]).equals("loom@0.1.5");
        final values = (report["exception"]! as Map)["values"] as List;
        check((values.single as Map)["value"]).equals("signal 11");
        check(posted.single.body).contains("DeliveryService.kt");
        holdsNothingPrivate(posted.single);
      },
    );

    test("takes a crash from while reports were off and drops it", () async {
      await started(chosen: false, crash: crash());
      await pumpEventQueue();
      check(files.kept).isEmpty();
      check(posted).isEmpty();
    });

    test("tells the native side whether reports are on", () async {
      final ErrorReporter r = await started(chosen: true);
      check(files.on).equals(true);
      await r.choose(on: false);
      check(files.on).equals(false);
    });

    test("turning reports on drops what was written while off", () async {
      final ErrorReporter r = await started(chosen: false);
      // By a process that had not heard yet.
      files.kept.add(crash());
      await r.choose(on: true);
      await r.sendStored();
      await pumpEventQueue();
      check(posted).isEmpty();
    });

    test(
      "sends what the iMessage process wrote down, without its text",
      () async {
        final ErrorReporter r = await started(chosen: true);
        files.kept.add(
          jsonEncode(workerFault(LeakyError(), StackTrace.current)),
        );
        await r.sendStored();
        await pumpEventQueue();
        final Map<String, Object?> report = event(posted.single);
        check(report["level"]).equals("error");
        check((report["tags"]! as Map)["process"]).equals("openbubbles");
        final values = (report["exception"]! as Map)["values"] as List;
        check((values.single as Map)["type"]).equals("LeakyError");
        check(posted.single.body).contains("error_reports_test.dart");
        holdsNothingPrivate(posted.single);
      },
    );
  });

  test("off by default, and a build without an address never sends", () async {
    reporter()
      ..capture(LeakyError(), StackTrace.current)
      ..coreFault((
        level: "error",
        target: "a::b",
        file: "a/src/b.rs",
        line: 1,
      ));
    final ErrorReporter unset = reporter(address: "");
    check(unset.available).isFalse();
    unset
      ..enabled = true
      ..capture(LeakyError(), StackTrace.current);
    check(unset.enabled).isFalse();
    var asked = false;
    unset.coreStarted(
      listen: () {
        asked = true;
        return const Stream.empty();
      },
      stop: () async {},
    );
    await pumpEventQueue();
    check(posted).isEmpty();
    check(asked).isFalse();
  });

  test("a Dart error is reported as its type and code path only", () async {
    final ErrorReporter r = reporter()..enabled = true;
    try {
      throw LeakyError();
    } on LeakyError catch (e, stack) {
      r.flutterError(
        FlutterErrorDetails(
          exception: e,
          stack: stack,
          library: "widgets library",
          context: ErrorDescription("while building ${private.join(", ")}"),
          informationCollector: () => [ErrorDescription(private.join(", "))],
        ),
      );
    }
    await pumpEventQueue();
    check(posted).length.equals(1);
    final http.Request sent = posted.single;
    check(sent.method).equals("POST");
    check("${sent.url}").equals("${reportEndpoint(dsn)}");
    // A plain body and no extra headers: no preflight on the web.
    check(sent.headers.keys.map((k) => k.toLowerCase()))
        .deepEquals(["content-type"]);
    holdsNothingPrivate(sent);
    final Map<String, Object?> e = event(sent);
    check(e["release"]).equals("loom@0.1.1+abc1234");
    check(e["level"]).equals("error");
    check(e["tags"])
        .isA<Map<String, Object?>>()
        .deepEquals({"caught_by": "widgets library", "os": "android"});
    check(e.keys.toSet()).deepEquals({
      "event_id",
      "release",
      "platform",
      "level",
      "logger",
      "tags",
      "exception",
    });
    final thrown =
        ((e["exception"]! as Map)["values"] as List).single
            as Map<String, Object?>;
    check(thrown.keys).deepEquals(["type", "stacktrace"]);
    check(thrown["type"]).equals("LeakyError");
    final frames = (thrown["stacktrace"]! as Map)["frames"] as List;
    check(frames).isNotEmpty();
    // This file, by name, without the folder it was run from.
    check((frames.last as Map)["filename"]).equals("error_reports_test.dart");
  });

  test("a string thrown as an error is reported as a String", () async {
    reporter()
      ..enabled = true
      ..capture(private.join(" "), null);
    await pumpEventQueue();
    holdsNothingPrivate(posted.single);
    check(posted.single.body).contains('"type":"String"');
  });

  test("a stack from a web build loses the site it was served from", () async {
    reporter()
      ..enabled = true
      ..capture(
        StateError(private.join(" ")),
        StackTrace.fromString(
          [
            "    at Object.a (https://chat.pat-quill.example.org/app/9f/main.dart.js:1234:56)",
            r"    at b.$1 (https://chat.pat-quill.example.org/app/9f/main.dart.js:88:9)",
            "",
          ].join("\n"),
        ),
      );
    await pumpEventQueue();
    holdsNothingPrivate(posted.single);
    check(posted.single.body).contains('"filename":"main.dart.js"');
    check(posted.single.body).contains('"lineno":1234');
  });

  test("a core fault is its module, file and line, or is not sent", () async {
    final ErrorReporter r = reporter()..enabled = true;
    final faults = StreamController<CoreFault>();
    var stopped = 0;
    r.coreStarted(listen: () => faults.stream, stop: () async => stopped++);
    faults
      ..add((
        level: "warning",
        target: "matrix_sdk::http_client",
        file: "matrix-sdk-0.20.0/src/http_client/mod.rs",
        line: 214,
      ))
      // Not what the core sends, and so not sent on.
      ..add((
        level: "@pat.quill:example.org",
        target: 'to @pat.quill:example.org "Rowan"',
        file: "mxc://example.org/MadeUpMediaId?x=syt_cGF0",
        line: 3,
      ));
    await pumpEventQueue();
    // Only the first: a fault that isn't a place in the code is dropped.
    check(posted).length.equals(1);
    holdsNothingPrivate(posted.single);
    final Map<String, Object?> e = event(posted.single);
    check(e["level"]).equals("warning");
    check(e["logger"]).equals("rust");
    final fault =
        ((e["exception"]! as Map)["values"] as List).single
            as Map<String, Object?>;
    check(fault["type"]).equals("matrix_sdk::http_client");
    check(fault["value"])
        .equals("warning at matrix-sdk-0.20.0/src/http_client/mod.rs:214");

    // Turning reports off lets go of the core, and nothing more is sent.
    r.enabled = false;
    await pumpEventQueue();
    check(stopped).equals(1);
    check(faults.hasListener).isFalse();
    r.capture(LeakyError(), StackTrace.current);
    await pumpEventQueue();
    check(posted).length.equals(1);
    await faults.close();
  });

  test("a fault that repeats is sent once, and a run has a limit", () async {
    final ErrorReporter r = reporter()..enabled = true;
    for (var i = 0; i < 5; i++) {
      r.coreFault((
        level: "error",
        target: "a::b",
        file: "a/src/b.rs",
        line: 9,
      ));
    }
    await pumpEventQueue();
    check(posted).length.equals(1);
    for (var line = 100; line < 200; line++) {
      r.coreFault((
        level: "error",
        target: "a::b",
        file: "a/src/b.rs",
        line: line,
      ));
    }
    await pumpEventQueue();
    check(posted).length.equals(ErrorReporter.limit);
  });

  test("a server that fails is not an error of its own", () async {
    final r = ErrorReporter(
      dsn: dsn,
      client: () => MockClient((_) => throw http.ClientException("offline")),
      release: "loom@test",
      os: "web",
    )..enabled = true;
    await runZonedGuarded(() async {
      r.capture(LeakyError(), StackTrace.current);
      await pumpEventQueue();
    }, (e, _) => fail("escaped: $e"));
  });

  group("the setting", () {
    Future<(ProviderContainer, SharedPreferences)> open(
      WidgetTester t,
      ErrorReporter r,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final SharedPreferences store = await SharedPreferences.getInstance();
      final session = MockLoom();
      final container = ProviderContainer.test(
        overrides: [
          ...previewOverrides(session),
          deviceSettingsProvider.overrideWithValue(store),
          errorReporterProvider.overrideWithValue(r),
        ],
      );
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: SettingsPage(initialPage: "advanced")),
        ),
      );
      await t.pumpAndSettle();
      return (container, store);
    }

    final Finder row = find.widgetWithText(SettingsRow, "Send error reports");

    testWidgets("is absent from a build with nowhere to send", (t) async {
      await open(t, reporter(address: ""));
      check(find.text("Version")).findsOne();
      check(row).findsNothing();
    });

    testWidgets("starts off, and turns reporting on and off", (t) async {
      final ErrorReporter r = reporter();
      final (ProviderContainer container, SharedPreferences store) = await open(
        t,
        r,
      );
      final Finder toggle = find.descendant(
        of: row,
        matching: find.byType(Switch),
      );
      check(t.widget<Switch>(toggle).value).isFalse();
      check(r.enabled).isFalse();
      await t.tap(toggle);
      await t.pumpAndSettle();
      check(t.widget<Switch>(toggle).value).isTrue();
      check(r.enabled).isTrue();
      check(store.getBool(errorReportsKey)).equals(true);
      await t.tap(toggle);
      await t.pumpAndSettle();
      check(r.enabled).isFalse();
      check(store.getBool(errorReportsKey)).equals(false);
      check(container.read(errorReportsProvider)).isFalse();
    });
  });
}
