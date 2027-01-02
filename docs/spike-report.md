# Architecture spike report

This repository began as a spike to answer one question: is a Rust core on
matrix-rust-sdk, exposed to Flutter through flutter_rust_bridge v2, a viable
base for Loom? This document records what the spike tested, what it found and
the recommendations that followed. It is a historical record, dated December
2026; the current code may have moved on.

## Recommendation

Build fresh Flutter screens over `loom-core` and keep Matrix state, the crypto
store and send operations in Rust. The CLI already exercised login, sync,
recovery and encrypted send in one implementation.

Reusing an existing Flutter Matrix client's screen layer would pull in a
second SDK model: in the Phase 0 audit, 152 of 291 FluffyChat Dart files
imported `package:matrix`. Translations, theme pieces and UI-only widgets can
be ported selectively.

- Keep the FRB session handle thin. Replace full-list snapshots with an
  initial reset and incremental updates, and unsubscribe from SDK timelines
  when their Flutter routes close.
- Before shipping, protect tokens and store keys with Android Keystore,
  initialize the Android platform TLS verifier, test pagination and restore
  across process death, and verify decryption of a controlled bridged chat.
  Native Matrix sends do not establish bridged-history decryption.
- Use the Apache-2.0 Rust SDK directly. Element X Android (AGPL-3.0) is a
  reference for call patterns, not a source of code to copy.

## Core responsibilities

| Responsibility | Verified in the spike | Phase 1 API |
|---|---|---|
| Sliding sync and room lists | `matrix-sdk-ui` `SyncService` and its `RoomListService` | Forward the service's list changes; keep the forced MSC4186 endpoint. |
| Timelines and sends | SDK `Timeline` subscriptions, back-pagination, `send`, queue-backed local echo and send state | `timelineAction(roomId, itemId, action)` delegates edits, replies, reaction toggles, public/private read receipts and failed-message retry to the SDK. It takes the opaque `TimelineEntry.id`, not the Matrix event ID. Entries expose the remote event ID, reply target, edited flag, reaction counts and read receipts. |
| Encryption, verification and recovery | Crypto store, encryption sync, `recovery().recover`, backup/cross-signing and device trust status | `requestDeviceVerification` starts SAS with another of the user's devices. The returned flow ID drives `verificationState` and `verificationAction`; confirmation happens only after the user compares the codes on both devices. |
| Push contents | Not covered by the spike | After sync starts, `resolveNotification(roomId, eventId)` reuses one `matrix-sdk-ui` `NotificationClient` coordinated with the session's encryption sync. It returns a message preview, or filtered, redacted or not found. |

A local Matrix fixture verified the Phase 1 core's outbound edit, reply,
reaction and read-receipt requests against distinct event IDs. Notification
lookup returned room, sender and body for a plaintext message, and `Redacted`
for a redacted event. These checks did not use real devices or a push
distributor.

## Android push and background delivery

Loom uses a UnifiedPush distributor to obtain a device endpoint, then
registers a Matrix HTTP pusher with that endpoint as its push key and a
UnifiedPush Matrix gateway as its gateway URL. Gateway discovery was
confirmed; end-to-end delivery requires a physical-device test.

**Settings → Notifications → Background alerts** controls Android delivery.
**Automatic** keeps a direct Matrix connection until a recent alert confirms
push works for this device and login. **Always connected** keeps that connection
alongside push. **Push only** turns off direct Matrix sync and needs a working
push distributor. Both paths share the sync client and deduplicate alerts.

**Allow direct connections** applies to both Matrix and local iMessage.
Turning it off pauses both services while preserving the saved account choices.
Push alerts can still arrive.

A physical-device test should check that a single alert arrives with Loom in
the background and both paths enabled; repeat with the distributor
unavailable, after network loss, after an app update and after a reboot.
Muted chats should stay silent, private previews should stay redacted, and
signing out should stop the Matrix service.

## Results (CLI, `core/examples/cli.rs`)

| Check | Result |
|---|---|
| Beeper login (emailed code → JWT → `org.matrix.login.jwt`) | Works; creates a new device. |
| Simplified sliding sync (MSC4186) on Beeper | Works, but `/versions` does **not** advertise it. It must be forced with `VersionBuilder::Unstable` rather than discovered. The older MSC3575 proxy path returns 404. |
| SyncService and RoomListService | First room list in about 1.6 s on a cold store; effectively instant on restore. |
| E2EE | Recovery key restores backup and cross-signing and verifies the device. Beeper displays keys in dash-separated groups; the core normalizes them. |
| Encrypted send | Local echo → sent → remote echo in an encrypted test room. |
| Decrypting bridged rooms | **Not verified** during the spike; the test account had no bridged chats joined. |

## Results (Android)

On an x86-64 emulator, the release app signed in as a fresh device, enabled
recovery and restored its session after restart. It listed rooms, decrypted a
message sent from the CLI device and sent an encrypted message that a
separate client read back. Logging out both test devices invalidated their
tokens.

Android testing exposed a startup race: `SyncService::state()` only notifies
subscribers of subsequent changes. Subscribe **before** `start()` and publish
the service handle before forwarding states, or the UI can stay on
"starting" while the SDK is already syncing.

Clean CI builds produced per-ABI release APKs of about 73 MB (arm64) and
82 MB (x86-64), each containing only its own ABI. Local builds that reuse a
build directory can bundle stale libraries from another ABI, so use CI
artifacts for size estimates. The spike exercised x86-64 at runtime; arm64
was compiled but not run on a phone.

## Implementation notes

- With FRB, keep opaque types thin (`Arc<LoomClient>`) and their methods
  `&self`. An auto-opaque type is an `RwLock`, and holding it across `.await`
  serializes calls.
- All matrix-sdk work runs on the core's own Tokio runtime
  (`loom_core::runtime()`).
- reqwest 0.13 defaults to rustls-platform-verifier, which needs a JNI
  initialization on Android. The spike avoided that by trusting the bundled
  `webpki-root-certs`; Phase 1 should perform the JNI initialization, as
  Element X does.
- The spike stored the session token in plaintext in the app's private
  directory. Production builds should use Android Keystore.
