# Working on Loom

Open a pull request against `main`. CI runs the analyzer, tests, Rust checks and
the web and Android builds. Please run `flutter analyze` and the tests below
before you submit.

## Repository layout

| Path | Contents |
|---|---|
| [`core/`](core/) | `loom-core`, a UI-agnostic Rust facade over `matrix-sdk` and `matrix-sdk-ui`: sync, room lists, timelines, encryption and login. `core/examples/cli.rs` drives it headlessly. |
| [`app/`](app/) | The Flutter package that binds the core through [flutter_rust_bridge](https://github.com/fzyzcjy/flutter_rust_bridge) v2. The bridge API lives in `app/rust/src/api/`; generated Dart bindings are in `app/lib/src/rust/`. |
| [`ui/`](ui/) | The Loom app for Android and the web. See [`ui/README.md`](ui/README.md) for its architecture, state management and design notes. |
| [`tool/`](tool/) | Build and release tooling, including the F-Droid importer. |
| [`docs/`](docs/) | Design and engineering notes, including the original [architecture spike report](docs/spike-report.md). |

## Building from source

### Requirements

- Flutter 3.50.1 (Dart 3.14.0)
- Rust via [rustup](https://rustup.rs/); `app/rust/rust-toolchain.toml` pins
  the toolchain (1.100.1) and cross-compilation targets
- For Android: Android NDK 28.2.13676358 and JDK 21
- For the web: [wasm-pack](https://wasm-bindgen.github.io/wasm-pack/) 0.13.1
- `flutter_rust_bridge_codegen` 2.13.0, only if you change the bridge API:

  ```bash
  cargo install --locked flutter_rust_bridge_codegen --version 2.13.0
  ```

### Setup and checks

The repository is a single pub workspace, so one `flutter pub get` covers
`app/`, `ui/` and `ui/packages/loom_conversations`.

```bash
flutter pub get
```

```bash
flutter analyze
```

```bash
cd ui && flutter test
```

```bash
cd core && cargo fmt --check && cargo clippy --locked --all-targets && cargo test --locked
```

### Run the app

Rust is compiled automatically by Flutter's native-assets build hook
(`app/hook/build.dart`) whenever you build `ui/`; no separate Rust step is
needed.

```bash
cd ui && flutter run
```

### Release builds

Android (use `android-x64` for an emulator; set `LOOM_JDK21` if JDK 21 is not
your default):

```bash
cd ui && dart tool/build_apk.dart android-arm64
```

Web (always use the script; it builds the wasm core and the Flutter site as a
matched pair):

```bash
cd ui && dart tool/build_web.dart
```

Both scripts produce the same files from any checkout of a commit, given the
tool versions above. `.github/workflows/reproducible.yml` checks this by
building everything twice. Two things still depend on the machine: the `.zst`
files on its zstd version, and an APK's signature on its key.

Locally built APKs use the debug signing key and are for sideloading only.
On machines with several NDKs installed, set `ANDROID_NDK_HOME` to the pinned
version.

### Changing the bridge API

After editing `app/rust/src/api/`, regenerate the Dart bindings:

```bash
cd app && flutter_rust_bridge_codegen generate
```

After changing Riverpod provider signatures in `ui/`, regenerate and commit
the generated code:

```bash
cd ui && dart run build_runner build
```

### Debugging the web build

The browser console shows Rust warnings and errors by default. Add `?debug=1`
to the URL for Loom diagnostics, or `?debugRust=1` for matrix-sdk INFO logs
(including every sync request). Remove the parameter and reload to return to
the default.

## Architecture

Matrix state, the crypto store and all send operations live in Rust; the
Flutter layer is a thin client over the core. Highlights:

- All matrix-sdk work runs on the core's own Tokio runtime on native
  platforms, and on the page's event loop on the web.
- On the web, the same core compiles to `wasm32-unknown-unknown`, using
  IndexedDB for storage and the browser's fetch and TLS. There is no separate
  Dart Matrix client.
- Beeper's simplified sliding sync endpoint is not advertised in `/versions`,
  so the core forces MSC4186 rather than relying on discovery.
- Android push uses a UnifiedPush distributor and a Matrix HTTP pusher; no
  dedicated push server is required.

[`ui/README.md`](ui/README.md) covers the app's internals, and
[`docs/spike-report.md`](docs/spike-report.md) records the original
evaluation of this stack.

