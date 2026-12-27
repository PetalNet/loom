import "dart:convert";
import "dart:io";
import "dart:math" as math;

import "package:test/test.dart";

import "load_report.dart";

const revision = "0123456789abcdef0123456789abcdef01234567";
const earlier = "fedcba9876543210fedcba9876543210fedcba98";

/// A folder that goes with the test.
Directory folder() {
  final Directory dir = Directory.systemTemp.createTempSync("loom-load-test-");
  addTearDown(() => dir.deleteSync(recursive: true));
  return dir;
}

/// A page that loads one cacheable script and one revalidated file, then says
/// its first screen is up, as Loom's page does. [wait] is how long it takes.
String site({int wait = 30, String revision = revision}) {
  final String dir = folder().path;
  Directory("$dir/app").createSync();
  File("$dir/app/main.js").writeAsStringSync("window.started = true;");
  File("$dir/version.json").writeAsStringSync("{}");
  File("$dir/loom-web-revision").writeAsStringSync("$revision\n");
  File("$dir/index.html").writeAsStringSync("""
<!doctype html><link rel="icon" href="data:,"><script src="app/main.js"></script><script>
  fetch("version.json").then(() => setTimeout(() => dispatchEvent(new Event("loom-app-ready")), $wait));
</script>""");
  return dir;
}

Future<String> served(String dir) async {
  final HttpServer server = await serve(dir);
  addTearDown(() => server.close(force: true));
  return address(server);
}

Future<({int status, HttpHeaders headers, String body})> fetch(
  String url, {
  String? etag,
}) async {
  final client = HttpClient();
  try {
    final HttpClientRequest request = await client.getUrl(Uri.parse(url));
    if (etag != null) request.headers.set("If-None-Match", etag);
    final HttpClientResponse response = await request.close();
    return (
      status: response.statusCode,
      headers: response.headers,
      body: await utf8.decodeStream(response),
    );
  } finally {
    client.close(force: true);
  }
}

List<Load> loads(List<num> all) => [
  for (final ms in all) (ms: ms, requests: 12, network: 3, bytes: 4200000),
];

/// Two launches' worth of pairs, six launches: what the baseline took, and the
/// new build `factor` times that, off by `noise` one way and then the other.
const before = [600, 640, 610, 630, 620, 600, 650, 610, 600, 620, 640, 630];
List<num> after(double factor, [double noise = 0.01]) => [
  for (final (i, ms) in before.indexed)
    ms * factor * (1 + (i % 4 < 2 ? noise : -noise)),
];

/// How often jobs fail and how many launches they take, with assumed noise:
/// warm loads that vary by 12%, about as they did in CI, one in forty taking
/// half as long again, and launches that favour one build by 6%. That last one
/// is a guess, never measured in CI: at 3% a slowdown of 20% is caught 88% of
/// the time, at 6% 80%, and at 12% 58%.
({double failed, double launches}) simulate(double slowdown) {
  const jobs = 4000;
  const launches = 12;
  const runs = 4;
  // Mulberry32: the same numbers on every version of Dart.
  var seed = 13;
  int shift(int value, int by) => value.toUnsigned(32) >> by;
  double random() {
    seed = (seed + 0x6d2b79f5).toSigned(32);
    int t = ((seed ^ shift(seed, 15)) * (1 | seed)).toSigned(32);
    t ^= (t + ((t ^ shift(t, 7)) * (61 | t)).toSigned(32)).toSigned(32);
    return (t ^ shift(t, 14)).toUnsigned(32) / 0x100000000;
  }

  double normal() =>
      math.sqrt(-2 * math.log(1 - random())) * math.cos(2 * math.pi * random());
  double load() =>
      230 * math.exp(0.12 * normal()) * (random() < 1 / 40 ? 1.5 : 1);
  var failed = 0;
  var made = 0;
  for (var i = 0; i < jobs; i++) {
    final old = Loads(launches: 0);
    final now = Loads(launches: 0);
    do {
      final double favour = math.exp(0.06 * normal());
      for (var run = 0; run < runs; run++) {
        old.warm.addAll(loads([load().round()]));
        now.warm.addAll(loads([(load() * favour * (1 + slowdown)).round()]));
      }
      for (final build in [old, now]) {
        build.cold.addAll(loads(List.filled(runs, 600)));
        build.launches++;
      }
    } while (now.launches < launches && !plainlyPasses(old, now));
    made += now.launches;
    if (compare(times(old.warm), times(now.warm), now.launches).slower) {
      failed++;
    }
  }
  return (failed: failed / jobs, launches: made / jobs);
}

