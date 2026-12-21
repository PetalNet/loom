"""Stage an unpublished arm64 Loom build in a new directory outside the checkout."""

import argparse
import json
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PACKAGE = "dev.petalcat.loom.bridges.openbubbles"
SERVICE = f'{PACKAGE}.OpenBubblesWorkerService'

ENTRY = '''
@pragma("vm:entry-point")
Future<void> openBubblesWorkerMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  final adapter = private_engine.OpenBubblesAdapter();
  const channel = private_services.MethodChannel("dev.petalcat.loom/openbubbles_worker");
  channel.setMethodCallHandler((call) async {
    if (call.method != "request" || call.arguments is! String) {
      throw private_services.PlatformException(code: "invalid_request");
    }
    return adapter.request(call.arguments as String);
  });
  await channel.invokeMethod<void>("ready");
}
'''

CHANNEL = '''package dev.petalnet.loom_ui_shell

import android.app.Activity
import dev.petalcat.loom.bridges.openbubbles.OpenBubblesBroker
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CompletableFuture
import org.json.JSONObject

class LocalIMessageChannel(private val activity: Activity) {
    // One broker per application, including activity recreation. No references
    // to the old Activity are retained by the worker between requests.
    companion object {
        private var broker: OpenBubblesBroker? = null
    }
    private var channel: MethodChannel? = null

    fun register(flutterEngine: FlutterEngine) {
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "dev.petalnet.loom/local_imessage").also { endpoint ->
            endpoint.setMethodCallHandler { call, result ->
                val payload = call.arguments as? String
                if (call.method != "request" || payload == null || payload.length > 65536) {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val stop = try {
                    JSONObject(payload).getString("type") == "stop"
                } catch (_: Exception) {
                    result.error("invalid_request", null, null)
                    return@setMethodCallHandler
                }
                val owner = broker ?: OpenBubblesBroker(activity.applicationContext).also {
                    // This worker has no callback access to the Matrix store.
                    it.setCoreHandler {
                        CompletableFuture<String>().apply {
                            completeExceptionally(IllegalStateException("unsupported"))
                        }
                    }
                    broker = it
                }
                owner.request(payload, 120000L).whenComplete { value, failure ->
                    if (stop || failure != null) {
                        // Release only after the broker observes termination.
                        // Never submit an ambiguous request a second time.
                        owner.stop().whenComplete { _, stopFailure ->
                            activity.runOnUiThread {
                                if (stopFailure != null || failure != null) {
                                    result.error("worker_unavailable", null, null)
                                } else result.success(value)
                            }
                        }
                    } else activity.runOnUiThread { result.success(value) }
                }
            }
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
    }
}
'''


def replace(path, marker, value):
    text = path.read_text()
    if text.count(marker) != 1:
        raise SystemExit(f"Unexpected source layout in {path}")
    path.write_text(text.replace(marker, value))


def stage(destination, legacy):
    if ROOT == destination or ROOT in destination.parents:
        raise SystemExit("Choose a new directory outside the repository")
    engine = legacy / "packages/loom_openbubbles_engine"
    binary = engine / "vendor/android/arm64-v8a/librust_lib_bluebubbles.so"
    if not binary.is_file():
        raise SystemExit("Prepared private arm64 engine required")
    transport = legacy / "android/app/src/main/kotlin" / PACKAGE.replace(".", "/")
    files = subprocess.check_output(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
        cwd=ROOT,
    ).decode().split("\0")
    destination.mkdir(mode=0o700, parents=True, exist_ok=False)
    for name in files:
        if not name:
            continue
        src = ROOT / name
        if src.is_symlink() or not src.is_file() or src.resolve() != src:
            raise SystemExit(f"Unexpected or missing source file {name}")
        dest = destination / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dest)
    # Dependencies and native libraries stay in the private checkout.
    (destination / "pubspec_overrides.yaml").write_text(
        'dependency_overrides:\n'
        '  unifiedpush_linux: 1.0.0\n'
        '  freezed_annotation: 3.1.0\n'
        '  loom_openbubbles_private:\n    path: tool/openbubbles_private\n'
        f'  loom_openbubbles_engine:\n    path: {json.dumps(str(engine))}\n'
    )
    ui = destination / "ui"
    replace(ui / "pubspec.yaml", "\ndependencies:\n",
            "\ndependencies:\n  loom_openbubbles_private: any\n")
    entry = ui / "lib/main.dart"
    replace(entry, 'import "dart:async";', '''import "dart:async";
import "package:flutter/services.dart" as private_services;
import "package:loom_openbubbles_private/adapter.dart" as private_engine;''')
    with entry.open("a") as out:
        out.write(ENTRY)
    android = ui / "android/app/src/main"
    private = android / "kotlin" / PACKAGE.replace(".", "/")
    private.mkdir(parents=True)
    for name in ("OpenBubblesBroker", "OpenBubblesWorkerService", "WorkerFrames",
                 "WorkerOwnerGate", "WorkerPipes", "WorkerRecoveryBackoff"):
        shutil.copy2(transport / f"{name}.kt", private)
    replace(android / "AndroidManifest.xml", "        <activity\n",
            f'        <service android:name="{SERVICE}"\n'
            '            android:exported="false" android:process=":openbubbles" />\n'
            '        <activity\n')
    package = android / "kotlin/dev/petalnet/loom_ui_shell"
    (package / "LocalIMessageChannel.kt").write_text(CHANNEL)
    activity = package / "MainActivity.kt"
    base = "class MainActivity : FlutterActivity()"
    if activity.read_text().strip().endswith(base):
        replace(activity, base, base + """ {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        super.cleanUpFlutterEngine(flutterEngine)
    }
}""")
        replace(activity, "import io.flutter.embedding.android.FlutterActivity",
                "import io.flutter.embedding.android.FlutterActivity\n"
                "import io.flutter.embedding.engine.FlutterEngine")
    replace(activity, base + " {", base + " {\n    private val localIMessage = LocalIMessageChannel(this)")
    init = "super.configureFlutterEngine(flutterEngine)"
    replace(activity, init, init + "\n        localIMessage.register(flutterEngine)")
    cleanup = "super.cleanUpFlutterEngine(flutterEngine)"
    replace(activity, cleanup, "localIMessage.detach()\n        " + cleanup)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--legacy", type=Path, default=Path.home() / "Developer/Loom")
    args = parser.parse_args()
    stage(args.destination.resolve(), args.legacy.resolve())
