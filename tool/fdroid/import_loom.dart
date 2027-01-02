/// Pulls the public Loom APK; run as the existing F-Droid repository owner.
///
///     import_loom verify <apk> <build-tools> <first-parent count>
///     import_loom import-pending --first-run <number> [--check]
///
/// Imports nothing outside the SDK, so CI's signing job runs it without
/// `pub get`, and it compiles to one file for the deploy host.
library;

import "dart:convert";
import "dart:io";
import "dart:math";

import "version.dart";

const repository = "PetalNet/loom";
const package = "dev.petalnet.loom_ui_shell";
const certificate =
    "0b8713556240e67f618d1b3fb260ea21e7061c82c95a1f874891e4c591def87c";
const artifact = "loom-ui-arm64-v8a";

/// Workflows that publish the signed APK, oldest first. ci.yml replaced
/// android.yml on 2026-12-09; its runs sort after all of android.yml's.
const workflows = ["android.yml", "ci.yml"];

/// The arm64 split adds this to the build number.
const abiOffset = 2000;

/// The last version published before the importer, which the index must hold.
const baseline = 2032;

const usage = """
Usage:
  import_loom verify <apk> <build-tools> <first-parent count>
      Verify CI's APK before upload.
  import_loom import-pending --first-run <number> [--check]
      Publish outstanding main pushes. --first-run is the workflow run number
      of the first release-enabled push. --check validates only.""";

