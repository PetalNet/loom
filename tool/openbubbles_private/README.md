# Local OpenBubbles worker

Loom includes source bindings and a private worker process. The APK does not
ship the OpenBubbles binary. On Android arm64, use Settings → Chat accounts →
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

Messages waiting to go to the worker are also saved in the encrypted draft
store. If the app is closed on them, those the worker never had go back into
the chat's draft once iMessage is connected again, and one it had without
answering is shown as unconfirmed. The chat is listed even if the worker has no
message there yet. Neither is sent again by itself.

While the phone can't open its drafts, nothing is saved over them: what is
typed meanwhile waits in memory and joins the draft once it can be read. Only a
draft that is damaged for good, or whose key is gone, gives way to a new one.
The first such draft of a chat is kept apart. Loom does not read it again, and
signing out erases it with the other drafts.

## Signing out

iMessage belongs to the main Loom account on the phone. Signing out of Loom
(**Settings → Account & devices → Sign out**) signs iMessage out too, after
one confirmation: the worker ends, then the Apple sign-in, registration, Mac
identity, live and recovered history, media, the imported backup and the
engine's keys in the Android Keystore are erased from this phone, along with
iMessage drafts and their key. The imported engine file is not account data and
stays, so the next account does not have to import it again. Sign-out is
local: it does not contact Apple, whose servers drop the registration when
it lapses. **Sign out of iMessage** on the iMessage page erases the same and
leaves the Matrix account signed in. Transcripts of voice notes go too, those of
Matrix chats included, as they are saved without saying whose they are. The
confirmation says so when there are any, and they stay if the erase fails. **Stop connection** remains the way to pause iMessage without
signing out.

## Android delivery

A registered local account receives in the background by default. Manage
it in **Settings → Chat accounts → iMessage**. The device-wide switch under
**Background delivery** can pause all persistent connections without changing
the iMessage preference. iMessage and Matrix share one Android foreground
service and its ongoing “Loom is syncing” notification. Either works without
the other, and the service stops when neither needs it. Android lets only the
user hide the notification: tap it and turn the **Background sync** channel
off. Syncing continues. A separate notification appears when iMessage can’t
save messages.

Reboot, an app update and process recovery can restore a registration after
unlock. Android restrictions or a login challenge can interrupt recovery.
Stopping the connection pauses recovery until you reconnect. An explicit
delivery opt-out stays off across reconnects. Background recovery never
submits queued text or repeats a send.

A verified incoming direct message can alert from the private worker without
waiting for the UI poll. History, outgoing echoes, duplicates and the visible
chat are suppressed. A sender who is a contact in Loom shows with their name
and photo there: the app saves those for the worker, which has no address book,
each time they change. Alerts follow the iMessage preview setting, which shows
the sender and message by default. A lock screen that hides sensitive content
shows only Loom and “New message”.
When the UI is idle the connection periodically saves the worker window to
the encrypted store. Alerts and storage are independent. Verify both on hardware.

## Operations and limits

The worker reports a versioned capabilities object on each response. Commands
are connection-specific. Only verified direct chats expose replies, the six
classic reactions, editing and unsending. Changes target a single text part
in the live worker window. Restored historical rows are read-only. Typing
and read commands require a fresh timestamp and explicit sharing consent.
Inbound typing expires in memory. No read event follows from polling.

The Android host stores observed messages under a random login scope using
a Keystore-backed encrypted snapshot. Reconnect restores the same scope.
Re-register iMessage asks the live IDS client to renew with the same Mac
and login. During a retry the delivery service polls this client without
spending its restart attempts. If registration fails, the inbox bridge
warning opens iMessage settings. Reconnect releases the failed worker and
restores saved credentials without replaying outgoing requests.

An explicit new login starts a new scope. Continue chat on a previous
login’s direct chat opens a review of the sender and recipient under the
current login. The old room stays read-only and no draft is copied. A previous scope cannot be found
by guessing a phone number. Clear live history before switching if you want
the old snapshot deleted. A snapshot is bounded by 8 MiB and 20,000 rows.
An error is visible if storage fails. This is not a durable delivery queue.
Events outside a worker response can be missed.

The worker exposes FaceTime session and link operations and call signaling
separately from media. Commands require the current scope and mutations
require confirmation and a unique request UUID. There is no in-app call UI,
camera, audio or ringing implementation. Game invitations retain bounded
inert session data. No extension code is invoked.

Group changes and prepared photo and voice messages have independent
helpers and synthetic tests. They still require a trusted caller to supply
the verified group or uploaded media.

## Messages in iCloud

The worker accepts cloud commands only for the current connected login.
`cloud.preview` reads local counts. All other cloud operations require
explicit confirmation. `cloud.trust` checks existing Apple trust.
`cloud.next` verifies trust before fetching one page and staging its records
with their checkpoint in encrypted storage. Call again to resume. There is
no Apple trust enrollment, passcode prompt, cloud write or attachment download.

Once all three sections are complete, `cloud.apply` returns a bounded batch
of read-only direct messages for the Android host to merge. The host supplies
a registered address when more than one is available. Advance to
`nextOffset` only after successful local persistence. Group chats, reactions,
unresolved senders and rejected records do not become live events. The
`unresolved` count covers unsupported message records in the current batch.
`cloud.discard` removes local staging only. Reconnect preserves staging.
Replacing the login clears its old staging before invalidating the scope.
To keep room for live traffic, importing stops if a batch would take the
local snapshot above 19,000 rows or 7 MiB. Earlier batches remain available.
The native Apple path still needs testing with a trusted device.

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

## Recovery compared with OpenBubbles 1.15.0

In the [pinned receiver](https://github.com/OpenBubbles/openbubbles-app/blob/eed1b6332efbb17adbf5ebfa2263ad770169f75e/rust/src/api/api.rs#L1738)
a lagged broadcast queue can throw while advancing to the oldest event
still available. [OpenBubbles keeps polling](https://github.com/OpenBubbles/openbubbles-app/blob/eed1b6332efbb17adbf5ebfa2263ad770169f75e/lib/services/rustpush/rustpush_service.dart#L4507).
Loom continues on that specific error up to three consecutive times. Events
already evicted from the native queue cannot be recovered by polling.

If an idle worker reports a terminal runtime failure, Android keeps the
delivery service, closes that worker and waits for confirmed process death
before restoring the saved login with the remaining recovery budget.
No send is replayed. A sign-in challenge or terminal registration failure
still needs the user. A registered client does not prove the Apple push
socket is healthy. The imported engine exposes no socket health query.
