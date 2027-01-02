# Loom

A Matrix and [Beeper](https://www.beeper.com/) client for Android and the web.
Matrix rooms and bridged chats (Signal, WhatsApp, Discord, etc.) all show up in
one inbox.

[Web demo](https://petalnet.github.io/loom/)

**Loom is a work in progress.** Expect bugs, and storage formats that change
without warning. The [web preview](https://petalnet.github.io/loom/) can
[fall behind in an open chat](https://github.com/PetalNet/loom/issues/492).
If the inbox shows a newer message, reopen the page. Desktop and iOS are planned.

## Inside Loom

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/media/inbox-dark.png"><img src="docs/media/inbox-light.png" width="32%" alt="Chats across networks and a sign-in code in the inbox"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="docs/media/combined-chat-dark.png"><img src="docs/media/combined-chat-light.png" width="32%" alt="One conversation with a choice of Google Chat or Discord"></picture>
<picture><source media="(prefers-color-scheme: dark)" srcset="docs/media/encryption-sheet-dark.png"><img src="docs/media/encryption-sheet-light.png" width="32%" alt="Who can read a message through a Google Chat bridge"></picture>

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/media/wide-dark.png"><img src="docs/media/wide-light.png" width="100%" alt="Inbox and conversation side by side in the wide layout"></picture>

These screenshots use fictional contacts and messages from the demo.

## Features

- Link one person's chats from different networks into a single conversation, and
  pick which network to reply on
- Ghost Mode: read messages without sending read receipts or typing indicators,
  per chat or everywhere
- End-to-end encryption, key backup, recovery setup, and device and person
  verification, through
  [matrix-rust-sdk](https://github.com/matrix-org/matrix-rust-sdk)
- A lock on the corner of the avatar in every chat's header that says who can
  read it: verified end-to-end, encrypted to your own devices or bridge,
  readable by a hosted bridge or the network, or not encrypted. Tap it for the
  chain of parties in between and the plain facts about that network
- Room invitations, replies, edits, reactions, drafts and voice messages
- [Matrix agent integration](docs/agent-protocol.md) for run status and decisions.
  The Agents tab stays hidden until you mark a chat or add an agent rule
- Sign-in codes shown as digits you tap to copy, with old ones tucked into
  their own view instead of deleted
- Cached inbox that opens before sync finishes
- Android notifications without Google services, using
  [UnifiedPush](https://unifiedpush.org/) and a background connection
- iMessage on arm64 Android (experimental). Needs a Mac and a copy of
  OpenBubbles 1.15.0 (build 20002229). See [the setup notes](tool/openbubbles_private/README.md).
  Live messaging supports direct chats. Apple does not support this integration
  and could block your account or Mac from iMessage

Not implemented yet:

- Joining, leaving or exploring spaces (the spaces you are in appear on the Channels tab; see [docs/channels.md](docs/channels.md))
- Calls
- Blocking people
- SSO login on Android, on servers without OAuth
- Searching the full history of an encrypted chat. A contact's page searches
  their messages: the server searches chats that are not encrypted, and Loom
  searches what is loaded on the device in the ones that are

## Install

### Android

Add the [F-Droid repo](https://fdroid.link/#https://fdroid.petalcat.dev/repo?fingerprint=F87F8ABA330DB2A495A524B217A5CDDB1EF7F37B7CE2032C599CD731D0D23872)
([QR code](https://fdroid.petalcat.dev/repo/index.png)) and install Loom from it.
arm64 only. It updates with every passing build of `main`.

Repo fingerprint:

```
F87F8ABA330DB2A495A524B217A5CDDB1EF7F37B7CE2032C599CD731D0D23872
```

### Web

The [demo](https://petalnet.github.io/loom/) is the full app. Sign in with a
Beeper email, a password on any Matrix homeserver, or on the homeserver's own
sign-in page where it has one (matrix.org, single sign-on). It connects straight to the
homeserver, with no Loom server in between. Link previews don't work in the demo.

### Error reports

The project's own builds can send error reports to the maintainers. They are
off unless you turn on **Settings › About › Send error reports**. A report
says where in the code Loom broke and which version and platform it was; it
has no messages, names, IDs or keys. Builds you make yourself have no
reporting.

## Building

Needs Flutter 3.50.1 and [rustup](https://rustup.rs/). Android builds also need
JDK 21 and NDK 28.2.13676358.

```bash
flutter pub get
cd ui
flutter run
```

This builds the Rust core too. See [CONTRIBUTING.md](CONTRIBUTING.md) for tests,
release builds and the repo layout.

## AI use

Amp, Claude and Codex wrote most of Loom. Loom uses
[matrix-rust-sdk](https://github.com/matrix-org/matrix-rust-sdk) for Matrix
sync and encryption. [CI](.github/workflows/ci.yml) runs Flutter and Rust
tests. For signed Android builds it publishes rebuild instructions and checks
that copying the release signature onto the original build reproduces the
published bytes. That check uses one build. It does not independently rebuild
each release or establish that the code is secure.

## Credits

The conversation UI is ported from
[OpenBubbles](https://github.com/OpenBubbles/openbubbles-app) (Apache-2.0,
[license and notice](ui/third_party/openbubbles/)), which descends from
BlueBubbles. Loom also uses matrix-rust-sdk (Apache-2.0),
[flutter_rust_bridge](https://github.com/fzyzcjy/flutter_rust_bridge) (MIT) and
[Schibsted Grotesk](https://github.com/schibsted/schibsted-grotesk) (OFL).

## License

[UPL-1.0](LICENSE)
