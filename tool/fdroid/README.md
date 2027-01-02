# Public Android delivery

`ci.yml` (which replaced `android.yml` on 2026-12-09) builds the arm64 APK in its `android` job. On `main`, once its `analyze` and `test` jobs pass, the `sign` job signs it with the existing `LOOM_KEYSTORE_*` secrets (alias `loom`), verifies the result, and uploads `loom-ui-arm64-v8a.apk` in **`loom-ui-arm64-v8a-attempt-N`**. A main Android build that has started always finishes, and a burst of merges builds only the newest; the importer passes over runs whose Android build was skipped. The importer reads both workflows: `android.yml` runs keep their run numbers and `--first-run`, and `ci.yml` runs (ledger keys `ci.yml:N`) come after all of them. A rerun cannot overwrite an earlier attempt's artifact. When only a failed job is rerun, the APK stays under the attempt that signed it, and the importer looks back from the successful attempt to find it. No store credentials, SSH access or index signing keys belong in Actions. The importer on the deploy host reads every page of workflow run metadata and imports each validated `main` **push** from `PetalNet/loom`; a manual run can test the build but cannot publish.

Each poll processes runs in workflow-run-number order. It waits behind unfinished pushes and revisits failed ones in case a retry succeeds. A late successful retry can add its older version to the repo (or archive, according to F-Droid's retention policy) without replacing the newest update. The importer records each push only after `fdroid update` succeeds and it verifies the index. Later polls skip already recorded runs, even when their attempt number changes.

For `n = git rev-list --first-parent --count <built SHA>`, `dart tool/fdroid/version.dart "$n"` gives the public version. Through build 1000 this is `0.1.N`. Build 1001 starts at `0.2.0` and each subsequent build increments the patch number. Flutter receives `--build-name "$version" --build-number $n`; the arm64 split adds 2000. At `561a69e`, `n=32`, matching the existing `0.1.32`/`2032`. Preserve `main`'s first-parent history. If `main` is moved back anyway, the importer skips each push whose code an earlier push already used, records it under `superseded` in the ledger, and resumes with the first higher code. Retrying the same commit is not a new release: the importer rejects different bytes at an already indexed code. Fix forward with a new main commit; never rotate the APK key to resolve a version conflict. The self-hosted builder needs JDK 21; set the **repository variable** `LOOM_JDK21` to the builder's JDK home if its default isn't 21 (not the deploy host's path).

## Release verification

CI builds the arm64 APK once. The signing job keeps the existing release
key and ZIP alignment. Loom supports API 24 and later, so APK signatures v2
and v3 cover all supported devices and v1 is disabled.

After verifying the certificate, package, ABI and version, CI uses
`apksigcopier` 1.1.1 to copy the release signature onto the original
`unsigned-apk-arm64` input, replacing its Gradle debug signature. The result
must match the verified release APK byte for byte before upload. This checks
signature copying only. To check source reproducibility, rebuild separately
using the instructions below.

## Rebuilding an Android release

Open the commit's main push in [CI](https://github.com/PetalNet/loom/actions/workflows/ci.yml).
Download `android-rebuild-attempt-N` from the attempt that built the APK.
Its `REBUILD.md` records the checkout, Flutter version, version arguments and
public GlitchTip submission address for that build. Use the SDK and NDK from
the linked workflow and the Rust toolchain from that checkout. The command
builds a local APK without the release signing key.

To verify it, set `apk` to the absolute path of the published APK from the
same release. From `ui/`, with Android Build Tools and `apksigcopier` on
your path, run the following in Bash. Check the printed signer against the
[pinned release certificate](import_loom.dart).

```bash
set -e
apksigner verify --print-certs "$apk"
rebuilt=build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
apksigcopier copy "$apk" "$rebuilt" build/reproduced.apk
cmp "$apk" build/reproduced.apk
```

Releases through 0.1.953 used different signing options. Their ZIP padding
and v1 metadata can prevent signature copying even when file contents match.

For older releases or expired artifacts, recover the public address from a
verified copy of the same arm64 APK. In Bash with GNU grep, from the full
checkout of the release commit, set `apk` to the absolute APK path and run:

```bash
set -eo pipefail
n=$(git rev-list --first-parent --count HEAD)
version=$(dart tool/fdroid/version.dart "$n")
dsn=$(unzip -p "$apk" lib/arm64-v8a/libapp.so |
  LC_ALL=C grep -aoE 'https://[0-9a-f]{32}@glitchtip[.]petalcat[.]dev/[0-9]+' | sort -u)
[[ -n "$dsn" && "$dsn" != *$'\n'* ]]
cd ui
flutter pub get --enforce-lockfile
LOOM_REPORT_DSN="$dsn" dart tool/build_apk.dart android-arm64 --split-per-abi --build-name "$version" --build-number "$n"
```

This extraction expects one public address. For a release built without
reporting, leave `LOOM_REPORT_DSN` unset instead.

## Operator installation (once, after review)

