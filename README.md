# Loom

Loom is a chat app for Android and the web that puts all your conversations in
one inbox. It's a [Matrix](https://matrix.org/) client, so it shows your Matrix
rooms plus whatever you've bridged into them: Signal, WhatsApp, Discord,
Messenger and so on. It also works with a [Beeper](https://www.beeper.com/)
account.

**[Try it in your browser](https://petalnet.github.io/loom-core/)**. Pick
*Explore offline preview* on the sign-in screen to poke around with made-up
contacts, no account needed.

Loom is very much "move fast and break things" right now. Those of us building it
use it ourselves, and we ship updates several times a week, sometimes several
times a day. Storage formats still change without notice. If something looks
wrong, please [tell us](https://github.com/PetalNet/loom-core/issues).

**The web version is unstable for now**, so use Android if you can. Loom is built
with Flutter, and desktop and iOS are planned.

## What it does

- **Merges people, not just apps.** Link someone's Signal, Discord and Matrix
  chats to one contact, and you get one conversation with a switch for where
  your reply goes. If you'd rather keep them apart, there's a Split setting.
- **Ghost Mode.** Read without sending read receipts or typing indicators,
  either everywhere or for one chat. Turning it off doesn't send the old
  receipts.
- **Opens fast.** Your inbox and recent messages are cached, so they're on
  screen before sync finishes.
- **Notifications without Google.** Android alerts arrive over a direct
  connection and [UnifiedPush](https://unifiedpush.org/).
- **End-to-end encryption** for Matrix rooms, with key backup and device
  verification. That part is
  [matrix-rust-sdk](https://github.com/matrix-org/matrix-rust-sdk)'s work, not
  ours.
- **iMessage, if you're feeling brave.** Loom can run iMessage on an arm64
  Android phone using the engine from your own copy of OpenBubbles and a
  registration key from your Mac. It's experimental and fiddly to set up;
  [the details are here](tool/openbubbles_private/README.md).

Replies, edits, reactions, drafts and voice notes all work too.

## What it doesn't do yet

You can't accept invites, use Matrix spaces, make calls, block people, or sign
in with SSO. Search covers your inbox, not your whole message history. For now
you'll want another Matrix client around for those.

## Install

**Android (arm64):** add
[our F-Droid repository](https://fdroid.link/#https://fdroid.petalcat.dev/repo?fingerprint=F87F8ABA330DB2A495A524B217A5CDDB1EF7F37B7CE2032C599CD731D0D23872)
to F-Droid ([QR code](https://fdroid.petalcat.dev/repo/index.png)), then install
Loom from there. Every build of `main` that passes CI goes straight to it, so
expect a lot of updates.

If you add the repository by hand, check that the fingerprint matches:

```
F87F8ABA330DB2A495A524B217A5CDDB1EF7F37B7CE2032C599CD731D0D23872
```

**Web (unstable):** the [demo](https://petalnet.github.io/loom-core/) is the real
app, built from the latest `main`, so expect more bugs than on Android. Sign in
with your Beeper email, or a password on any Matrix homeserver. Your browser
talks to your homeserver directly, with no Loom server in between. Link previews
don't work there.

## Written with AI

AI agents (mostly Amp, plus Claude and Codex) wrote most of Loom's code. We
decide what gets built and how it should work, and we find a lot of the bugs by
using it ourselves. Most commits name the agent that worked on them, so you can
check the history.

You'd be trusting this app with your private messages, so we'd rather you knew
that before you signed in.

## Building it

You'll need Flutter 3.50.1, Rust (through [rustup](https://rustup.rs/)), and for
Android, JDK 21 and NDK 28.2.13676358.

```bash
flutter pub get
cd ui
flutter run
```

Flutter builds the Rust side for you. The first build takes a while.

The Matrix code is in [`core/`](core/) (Rust), the app is in [`ui/`](ui/)
(Flutter), and [`app/`](app/) joins the two.
[CONTRIBUTING.md](CONTRIBUTING.md) covers tests, release builds and how it all
fits together.

Bug reports, ideas and pull requests are all welcome.

## Thanks

The chat bubbles and much of the conversation screen come from
[OpenBubbles](https://github.com/OpenBubbles/openbubbles-app), which grew out of
BlueBubbles. Their
[license and notice](ui/third_party/openbubbles/) (Apache-2.0) ship with the app.
Loom also wouldn't exist without
[matrix-rust-sdk](https://github.com/matrix-org/matrix-rust-sdk) (Apache-2.0) and
[flutter_rust_bridge](https://github.com/fzyzcjy/flutter_rust_bridge) (MIT).
The typeface is
[Schibsted Grotesk](https://github.com/schibsted/schibsted-grotesk) (OFL).

Loom itself is under the [Universal Permissive License 1.0](LICENSE).
