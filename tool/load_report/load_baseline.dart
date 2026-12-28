/// Finds the build that the load report compares a new main build with (#13):
/// the newest one that main made before it, still kept, that the same check
/// accepted. A build that was too slow is therefore never what the next one is
/// compared with.
///
///     GH_TOKEN=... dart tool/load_report/load_baseline.dart
///
/// Runs in CI's load-report job, on the runner's own GITHUB_* variables, and
/// needs only to read Actions. That job has no `pub get`, so this imports
/// nothing outside the SDK. Writes two outputs for the job's next steps:
///
///   revision  the build's commit; "none" when there is no such build, so that
///             this one may be the first; or "unknown" when there should be one
///             or may soon be, or GitHub could not be asked. A build is not
///             accepted on "unknown", since nothing says it is not a slow one
///   run-id    the run that made it, when there is one
library;

import "dart:convert";
import "dart:io";

const workflow = ".github/workflows/ci.yml";
const job = "load-report";
const artifact = "loom-web";

/// The step that only a build the check accepted gets to run, and what it
/// uploads: one request lists a hundred of them, where asking each run whether
/// it was accepted takes one each.
const acceptedStep = "Accept this build for later comparisons";
const acceptedArtifact = "load-accepted";

/// The web job keeps its builds this many days.
const keptDays = 14;

/// A repository's jobs share 1,000 requests an hour, and an attestation or a
/// deployment that is refused fails the whole run. So a search makes at most
/// this many, and stops when no more than [requestsLeft] are left for the rest.
const mostRequests = 60;
const requestsLeft = 300;

/// Where a commit that has this check keeps it: this file, or the script that
/// did the same before it.
const _checks = [
  "tool/load_report/load_baseline.dart",
  "tool/load_baseline.mjs",
];

typedef Json = Map<String, Object?>;

/// Fetches a path of GitHub's API, or null where there is nothing.
typedef Get = Future<Json?> Function(String path);

typedef Build = ({String revision, int? runId, String? why});

const Build _none = (revision: "none", runId: null, why: null);

List<Json> _list(Json? answer, String name) =>
    (answer![name]! as List<Object?>).cast<Json>();

final _commit = RegExp(r"^[0-9a-f]{40}$");

/// The newest accepted build before run [number] of [repository]. Without one,
/// `revision` is "none", or "unknown" with the reason in `why`.
///
/// With no accepted build, the answer is "unknown" while an earlier run that
/// has this check is unfinished, or finished without being accepted. That ends
/// by itself: once a run with the check is older than builds are kept and none
/// since was accepted, no build can be compared any more, the answer is "none"
/// whatever else is running, and the check starts over with the build that
/// asked. How many builds were refused in between makes no difference: the
/// runs and the accepted builds come in lists of a hundred.
Future<Build> findBuild({
  required Get get,
  required String repository,
  required int runId,
  required int number,
  required DateTime now,
}) async {
  final DateTime oldest = now.subtract(const Duration(days: keptDays));
  bool old(Json it) =>
      DateTime.parse(it["created_at"]! as String).isBefore(oldest);
  final actions = "repos/$repository/actions";

  // Anybody's pull request can upload something of this name, so it only says
  // which of main's runs to look at.
  final marked = <Object?>{};
  for (var page = 1; ; page++) {
    final List<Json> artifacts = _list(
      await get(
        "$actions/artifacts?name=$acceptedArtifact&per_page=100&page=$page",
      ),
      "artifacts",
    );
    for (final it in artifacts) {
      if (it case {
        "name": acceptedArtifact,
        "workflow_run": {"id": final Object id},
      }) {
        marked.add(id);
      }
    }
    if (artifacts.length < 100 || artifacts.every(old)) break;
  }

  Future<bool> hasCheck(Json run) async {
    for (final String path in _checks) {
      final file = "repos/$repository/contents/$path?ref=${run["head_sha"]}";
      if (await get(file) != null) return true;
    }
    return false;
  }

  Future<List<Json>> report(Json run) async {
    final Json? answer = await get(
      "$actions/runs/${run["id"]}/jobs?per_page=100",
    );
    for (final Json it in _list(answer, "jobs")) {
      if (it["name"] == job) {
        return (it["steps"] as List<Object?>? ?? const []).cast<Json>();
      }
    }
    return const [];
  }

  final recent = <Json>[];
  search:
  for (var page = 1; ; page++) {
    final List<Json> listed = _list(
      await get(
        "$actions/workflows/ci.yml/runs?branch=main&event=push&per_page=100&page=$page",
      ),
      "workflow_runs",
    );
    for (final run in listed) {
      // The query asked for these; a pull request's run, or a fork's branch
      // that is also called main, must not get through if it answers loosely.
      if (run
          case {
            "id": final int id,
            "run_number": final int earlier,
            "head_sha": final String revision,
            "head_branch": "main",
            "event": "push",
            "path": workflow,
            "repository": {"full_name": final Object? of},
            "head_repository": {"full_name": final Object? from},
          }
          when of == repository &&
              from == repository &&
              id != runId &&
              earlier < number &&
              _commit.hasMatch(revision)) {
        if (old(run)) {
          // The check has been here for as long as builds are kept: start over.
          if (await hasCheck(run)) return _none;
          break search;
        }
        recent.add(run);
        if (!marked.contains(id) ||
            run["status"] != "completed" ||
            run["conclusion"] != "success") {
          continue;
        }
        // The job may have been run again since, and refused the build.
        final List<Json> steps = await report(run);
        if (!steps.any(
          (it) => it["name"] == acceptedStep && it["conclusion"] == "success",
        )) {
          continue;
        }
        final List<Json> artifacts = _list(
          await get("$actions/runs/$id/artifacts?name=$artifact&per_page=100"),
          "artifacts",
        );
        if (artifacts.any(
          (it) => it["name"] == artifact && it["expired"] == false,
        )) {
          return (revision: revision, runId: id, why: null);
        }
      }
    }
    if (listed.length < 100) break;
  }

  // Nothing to compare with. Is that because the check is new?
  for (final run in recent) {
    // This run is from before the check, and so is everything older.
    if (!await hasCheck(run)) break;
    final before = "run ${run["id"]} before this one";
    if (run["status"] != "completed") {
      return (revision: "unknown", runId: null, why: "$before is unfinished");
    }
    // A job that never started has no steps: that run built nothing.
    if ((await report(run)).isNotEmpty) {
      return (
        revision: "unknown",
        runId: null,
        why: "$before has no build that passed",
      );
    }
  }
  return _none;
}