1. Run local checks from the repo root:

   ```sh
   flutter pub get
   dart test tool/fdroid
   flutter analyze
   git diff --check
   ```

2. Wait for the first successful push build with the new artifact. On the deploy host, use the **existing public repo owner's account and HOME**, not root or a CI-provided script. Confirm `gh` has read access to private Actions artifacts and the *public* repo is locally served from `/srv/fdroid/repo`. The importer assumes a working signed `fdroid update` there, existing Loom metadata, a readable v2 index, and `repo/` on the same filesystem as its parent. Do not run `fdroid init`, or change the keystore. Coordinate any other writer to this public index with the importer's exclusive `flock` on `/srv/fdroid/.loom-ui-import.lock`.

   ```sh
   cd /srv/fdroid
   gh auth status --hostname github.com
   test -x .venv/bin/fdroid && test -x /srv/jdk21/bin/java
   tools=/srv/android-sdk/build-tools/35.0.0
   test -r "$tools/lib/apksigner.jar" && test -x "$tools/aapt"
   jq -e '.packages["dev.petalnet.loom_ui_shell"].versions | map(.manifest.versionCode) | max >= 2032' repo/index-v2.json
   ```

   Review `metadata/dev.petalnet.loom_ui_shell.yml`: keep its signing-key pin and description. If `CurrentVersionCode`/`CurrentVersion` explicitly pin the bootstrap release, resolve that pin before enabling unattended updates; this importer does not rewrite metadata.

3. Compile `tool/fdroid/import_loom.dart` from the reviewed revision, on Linux with the deploy host's CPU architecture:

   ```sh
   dart compile exe tool/fdroid/import_loom.dart -o import_loom
   ```

   Copy **only** that file to a stable location outside the served directory. The deploy host needs no Dart SDK, but it does need `flock`, `sha256sum` and GNU `ln`. As the same account (set `reviewed` to the transferred file's absolute path):

   ```sh
   install -Dm755 "$reviewed" /srv/fdroid/bin/import_loom
   # Identify the FIRST main push containing the new workflow (including failed
   # attempts). Use its workflow run number, NOT its run ID or APK build number.
   gh run list -R PetalNet/loom -w android.yml -b main -e push --json number,headSha,url   # --first-run stays android.yml's
   /srv/fdroid/bin/import_loom import-pending --first-run "$FIRST_RUN" --check
   ```

   Set `FIRST_RUN` to the number you identified; keep that same number for every invocation. This explicitly excludes earlier spike-only successes that had no UI artifact. `--check` downloads and verifies outstanding releases without placing APKs, running `fdroid update` or advancing state. It takes the lock and removes temporary files on exit. Check the reported run SHAs, packages, codes and hashes before enabling writes.

4. Run once **without `--check`** to publish. It verifies the APK signature and sole certificate (`0b8713556240e67f618d1b3fb260ea21e7061c82c95a1f874891e4c591def87c`), package ID, manifest version name/code and sole ABI before linking the file without overwriting. It then runs the existing `.venv/bin/fdroid update` and checks the indexed code and hash before recording success. Repeating a completed run skips the download and update. If indexing fails, inspect stderr and rerun after fixing the cause; don't delete a previously published APK or edit the state to force success.

5. Check **client-visible** delivery. Refresh the public F-Droid repo on a phone with `0.1.32` installed and confirm it offers and installs an update **without uninstalling**. Confirm the app launches and retains its session. Compare the entry in the served index to the logged hash and version; check that metadata hasn't pinned the suggested version to `2032`:

   ```sh
   curl -fsS https://fdroid.petalcat.dev/repo/index-v2.json |
     jq '.packages["dev.petalnet.loom_ui_shell"].versions[] | {version: .manifest.versionName, code: .manifest.versionCode, sha256: .file.sha256}'
   adb shell dumpsys package dev.petalnet.loom_ui_shell | grep -E 'version(Code|Name)='
   ```

6. For recurring delivery, add this entry to the **same account's** crontab (ensure cron's `PATH` includes `gh`, its HOME resolves the existing `gh` credentials, and cron mail or logs are monitored):

   ```cron
   # Replace NUMBER with the numeric FIRST_RUN from installation.
   */15 * * * * /srv/fdroid/bin/import_loom import-pending --first-run NUMBER
   ```

   The importer defaults to `/srv/fdroid`, `/srv/android-sdk/build-tools/35.0.0` and `/srv/jdk21`. If the store, build tools or JDK 21 live elsewhere on your host, set `LOOM_FDROID_STORE`, `LOOM_FDROID_TOOLS` and `LOOM_FDROID_JDK` on the cron line (and in the shell for the installation checks above).

   Do not auto-update the installed importer from the artifact. Keep `.loom-ui-import.json` with store backups. An expired/missing artifact from a release-enabled successful push stops import: rerun **that original push run** to recreate the artifact before GitHub prunes the run. A different push does not repair the gap. Monitor failures and keep the polling interval well inside the artifact retention window. To pause delivery, remove the cron entry; no store or client key changes are needed.
