# Private Android build

This adapter requires the previously prepared Loom checkout containing the
original arm64 engine, its pinned bindings, and the worker transport. Keep
that checkout private. The public Loom build has no dependency on it.

From the current Loom root, with Flutter 3.50.1 and JDK 21 on the path, choose
a new staging directory outside the repository. The script reads the working
tree including untracked, non-ignored files. Review the working tree first.
It leaves the previous checkout and public sources in place. Keep the stage
local and out of source control.

```sh
python3 tool/openbubbles_private/build.py ../private-loom --legacy "$HOME/Developer/Loom"
cd ../private-loom
flutter pub get
cd ui
tool/build_apk.sh android-arm64 --dart-define=LOOM_OPENBUBBLES=true
```

The engine's own Gradle integrity check still applies. This APK uses Loom's
Android package name. Check the signing identity before installing over an
existing copy.

The worker owns the original engine's handles and private Android Keystore
namespace. Its live text view is transient and limited to one-to-one iMessage
chats. It returns up to 100 recent messages within a 192 KiB response budget
for message rows. A submitted send has no proof of delivery. The adapter never
retries an uncertain send. Stopping the worker preserves local registration.
The adapter does not implement a background notification service, group chats,
attachment transfer, durable history, or forwarding to Matrix.

## Offline checks

For isolated adapter tests, run from this directory. The ignored override
selects the same annotation version as the app.

```sh
cat > pubspec_overrides.yaml <<END
dependency_overrides:
  loom_openbubbles_engine:
    path: "$HOME/Developer/Loom/packages/loom_openbubbles_engine"
  freezed_annotation: 3.1.0
END
flutter pub get
flutter test --no-pub
dart analyze lib test
```

These tests use synthetic messages and a test session. They cannot establish
account registration, live send/receive, or compatibility after device restart.
