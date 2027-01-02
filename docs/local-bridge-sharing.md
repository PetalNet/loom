# Sharing a phone's local connectors

[Investigation and rollout, #593](https://github.com/PetalNet/loom/issues/593#issuecomment-8301427360)

**Status**. Only the host's command admission rules exist, in
[`local/sharing.rs`](../core/src/local/sharing.rs). They have no registered
receiver, storage writes, user interface or network effects. Nothing here
enables sharing. The rest of this document describes the proposed integration.

## One owner

The phone alone talks to Apple. It keeps the login, registration material,
hardware identity, local store key and connector outbox. A companion holds
a revocable, limited replica. The same interface can serve any
[local connector](local-networks.md) that exposes stable identities,
a login lifetime and declared operations. A companion cannot become the
host when the phone disappears.

Pair two current, verified devices of the same Matrix account explicitly.
Bind each grant to the two device IDs and signing keys, connector, login
generation, a host-issued opaque route and allowed operations. Use fresh
random handles for each new grant and route. Unknown scope is a denial.
Only an authenticated receiver can provide the sender identity. Recheck
trust and the exact keys on both sides before each delivery and again at
handoff. A changed key, logout, changed login or revocation invalidates
the grant and cancels pending handoffs. Revocation cannot recall data that
has already reached a companion.

Never take a room ID, sender, recipient or raw Matrix event from a companion
as routing authority. Resolve the opaque route against the current host
record. A recipient change requires another route. Beeper placeholders
(#146) remain separate. Replicate normalized connector changes, then project
them locally with new local IDs. Preserve source IDs for reply targets,
reactions, edits, deletions and echo deduplication.

## Transport

Use the existing Matrix account as an encrypted device mailbox. A private
room would leave room metadata, history and key sharing on unrelated clients
of that account. Direct peer sync needs both devices awake and reachable
at once, plus a path through NAT or a tailnet. A separate relay doubles
the queueing and operational work. Revisit that cost only after measuring
Matrix delivery. Matrix still sees timing, device identities and sizes.

The vendored SDK's `experimental-send-custom-to-device` feature provides
`encrypt_and_send_raw_to_device`. Enable it only when wiring the adapter.
Pass one pinned device and check per-device failures. Never use a wildcard
or rely on the default key collection policy for authorization. Handle
only decrypted Olm events with authenticated sender metadata. The SDK
also delivers plaintext events with no encryption info. A successful HTTP
response means neither receipt by the app nor execution by the host.

## Durability and offline delivery

* Keep an encrypted journal and contiguous cursor per grant per direction.
  Start at sequence one. Bootstrap from a bounded, approved snapshot and
  resume from its watermark. Request missing ranges. A gap outside retained
  history requires a new snapshot, never reissuing old sends as new commands.
* Authenticate and bound the envelope and validate the body before admission.
  In a serialized transaction, load current host state and call `Host::admit`.
  Persist a terminal expiry or a queued command together with the cursor.
  Ack after commit. A retry carries the same grant, sequence and body. Return
  the original outcome for duplicates. If an outcome aged out, report unknown
  and never enqueue a second time. Preserve the watermark until the grant
  is permanently invalid. A missing cursor on a previously active grant
  requires re-pairing. Never reset it to zero.
* Recheck the deadline and grant when the existing connector outbox takes
  the job. Retain its handoff barrier. A crash after handing a send to
  Apple means uncertain delivery and no automatic retry. Propagate the
  eventual host result and associate any echo with the pending operation.
* Old history stays readable offline. Pending commands have a deadline,
  including ones waiting to reach the host. An expired command still
  consumes its sequence. Keep typing and short-lived availability hints
  outside the journal. Apply read positions monotonically. Only expose
  operations the connector supports and the owner enabled.
* Upload individually encrypted attachments using the SDK. Keep keys and
  descriptors inside the encrypted paired stream. Enforce size limits,
  verify integrity before display and bound cache and download lifetimes.
  Never fetch a companion-supplied arbitrary URL.

## Integration gates

1. Exercise pairing, key rotation, revocation, gap recovery and lost acks
   with a fake connector, two devices and no Apple account. Start read-only.
2. Android's native service persists a snapshot while Flutter can be absent.
   The current `openbubbles/application/rooms.dart` path cannot guarantee
   background ingestion on its own. Prove durable processing across sync
   token advancement, process death, Doze, host restart and network changes.
   Reuse Matrix delivery and connector lifetimes. Measure latency and wakeups
   without assuming that a custom device event triggers push.
3. Verify media, then enable mutations only after atomic queueing, explicit
   status, expiry and crash tests. No extra always-on socket. Gate web on
   verified keys, durable replica storage and local projection support.
   Device setup, management and offline presentation are separate UX work.
