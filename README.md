# Loom

A Matrix and [Beeper](https://www.beeper.com/) client for Android and the web.
Matrix rooms and bridged chats (Signal, WhatsApp, Discord, etc.) all show up in
one inbox.

[Web demo](https://petalnet.github.io/loom/)

**Loom is a work in progress.** Expect bugs, and storage formats that change
without warning. The web version is unstable. Desktop and iOS are planned.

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
- Replies, edits, reactions, drafts, voice messages
- [Matrix agent integration](docs/agent-protocol.md) for run status and decisions
- Sign-in codes shown as digits you tap to copy, with old ones tucked into
  their own view instead of deleted
- Cached inbox that opens before sync finishes
- Android notifications without Google services, using
  [UnifiedPush](https://unifiedpush.org/) and a background connection
- iMessage on arm64 Android (experimental). Needs a Mac and a copy of
  OpenBubbles, see [the setup notes](tool/openbubbles_private/README.md).
  Unofficial and not supported by Apple, which could block your account or Mac
  from iMessage

Not implemented yet:

- Accepting invites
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

Most of the code was written by AI agents: mainly Amp, some Claude and Codex.
Commits usually credit the agent. Keep that in mind before trusting Loom with
your messages.

## Credits

The conversation UI is ported from
[OpenBubbles](https://github.com/OpenBubbles/openbubbles-app) (Apache-2.0,
[license and notice](ui/third_party/openbubbles/)), which descends from
BlueBubbles. Loom also uses matrix-rust-sdk (Apache-2.0),
[flutter_rust_bridge](https://github.com/fzyzcjy/flutter_rust_bridge) (MIT) and
[Schibsted Grotesk](https://github.com/schibsted/schibsted-grotesk) (OFL).

## License

[UPL-1.0](LICENSE)
