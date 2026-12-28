/// Times a Loom web build's cold and warm loads in headless Chrome and counts
/// the requests each makes (#13, #11). CI runs it on every main build, so each
/// deployable build carries its report; it can also measure a live site.
/// Given an earlier build too, it says how much slower or faster the new one
/// is, and fails when that is over 10% slower even after allowing for error.
///
///     dart tool/load_report/load_report.dart --site ui/build/web
///     dart tool/load_report/load_report.dart --site ui/build/web --baseline ../before/web --launches 10
///     dart tool/load_report/load_report.dart --url https://loom.example/ --profile ~/loom-perf
///
/// --site DIR      serve a built site from DIR and measure that
/// --url URL       measure a site that is already being served
/// --profile DIR   keep Chrome's profile in DIR, so a session signed in there
///                 is what gets measured; without it the profile is new and
///                 the load ends on the sign-in screen
/// --baseline DIR  compare --site with the built site in DIR, loading them in
///                 turn in one browser: only times from the same machine at the
///                 same time can be compared, since machines differ by far more
///                 than the 10% this looks for
/// --baseline-revision WHAT
///                 what load_baseline.dart found: the commit DIR has to be
///                 of, "none" when there is no earlier build to compare with,
///                 or "unknown" when it could not find out. Without a readable
///                 baseline the new build is still measured, and passes
/// --runs N        loads of each kind that count, in each launch (default 5)
/// --launches N    launches of Chrome (default 1). What differs from one launch
///                 to the next is part of the error, so a comparison takes at
///                 least 5 of them to fail a build. One that is plainly not too
///                 slow ends after 6 or more
/// --json FILE     also write the numbers as JSON
///
/// A load runs from navigation start until the splash leaves on the first real
/// screen (the page's `loom-app-ready` event). Cold: Cache Storage and the
/// service worker are cleared first and nothing is read from the HTTP cache;
/// the app's own stores are kept. Warm: a reload once the service worker is
/// active. The first of each kind in a launch does not count.
///
/// Exit code 1 means that the build is over 10% slower, or that it could not be
/// measured. The budgets are only reported.
///
/// Needs Chrome or Chromium; LOOM_CHROME names the binary when it is not found.
/// CI's job has no `pub get`, so this imports nothing outside the SDK.
library;

import "dart:async";
import "dart:convert";
import "dart:io";
import "dart:math" as math;

typedef Json = Map<String, Object?>;

/// The owner's budgets (#13): cold under 5 s; warm about 0.2 s, never over 0.5 s.
const ({int coldMs, int warmCeilingMs, int warmTargetMs}) budgets = (
  coldMs: 5000,
  warmTargetMs: 200,
  warmCeilingMs: 500,
);

/// Time to the first real screen, requests made by then, how many of those
/// reached the network, and bytes transferred.
typedef Load = ({num ms, int requests, int network, int bytes});

/// The loads of one site, a launch's after the last's.
class Loads {
  new({
    this.signedIn = false,
    this.launches = 1,
    this.stuck = 0,
    List<Load>? cold,
    List<Load>? warm,
  }) : cold = cold ?? [],
       warm = warm ?? [];

  bool signedIn;
  int launches;

  /// How many loads got stuck and were made again.
  int stuck;
  final List<Load> cold;
  final List<Load> warm;

  /// The first of each kind in a launch, which doesn't count.
  final discardedCold = <Load>[];
  final discardedWarm = <Load>[];

  Json toJson() {
    List<Json> all(List<Load> loads) => [
      for (final (:num ms, :int requests, :int network, :int bytes) in loads)
        {"ms": ms, "requests": requests, "network": network, "bytes": bytes},
    ];
    return {
      "summary": {
        for (final (kind, loads) in [("cold", cold), ("warm", warm)])
          kind: switch (estimate(times(loads), launches)) {
            (
              :final double mean,
              :final double? standardError,
              loads: final int count,
            ) =>
              {
                "meanMs": mean,
                "standardErrorMs": standardError,
                "loads": count,
              },
          },
      },
      "signedIn": signedIn,
      "launches": launches,
      "cold": all(cold),
      "warm": all(warm),
      "discarded": {"cold": all(discardedCold), "warm": all(discardedWarm)},
      "stuck": stuck,
    };
  }
}

List<num> times(List<Load> loads) => [for (final load in loads) load.ms];

double median(Iterable<num> values) {
  final sorted = <num>[...values]..sort();
  final int mid = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[mid].toDouble()
      : (sorted[mid - 1] + sorted[mid]) / 2;
}

/// How much slower than the baseline a build may be, and the fewest launches
/// of Chrome that can say it is.
const slowdownLimit = 0.1;
const _fewestLaunches = 5;

