import "dart:convert";
import "dart:io";

import "package:test/test.dart";

import "load_baseline.dart";

// Main's runs as GitHub lists them, newest first, and what else it is asked.
const repository = "example/loom";
final now = DateTime.utc(2026, 12, 26, 12);

Json run(int number, [Json changes = const {}]) => {
  "id": 1000 + number,
  "run_number": number,
  "head_sha": "$number".padLeft(40, "a"),
  "head_branch": "main",
  "event": "push",
  "path": workflow,
  "status": "completed",
  "conclusion": "success",
  "created_at": ago(Duration(hours: 100 - number)),
  "repository": {"full_name": repository},
  "head_repository": {"full_name": repository},
  ...changes,
};
String ago(Duration time) => now.subtract(time).toIso8601String();
Json daysOld(int days) => {"created_at": ago(Duration(days: days))};
String sha(int number) => run(number)["head_sha"]! as String;

/// The jobs of a run whose load report ended in [conclusion], with one [step].
List<Json> jobs(String conclusion, [(String, String)? step]) => [
  {
    "name": job,
    "conclusion": conclusion,
    "steps": [
      if (step case (final name, final ended))
        {"name": name, "conclusion": ended},
    ],
  },
];
final List<Json> passed = jobs("success", (acceptedStep, "success"));
final List<Json> refused = jobs("failure", (acceptedStep, "skipped"));
final List<Json> before = jobs("success", (
  "Time cold and warm loads",
  "success",
));
final List<Json> cut = jobs("cancelled", ("Set up job", "cancelled"));
final List<Json> unstarted = jobs("skipped");
const Json unfinished = {"status": "in_progress", "conclusion": null};
const Json refusedByAnother = {"conclusion": "failure"};

/// GitHub's answers about [runs]. [marked] are the runs with an accepted
/// build's artifact; by default those that have one. The commits in
/// [unchecked] are from before the check, and the others have it in [check].
Json? Function(String path) answers(
  List<Json> runs, {
  Map<int, List<Json>> jobs = const {},
  Map<int, List<Json>> artifacts = const {},
  List<String> unchecked = const [],
  List<Json>? marked,
  String check = "tool/load_report/load_baseline.dart",
}) {
  final List<Json> marks = [
    for (final Json it
        in marked ??
            runs.where((it) => identical(jobs[it["id"]] ?? passed, passed)))
      {
        "name": acceptedArtifact,
        "created_at": it["created_at"],
        "workflow_run": {"id": it["id"]},
      },
  ];
  return (path) {
    final int id = int.parse(
      RegExp(r"/runs/(\d+)/").firstMatch(path)?[1] ?? "0",
    );
    final int page = int.parse(
      RegExp(r"&page=(\d+)$").firstMatch(path)?[1] ?? "1",
    );
    List<Json> part(List<Json> all) =>
        all.skip((page - 1) * 100).take(100).toList();
    if (path.contains("/contents/")) {
      final Match asked = RegExp(
        r"^repos/example/loom/contents/(.*)\?ref=(\w{40})$",
      ).firstMatch(path)!;
      return asked[1] == check && !unchecked.contains(asked[2])
          ? {"type": "file"}
          : null;
    }
    if (path.contains("/jobs")) return {"jobs": jobs[id] ?? passed};
    if (path.startsWith(
      "repos/example/loom/actions/artifacts?name=$acceptedArtifact&per_page=100&",
    )) {
      return {"artifacts": part(marks)};
    }
    if (path.contains("/artifacts")) {
      return {
        "artifacts":
            artifacts[id] ??
            [
              {"name": artifact, "expired": false},
            ],
      };
    }
    expect(
      path,
      startsWith(
        "repos/example/loom/actions/workflows/ci.yml/runs?branch=main&event=push&per_page=100&",
      ),
    );
    return {"workflow_runs": part(runs)};
  };
}

Future<Build> search(Get get) => findBuild(
  get: get,
  repository: repository,
  runId: 1100,
  number: 100,
  now: now,
);

Future<Build> find(
  List<Json> runs, {
  Map<int, List<Json>> jobs = const {},
  Map<int, List<Json>> artifacts = const {},
  List<String> unchecked = const [],
  List<Json>? marked,
}) {
  final Json? Function(String) answer = answers(
    runs,
    jobs: jobs,
    artifacts: artifacts,
    unchecked: unchecked,
    marked: marked,
  );
  return search((path) async => answer(path));
}

const Build none = (revision: "none", runId: null, why: null);
final Matcher isUnknown = isA<Build>()
    .having((it) => it.revision, "revision", "unknown")
    .having((it) => it.runId, "runId", null);
Matcher isRun(int id) => isA<Build>().having((it) => it.runId, "runId", id);

/// GitHub itself, as far as [github] sees it: [left] requests to begin with,
/// or no word of how many.
(List<Uri> asked, Get get) server(
  Json? Function(String path) answer, {
  int? left = 1000,
}) {
  final asked = <Uri>[];
  return (
    asked,
    github(
      "token",
      pause: Duration.zero,
      request: (url, _) async {
        asked.add(url);
        final Json? body = answer(
          "$url".replaceFirst("https://api.github.com/", ""),
        );
        return (
          status: body == null ? 404 : 200,
          left: left == null ? null : "${left - asked.length}",
          body: jsonEncode(body),
        );
      },
    ),
  );
}

