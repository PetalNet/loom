# Local OpenBubbles worker

Loom includes source bindings and a private worker process. The APK does not
ship the OpenBubbles binary. On Android arm64, use Settings → Networks →
iMessage to import the original arm64 library from your own compatible
OpenBubbles 1.15.0 installation (version code 20002229). The picker accepts
the raw library, optionally named OpenBubbles-1.15.0-arm64.loomengine. An
APK, chat export or Mac registration key is a different file.

EngineFile.kt checks 36,744,984 bytes and SHA-256
`d8e7fc7f7a56d93634b7fe827ae7f2a8be3a39dd29d4a200a81cb7d959c110da`
during import and again in the worker before loading. An invalid import
cannot replace an existing file. Only the private read-only copy is loaded.
Import does not contact Apple. Start setup separately to register the Mac,
sign in and verify the account.

The worker runs in its own process under the app UID. Its bindings and
Android Keystore namespace are separate from the Matrix client. The worker operates locally. There is no relay to Matrix. Registration and
live messaging need device testing. The bridge never automatically resends
an uncertain operation. Submission is separate from delivery and read receipts.

## Operations and limits

The worker reports a versioned capabilities object on each response. Commands
are connection-specific. Only verified direct chats expose replies, the six
classic reactions, editing and unsending. Changes target a single text part
in the live worker window. Restored historical rows are read-only. Typing
and read commands require a fresh timestamp and explicit sharing consent.
Inbound typing expires in memory. No read event follows from polling.

The Android host stores observed messages under a random login scope using
a Keystore-backed encrypted snapshot. Reconnect restores the same scope.
An explicit new login starts a new scope. A previous scope cannot be found
by guessing a phone number. Clear live history before switching if you want
the old snapshot deleted. A snapshot is bounded by 8 MiB and 20,000 rows.
An error is visible if storage fails. This is not a durable delivery queue.
Events outside a worker response can be missed.

The worker exposes FaceTime session and link operations and call signaling
separately from media. Commands require the current scope and mutations
require confirmation and a unique request UUID. There is no in-app call UI,
camera, audio or ringing implementation. Game invitations retain bounded
inert session data. No extension code is invoked.

Group changes, prepared photo and voice messages, and read-only cloud
pagination have independent typed helpers and synthetic tests. They are
not advertised as live commands. Each requires a trusted caller to supply
its verified group, uploaded media or account-specific history journal.
The history reader requires existing trust and cannot change that trust.

Run `flutter pub get` then `flutter test` from this directory to check the
adapter independently of the main UI suite. Use the included path packages
without dependency overrides. Tests must not contact Apple.

## Source provenance

The generated Dart and UniFFI bindings in loom_openbubbles_engine/lib/src/upstream
and ui/android/app/src/main/kotlin/uniffi are from
[OpenBubbles](https://github.com/OpenBubbles/openbubbles-app/tree/eed1b6332efbb17adbf5ebfa2263ad770169f75e),
with the Dart runtime imports renamed. See loom_openbubbles_engine/LICENSE.
The namespaced flutter_rust_bridge 2.3.0 runtime retains its MIT license in
loom_openbubbles_frb/LICENSE. The integration uses Loom's existing Android
worker and account adapter. Only the verified file path is passed to FRB
and UniFFI, preserving their ABI checks. Updating the binary pin requires
reviewing and testing both bindings together.