/// What GitHub answered, and how many requests it says are left.
typedef Answer = ({int status, String? left, String body});

Future<Answer> _request(Uri url, Map<String, String> headers) async {
  final client = HttpClient();
  try {
    return await () async {
      final HttpClientRequest request = await client.getUrl(url);
      headers.forEach(request.headers.set);
      final HttpClientResponse response = await request.close();
      return (
        status: response.statusCode,
        left: response.headers.value("x-ratelimit-remaining"),
        body: await utf8.decodeStream(response),
      );
    }().timeout(const Duration(seconds: 20));
  } finally {
    client.close(force: true);
  }
}

/// Reads GitHub's API with [token], trying three times. Null for a 404. Fails
/// for good after [mostRequests], or once GitHub says that no more than
/// [requestsLeft] are left, or does not say how many.
Get github(
  String? token, {
  String api = "https://api.github.com",
  Future<Answer> Function(Uri url, Map<String, String> headers) request =
      _request,
  Duration pause = const Duration(seconds: 2),
}) {
  var made = 0;
  String? stopped;
  return (path) async {
    for (var attempt = 1; ; attempt++) {
      if (made == mostRequests) {
        stopped ??= "$mostRequests requests were not enough";
      }
      if (stopped case final why?) throw HttpException(why);
      made++;
      try {
        final (:int status, :String? left, :String body) = await request(
          Uri.parse("$api/$path"),
          {
            "Accept": "application/vnd.github+json",
            "Authorization": "Bearer $token",
          },
        );
        final int? count = int.tryParse(left ?? "");
        if (count == null) {
          stopped =
              "GitHub answered $status and not how many requests are left";
        } else if (count <= requestsLeft) {
          stopped =
              "only $count requests are left for the repository's other jobs";
        }
        if (stopped case final why?) throw HttpException(why);
        if (status == 404) return null;
        if (status < 200 || status > 299) {
          throw HttpException("GitHub answered $status");
        }
        return jsonDecode(body) as Json;
      } on Object {
        if (stopped != null || attempt == 3) rethrow;
        await Future<void>.delayed(pause * attempt);
      }
    }
  };
}

Future<void> main() async {
  final Map<String, String> env = Platform.environment;
  final output = File(env["GITHUB_OUTPUT"]!);
  final Build found;
  try {
    found = await findBuild(
      get: github(
        env["GH_TOKEN"],
        api: env["GITHUB_API_URL"] ?? "https://api.github.com",
      ),
      repository: env["GITHUB_REPOSITORY"]!,
      runId: int.parse(env["GITHUB_RUN_ID"]!),
      number: int.parse(env["GITHUB_RUN_NUMBER"]!),
      now: DateTime.now(),
    );
  } on Object catch (error) {
    // The new build is still measured, and the report says there was nothing
    // to compare it with.
    stdout.writeln("Could not look for an earlier build: $error");
    output.writeAsStringSync("revision=unknown\n", mode: .append);
    return;
  }
  final (:String revision, :int? runId, :String? why) = found;
  stdout.writeln(
    runId != null
        ? "Comparing with $revision from run $runId"
        : "No earlier build to compare with${why == null ? "" : ": $why"}",
  );
  output.writeAsStringSync(
    "revision=$revision\n${runId == null ? "" : "run-id=$runId\n"}",
    mode: .append,
  );
}