Matcher failsWith(String words) => throwsA(
  isA<HttpException>().having((it) => it.message, "message", contains(words)),
);

void main() {
  test(
    "the baseline is the newest earlier build that the check accepted",
    () async {
      expect(await find([run(101), run(100), run(99), run(98)]), (
        revision: sha(99),
        runId: 1099,
        why: null,
      ));
      // Too slow, never measured, never started, or no longer kept.
      final Map<int, List<Map<String, Object?>>> ended = {
        1099: refused,
        1098: jobs("success", (acceptedStep, "skipped")),
        1097: unstarted,
        1096: [
          {...passed.single, "name": "another"},
        ],
      };
      final Map<int, List<Json>> artifacts = {
        1095: [
          {"name": artifact, "expired": true},
        ],
        1094: [],
      };
      final List<Json> runs = [for (var n = 99; n > 92; n--) run(n)];
      expect(await find(runs, jobs: ended, artifacts: artifacts), isRun(1093));
      expect(
        await find(runs.sublist(0, 6), jobs: ended, artifacts: artifacts),
        isUnknown,
      );
      // Nothing before the first build with the check counts.
      final Map<int, List<Json>> fresh = {
        ...ended,
        for (var id = 1093; id < 1097; id++) id: before,
      };
      final List<String> unchecked = [96, 95, 94, 93].map(sha).toList();
      expect(await find(runs, jobs: fresh, unchecked: unchecked), isUnknown);
      expect(
        await find(runs.sublist(2), jobs: fresh, unchecked: unchecked),
        none,
      );
      expect(await find([]), none);
    },
  );

  test("the first build with the check has none before it, whatever is still running", () async {
    // Main as it is when the check arrives: only runs from before it.
    final List<Json> runs = [
      run(99, unfinished),
      run(98),
      run(97, refusedByAnother),
      run(50, daysOld(20)),
    ];
    expect(
      await find(
        runs,
        jobs: {1098: before, 1097: unstarted, 1050: before},
        unchecked: [for (final it in runs) it["head_sha"]! as String],
      ),
      none,
    );
  });

  test("a run that had the check as a Node script had the check", () async {
    final Json? Function(String) answer = answers(
      [run(99)],
      jobs: {1099: refused},
      check: "tool/load_baseline.mjs",
    );
    expect(await search((path) async => answer(path)), isUnknown);
  });

  test("an earlier run that is unfinished may still be accepted, so it is not none", () async {
    final Build found = await find(
      [run(99, unfinished), run(98)],
      jobs: {1098: before},
    );
    expect(found, isUnknown);
    expect(found.why, matches("1099 .*unfinished"));
    // An older accepted build is there to compare with, so there is no need to
    // wait.
    expect(await find([run(99, unfinished), run(98)]), isRun(1098));
  });

  test("earlier runs with the check but none accepted are not none", () async {
    expect(
      await find([run(99), run(98)], jobs: {1099: refused, 1098: before}),
      isUnknown,
    );
    // Cut short, so that the step is not listed.
    expect(await find([run(99)], jobs: {1099: cut}), isUnknown);
    expect(
      await find([run(99)], jobs: {1099: cut}, unchecked: [sha(99)]),
      none,
    );
    // Its build was accepted, but another job failed or the build is gone.
    expect(await find([run(99, refusedByAnother)]), isUnknown);
    expect(await find([run(99)], artifacts: {1099: []}), isUnknown);
    // It was accepted at first, and refused when the job was run again.
    expect(
      await find([run(99)], jobs: {1099: refused}, marked: [run(99)]),
      isUnknown,
    );
    expect(
      await find([run(99, refusedByAnother)], jobs: {1099: unstarted}),
      none,
    );
  });

  test("the check starts over once nothing it accepted is kept, even on a busy main", () async {
    final List<Json> runs = [
      run(99, unfinished),
      run(98),
      run(97),
      run(60, daysOld(keptDays + 1)),
      run(59, daysOld(keptDays + 2)),
    ];
    final Map<int, List<Json>> ended = {
      1098: refused,
      1097: refused,
      1060: unstarted,
    };
    // The last accepted build is no longer kept.
    expect(await find(runs, jobs: ended), none);
    // None ever was, for as long as builds are kept.
    expect(await find(runs, jobs: {...ended, 1059: refused}), none);
    // The check is newer than that: not yet.
    expect(
      await find(
        runs,
        jobs: {...ended, 1059: before},
        unchecked: [sha(60), sha(59)],
      ),
      isUnknown,
    );
  });

  test(
    "whatever happens, some build is accepted within the time builds are kept",
    () async {
      // Four pushes a day, each still running when the next comes. Every load
      // report is refused unless it is told there is none before it.
      final runs = <Json>[];
      final ended = <int, List<Json>>{};
      final accepted = <int>[];
      for (var number = 1; number <= 200; number++) {
        final DateTime time = now.add(Duration(hours: number * 6));
        final Json? Function(String) answer = answers(
          [
            for (final (i, it) in runs.indexed)
              {...it, if (i == 0) ...unfinished},
          ],
          jobs: ended,
          marked: [],
        );
        final Build found = await findBuild(
          get: (path) async => answer(path),
          repository: repository,
          runId: 1000 + number,
          number: number,
          now: time,
        );
        // The very first is refused too, as when its measurement breaks.
        final bool ok = found == none && number > 1;
        if (ok) accepted.add(number);
        ended[1000 + number] = ok ? passed : refused;
        runs.insert(0, run(number, {"created_at": time.toIso8601String()}));
      }
      expect(accepted.first, lessThanOrEqualTo(1 + keptDays * 4 + 1));
    },
  );

  test("the baseline never comes from a fork, a pull request, another workflow or a failed run", () async {
    expect(await find([run(99, refusedByAnother), run(98)]), isRun(1098));
    for (final changes in const <Json>[
      {"event": "pull_request"},
      {"event": "workflow_dispatch"},
      {"head_branch": "feature"},
      {
        "head_repository": {"full_name": "someone/loom"},
      },
      {"head_repository": null},
      {
        "repository": {"full_name": "someone/loom"},
      },
      {"path": ".github/workflows/other.yml"},
      {"head_sha": "main\nrun-id=1"},
      {"id": "1; true"},
    ]) {
      // Such a run can upload an artifact that says its build was accepted.
      final Json other = run(99, changes);
      expect(await find([other], marked: [other]), none, reason: "$changes");
      expect(
        await find([other, run(98)], marked: [other, run(98)]),
        isRun(1098),
        reason: "$changes",
      );
    }
  });

  test(
    "the search goes on past slow builds until builds are no longer kept",
    () async {
      final List<Json> runs = [
        for (var i = 0; i < 150; i++)
          run(99, {"id": 5000 - i, "created_at": ago(Duration(hours: i))}),
      ];
      final Map<int, List<Json>> ended = {
        for (var i = 0; i < 150; i++) 5000 - i: refused,
      };
      ended[5000 - 140] = passed;
      expect(await find(runs, jobs: ended), isRun(5000 - 140));
      expect(await find([run(50, daysOld(keptDays + 1))]), none);
    },
  );

  test("the search leaves requests for the repository's other jobs", () async {
    final Json? Function(String) answer = answers([run(99), run(98)]);
    final (List<Uri> enough, Get get) = server(answer);
    expect(await search(get), isRun(1099));
    expect(enough, hasLength(4));

    // Low from the start, low on the way, and no word of it.
    for (final (int? left, int asks, String why) in [
      (requestsLeft + 1, 1, "only 300 requests are left"),
      (requestsLeft + 3, 3, "only 300 requests are left"),
      (null, 1, "not how many requests are left"),
    ]) {
      final (List<Uri> asked, Get get) = server(answer, left: left);
      await expectLater(search(get), failsWith(why));
      expect(asked, hasLength(asks));
    }
  });

  test("requests that fail are tried again, and count", () async {
    var asked = 0;
    final Get get = github(
      "token",
      pause: Duration.zero,
      request: (_, _) async {
        asked++;
        return (status: 502, left: "900", body: "{}");
      },
    );
    await expectLater(get("a"), failsWith("502"));
    expect(asked, 3);
    while (asked < mostRequests) {
      await expectLater(get("b"), failsWith("502"));
    }
    for (final path in ["c", "d"]) {
      await expectLater(get(path), failsWith("60 requests were not enough"));
      expect(asked, mostRequests);
    }
  });

  test("a search that takes too many requests stops", () async {
    // A hundred builds that were accepted and then refused when run again.
    final List<Json> runs = [
      for (var i = 0; i < 100; i++) run(99, {"id": 5000 - i}),
    ];
    final (List<Uri> asked, Get get) = server(
      answers(
        runs,
        jobs: {for (var i = 0; i < 100; i++) 5000 - i: refused},
        marked: runs,
      ),
    );
    await expectLater(search(get), failsWith("60 requests were not enough"));
    expect(asked, hasLength(mostRequests));
  });

  test("hundreds of slow builds in a row neither use up requests nor stop the check from starting over", () async {
    // One every half hour for nearly 20 days, all refused, and one before them.
    Future<Build> among(int count, int good) async {
      final (List<Uri> asked, Get get) = server(
        answers(
          [
            for (var i = 0; i < count; i++)
              run(99, {
                "id": 9000 - i,
                "created_at": ago(Duration(minutes: 30 * i)),
              }),
          ],
          jobs: {
            for (var i = 0; i < count; i++)
              9000 - i: i == good ? passed : refused,
          },
        ),
      );
      final Build found = await search(get);
      expect(asked.length, lessThan(15));
      return found;
    }

    const int kept = keptDays * 48;
    // The last good build is still kept: no slow one gets in.
    expect(await among(950, kept - 10), isRun(9000 - (kept - 10)));
    // It is not any more: start over.
    expect(await among(950, kept + 10), none);
    // None was ever accepted, and the check is not that old yet.
    expect(await among(kept - 10, kept), isUnknown);
  });
}