/// From this many launches on, a comparison that plainly passes ends early.
const _firstLook = 6;

double _mean(List<num> values) =>
    values.fold<num>(0, (sum, value) => sum + value) / values.length;

typedef Estimate = ({double mean, double? standardError, int loads});

/// The mean of [values] and its standard error: how far the mean of this many
/// typically lands from the mean of very many. One value says nothing about
/// that, so its error is null, not 0.
///
/// The loads of one launch of Chrome are alike in ways the next launch's are
/// not, so with several [launches] each counts as one value, the mean of its
/// loads, and the error is s/√launches. With one it is s/√loads, and leaves
/// out what another launch would change.
Estimate estimate(List<num> values, [int launches = 1]) {
  if (values.length % launches != 0) {
    throw ArgumentError("Each launch needs the same number of loads");
  }
  final int each = values.length ~/ launches;
  final List<num> samples = launches == 1
      ? values
      : [
          for (var i = 0; i < launches; i++)
            _mean(values.sublist(i * each, (i + 1) * each)),
        ];
  final double middle = _mean(samples);
  if (samples.length < 2) {
    return (mean: middle, standardError: null, loads: values.length);
  }
  final double variance =
      samples.fold<double>(
        0,
        (sum, value) => sum + (value - middle) * (value - middle),
      ) /
      (samples.length - 1);
  return (
    mean: middle,
    standardError: math.sqrt(variance / samples.length),
    loads: values.length,
  );
}

/// Student's t, one-sided 95%, for 1 to 30 degrees of freedom. Past 30 it
/// keeps falling, to 1.645, so the last one errs towards passing.
const _t95 = [
  6.314, 2.92, 2.353, 2.132, 2.015, 1.943, 1.895, 1.86, 1.833, 1.812, //
  1.796, 1.782, 1.771, 1.761, 1.753, 1.746, 1.74, 1.734, 1.729, 1.725, //
  1.721, 1.717, 1.714, 1.711, 1.708, 1.706, 1.703, 1.701, 1.699, 1.697,
];

typedef Change = ({
  double change,
  double? standardError,
  double? atLeast,
  bool passes,
  int launches,
  bool slower,
});

/// How much slower [ms] is than [baselineMs]: times taken in pairs, over
/// [launches] of Chrome.
///
/// Each pair gives one number, the logarithm of new over old. What slowed both
/// loads of a pair cancels in it, so the spread of these numbers, and not of
/// the times themselves, is what makes the error. A launch counts as one value
/// here too (see [estimate]). `change` is their mean as a fraction (0.1 is 10%
/// slower) and `standardError` its error. `atLeast` is the one-sided 95%
/// bound: a build no slower than that would measure this slow at most one time
/// in twenty. `slower` is true when even that is over the limit.
/// `passes` is true when the same bound on the other side is under it.
Change compare(List<num> baselineMs, List<num> ms, int launches) {
  if (baselineMs.length != ms.length) {
    throw ArgumentError("The loads are not in pairs");
  }
  final (mean: double middle, :double? standardError, loads: _) = estimate([
    for (final (i, value) in ms.indexed) math.log(value / baselineMs[i]),
  ], launches);
  final double change = math.exp(middle) - 1;
  // Without a second launch there is no telling what one launch does.
  if (launches < 2 || standardError == null) {
    return (
      change: change,
      standardError: null,
      atLeast: null,
      passes: false,
      launches: launches,
      slower: false,
    );
  }
  final double margin =
      _t95[math.min(launches - 1, _t95.length) - 1] * standardError;
  final double atLeast = math.exp(middle - margin) - 1;
  return (
    change: change,
    standardError: (1 + change) * standardError,
    atLeast: atLeast,
    passes: math.exp(middle + margin) - 1 < slowdownLimit,
    launches: launches,
    slower: launches >= _fewestLaunches && atLeast > slowdownLimit,
  );
}

const _types = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript",
  ".mjs": "text/javascript",
  ".json": "application/json",
  ".wasm": "application/wasm",
  ".css": "text/css",
  ".svg": "image/svg+xml",
  ".png": "image/png",
  ".webp": "image/webp",
  ".webm": "video/webm",
  ".ico": "image/x-icon",
  ".ttf": "font/ttf",
  ".otf": "font/otf",
  ".woff2": "font/woff2",
  ".map": "application/json",
};

String _extension(String path) =>
    RegExp(r"[^/](\.[^./]*)$").firstMatch(path)?[1] ?? "";