/// Something about a run, an APK or the store is not as expected.
class RejectedException implements Exception {
  new(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A command ran and exited with a failure.
class CommandException implements Exception {
  new(this.command, this.exitCode);

  final List<String> command;
  final int exitCode;

  @override
  String toString() => "${command.join(" ")} exited with $exitCode";
}

/// Runs a command and returns what it prints.
typedef Output = Future<String> Function(List<String> command);

/// A published APK: its version code and SHA-256.
typedef Release = ({int code, String sha});

typedef Json = Map<String, dynamic>;

Future<int> _run(
  List<String> command,
  Future<void> Function(Stream<List<int>> stdout) read, {
  Map<String, String>? environment,
  String? workingDirectory,
}) async {
  final Process process = await Process.start(
    command.first,
    command.sublist(1),
    environment: environment,
    workingDirectory: workingDirectory,
  );
  await process.stdin.close();
  await Future.wait([read(process.stdout), process.stderr.forEach(stderr.add)]);
  return await process.exitCode;
}

/// Runs commands with [environment] on top of this process's own.
Output outputWith([Map<String, String>? environment]) => (command) async {
  final text = StringBuffer();
  final int code = await _run(
    command,
    (stdout) => stdout.transform(utf8.decoder).forEach(text.write),
    environment: environment,
  );
  if (code != 0) throw CommandException(command, code);
  return text.toString();
};

/// Runs `fdroid update` in [store].
Future<void> fdroidUpdate(
  Directory store, [
  Map<String, String>? environment,
]) async {
  final command = ["${store.path}/.venv/bin/fdroid", "update"];
  final int code = await _run(
    command,
    (output) => output.forEach(stdout.add),
    environment: environment,
    workingDirectory: store.path,
  );
  if (code != 0) throw CommandException(command, code);
}

/// Checks the signer, package, ABI and version of [apk]; returns its version
/// code.
Future<int> verify(
  File apk,
  Directory tools, {
  required Output output,
  int? expected,
}) async {
  // The SDK launcher requires /bin/bash, which the NixOS CI runner lacks.
  final String certs = await output([
    ...["java", "-Xmx256m", "-jar", "${tools.path}/lib/apksigner.jar"],
    ...["verify", "--print-certs", apk.path],
  ]);
  // Build-tools versions label the same certificate "Signer #1" or "V2 Signer".
  const label = "certificate SHA-256 digest: ";
  final Set<String> digests = {
    for (final line in const LineSplitter().convert(certs))
      if (line.contains(label) && !line.startsWith("Source Stamp"))
        line.substring(line.indexOf(label) + label.length),
  };
  if (digests.length != 1 || digests.single != certificate) {
    throw RejectedException("unexpected APK signer set");
  }
  final String manifest = await output([
    ...["${tools.path}/aapt", "dump", "badging", apk.path],
  ]);
  final RegExpMatch? badge = RegExp(
    r"^package: name='([^']+)' versionCode='(\d+)' versionName='([^']+)'",
    multiLine: true,
  ).firstMatch(manifest);
  if (badge == null ||
      badge[1] != package ||
      !const LineSplitter()
          .convert(manifest)
          .contains("native-code: 'arm64-v8a'")) {
    throw RejectedException("unexpected package or ABI");
  }
  final int code = int.parse(badge[2]!);
  final int n = code - abiOffset;
  if (n < 32 ||
      badge[3] != releaseName(n) ||
      (expected != null && expected != n)) {
    throw RejectedException("unexpected APK version");
  }
  return code;
}

/// The SHA-256 of [file].
Future<String> digest(File file) async =>
    (await outputWith()(["sha256sum", "--", file.path]))
        .replaceFirst(r"\", "")
        .substring(0, 64);

/// The hash of each version code in an F-Droid [index].
Map<int, String> entries(File index) {
  final packages =
      (jsonDecode(index.readAsStringSync()) as Json)["packages"] as Json;
  final Map<String, dynamic> versions =
      (packages[package] as Json?)?["versions"] as Json? ?? {};
  final result = <int, String>{};
  for (final Json version in versions.values.cast<Json>()) {
    final code = (version["manifest"] as Json)["versionCode"] as int;
    final sha = (version["file"] as Json)["sha256"] as String;
    if (result.putIfAbsent(code, () => sha) != sha) {
      throw RejectedException(
        "conflicting hashes for code $code in ${index.path}",
      );
    }
  }
  return result;
}

/// The ledger key: android.yml runs keep their bare run numbers.
String runKey(String workflow, int number) =>
    workflow == workflows.first ? "$number" : "$workflow:$number";

/// Compares ledger keys in push order: by workflow, then by that workflow's
/// run_number.
int comparePushes(String a, String b) {
  (int, int) order(String key) {
    final int colon = key.lastIndexOf(":");
    final int workflow = colon < 0
        ? 0
        : workflows.indexOf(key.substring(0, colon));
    if (workflow < 0) throw RejectedException("unknown workflow in $key");
    return (workflow, int.parse(key.substring(colon + 1)));
  }

  final (int workflowA, int numberA) = order(a);
  final (int workflowB, int numberB) = order(b);
  return workflowA != workflowB
      ? workflowA.compareTo(workflowB)
      : numberA.compareTo(numberB);
}

class Importer {
  new({
    required this.store,
    required this.tools,
    required this.output,
    required this.update,
  });

  final Directory store;
  final Directory tools;
  final Output output;

  /// Runs `fdroid update`.
  final Future<void> Function() update;

  File get _index => File("${store.path}/repo/index-v2.json");
  File get _archive => File("${store.path}/archive/index-v2.json");

  /// Every main push that may have published an APK, by ledger key.
  ///
  /// Unfiltered: GitHub caps filtered searches at 1000 runs. The workflow's
  /// run_number orders pushes independently of completion time and attempts.
  /// [firstRun] is android.yml's; every ci.yml run comes after it.
  Future<Map<String, (String workflow, Json run)>> _pushes(int firstRun) async {
    final runs = <String, (String, Json)>{};
    var listed = 0;
    for (final String workflow in workflows) {
      final String text;
      try {
        text = await output([
          ...["gh", "api", "--hostname", "github.com", "--paginate", "--slurp"],
          "repos/$repository/actions/workflows/$workflow/runs?per_page=100",
        ]);
      } on CommandException {
        // A workflow not on main (ci.yml before it lands, android.yml once its
        // file is gone) has no runs to import. When every listing fails,
        // something else is wrong.
        continue;
      }
      listed++;
      for (final Json page in (jsonDecode(text) as List).cast<Json>()) {
        for (final Json run in (page["workflow_runs"] as List).cast<Json>()) {
          final number = run["run_number"] as int;
          if ((workflow != workflows.first || number >= firstRun) &&
              run["head_branch"] == "main" &&
              run["event"] == "push") {
            runs[runKey(workflow, number)] = (workflow, run);
          }
        }
      }
    }
    if (listed == 0) {
      throw RejectedException("cannot list any Loom workflow's runs");
    }
    return runs;
  }

  Future<void> importPending({
    required int firstRun,
    required bool check,
  }) async {
    final Map<String, (String, Json)> runs = await _pushes(firstRun);
    final state = File("${store.path}/.loom-ui-import.json");
    final ledger = state.existsSync()
        ? jsonDecode(state.readAsStringSync()) as Json
        : <String, dynamic>{
            "first_run": firstRun,
            "published": <String, dynamic>{},
          };
    if (firstRun < 1 || ledger["first_run"] != firstRun) {
      throw RejectedException("invalid or changed first delivery run number");
    }
    final Map<String, ({int code, String sha})> published = {
      for (final MapEntry(:key, :value)
          in (ledger["published"] as Json).entries)
        key: switch (value) {
          [final int code, final String sha] => (code: code, sha: sha),
          _ => throw RejectedException("unreadable ledger entry $key"),
        },
    };
    // Pushes whose build number was already used by an earlier push. They can
    // never be published, so they are not downloaded again.
    final superseded = <String, dynamic>{...?ledger["superseded"] as Json?};
    final Map<int, String> active = entries(_index);
    final int highest = active.keys.fold(0, max);
    if (highest < baseline) {
      throw RejectedException("unexpected public index baseline");
    }
    if (published.isNotEmpty) {
      final ({int code, String sha}) last = published.values.reduce(
        (a, b) => b.code > a.code ? b : a,
      );
      if (highest < last.code ||
          (highest == last.code && active[highest] != last.sha)) {
        throw RejectedException("public index regressed since last import");
      }
    }

    for (final String key in runs.keys.toList()..sort(comparePushes)) {
      final (String workflow, Json run) = runs[key]!;
      // A rerun is not a new push.
      if (published.containsKey(key) || superseded.containsKey(key)) continue;
      if ((run["head_repository"] as Json)["full_name"] != repository ||
          run["path"] != ".github/workflows/$workflow") {
        throw RejectedException("unexpected workflow provenance");
      }
      final int? attempt = await _successfulAttempt(run);
      if (attempt == null) {
        if (run["status"] != "completed") {
          stdout.writeln(
            "Waiting for $workflow main push run #${run["run_number"]}",
          );
          break;
        }
        continue; // Reconsider if a later attempt succeeds.
      }
      final Release? release = await _importRun(
        run,
        key,
        attempt,
        active,
        published,
        check: check,
      );
      if (release == null) {
        superseded[key] = run["head_sha"];
      } else {
        active[release.code] = release.sha;
        published[key] = release;
      }
      if (!check) {
        File("${store.path}/.loom-ui-import.tmp")
          ..writeAsStringSync(
            jsonEncode({
              ...ledger,
              "published": {
                for (final MapEntry(:key, value: (:code, :sha))
                    in published.entries)
                  key: [code, sha],
              },
              if (superseded.isNotEmpty) "superseded": superseded,
            }),
            flush: true,
          )
          ..renameSync(state.path);
      }
    }
  }

  /// The newest attempt at [run] that succeeded, if any. A failed rerun must
  /// not hide a previously validated push.
  Future<int?> _successfulAttempt(Json run) async {
    var result = run;
    for (var attempt = run["run_attempt"] as int; ;) {
      if (result["status"] == "completed" &&
          result["conclusion"] == "success") {
        return attempt;
      }
      if (--attempt == 0) return null;
      result = jsonDecode(
        await output([
          ...["gh", "api", "--hostname", "github.com"],
          "repos/$repository/actions/runs/${run["id"]}/attempts/$attempt",
        ]),
      ) as Json;
    }
  }

  /// Publishes [run]'s APK, or returns null when an earlier push already used
  /// its build number: main was moved back, so this build must not replace it.
  Future<Release?> _importRun(
    Json run,
    String key,
    int attempt,
    Map<int, String> active,
    Map<String, Release> published, {
    required bool check,
  }) async {
    final id = run["id"] as int;
    final int highest = active.keys.reduce(max);
    final Directory stage = store.createTempSync(".loom-ui-");
    try {
      // Rerunning only a failed job leaves the APK under the attempt that
      // signed it, so look back from the attempt that succeeded.
      for (var signed = attempt; ; signed--) {
        try {
          await output([
            ...["gh", "run", "download", "$id", "-R", "github.com/$repository"],
            ...["-n", "$artifact-attempt-$signed", "-D", stage.path],
          ]);
          break;
        } on CommandException {
          if (signed == 1) rethrow;
          for (final FileSystemEntity left in stage.listSync(
            followLinks: false,
          )) {
            left.deleteSync(recursive: true);
          }
        }
      }
      final apk = File("${stage.path}/$artifact.apk");
      final List<FileSystemEntity> contents = stage.listSync(
        followLinks: false,
      );
      if (contents.length != 1 ||
          contents.single is! File ||
          contents.single.path != apk.path) {
        throw RejectedException("unexpected artifact contents");
      }
      final int code = await verify(apk, tools, output: output);
      final String sha = await digest(apk);
      final List<int> later = [
        for (final MapEntry(key: other, :value) in published.entries)
          if (comparePushes(other, key) > 0) value.code,
      ];
      final List<int> earlier = [
        for (final MapEntry(key: other, :value) in published.entries)
          if (comparePushes(other, key) < 0) value.code,
      ];
      if (earlier.isNotEmpty && code <= earlier.reduce(max)) {
        stdout.writeln(
          "Skipping run $id (${run["head_sha"]}): version $code is not newer than ${earlier.reduce(max)}, published from an earlier push",
        );
        return null;
      }
      if (code <= baseline ||
          (later.isNotEmpty && code >= later.reduce(min)) ||
          (later.isEmpty && code < highest)) {
        throw RejectedException(
          "refusing out-of-sequence version: index $highest, candidate $code",
        );
      }
      final Map<int, String> archived = _archive.existsSync()
          ? entries(_archive)
          : <int, String>{};
      if ([active, archived].any((index) => (index[code] ?? sha) != sha)) {
        throw RejectedException("conflicting indexed APK at $code");
      }
      final target = File("${store.path}/repo/${package}_$code.apk");
      final retired = File("${store.path}/archive/${package}_$code.apk");
      for (final file in [target, retired]) {
        if (file.existsSync() && await digest(file) != sha) {
          throw RejectedException("conflicting APK at ${file.path}");
        }
      }
      stdout.writeln(
        "Run [$id, $attempt] (${run["head_sha"]}): verified $package $code, SHA-256 $sha",
      );
      if (check) return (code: code, sha: sha);
      if (!active.containsKey(code) &&
          !archived.containsKey(code) &&
          !target.existsSync() &&
          !retired.existsSync()) {
        final Output local = outputWith();
        await local(["chmod", "644", apk.path]);
        // Atomic and no overwrite; stage on the same filesystem.
        await local(["ln", "-T", "--", apk.path, target.path]);
      }
      // Retry even when the file/index exists: update may previously have failed
      // after writing the JSON but before signing the index for clients.
      await update();
      final Map<int, String> updated = entries(_index);
      if (updated[max(highest, code)] !=
          (code < highest ? active[highest] : sha)) {
        throw RejectedException(
          "public index lost its newest verified version",
        );
      }
      if (updated[code] != sha &&
          !(_archive.existsSync() && entries(_archive)[code] == sha)) {
        throw RejectedException("fdroid update did not index the verified APK");
      }
      return (code: code, sha: sha);
    } finally {
      stage.deleteSync(recursive: true);
    }
  }
}

/// Runs [action] while holding an exclusive flock(2) on [path].
///
/// Dart's own file locks are fcntl locks, which other writers' flocks ignore.
/// The child holds the lock until its stdin closes, so the lock also ends if
/// this process dies.
Future<void> withLock(String path, Future<void> Function() action) async {
  final Process holder = await Process.start("flock", [
    ...["--exclusive", path, "sh", "-c", "echo locked && exec cat"],
  ]);
  final Future<void> errors = holder.stderr.forEach(stderr.add);
  try {
    final Stream<String> lines = holder.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    if (await lines.isEmpty) throw RejectedException("cannot lock $path");
    await action();
  } finally {
    await holder.stdin.close();
    await errors;
  }
}

Future<void> _importPending({
  required int firstRun,
  required bool check,
}) async {
  // Where the importer finds the public F-Droid store, the Android build tools
  // and JDK 21 on the host that runs it. Set these in the importer's
  // environment (for example on its cron line) when they live elsewhere.
  final Map<String, String> env = Platform.environment;
  final store = Directory(env["LOOM_FDROID_STORE"] ?? "/srv/fdroid");
  final tools = Directory(
    env["LOOM_FDROID_TOOLS"] ?? "/srv/android-sdk/build-tools/35.0.0",
  );
  final String jdk = env["LOOM_FDROID_JDK"] ?? "/srv/jdk21";
  final commands = {
    "JAVA_HOME": jdk,
    "PATH": "$jdk/bin:${tools.path}:${env["PATH"]}",
  };
  await withLock(
    "${store.path}/.loom-ui-import.lock",
    () => Importer(
      store: store,
      tools: tools,
      output: outputWith(commands),
      update: () => fdroidUpdate(store, commands),
    ).importPending(firstRun: firstRun, check: check),
  );
}

Future<void> main(List<String> args) async {
  final bool check = args.contains("--check");
  try {
    switch (args.where((arg) => arg != "--check").toList()) {
      case ["verify", final String apk, final String tools, final String count]
          when !check && int.tryParse(count) != null:
        await verify(
          File(apk),
          Directory(tools),
          expected: int.parse(count),
          output: outputWith(),
        );
      case ["import-pending", "--first-run", final String run]
          when int.tryParse(run) != null:
        await _importPending(firstRun: int.parse(run), check: check);
      default:
        stderr.writeln(usage);
        exitCode = 2;
    }
  } on Exception catch (error) {
    stderr.writeln("import_loom: $error");
    exitCode = 1;
  }
}
