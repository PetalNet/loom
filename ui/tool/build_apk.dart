/// Release APK. AGP 9.3's lint needs JDK 21 (on 17 it crashes with
/// NoSuchMethodError: List.removeLast()), so this takes JDK 21 from
/// LOOM_JDK21 or JAVA_HOME and refuses anything else. CARGO_BUILD_JOBS
/// defaults to 2 so the Rust core's release build fits on shared runners.
///
///     dart tool/build_apk.dart [target platforms, default android-arm64] [Flutter build flags...]
library;

import "dart:io";

Future<void> main(List<String> args) async {
  Directory.current = Directory.fromUri(Platform.script.resolve(".."));
  final env = Platform.environment;

  final javaHome = [
    env["LOOM_JDK21"],
    env["JAVA_HOME"],
  ].nonNulls.firstWhere((home) => home.isNotEmpty, orElse: javaHomeOnPath);
  if (javaHome.isEmpty || !File("$javaHome/bin/javac").existsSync()) {
    return fail("Set LOOM_JDK21 to a JDK 21 home.");
  }
  final version = RegExp(r'version "(\d+)')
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
  final head = Process.runSync("git", ["rev-parse", "HEAD"]);
  final sha = head.exitCode == 0 ? (head.stdout as String).trim() : "";
  final flutter = await Process.start(
    "flutter",
    [
      "build",
      "apk",
      "--release",
      "--target-platform",
      args.firstOrNull ?? "android-arm64",
      "--dart-define=GIT_SHA=$sha",
      ...args.skip(1),
    ],
    environment: {
      "JAVA_HOME": javaHome,
      "PATH": "$javaHome/bin:${env["PATH"]}",
      if ((env["CARGO_BUILD_JOBS"] ?? "").isEmpty) "CARGO_BUILD_JOBS": "2",
    },
    mode: ProcessStartMode.inheritStdio,
  );
  exitCode = await flutter.exitCode;
}

/// PATH may point at a wrapper, so this asks the JVM rather than resolving
/// its symlink. Empty when there is no java.
String javaHomeOnPath() {
  try {
    final java = Process.runSync("java", [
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