/// Serves a built site the way the live one is served: cross-origin isolated,
/// the content-addressed app/ and pkg/ trees cached for good, everything else
/// revalidated, precompressed .zst files used where they exist, and app routes
/// answered with index.html. What is outside the folder is not there, by a
/// link or by its path.
Future<HttpServer> serve(String dir) async {
  final String root = Directory(dir).resolveSymbolicLinksSync();
  bool isFile(String path) =>
      FileSystemEntity.isFileSync(path) &&
      File(path).resolveSymbolicLinksSync().startsWith("$root/");
  void answer(HttpRequest request) {
    final HttpResponse response = request.response;
    final String path = Uri.decodeComponent(request.uri.path);
    var file = "$root$path";
    if (!isFile(file)) {
      if (_extension(path).isNotEmpty) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      file = "$root/index.html";
    }
    final FileStat stat = FileStat.statSync(file);
    final etag = '"${stat.size}-${stat.modified.millisecondsSinceEpoch}"';
    <String, String>{
      "Content-Type": _types[_extension(file)] ?? "application/octet-stream",
      "Cache-Control": RegExp("^/(app|pkg)/").hasMatch(path)
          ? "private, max-age=31536000, immutable"
          : "no-cache",
      "Cross-Origin-Opener-Policy": "same-origin",
      "Cross-Origin-Embedder-Policy": "credentialless",
      "ETag": etag,
      "Vary": "Accept-Encoding",
    }.forEach(response.headers.set);
    if (request.headers.value("if-none-match") == etag) {
      response.statusCode = HttpStatus.notModified;
      return;
    }
    if (RegExp(r"\bzstd\b")
            .hasMatch(request.headers.value("accept-encoding") ?? "") &&
        isFile("$file.zst")) {
      response.headers.set("Content-Encoding", "zstd");
      file = "$file.zst";
    }
    final List<int> body = File(file).readAsBytesSync();
    response.contentLength = body.length;
    if (request.method != "HEAD") response.add(body);
  }

  final HttpServer server = await HttpServer.bind(
    InternetAddress.loopbackIPv4,
    0,
  );
  server.defaultResponseHeaders.clear();
  server.listen((request) {
    answer(request);
    // A page that is left stops asking halfway.
    request.response.close().ignore();
  });
  return server;
}

/// Where a browser finds [server].
String address(HttpServer server) => "http://127.0.0.1:${server.port}/";

String? findChrome() {
  final Map<String, String> env = Platform.environment;
  final String? named = env["LOOM_CHROME"] ?? env["CHROME_BIN"];
  if (named != null) return named;
  for (final path in const [
    "/usr/bin/google-chrome",
    "/usr/bin/google-chrome-stable",
    "/usr/bin/chromium",
    "/usr/bin/chromium-browser",
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    "/Applications/Chromium.app/Contents/MacOS/Chromium",
  ]) {
    if (File(path).existsSync()) return path;
  }
  return null;
}

/// A DevTools connection to one headless Chrome that this process started.
class _Chrome {
  new _(this._process, this._output, this._socket) {
    _socket.listen(
      _hear,
      onDone: () {
        for (final Completer<Json> waiting in _pending.values) {
          waiting.completeError(StateError("Chrome went away"));
        }
        _pending.clear();
      },
    );
  }

  static Future<_Chrome> launch(String chrome, String profile) async {
    final Process process = await Process.start(chrome, [
      "--headless=new",
      "--remote-debugging-port=0",
      "--user-data-dir=$profile",
      "--no-first-run",
      "--no-default-browser-check",
      // A hosted runner cannot build Chrome's sandbox.
      if (Platform.environment["CI"]?.isNotEmpty ?? false) "--no-sandbox",
      "about:blank",
    ]);
    process.stdout.drain<void>().ignore();
    final log = StringBuffer();
    final endpoint = Completer<String>();
    final Future<void> output = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .forEach((chunk) {
          if (endpoint.isCompleted) return;
          log.write(chunk);
          final Match? found = RegExp(r"DevTools listening on (ws://\S+)\s")
              .firstMatch("$log");
          if (found != null) endpoint.complete(found[1]);
        });
    unawaited(
      process.exitCode.then((code) {
        if (endpoint.isCompleted) return;
        endpoint.completeError(
          StateError("Chrome exited ($code) before it was ready:\n$log"),
        );
      }),
    );
    final WebSocket socket = await WebSocket.connect(
      await endpoint.future,
      compression: CompressionOptions.compressionOff,
    );
    return _Chrome._(process, output, socket);
  }

  final Process _process;
  final Future<void> _output;
  final WebSocket _socket;
  final _pending = <int, Completer<Json>>{};
  int _lastId = 0;

