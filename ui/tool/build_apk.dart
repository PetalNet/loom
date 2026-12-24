/// Release APK. AGP 9.3's lint needs JDK 21 (on 17 it crashes with
/// NoSuchMethodError: List.removeLast()), so this takes JDK 21 from
/// LOOM_JDK21 or JAVA_HOME and refuses anything else. CARGO_BUILD_JOBS
/// defaults to 2 so the Rust core's release build fits on shared runners.
///
///     dart tool/build_apk.dart [target platforms, default android-arm64] [Flutter build flags...]
///
/// Add --test-app for "Loom Test", which installs beside the real Loom with its
/// own data and sign-in.
library;

import "dart:convert";
import "dart:io";

Future<void> main(List<String> arguments) async {
  final bool testApp = arguments.contains("--test-app");
  final args = [...arguments]..remove("--test-app");
  Directory.current = Directory.fromUri(Platform.script.resolve(".."));
  final Map<String, String> env = Platform.environment;

  final String javaHome = [
    env["LOOM_JDK21"],
    env["JAVA_HOME"],
  ].nonNulls.firstWhere((home) => home.isNotEmpty, orElse: javaHomeOnPath);
  if (javaHome.isEmpty || !File("$javaHome/bin/javac").existsSync()) {
    return fail("Set LOOM_JDK21 to a JDK 21 home.");
  }
  final String? version = RegExp(r'version "(\d+)')
      .firstMatch(
        Process.runSync("$javaHome/bin/java", ["-version"]).stderr as String,
      )
      ?.group(1);
  if (version != "21") {
    return fail(
      "Need JDK 21 for Android lint; got '${version ?? "none"}'. Set LOOM_JDK21 to a JDK 21 home.",
    );
  }

  // Bake in which commit this is (#10), shown in Settings › About.
  final ProcessResult head = Process.runSync("git", ["rev-parse", "HEAD"]);
  final String sha = head.exitCode == 0 ? (head.stdout as String).trim() : "";
  final environment = {
    "JAVA_HOME": javaHome,
    "PATH": "$javaHome/bin:${env["PATH"]}",
    if ((env["CARGO_BUILD_JOBS"] ?? "").isEmpty) "CARGO_BUILD_JOBS": "2",
    // Gradle reads this as its property loomTestApp.
    if (testApp) "ORG_GRADLE_PROJECT_loomTestApp": "true",
  };
  Future<int> flutter(List<String> args) async => await (await Process.start(
    "flutter",
    args,
    environment: environment,
    mode: ProcessStartMode.inheritStdio,
  )).exitCode;

  exitCode = await flutter(["pub", "get"]);
  if (exitCode != 0) return;
  final packages = File("../.dart_tool/package_config.json");
  final String resolved = packages.readAsStringSync();
  packages.writeAsStringSync(withRegistrant(resolved));
  try {
    exitCode = await flutter([
      ...["build", "apk", "--release", "--target-platform"],
      args.firstOrNull ?? "android-arm64",
      "--dart-define=GIT_SHA=$sha",
      // Where opt-in error reports go (#96). Unset, the app has no reports.
      if (env["LOOM_REPORT_DSN"] case final dsn? when dsn.isNotEmpty)
        "--dart-define=LOOM_REPORT_DSN=$dsn",
      if (testApp) "--dart-define=LOOM_TEST_APP=true",
      ...args.skip(1),
    ]);
  } finally {
    packages.writeAsStringSync(resolved);
  }
}

/// Adds a package to a package [config] for the plugin registrant that Flutter
/// generates outside of any. The app holds the registrant's URI, which is
/// otherwise its path on this machine (flutter/flutter#197894).
String withRegistrant(String config) {
  final json = jsonDecode(config) as Map<String, dynamic>;
  // Flutter would run pub get again, dropping the package, if this said "pub".
  json["generator"] = "loom";
  (json["packages"] as List).add({
    "name": "loom_generated",
    "rootUri": "../ui/.dart_tool/flutter_build",
    "languageVersion": "3.14",
  });
  return jsonEncode(json);
}

/// PATH may point at a wrapper, so this asks the JVM rather than resolving
/// its symlink. Empty when there is no java.
String javaHomeOnPath() {
  try {
    final ProcessResult java = Process.runSync("java", [
      "-XshowSettings:properties",
      "-version",
    ]);
    return RegExp(
          r"^ *java\.home = (.*)$",
          multiLine: true,
        ).firstMatch(java.stderr as String)?.group(1) ??
        "";
  } on ProcessException {
    return "";
  }
}

void fail(String message) {
  stderr.writeln(message);
  exitCode = 1;
}