void main() {
  test("median takes the middle load", () {
    expect(median([900, 300, 500]), 500);
    expect(median([400, 200]), 300);
  });

  test("the error of a mean is worked out from the loads", () {
    // Deviations -2, 0, 0, 2: variance 8/3, over four loads.
    final Estimate it = estimate([98, 100, 100, 102]);
    expect((it.mean, it.loads), (100, 4));
    expect(it.standardError, closeTo(math.sqrt(8 / 3 / 4), 1e-9));
    expect(estimate([100, 100, 100]).standardError, 0);
  });

  test("one load has an unknown error, not none", () {
    expect(estimate([250]), (mean: 250.0, standardError: null, loads: 1));
    final once = Loads(cold: loads([250]), warm: loads([250]));
    expect((once.toJson()["summary"]! as Json)["warm"], {
      "meanMs": 250,
      "standardErrorMs": null,
      "loads": 1,
    });
    expect(
      render(target: "x", loads: once),
      contains("| 0.25 s ± unknown | 1 |"),
    );
  });

  test("with several launches of Chrome the error is the one between them", () {
    // Within a launch the loads agree; the launches are 90, 100 and 110.
    final Estimate it = estimate([90, 90, 100, 100, 110, 110], 3);
    expect((it.mean, it.loads), (100, 6));
    expect(it.standardError, closeTo(10 / math.sqrt(3), 1e-9));
    expect(() => estimate([1, 2, 3], 2), throwsArgumentError);
  });

  test(
    "a build is too slow only when it is over 10% slower beyond the error",
    () {
      final Change slow = compare(before, after(1.2), 6);
      expect(slow.change, closeTo(0.2, 0.005));
      expect(slow.atLeast, allOf(greaterThan(0.18), lessThan(slow.change)));
      expect(slow.slower, isTrue);

      // 14% slower, but the launches disagree by far more than 4%.
      final Change unsure = compare(before, after(1.14, 0.08), 6);
      expect(unsure.change, greaterThan(0.1));
      expect(unsure.atLeast, lessThan(0.1));
      expect(unsure.slower, isFalse);

      expect(compare(before, after(1.08), 6).slower, isFalse);
      final Change same = compare(before, before, 6);
      expect((same.change, same.standardError, same.slower), (0, 0, false));
      final Change fast = compare(before, after(0.7), 6);
      expect(fast.change, lessThan(-0.29));
      expect(fast.slower, isFalse);
    },
  );

  test("a few launches cannot fail a build", () {
    Change twice(int launches) => compare(
      List.filled(launches, 100),
      List.filled(launches, 200),
      launches,
    );
    expect(twice(4).slower, isFalse);
    expect(twice(5).slower, isTrue);
    final Change one = compare([100, 100], [150, 150], 1);
    expect((one.standardError, one.atLeast, one.slower), (null, null, false));
    expect(() => compare([1], [1, 2], 1), throwsArgumentError);
  });

  test(
    "a build like the last one passes, and soon; a much slower one seldom does",
    () {
      final ({double failed, double launches}) same = simulate(0);
      expect(same.failed, lessThan(0.001));
      expect(same.launches, lessThan(9));
      expect(simulate(0.05).failed, lessThan(0.01));
      // Exactly at the limit is where the 95% is.
      expect(simulate(0.1).failed, lessThan(0.065));
      final ({double failed, double launches}) slow = simulate(0.2);
      expect(slow.failed, greaterThan(0.8));
      expect(slow.launches, greaterThan(11.9));
      expect(simulate(0.3).failed, greaterThan(0.99));
    },
  );

  test("only a build that plainly passes ends a comparison early", () {
    Loads both(List<num> ms, {int launches = 6, List<num>? warm}) =>
        Loads(launches: launches, cold: loads(ms), warm: loads(warm ?? ms));
    final Loads old = both(before);
    expect(plainlyPasses(old, both(after(1))), isTrue);
    expect(
      plainlyPasses(
        both(before.sublist(0, 10), launches: 5),
        both(after(1).sublist(0, 10), launches: 5),
      ),
      isFalse,
    );
    expect(plainlyPasses(old, both(after(1.2))), isFalse);
    expect(plainlyPasses(old, both(after(1.08, 0.08))), isFalse);
    // Cold passes plainly, warm does not.
    expect(plainlyPasses(old, both(after(1), warm: after(1.2))), isFalse);
  });

  test("the report states both means against the budgets", () {
    final String text = render(
      revision: revision,
      target: "served locally",
      loads: Loads(
        cold: loads([2100, 900, 1100]),
        warm: loads([410, 350, 390]),
      ),
    );
    for (final part in [
      "Build `0123456789ab`",
      "no account",
      "| 1.37 s ± 371 ms | 3 | 0.90 s to 2.10 s | under 5.00 s | within | 12 | 3 | 4.20 MB |",
      "| Warm reload | 0.38 s ± 18 ms | 3 | 0.35 s to 0.41 s | about 0.20 s, ceiling 0.50 s | within ceiling, over target |",
      "The first load of each kind in a launch is left out",
    ]) {
      expect(text, contains(part));
    }
    final String slow = render(
      target: "x",
      loads: Loads(signedIn: true, cold: loads([6000]), warm: loads([700])),
    );
    for (final part in [
      "Build unknown",
      "signed in",
      "| 6.00 s ± unknown | 1 | 6.00 s to 6.00 s | under 5.00 s | over |",
      "| 0.70 s ± unknown | 1 | 0.70 s to 0.70 s | about 0.20 s, ceiling 0.50 s | over |",
    ]) {
      expect(slow, contains(part));
    }
  });

  test(
    "the report gives the change with its error, or says why there is none",
    () {
      final List<num> slow = after(1.2);
      final List<num> same = after(1);
      Loads build(int stuck) => Loads(
        launches: 6,
        cold: loads(slow),
        warm: loads(same),
        stuck: stuck,
      );
      final String text = render(
        target: "x",
        loads: build(3),
        baseline: (
          revision: earlier,
          loads: Loads(
            launches: 6,
            cold: loads(before),
            warm: loads(before),
            stuck: 1,
          ),
        ),
        comparison: (
          cold: compare(before, slow, 6),
          warm: compare(before, same, 6),
        ),
      );
      expect(text, contains("Compared with build `fedcba987654`"));
      for (final row in [
        r"\| Cold \| 0\.62 s \| \+(19|20)\.\d% ± 0\.\d% \| \+1\d\.\d% \| \*\*too slow\*\* \|",
        r"\| Warm reload \| 0\.62 s \| [+-]0\.\d% ± 0\.\d% \| -\d\.\d% \| passes \|",
      ]) {
        expect(text, contains(RegExp(row)));
      }
      expect(
        text,
        contains("made again: 3 of this build, 1 of the earlier one."),
      );
      final String alone = render(
        target: "x",
        loads: build(2),
        note: "there is none",
      );
      expect(
        alone,
        contains("Not compared with an earlier build: there is none."),
      );
      expect(alone, isNot(contains("too slow")));
      expect(alone, contains("made again: 2 of this build."));
    },
  );

  test("a baseline has to be the build that was looked up", () {
    final String dir = site(revision: earlier);
    expect(missingBaseline(dir, earlier), isNull);
    expect(missingBaseline(dir), isNull);
    // There being none is an answer; the others leave it open whether this
    // build is a slow one, so it is not to be compared with.
    expect(missingBaseline(dir, "none")?.known, isTrue);
    for (final (where, wanted) in [
      (dir, "unknown"),
      (dir, ""),
      (dir, "0" * 40),
      ("$dir/missing", earlier),
    ]) {
      expect(missingBaseline(where, wanted)?.known, isFalse, reason: wanted);
    }
  });

  test("nothing outside the site is served", () async {
    final String dir = site();
    final String outside = site(revision: "outside");
    Link("$dir/revision.txt").createSync("$outside/loom-web-revision");
    Link("$dir/app/outside").createSync(outside);
    final String url = await served(dir);
    final String name = outside.split("/").last;
    for (final path in [
      "revision.txt",
      "app/outside/version.json",
      "..%2f$name%2fversion.json",
    ]) {
      expect((await fetch("$url$path")).status, 404, reason: path);
    }
    expect((await fetch("${url}version.json")).status, 200);
  });

  test(
    "the server caches app/ for good and answers app routes with the page",
    () async {
      final String dir = site();
      File("$dir/app/main.js.zst").writeAsStringSync("made up");
      final String url = await served(dir);
      final ({String body, HttpHeaders headers, int status}) script =
          await fetch("${url}app/main.js");
      expect(script.headers.value("cache-control"), contains("immutable"));
      expect(script.headers.value("cross-origin-opener-policy"), "same-origin");
      // It didn't say that it can read the smaller file.
      expect(script.body, "window.started = true;");
      final ({String body, HttpHeaders headers, int status}) page = await fetch(
        "${url}room/abc",
      );
      expect(page.headers.value("cache-control"), "no-cache");
      expect(page.headers.value("content-type"), "text/html; charset=utf-8");
      expect(page.body, contains("loom-app-ready"));
      expect((await fetch("${url}missing.js")).status, 404);
      final version = "${url}version.json";
      final ({String body, HttpHeaders headers, int status}) again =
          await fetch(version, etag: page.headers.value("etag"));
      expect(again.status, 200);
      expect(
        (await fetch(version, etag: again.headers.value("etag"))).status,
        304,
      );
    },
  );

  group("in Chrome", timeout: const Timeout(Duration(minutes: 3)), () {
    const wait = Duration(milliseconds: 200);

    test(
      "a cold load fetches everything and a warm reload reuses the cache",
      () async {
        final Loads it = (await measure(
          urls: [await served(site())],
          runs: 2,
          workerWait: wait,
        )).single;
        expect(it.signedIn, isFalse);
        expect([it.discardedCold.length, it.discardedWarm.length], [1, 1]);
        for (final Load load in [...it.cold, ...it.warm]) {
          expect(load.ms, inExclusiveRange(0, 30000));
          expect(load.requests, 3);
        }
        // The page, its script and version.json all come over the network cold.
        expect(it.cold.map((load) => load.network), [3, 3]);
        expect(it.cold.map((load) => load.bytes), everyElement(isPositive));
        // Warm, the immutable script is read from the cache.
        expect(it.warm.map((load) => load.network), [2, 2]);
      },
    );

    test(
      "two sites are loaded in turn, and each load is timed on its own page",
      () async {
        final List<Loads> sites = await measure(
          urls: [await served(site()), await served(site(wait: 330))],
          runs: 2,
          launches: 2,
          workerWait: wait,
        );
        final [Loads quick, Loads slow] = sites;
        expect(quick.discardedCold, hasLength(2));
        expect(quick.discardedWarm, hasLength(2));
        for (final (List<Load> a, List<Load> b) in [
          (quick.cold, slow.cold),
          (quick.warm, slow.warm),
        ]) {
          expect(a, hasLength(4));
          expect(times(a), everyElement(greaterThanOrEqualTo(30)));
          expect(times(b), everyElement(greaterThanOrEqualTo(330)));
          expect(median(times(b)), greaterThan(median(times(a)) + 150));
        }
      },
    );

    test("the launches end when the results are settled", () async {
      final Loads it = (await measure(
        urls: [await served(site())],
        runs: 1,
        launches: 9,
        workerWait: wait,
        settled: (sites) => sites.single.launches == 2,
      )).single;
      expect([it.launches, it.cold.length, it.warm.length], [2, 2, 2]);
    });

    test(
      "a page that never shows its first screen is named, after a second try",
      () async {
        final String good = await served(site());
        final String bad = await served(site(wait: 1000000));
        await expectLater(
          measure(
            urls: [good, bad],
            runs: 1,
            timeout: const Duration(milliseconds: 1500),
            workerWait: wait,
          ),
          throwsA(isA<LateException>().having((it) => it.url, "url", bad)),
        );
      },
    );

    /// The whole command as CI runs it, with the runner's files.
    Future<({int code, String output, String summary, Json json})> report(
      List<String> args,
    ) async {
      final String dir = folder().path;
      final int code = await run(
        [...args, "--json", "$dir/report.json"],
        {"GITHUB_OUTPUT": "$dir/output", "GITHUB_STEP_SUMMARY": "$dir/summary"},
        workerWait: wait,
      );
      String read(String name) => File("$dir/$name").readAsStringSync();
      return (
        code: code,
        output: read("output"),
        summary: read("summary"),
        json: jsonDecode(read("report.json")) as Json,
      );
    }

    test("a much slower build fails and is not accepted; its report is still written", () async {
      final (
        :int code,
        :String output,
        :String summary,
        :Json json,
      ) = await report([
        ...["--site", site(wait: 1500)],
        ...["--baseline", site(revision: earlier)],
        ...["--baseline-revision", earlier],
        ...["--runs", "1", "--launches", "5"],
      ]);
      expect(code, 1);
      expect(output, "accepted=false\n");
      expect(summary, contains("too slow"));
      expect(json, containsPair("revision", revision));
      expect(json["baseline"], containsPair("revision", earlier));
      expect(
        (json["comparison"]! as Json)["cold"],
        containsPair("slower", true),
      );
      expect(
        (json["summary"]! as Json)["cold"],
        allOf(
          containsPair("loads", 5),
          containsPair("standardErrorMs", isPositive),
        ),
      );
    });

    test("without a baseline the build is reported and passes", () async {
      final String dir = site();
      for (final (wanted, accepted) in [("none", true), ("unknown", false)]) {
        final (
          :int code,
          :String output,
          :String summary,
          :Json json,
        ) = await report([
          ...["--site", dir, "--baseline", "$dir/none"],
          ...["--baseline-revision", wanted, "--runs", "2"],
        ]);
        expect(code, 0);
        expect(output, "accepted=$accepted\n");
        expect(json["comparison"], isNull);
        expect(summary, contains("Not compared with an earlier build"));
      }
    });
  });
}