  /// Told of every event: its method, its parameters and its session.
  void Function(String method, Json params, String? session)? onEvent;

  void _hear(Object? data) {
    final message = jsonDecode(data! as String) as Json;
    final Object? id = message["id"];
    if (id == null) {
      onEvent?.call(
        message["method"]! as String,
        message["params"] as Json? ?? const {},
        message["sessionId"] as String?,
      );
      return;
    }
    final Completer<Json>? waiting = _pending.remove(id);
    if (message["error"] case {"message": final Object why}) {
      waiting?.completeError(StateError("$why"));
    } else {
      waiting?.complete(message["result"]! as Json);
    }
  }

  Future<Json> send(String method, [Json params = const {}, String? session]) {
    if (_socket.readyState != WebSocket.open) {
      return Future.error(StateError("Chrome went away"));
    }
    final int id = ++_lastId;
    final waiting = Completer<Json>();
    _pending[id] = waiting;
    _socket.add(
      jsonEncode({
        "id": id,
        "method": method,
        "params": params,
        "sessionId": ?session,
      }),
    );
    return waiting.future;
  }

  Future<void> close() async {
    _socket.close().ignore();
    _process.kill();
    await _process.exitCode;
    // Chrome's network process can outlive the main one and still write to the
    // profile. It holds stderr open until it ends.
    await _output;
  }
}

/// A page that didn't show its first screen in time.
class LateException implements Exception {
  const new(this.url, this.limit);
  final String url;
  final Duration limit;

  @override
  String toString() =>
      "$url did not show its first screen within "
      "${limit.inMilliseconds / 1000} s";
}

/// Loads each of [urls] cold and warm [runs] times, in the same Chrome and in
/// turn, so that whatever slows the machine for a while slows them alike. Load
/// i of one site and load i of the next were made one after the other, and
/// which of them went first alternates. Returns the loads of each site.
///
/// Does so [launches] times, each in a Chrome of its own. What Chrome happens
/// to keep of a site, such as its compiled code, stays for the whole launch:
/// the same build served twice has differed by 15% throughout one launch and
/// not in the next. More loads in one launch do not average that out; launches
/// do.
///
/// Chrome's first load after it starts typically takes 1.7 times as long as
/// those after it, and so, by less, does a site's first reload. Each site
/// therefore gets one cold and one warm load that are kept apart.
///
/// Now and then a load gets stuck in Chrome. One that shows nothing within
/// [timeout] is made once more and counted in `stuck`; if it fails again the
/// site is broken, and the [LateException] names it.
///
/// Ends before the last launch once [settled], given the results so far, says
/// that more would change nothing.
Future<List<Loads>> measure({
  required List<String> urls,
  String? profile,
  int runs = 5,
  int launches = 1,
  Duration timeout = const Duration(minutes: 2),
  Duration workerWait = const Duration(minutes: 1),
  bool Function(List<Loads> sites)? settled,
}) async {
  final String? chrome = findChrome();
  if (chrome == null) {
    throw StateError("Chrome was not found; set LOOM_CHROME to its binary");
  }
  final List<Loads> sites = [for (final _ in urls) Loads(launches: 0)];
  for (var turn = 0; turn < launches; turn++) {
    final Directory? scratch = profile == null
        ? Directory.systemTemp.createTempSync("loom-load-")
        : null;
    try {
      final _Chrome browser = await _Chrome.launch(
        chrome,
        profile ?? scratch!.path,
      );
      try {
        await _measureOnce(
          browser,
          [for (final (i, url) in urls.indexed) (url: url, loads: sites[i])],
          turn: turn,
          runs: runs,
          timeout: timeout,
          workerWait: workerWait,
        );
      } finally {
        await browser.close();
      }
    } finally {
      scratch?.deleteSync(recursive: true);
    }
    for (final site in sites) {
      site.launches++;
    }
    if (settled?.call(sites) ?? false) break;
  }
  return sites;
}

typedef _Site = ({String url, Loads loads});

