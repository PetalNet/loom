/// Checks that CI's workflow and load_baseline.dart agree on names and on how
/// long builds are kept, and that the load report can't harm a run. CI's
/// analyze job runs it. From the repository's root:
///
///     dart tool/check_load_workflow.dart
library;

import "dart:io";

import "package:yaml/yaml.dart";

import "load_report/load_baseline.dart";

final _failures = <String>[];

void _must(bool holds, String problem) {
  if (!holds) _failures.add(problem);
}

typedef _Yaml = Map<Object?, Object?>;

void main() {
  final ci = loadYaml(File(workflow).readAsStringSync()) as _Yaml;
  final jobs = ci["jobs"]! as _Yaml;

  List<_Yaml> steps(String job) =>
      ((jobs[job]! as _Yaml)["steps"]! as List<Object?>).cast<_Yaml>();

  /// What the step of [job] that uploads [artifact] is told.
  (_Yaml step, _Yaml options) upload(String job, String artifact) {
    for (final _Yaml step in steps(job)) {
      if (step case {"uses": final String action, "with": final _Yaml options}
          when action.startsWith("actions/upload-artifact@") &&
              options["name"] == artifact) {
        return (step, options);
      }
    }
    _must(false, "$job uploads no $artifact");
    return ({}, {});
  }

  final (_, _Yaml build) = upload("web", artifact);
  _must(build["retention-days"] == keptDays, "web keeps its build otherwise");

  final (_Yaml accept, _Yaml accepted) = upload(job, acceptedArtifact);
  _must(
    accept["name"] == acceptedStep &&
        accept["if"] == "steps.load.outputs.accepted == 'true'",
    "the step that accepts a build has another name or condition",
  );
  _must(
    accepted["retention-days"] == keptDays && accepted["overwrite"] == true,
    "the mark of an accepted build is kept otherwise, or can't be replaced",
  );
  // A second attempt can replace the first one's report.
  final (_, _Yaml report) = upload(job, "load-report");
  _must(report["overwrite"] == true, "a second attempt can't replace a report");

  // It runs two builds' pages and may fail, so it can do no harm with either.
  final load = jobs[job]! as _Yaml;
  final permissions = load["permissions"]! as _Yaml;
  _must(load["continue-on-error"] == true, "$job fails the run");
  _must(
    permissions.length == 2 &&
        permissions["contents"] == "read" &&
        permissions["actions"] == "read",
    "$job may do more than read contents and actions",
  );
  _must(!"$load".contains("secrets."), "$job is given a secret");
  for (final MapEntry(:key, :value) in jobs.entries) {
    final Object? needs = (value! as _Yaml)["needs"];
    _must(
      needs != job && !(needs is List && needs.contains(job)),
      "$key waits for $job",
    );
  }

  // A step's own limit ends it, never the job's.
  var total = 0;
  for (final _Yaml step in steps(job)) {
    final Object? limit = step["timeout-minutes"];
    _must(limit is int, "$job: ${step["name"] ?? step["uses"]} has no limit");
    if (limit is int) total += limit;
  }
  _must(
    total + 3 <= (load["timeout-minutes"]! as int),
    "$job: its steps may take $total minutes, too near its own limit",
  );

  if (_failures.isEmpty) return;
  for (final String problem in _failures) {
    stderr.writeln("$workflow: $problem");
  }
  exitCode = 1;
}
