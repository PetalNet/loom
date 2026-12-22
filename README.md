# Loom

Loom is a unified chat client: one inbox for your conversations across
networks. It is built on a Rust core over
[matrix-rust-sdk](https://github.com/matrix-org/matrix-rust-sdk), with a
Flutter interface for Android and the web.

> **Status: early development.** Loom is usable day to day by its developers,
> but features, storage formats and APIs still change without notice. Expect
> rough edges, and please report what you find.
>
> **Built with AI.** Most of Loom's code was written by AI coding agents,
> including Amp, Claude and Codex, working under its maintainers' direction.
> Many commits credit the agent as a co-author.

**Use Loom:** [Try the web demo](https://petalnet.github.io/loom-core/) ·
[Add the F-Droid repository](https://fdroid.link/#https://fdroid.petalcat.dev/repo?fingerprint=F87F8ABA330DB2A495A524B217A5CDDB1EF7F37B7CE2032C599CD731D0D23872) ·
[F-Droid QR code](https://fdroid.petalcat.dev/repo/index.png)

**Develop:** [Source](https://github.com/PetalNet/loom-core) ·
[Issues](https://github.com/PetalNet/loom-core/issues) ·
[Builds](https://github.com/PetalNet/loom-core/actions/workflows/ci.yml?query=branch%3Amain)

## Features

- **Matrix and bridged networks.** Sign in with a password on any Matrix
  homeserver, or with your [Beeper](https://www.beeper.com/) account's
  emailed code, and see bridged chats alongside native Matrix rooms.
- **End-to-end encryption.** Encrypted rooms, key backup, recovery keys and
  device verification are handled by matrix-rust-sdk, not reimplemented.
- **Fast, cached inbox.** Simplified sliding sync (MSC4186) keeps the room
  list live; the inbox and recent messages are cached so they appear before
  sync finishes.
- **Everyday messaging.** Replies, edits, reactions, read receipts, local
  drafts, and retry for failed sends.
- **Android background delivery.** Direct sync and
  [UnifiedPush](https://unifiedpush.org/) notifications, with per-chat
  notification settings and a single switch to pause background connections.
- **Privacy controls.** Choose per account whether to share typing activity
  and read receipts, pause sharing temporarily, and hide message text from
  notification previews.
- **Offline preview.** *Explore offline preview* on the sign-in screen opens
  the app with fictional contacts, so you can try it without an account.

## Install

### Try it in your browser

The [web demo](https://petalnet.github.io/loom-core/) runs the latest `main`
build entirely in your browser. Choose **Explore offline preview** to look
around with fictional contacts, or sign in with your Beeper email or a
password on any Matrix homeserver. Your client talks to your homeserver
directly; nothing passes through a Loom server. Link previews are not
available in the demo.

### Android

Loom for Android (arm64) is distributed through its own F-Droid repository.
Add the [Loom F-Droid repository](https://fdroid.link/#https://fdroid.petalcat.dev/repo?fingerprint=F87F8ABA330DB2A495A524B217A5CDDB1EF7F37B7CE2032C599CD731D0D23872)
in F-Droid or a compatible client (or scan the
[QR code](https://fdroid.petalcat.dev/repo/index.png)), then install **Loom**.
Every passing build of `main` is published there as an update.

When adding the repository manually, check that its signing fingerprint is:

```
F87F8ABA330DB2A495A524B217A5CDDB1EF7F37B7CE2032C599CD731D0D23872
```

## Repository layout

| Path | Contents |
|---|---|
| [`core/`](core/) | `loom-core`, a UI-agnostic Rust facade over `matrix-sdk` and `matrix-sdk-ui`: sync, room lists, timelines, encryption and login. `core/examples/cli.rs` drives it headlessly. |
| [`app/`](app/) | The Flutter package that binds the core through [flutter_rust_bridge](https://github.com/fzyzcjxjh/flutter_rust_bridge) v2. The bridge API lives in `app/rust/src/api/`; generated Dart bindings are in `app/lib/src/rust/`. |
| [`ui/`](ui/) | The Loom app for Android and the web. See [`ui/README.md`](ui/README.md) for its architecture, state management and design notes. |
| [`tool/`](tool/) | Build and release tooling, including the F-Droid importer. |
| [`docs/`](docs/) | Design and engineering notes, including the original [architecture spike report](docs/spike-report.md). |

## Building from source

### Requirements

- Flutter 3.50.1 (Dart 3.14.0)
- Rust via [rustup](https://rustup.rs/); `app/rust/rust-toolchain.toml` pins
  the toolchain (1.100.1) and cross-compilation targets
- For Android: Android NDK 28.2.13676358 and JDK 21
- For the web: [wasm-pack](https://rustwasm.github.io/wasm-pack/) 0.13.1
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
cd ui && bash tool/build_apk.sh android-arm64
```

Web (always use the script; it builds the wasm core and the Flutter site as a
matched pair):

```bash
cd ui && bash tool/build_web.sh
```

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

## Contributing

Bug reports and feature requests are welcome in
[Issues](https://github.com/PetalNet/loom-core/issues). For code changes,
open a pull request against `main`; CI runs the analyzer, tests, Rust checks
and the web and Android builds. Please run `flutter analyze` and the tests
above before submitting.

## Acknowledgements and licenses

- Conversation UI components are ported from
  [OpenBubbles](https://github.com/OpenBubbles/openbubbles-app) (Apache-2.0),
  itself descended from BlueBubbles. The upstream license and attribution
  notice are in [`ui/third_party/openbubbles/`](ui/third_party/openbubbles/)
  and ship in the app.
- Built on [matrix-rust-sdk](https://github.com/matrix-org/matrix-rust-sdk)
  (Apache-2.0) and
  [flutter_rust_bridge](https://github.com/fzyzcjxjh/flutter_rust_bridge) (MIT).
- Interface text uses [Schibsted Grotesk](https://github.com/schibsted/schibsted-grotesk)
  (OFL); fonts are bundled, with no runtime downloads.

Loom is licensed under the [Universal Permissive License 1.0](LICENSE)
(UPL-1.0). Bundled third-party code keeps its own license, as noted above.