Future<void> _measureOnce(
  _Chrome browser,
  List<_Site> sites, {
  required int turn,
  required int runs,
  required Duration timeout,
  required Duration workerWait,
}) async {
  final Json target = await browser.send("Target.createTarget", {
    "url": "about:blank",
  });
  final Json attached = await browser.send("Target.attachToTarget", {
    "targetId": target["targetId"],
    "flatten": true,
  });
  final session = attached["sessionId"]! as String;
  Future<Json> page(String method, [Json params = const {}]) =>
      browser.send(method, params, session);

  // Every request, including the core worker's and the service worker's.
  ({int requests, int network, int bytes})? load;
  var cacheDisabled = false;
  // Whether each request so far reached the network.
  final seen = <String, bool>{};
  browser.onEvent = (method, params, from) {
    if (method == "Target.attachedToTarget") {
      final to = params["sessionId"]! as String;
      browser.send("Network.enable", const {}, to).ignore();
      browser.send("Network.setCacheDisabled", {
        "cacheDisabled": cacheDisabled,
      }, to).ignore();
      browser.send("Runtime.runIfWaitingForDebugger", const {}, to).ignore();
      return;
    }
    final now = load;
    if (now == null) return;
    final key = "$from/${params["requestId"]}";
    final bool counted = seen[key] ?? false;
    switch ((method, params)) {
      case ("Network.requestWillBeSent", {"request": {"url": final String url}})
          when url.startsWith(RegExp("https?:")) && !seen.containsKey(key):
        seen[key] = true;
        load = (
          requests: now.requests + 1,
          network: now.network + 1,
          bytes: now.bytes,
        );
      case ("Network.requestServedFromCache", _) ||
              (
                "Network.responseReceived",
                {"response": {"fromDiskCache": true}} ||
                    {"response": {"fromServiceWorker": true}} ||
                    {"response": {"fromPrefetchCache": true}},
              )
          when counted:
        seen[key] = false;
        load = (
          requests: now.requests,
          network: now.network - 1,
          bytes: now.bytes,
        );
      case ("Network.loadingFinished", {"encodedDataLength": final num length})
          when counted:
        load = (
          requests: now.requests,
          network: now.network,
          bytes: now.bytes + length.round(),
        );
    }
  };
  await page("Target.setAutoAttach", {
    "autoAttach": true,
    "waitForDebuggerOnStart": false,
    "flatten": true,
  });
  await page("Network.enable");
  await page("Page.enable");
  await page("Page.addScriptToEvaluateOnNewDocument", {
    "source": 'addEventListener("loom-app-ready", () => { window.__loomReady ??= performance.now(); }, {once: true});',
  });
  Future<Object?> evaluate(String expression) async {
    final Json answer = await page("Runtime.evaluate", {
      "expression": expression,
      "awaitPromise": true,
      "returnByValue": true,
    });
    return (answer["result"]! as Json)["value"];
  }

  Future<Load> once(String url, Future<void> Function() navigate) async {
    seen.clear();
    final Object? before = await evaluate("performance.timeOrigin");
    load = (requests: 0, network: 0, bytes: 0);
    await navigate();
    final waited = Stopwatch()..start();
    while (true) {
      Object? ms;
      try {
        // Until the new page takes over, the old one still answers with its
        // own time; in between there is no page to ask.
        ms = await evaluate(
          "performance.timeOrigin !== $before && window.__loomReady",
        );
      } on Object {
        ms = null;
      }
      if (ms is num) {
        final (:int requests, :int network, :int bytes) = load!;
        load = null;
        return (
          ms: ms.round(),
          requests: requests,
          network: network,
          bytes: bytes,
        );
      }
      if (waited.elapsed > timeout) throw LateException(url, timeout);
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
  }

  Future<Load> open(String url) =>
      once(url, () => page("Page.navigate", {"url": url}));

  Future<Load> twice(_Site site, Future<Load> Function() load) async {
    try {
      return await load();
    } on LateException catch (error) {
      if (error.url != site.url) rethrow;
      site.loads.stuck++;
      return await load();
    }
  }

  // Neither site is always the first.
  Iterable<_Site> order(int round) =>
      (turn + round).isOdd ? sites : sites.reversed;
  // Round 0 is the one that does not count.
  Future<void> rounds(
    ({List<Load> counted, List<Load> discarded}) Function(Loads) kind,
    Future<Load> Function(_Site site) load,
  ) async {
    for (var round = 0; round <= runs; round++) {
      for (final _Site site in order(round)) {
        final (:List<Load> counted, :List<Load> discarded) = kind(site.loads);
        (round == 0 ? discarded : counted).add(
          await twice(site, () => load(site)),
        );
      }
    }
  }

  Future<void> cache({required bool disabled}) {
    cacheDisabled = disabled;
    return page("Network.setCacheDisabled", {"cacheDisabled": disabled});
  }

  // Responses are still stored, so the warm loads after these find them.
  // (Network.clearBrowserCache would empty the cache, but can take Chrome
  // half a minute.)
  await cache(disabled: true);
  await rounds((it) => (counted: it.cold, discarded: it.discardedCold), (
    site,
  ) async {
    await page("Page.navigate", {"url": "about:blank"});
    // Every site's worker goes, not only this one's: the one that loaded
    // last may still be installing.
    for (final (:url, loads: _) in sites) {
      await page("Storage.clearDataForOrigin", {
        "origin": Uri.parse(url).origin,
        "storageTypes": "cache_storage,service_workers",
      });
    }
    return await open(site.url);
  });
  await cache(disabled: false);
  // A warm load is one the service worker can answer: wait for it to finish
  // installing. A site without one is warm from the HTTP cache alone.
  for (final _Site site in order(0)) {
    await twice(site, () => open(site.url));
    await evaluate("""
      (async () => {
        const started = Date.now();
        const deadline = started + ${workerWait.inMilliseconds};
        while (Date.now() < deadline) {
          const registration = await navigator.serviceWorker?.getRegistration();
          if (registration?.active) return;
          // The page registers its worker as soon as the first screen is up.
          if (!registration && Date.now() > started + 10000) return;
          await new Promise((done) => setTimeout(done, 100));
        }
      })()""");
  }
  await Future<void>.delayed(const Duration(milliseconds: 500));
  await rounds((it) => (counted: it.warm, discarded: it.discardedWarm), (
    site,
  ) async {
    if (sites.length > 1) await open(site.url);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    final Load load = await once(site.url, () => page("Page.reload"));
    site.loads.signedIn =
        await evaluate("""
          (() => {
            try { return localStorage.getItem("loom/session.json") !== null; } catch { return false; }
          })()""") ==
        true;
    return load;
  });
}

String _seconds(num ms) => "${(ms / 1000).toStringAsFixed(2)} s";
String _megabytes(num bytes) => bytes < 1e5
    ? "${(bytes / 1e3).toStringAsFixed(1)} kB"
    : "${(bytes / 1e6).toStringAsFixed(2)} MB";
String _percent(double fraction) =>
    "${fraction < 0 ? "" : "+"}${(fraction * 100).toStringAsFixed(1)}%";
String _build(String? revision) =>
    revision == null ? "unknown" : "`${revision.substring(0, 12)}`";

typedef Baseline = ({String? revision, Loads loads});
typedef Changes = ({Change cold, Change warm});

/// The report as Markdown, for the run summary. Without a [baseline] and its
/// [comparison], [note] says why.
String render({
  required String target,
  required Loads loads,
  String? revision,
  Baseline? baseline,
  Changes? comparison,
  String? note,
}) {
  final int launches = loads.launches;
  String row(
    String name,
    List<Load> all,
    String budget,
    String Function(double ms) verdict,
  ) {
    final (mean: double ms, :double? standardError, loads: int count) =
        estimate(times(all), launches);
    final error = standardError == null
        ? "unknown"
        : "${standardError.toStringAsFixed(0)} ms";
    final String least = _seconds(times(all).reduce(math.min));
    final String most = _seconds(times(all).reduce(math.max));
    final int requests = median(all.map((it) => it.requests)).round();
    final int network = median(all.map((it) => it.network)).round();
    final int bytes = median(all.map((it) => it.bytes)).round();
    return "| $name | ${_seconds(ms)} ± $error | $count | $least to $most "
        "| $budget | ${verdict(ms)} | $requests | $network | ${_megabytes(bytes)} |";
  }

  String versus(String name, Change it, List<Load> before) {
    final verdict = it.slower
        ? "**too slow**"
        : launches < _fewestLaunches
        ? "too few launches to judge"
        : it.change > slowdownLimit
        ? "passes: within error of the limit"
        : "passes";
    final String error = switch (it.standardError) {
      null => "unknown",
      final double error => "${(error * 100).toStringAsFixed(1)}%",
    };
    final String atLeast = switch (it.atLeast) {
      null => "unknown",
      final double atLeast => _percent(atLeast),
    };
    return "| $name | ${_seconds(estimate(times(before)).mean)} "
        "| ${_percent(it.change)} ± $error | $atLeast | $verdict |";
  }

  final String cold = row(
    "Cold (no cache, no service worker)",
    loads.cold,
    "under ${_seconds(budgets.coldMs)}",
    (ms) => ms < budgets.coldMs ? "within" : "over",
  );
  final String warm = row(
    "Warm reload",
    loads.warm,
    "about ${_seconds(budgets.warmTargetMs)}, ceiling ${_seconds(budgets.warmCeilingMs)}",
    (ms) => ms <= budgets.warmTargetMs
        ? "within target"
        : ms <= budgets.warmCeilingMs
        ? "within ceiling, over target"
        : "over",
  );
  final int? stuckBefore = baseline?.loads.stuck;
  final end = loads.signedIn
      ? "signed in: loads end on the inbox"
      : "no account: loads end on the sign-in screen";
  final chromes = launches == 1 ? "One launch" : "$launches launches";
  final again = stuckBefore == null ? "" : ", $stuckBefore of the earlier one";
  final int limit = (slowdownLimit * 100).round();
  return """
## Load report

Build ${_build(revision)}, $target, headless Chrome, $end. A load runs from navigation start until the splash leaves on the first real screen.

| Load | Mean ± standard error | Loads | Range | Budget | Result | Requests | From network | Transferred |
|---|---|---|---|---|---|---|---|---|
$cold
$warm

$chromes of Chrome. The first load of each kind in a launch is left out: Chrome is slower just after it starts. Requests, network requests and bytes are medians per load, counted up to the first screen. Going over a budget is reported and fails nothing.
${loads.stuck > 0 || (stuckBefore ?? 0) > 0 ? """

Loads that got stuck and were made again: ${loads.stuck} of this build$again.
""" : ""}${baseline != null && comparison != null
      ? """

### Compared with build ${_build(baseline.revision)}

| Load | Before | Change ± standard error | At least (95%) | Result |
|---|---|---|---|---|
${versus("Cold", comparison.cold, baseline.loads.cold)}
${versus("Warm reload", comparison.warm, baseline.loads.warm)}

Both builds were loaded in turn in one browser. A build is too slow when it is over $limit% slower even at the lower end of the error.
"""
      : note != null
      ? """

Not compared with an earlier build: $note.
"""
      : ""}""";
}

Changes _compareBoth(Loads before, Loads after) => (
  cold: compare(times(before.cold), times(after.cold), after.launches),
  warm: compare(times(before.warm), times(after.warm), after.launches),
);

/// Whether both kinds of load are plainly within the limit already. Only a
/// pass ends a comparison early: a build is called too slow after every launch
/// there is, so looking after each one makes no build fail that would not.
bool plainlyPasses(Loads before, Loads after) {
  if (after.launches < _firstLook) return false;
  final (:Change cold, :Change warm) = _compareBoth(before, after);
  return cold.passes && warm.passes;
}

/// The commit a main build was stamped with by the web job, or null.
String? _readRevision(String text) =>
    RegExp(r"^[0-9a-f]{40}\s*$").hasMatch(text) ? text.trim() : null;

String? _siteRevision(String dir) {
  final stamp = File("$dir/loom-web-revision");
  return stamp.existsSync() ? _readRevision(stamp.readAsStringSync()) : null;
}

Future<String?> _liveRevision(String url) async {
  final client = HttpClient();
  try {
    final HttpClientRequest request = await client.getUrl(
      Uri.parse(url).resolve("loom-web-revision"),
    );
    final HttpClientResponse response = await request.close();
    if (response.statusCode != HttpStatus.ok) return null;
    return _readRevision(await utf8.decodeStream(response));
  } on Object {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// Whether [dir] holds the build to compare with, of the commit [wanted]: null
/// when it does, and otherwise why there is none. `known` is false when there
/// may be one all the same.
({String note, bool known})? missingBaseline(String dir, [String? wanted]) {
  if (wanted == "none") {
    return (note: "there is none that passed and is still kept", known: true);
  }
  if (wanted != null && !RegExp(r"^[0-9a-f]{40}$").hasMatch(wanted)) {
    return (
      note: "none that passed was found, though there may be one",
      known: false,
    );
  }
  if (!File("$dir/index.html").existsSync()) {
    return (note: "it could not be downloaded", known: false);
  }
  if (wanted != null && _siteRevision(dir) != wanted) {
    return (note: "what was downloaded is not that build", known: false);
  }
  return null;
}

const _names = {
  "site",
  "url",
  "profile",
  "runs",
  "launches",
  "json",
  "baseline",
  "baseline-revision",
};

const _usage =
    "Usage: dart tool/load_report/load_report.dart (--site DIR [--baseline DIR [--baseline-revision WHAT]] | --url URL) "
    "[--profile DIR] [--runs N] [--launches N] [--json FILE]";

/// Runs the command on a runner with these [variables] and returns its exit
/// code.
Future<int> run(
  List<String> args,
  Map<String, String> variables, {
  Duration? workerWait,
}) async {
  final options = <String, String>{};
  for (var i = 0; i < args.length; i += 2) {
    final String name = args[i].replaceFirst(RegExp("^--"), "");
    if (!_names.contains(name) || i + 1 == args.length) {
      throw const FormatException(_usage);
    }
    options[name] = args[i + 1];
  }
  final String? site = options["site"];
  final String? live = options["url"];
  final String? baseline = options["baseline"];
  if ((site == null) == (live == null)) {
    throw const FormatException("Give one of --site DIR or --url URL");
  }
  if (baseline != null && site == null) {
    throw const FormatException("--baseline compares with --site");
  }
  int count(String name, int otherwise) {
    final String? given = options[name];
    final int? value = given == null ? otherwise : int.tryParse(given);
    if (value == null || value < 1) {
      throw FormatException("--$name takes a whole number");
    }
    return value;
  }

  final int runs = count("runs", 5);
  final int launches = count("launches", 1);
  final String? profile = switch (options["profile"]) {
    null => null,
    final String path => Directory(path).absolute.path,
  };

  ({String note, bool known})? missing = baseline == null
      ? null
      : missingBaseline(baseline, options["baseline-revision"]);
  final servers = <HttpServer>[];
  Future<String> open(String dir) async {
    final HttpServer server = await serve(dir);
    servers.add(server);
    return address(server);
  }

  try {
    final String url = site == null ? live! : await open(site);
    Loads? result;
    Loads? before;
    if (baseline != null && missing == null) {
      final String baselineUrl = await open(baseline);
      try {
        // Both are local, so what takes this long is stuck.
        [before, result] = await measure(
          urls: [baselineUrl, url],
          profile: profile,
          runs: runs,
          launches: launches,
          timeout: const Duration(seconds: 30),
          workerWait: workerWait ?? const Duration(seconds: 10),
          settled: (sites) => plainlyPasses(sites.first, sites.last),
        );
      } on LateException catch (error) {
        // An earlier build that no longer loads is not this one's fault.
        if (error.url != baselineUrl) rethrow;
        missing = (note: "it did not load", known: false);
      }
    }
    result ??= (await measure(
      urls: [url],
      profile: profile,
      runs: runs,
      // With nothing to decide, a build that should have been compared is not
      // worth every launch.
      launches: baseline == null ? launches : math.min(launches, _firstLook),
      workerWait: workerWait ?? const Duration(minutes: 1),
    )).single;

    final Changes? comparison = before == null
        ? null
        : _compareBoth(before, result);
    final bool slower =
        comparison != null &&
        (comparison.cold.slower || comparison.warm.slower);
    final String? revision = site == null
        ? await _liveRevision(url)
        : _siteRevision(site);
    final Baseline? earlier = before == null
        ? null
        : (revision: _siteRevision(baseline!), loads: before);
    final String target = site == null
        ? Uri.parse(url).authority
        : "served locally";
    final String text = render(
      revision: revision,
      target: target,
      loads: result,
      baseline: earlier,
      comparison: comparison,
      note: missing?.note,
    );
    stdout.writeln(text);
    if (options["json"] case final path?) {
      Json change(Change it) => {
        "change": it.change,
        "standardError": it.standardError,
        "atLeast": it.atLeast,
        "passes": it.passes,
        "launches": it.launches,
        "slower": it.slower,
      };
      final Json report = {
        "revision": revision,
        "target": target,
        "budgets": {
          "coldMs": budgets.coldMs,
          "warmTargetMs": budgets.warmTargetMs,
          "warmCeilingMs": budgets.warmCeilingMs,
        },
        ...result.toJson(),
        "baseline": earlier == null
            ? null
            : {"revision": earlier.revision, ...earlier.loads.toJson()},
        "comparison": comparison == null
            ? null
            : {
                "cold": change(comparison.cold),
                "warm": change(comparison.warm),
              },
        "note": missing?.note,
      };
      File(path).writeAsStringSync(
        "${const JsonEncoder.withIndent("  ").convert(report)}\n",
      );
    }
    if (variables["GITHUB_STEP_SUMMARY"] case final path?) {
      File(path).writeAsStringSync(text, mode: .append);
    }
    // Later builds are compared with this one only when it is known not to be
    // a slow one: a lookup that failed must not let one in.
    final bool known = missing?.known ?? true;
    if (variables["GITHUB_OUTPUT"] case final path?) {
      File(path)
          .writeAsStringSync("accepted=${!slower && known}\n", mode: .append);
    }
    if (variables.containsKey("GITHUB_ACTIONS")) {
      if (slower) {
        stdout.writeln(
          "::error title=The web build loads over 10% slower::See the load report in the run's summary",
        );
      } else if (!known) {
        stdout.writeln(
          "::warning title=The web build's speed was not checked::No comparison: ${missing!.note}",
        );
      }
    }
    return slower ? 1 : 0;
  } finally {
    for (final server in servers) {
      await server.close(force: true);
    }
  }
}

Future<void> main(List<String> args) async {
  try {
    exitCode = await run(args, Platform.environment);
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    exitCode = 1;
  } on Object catch (error) {
    stderr.writeln(error);
    exitCode = 1;
  }
}
