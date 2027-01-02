import "dart:convert";
import "dart:io";

import "package:test/test.dart";

import "import_loom.dart" as loom;

final tools = Directory("/tools");
final Matcher rejected = throwsA(isA<loom.RejectedException>());

void main() {
  late Directory store;
  late File index;
  late File target;
  late loom.Json run;
  late List<List<loom.Json>> pages;
  late List<List<loom.Json>>? ciPages;
  late String cert;
  late String badging;
  late List<int> downloads;
  late List<String> artifacts;
  late Set<String> missing;
  late Map<String, loom.Json> priorAttempts;
  late int updates;
  late bool failUpdate;

  void writeIndex(Map<int, String> versions) => index.writeAsStringSync(
    jsonEncode({
      "packages": {
        loom.package: {
          "versions": {
            for (final MapEntry(key: code, value: sha) in versions.entries)
              sha: {
                "manifest": {"versionCode": code},
                "file": {"sha256": sha},
              },
          },
        },
      },
    }),
  );

  setUp(() {
    store = Directory.systemTemp.createTempSync("import-loom-test-");
    addTearDown(() => store.deleteSync(recursive: true));
    index = File("${store.path}/repo/index-v2.json")
      ..createSync(recursive: true);
    target = File("${store.path}/repo/${loom.package}_2033.apk");
    writeIndex({2032: "a" * 64});
    run = {
      "id": 15,
      "run_number": 10,
      "run_attempt": 1,
      "status": "completed",
      "path": ".github/workflows/android.yml",
      "head_branch": "main",
      "head_repository": {"full_name": loom.repository},
      "event": "push",
      "conclusion": "success",
      "head_sha": "abc",
    };
    pages = [
      [run],
    ];
    ciPages = [[]];
    cert = "Signer #1 certificate SHA-256 digest: ${loom.certificate}";
    badging =
        "package: name='${loom.package}' versionCode='2033' versionName='0.1.33'\nnative-code: 'arm64-v8a'";
    downloads = [];
    artifacts = [];
    missing = {};
    priorAttempts = {};
    updates = 0;
    failUpdate = false;
  });

  /// Stands in for gh, apksigner and aapt.
  Future<String> output(List<String> command) async {
    const listing = "repos/PetalNet/loom/actions/workflows";
    switch (command) {
      case ["gh", "api", "--hostname", "github.com", final path]
          when path.contains("/attempts/"):
        return jsonEncode(priorAttempts[path]);
      case [
        "gh",
        "api",
        "--hostname",
        "github.com",
        "--paginate",
        "--slurp",
        final path,
      ]:
        final List<List<loom.Json>>? runs = switch (path) {
          "$listing/android.yml/runs?per_page=100" => pages,
          "$listing/ci.yml/runs?per_page=100" => ciPages,
          _ => fail("unexpected listing $path"),
        };
        if (runs == null) throw loom.CommandException(command, 1);
        return jsonEncode([
          for (final page in runs) {"workflow_runs": page},
        ]);
      case [
        "gh",
        "run",
        "download",
        final id,
        "-R",
        "github.com/PetalNet/loom",
        "-n",
        final name,
        "-D",
        final stage,
      ]:
        artifacts.add(name);
        if (missing.contains(name)) throw loom.CommandException(command, 1);
        downloads.add(int.parse(id));
        File("$stage/${loom.artifact}.apk").writeAsStringSync(id);
        return "";
      case [
        "java",
        _,
        "-jar",
        "/tools/lib/apksigner.jar",
        "verify",
        "--print-certs",
        _,
      ]:
        return cert;
      case ["/tools/aapt", "dump", "badging", _]:
        if (downloads.isEmpty || downloads.last == 15) return badging;
        final int n = downloads.last + 18;
        return badging.replaceFirst(
          RegExp("versionCode='.*' versionName='.*'"),
          "versionCode='${n + 2000}' versionName='0.1.$n'",
        );
      default:
        fail("unexpected command $command");
    }
  }

  /// Stands in for `fdroid update`: indexes every APK in repo/.
  Future<void> update() async {
    updates++;
    final Map<int, String> versions = loom.entries(index);
    for (final File file in index.parent.listSync().whereType<File>()) {
      final String? code = RegExp(r"_(\d+)\.apk$")
          .firstMatch(file.path)
          ?.group(1);
      if (code != null) versions[int.parse(code)] = await loom.digest(file);
    }
    writeIndex(versions);
    if (failUpdate) throw loom.CommandException(["fdroid", "update"], 1);
  }

  Future<void> pull({bool check = false}) => loom.Importer(
    store: store,
    tools: tools,
    output: output,
    update: update,
  ).importPending(firstRun: 10, check: check);

  test("checks, imports and does not repeat", () async {
    ciPages = null; // Installed before ci.yml reached main.
    await pull(check: true);
    expect(target.existsSync(), isFalse);
    expect(updates, 0);
    await pull();
    await pull();
    expect(downloads, [15, 15]);
    expect(updates, 1);
    expect(loom.entries(index)[2033], await loom.digest(target));
    expect(target.statSync().mode & 0x1ff, 0x1a4); // rw-r--r--
    expect(
      store.listSync().map((e) => e.uri.pathSegments.last),
      isNot(contains(startsWith(".loom-ui-import.tmp"))),
    );
  });

  test("takes pushes in order across pages, behind unfinished ones", () async {
    await pull();
    run["run_attempt"] = 2; // Already published this push.
    final Map<String, dynamic> oldSpike = {...run, "id": 14, "run_number": 9};
    final Map<String, dynamic> second = {
      ...run,
      "id": 16,
      "run_number": 11,
      "run_attempt": 1,
      "status": "in_progress",
    };
    final Map<String, dynamic> third = {
      ...run,
      "id": 17,
      "run_number": 12,
      "run_attempt": 1,
    };
    pages = [
      [third],
      [second, run, oldSpike],
    ];
    await pull();
    expect(downloads, [15]); // Later success waits.
    second["status"] = "completed";
    await pull();
    await pull();
    expect(downloads, [15, 16, 17]);
    expect(updates, 3);
    expect(loom.entries(index).keys, unorderedEquals([2032, 2033, 2034, 2035]));
  });

  test("ci.yml runs follow android.yml's despite lower numbers", () async {
    // ci.yml restarts run numbers at 1; its pushes still come after
    // android.yml's, and a ci.yml run 1 never counts as already published.
    await pull();
    final Map<String, dynamic> ci = {
      ...run,
      "id": 20,
      "run_number": 1,
      "path": ".github/workflows/ci.yml",
    };
    ciPages = [
      [ci],
    ];
    await pull();
    expect(downloads, [15, 20]);
    expect(loom.entries(index).keys, unorderedEquals([2032, 2033, 2038]));
    // The format of the ledgers that installed importers keep.
    final ledger = File("${store.path}/.loom-ui-import.json");
    expect(jsonDecode(ledger.readAsStringSync()), {
      "first_run": 10,
      "published": {
        "10": [2033, await loom.digest(target)],
        "ci.yml:1": [2038, loom.entries(index)[2038]],
      },
    });
    // An android.yml-path run listed under ci.yml is refused.
    ciPages = [
      [
        {
          ...ci,
          "id": 21,
          "run_number": 2,
          "path": ".github/workflows/android.yml",
        },
      ],
    ];
    await expectLater(pull(), rejected);
  });

  test("a failed push that later validates does not downgrade", () async {
    run["conclusion"] = "failure";
    pages = [
      [
        {...run, "id": 16, "run_number": 11, "conclusion": "success"},
        run,
      ],
    ];
    await pull();
    run.addAll({"conclusion": "success", "run_attempt": 2});
    await pull();
    await pull();
    expect(downloads, [16, 15]);
    expect(loom.entries(index).keys, unorderedEquals([2032, 2033, 2034]));
  });

  test("skips rebuilds after main moves back, then resumes", () async {
    // Pushes 11 and 12 rebuild versions that push 10 already passed.
    badging = badging.replaceAll("2033", "2035").replaceAll("0.1.33", "0.1.35");
    pages = [
      [
        {...run, "id": 18, "run_number": 13},
        {...run, "id": 17, "run_number": 12},
        {...run, "id": 16, "run_number": 11},
        run,
      ],
    ];
    await pull();
    final String first = loom.entries(index)[2035]!;
    await pull();
    expect(downloads, [15, 16, 17, 18]);
    expect(loom.entries(index).keys, unorderedEquals([2032, 2035, 2036]));
    expect(loom.entries(index)[2035], first);
    expect(updates, 2);
  });

  test("a failed rerun does not hide a successful attempt", () async {
    priorAttempts["repos/PetalNet/loom/actions/runs/15/attempts/1"] = {...run};
    run.addAll({"conclusion": "failure", "run_attempt": 2});
    await pull();
    await pull();
    expect(artifacts, ["${loom.artifact}-attempt-1"]);
  });

  test("finds the APK an earlier attempt signed", () async {
    // Attempt 1 signed, then one other job failed and was rerun alone twice.
    run["run_attempt"] = 3;
    missing = {"${loom.artifact}-attempt-3", "${loom.artifact}-attempt-2"};
    await pull();
    expect(artifacts.last, "${loom.artifact}-attempt-1");
    expect(loom.entries(index).keys, unorderedEquals([2032, 2033]));
  });

  test("a run with no signed APK still fails", () async {
    run["run_attempt"] = 2;
    missing = {"${loom.artifact}-attempt-2", "${loom.artifact}-attempt-1"};
    await expectLater(pull(), throwsA(isA<loom.CommandException>()));
    expect(loom.entries(index).keys, [2032]);
  });

  test("retries the update after a partial index", () async {
    failUpdate = true;
    await expectLater(pull(), throwsA(isA<loom.CommandException>()));
    expect(File("${store.path}/.loom-ui-import.json").existsSync(), isFalse);
    failUpdate = false;
    await pull();
    expect(updates, 2);
  });

  group("ignores", () {
    for (final (key, value) in [
      ("event", "pull_request"),
      ("head_branch", "feature"),
      ("conclusion", "failure"),
    ]) {
      test("$key $value", () async {
        run[key] = value;
        await pull();
        expect(downloads, isEmpty);
      });
    }
  });

  group("rejects", () {
    for (final (key, value) in [
      ("head_repository", {"full_name": "fork/loom"}),
      ("path", ".github/workflows/other.yml"),
    ]) {
      test("$key $value", () async {
        run[key] = value;
        await expectLater(pull(), rejected);
        expect(downloads, isEmpty);
      });
    }

    for (final code in [2034, 2033]) {
      test("2033 when the index holds another $code", () async {
        writeIndex({code: "f" * 64});
        await expectLater(pull(), rejected);
        expect(target.existsSync(), isFalse);
        expect(updates, 0);
      });
    }

    for (final (from, to) in [
      (loom.package, "dev.petalnet.loom_spike"),
      ("arm64-v8a", "x86_64"),
      ("arm64-v8a", "arm64-v8a' 'x86_64"),
      ("0.1.33", "0.1.1"),
      ("2033", "33"),
    ]) {
      test("an APK with $to for $from", () async {
        badging = badging.replaceAll(from, to);
        await expectLater(pull(), rejected);
        expect(target.existsSync(), isFalse);
      });
    }

    test("other and additional signers", () async {
      final good = cert;
      for (final String bad in [
        good.replaceAll(loom.certificate, "bad"),
        "$good\nSigner #2 certificate SHA-256 digest: bad",
      ]) {
        cert = bad;
        await expectLater(pull(), rejected);
      }
      expect(target.existsSync(), isFalse);
      expect(updates, 0);
    });
  });

  test("0.2 restarts the patch counter without resetting Android upgrades", () async {
    for (final (int code, String name) in const [
      (3000, "0.1.1000"),
      (3001, "0.2.0"),
      (3002, "0.2.1"),
    ]) {
      badging =
          "package: name='${loom.package}' versionCode='$code' versionName='$name'\nnative-code: 'arm64-v8a'";
      expect(await loom.verify(target, tools, output: output), code);
    }
    badging = badging.replaceFirst("0.2.1", "0.1.1002");
    await expectLater(loom.verify(target, tools, output: output), rejected);
  });

  test("verifies CI's version and newer signer labels", () async {
    cert = "V2 Signer: certificate SHA-256 digest: ${loom.certificate}";
    expect(
      await loom.verify(target, tools, output: output, expected: 33),
      2033,
    );
    await expectLater(
      loom.verify(target, tools, output: output, expected: 32),
      rejected,
    );
  });
}
