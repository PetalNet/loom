# MSC draft: Encrypted message drafts in room account data

Written for #465, December 2026. It follows the template of a [Matrix spec
change][template] but has not been submitted and has no number. Loom
implements it under the names in [Unstable prefix](#unstable-prefix). How that
sits beside what Loom wrote before is in [`drafts.md`](drafts.md).

## Introduction

People begin a message on one device and want to finish it on another. Matrix
has no way to carry the unfinished message, so each client keeps drafts on the
device and they are lost when the device is, or when it signs out.

A draft is often more private than what is sent in the end, so in an encrypted
room it must not reach the homeserver in the clear. It should also need
nothing more of the person than what already lets a device read their
messages: verifying it.

This proposal keeps one draft per room in the room's account data, encrypted
with a key every verified device of the account can derive by itself.

### Earlier proposals

All read on 2026-12-26.

[MSC4146][] "Shared Message Drafts" (opened 2024-05-23) kept drafts as events
in a separate room of type `m.drafts`. It was closed without being accepted on
2026-07-18 and is labelled `abandoned`. Its author wrote on closing that
per-room account data, which a reviewer had suggested, was probably more
sensible. This proposal takes that course because:

- A drafts room is a room that every other client shows, that has to be found
  or created without a race, and that keeps every version of every draft in
  its history. Account data is private to the account by definition, already
  belongs to the room, holds only the latest version and arrives with `/sync`.
- What spoke for a room was encryption: MSC4146 gives the lack of it as the
  reason against account data, and a reviewer noted that account data would
  need an encryption scheme first. That is what is specified below.

[MSC4483][] "Encrypted Account Data" (open) gives such a scheme for account
data in general: a secret, the account data key, in secret storage, and
`m.secret_storage.v1.aes-hmac-sha2` with the event type as the info. This
proposal does not build on it as it stands:

- The key is in secret storage, which a device opens with the recovery key. A
  device verified with emoji or a QR code is given the cross-signing keys by
  the other device and may never see the recovery key. MSC4483 does not say
  how such a device would get the account data key. Drafts would not work on a
  device that otherwise reads everything.
- Only the event type goes into the encryption. Room account data has the same
  type in every room, so the homeserver could move an encrypted draft from one
  room to another, where it would be shown and might be sent to other people.
- The envelope names neither its key nor its algorithm, so a client can't tell
  an entry of a replaced key from a damaged one.

Were MSC4483 to gain a room binding, a key ID and a way to share its key when
verifying, drafts should use it, and only the content below would be left of
this proposal.

No event type for drafts was found in [mautrix-go's list][mautrix] either,
which collects types in use beyond the specification.

## Proposal

### The event

A new type of [room account data][account data], `m.draft`, holds the user's
unsent message in that room. Its content is always encrypted, whether or not
the room is:

```json
{
  "type": "m.draft",
  "content": {
    "algorithm": "m.draft.v1.xchacha20-poly1305",
    "key_id": "<self-signing public key>",
    "nonce": "<24 bytes>",
    "ciphertext": "<the encrypted draft and its tag>"
  }
}
```

All four are required strings. A client MUST NOT write a draft to this event
unencrypted, and MUST ignore an entry that holds one.

### The draft

The plaintext is a JSON object:

```json
{
  "body": "Running ten minutes late",
  "m.relates_to": {
    "m.in_reply_to": {
      "event_id": "$original:example.org"
    }
  },
  "replaces": 1766707100000,
  "ts": 1766707200000
}
```

| Field | Type | |
|---|---|---|
| `body` | string | Required. The text as the person typed it, before any conversion for sending. Empty in a cleared draft. |
| `m.relates_to` | object | Optional. Only `m.in_reply_to` has a meaning here: `event_id` is the message being replied to. |
| `ts` | integer | Required. When the draft was written, in milliseconds since the Unix epoch, 0 to 8640000000000000. |
| `replaces` | integer | Optional. The `ts` of the last entry the writer had read when it wrote this one, 0 for none. |

Clients MUST ignore fields they don't know, and MUST treat a draft that lacks a
required field, or has one of the wrong type or range, as no draft.

The same goes for a draft whose `ts` is more than 36500 days, about a century,
ahead of the reading device's clock. As each draft must be later than the ones
before it, one at the end of the range would otherwise leave no room for
another, not even to clear it. The margin is that wide because clocks are wrong:
a device whose clock fell back to 1970 still reads today's drafts, and doesn't
write over them as if there were none.

The reply is only an event ID. A client MUST NOT put the quoted text, its
sender's name or picture, or other copies of the message in the draft: each
device looks the message up as it would for any reply. If it can't be found the
client keeps the text and the reply target.

Text formatting, mentions, attachments and edits in progress are left to later
proposals. Clients convert between their input field and what they send in ways
that lose something, so a draft carries what was typed, not a finished event.

There is one draft per room. Drafts in threads are not covered. A client MUST
NOT write a thread's draft here, or it would show up in the main timeline's
message box.

### Encryption

`m.draft.v1.xchacha20-poly1305` is defined as follows. All base64 is
[unpadded base64][base64]. Text is encoded as UTF-8.

**Key.** The input is the account's private self-signing key, the 32-byte
Ed25519 seed that [cross-signing][] stores and shares as
`m.cross_signing.self_signing`. The encryption key is 32 bytes of HKDF-SHA-256
(RFC 5869) with

- input keying material: the 32 bytes of the seed, decoded from base64,
- salt: the event type, `m.draft`,
- info: the algorithm, `m.draft.v1.xchacha20-poly1305`.

**Key ID.** `key_id` is the public self-signing key in base64, as published in
`self_signing_keys`.

**Padding.** Spaces (U+0020) are added after the JSON until its length in bytes
is a multiple of 256. JSON parsers ignore them. The padded plaintext MUST NOT
be longer than 32768 bytes. A client that would exceed this keeps the draft on
the device and says so where it says whether drafts are synced. A larger draft
MUST NOT be cut short.

**Nonce.** 24 bytes from a cryptographically secure random source, new for each
write.

**Associated data.** These five, joined by U+000A:

1. the event type, `m.draft`
2. the algorithm, `m.draft.v1.xchacha20-poly1305`
3. `key_id`
4. the user's ID
5. the room's ID

**Encryption** is XChaCha20-Poly1305 with that key, nonce, plaintext and
associated data. `ciphertext` is the encrypted text followed by the 16-byte
tag, in base64, and `nonce` the nonce in base64.

To read an entry, a client checks `algorithm` and `key_id`, rebuilds the
associated data from the room and account it is reading for, not from anything
in the entry, and decrypts.

**A device that has not been verified** doesn't have the private self-signing
key. It can neither read nor write drafts and keeps its own on the device. Once
verified, by whatever method, it is given the key as part of cross-signing and
sends the drafts it has kept.

**After a cross-signing reset** the self-signing key is another, and nobody can
derive the old one again. An entry with another `key_id` is read as no draft. A
device replaces such an entry only if its own identity is the one the server
publishes at that time; one that still holds the replaced identity MUST NOT.
Text still on a device isn't lost: that device writes it again under the new
key when it is next edited. Before a client discards its own copy, as when it
signs out, it SHOULD check that the homeserver's entry can still be read, and
write the draft again if not.

**An unknown `algorithm`** is read as no draft, and MUST NOT be replaced: a
newer client wrote it.

### Clearing

When a draft is sent or deleted, the client writes a draft with an empty `body`
and no `m.relates_to`, encrypted like any other. It MUST NOT delete the entry
or write `{}`, as other devices could not tell that from a homeserver that lost
it, nor know when it happened.

A missing entry, `{}` and an entry that can't be read all mean that there is no
draft to show. They do not mean that the draft was cleared: a client that has
one of its own keeps it.

### Two devices at once

Account data has no conditional write: the last `PUT` replaces the entry. `ts`
and `replaces` let devices notice what that lost.

**Writing.** Just before it writes, a client reads the entry from the
homeserver, and first handles what it finds there as below. `ts` is the current
time, but MUST be greater than the `ts` of every draft the client has seen for
the room, whatever its clock says. `replaces` is the `ts` of the entry it has
just read. A client doesn't write a draft that has not changed.

**Reading.** A client compares an entry with its own copy of the draft:

1. If the client has text that never reached the homeserver, and the entry is
   one it had not seen when that was typed, it keeps both: its own text, then
   on a new line the entry's, unless one already contains the other. The result
   is a new draft, written with a later `ts`.
2. If the client itself wrote its copy, and the entry has a `replaces` lower
   than the `ts` of that copy, the entry was written without having seen it.
   The client keeps both in the same way.
3. Otherwise the entry with the greater `ts` counts. If both have the same `ts`
   but differ, the homeserver's counts, so that all devices end up with the
   same.

A cleared draft adds no text in 1 and 2: whatever the clearing device had not
seen stays. A client remembers the `ts` of the last clearing it has seen or
written for a room, and ignores entries that are older, unless rule 1 applies.
Its own earlier write often arrives by sync after the message was sent, and
would otherwise bring it back.

What is being typed is never replaced. If a newer draft arrives while the person
is using the message box, the client leaves the box alone and treats what is in
it as text that has not reached the homeserver.

### Size and rate

A padded draft of 32768 bytes makes an entry of about 44 kB, below the 64 kB
common for events. Clients SHOULD wait for a pause in typing before writing, as
every write is sent to all of the account's devices.

### Test vector

In the names of [Unstable prefix](#unstable-prefix): `dev.petalnet.draft` is
the type and the salt, `dev.petalnet.draft.v1.xchacha20-poly1305` the algorithm
and the info.

<!-- vector input -->
```json
{
  "self_signing_private_key": "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8",
  "self_signing_public_key": "A6EHv/POEL4dcN0Y50vAmWfk1jCbpQ1fHdyGZBJVMbg",
  "user_id": "@alice:example.org",
  "room_id": "!lobby:example.org"
}
```

The derived key is `EVlOl88qIQIn72qWTGorbIIsF4pbW0fggfAKR1rD1LQ`. The
plaintext, followed by 119 spaces to make 256 bytes:

<!-- vector plaintext -->
```json
{"body":"Running ten minutes late","m.relates_to":{"m.in_reply_to":{"event_id":"$original:example.org"}},"replaces":0,"ts":1766707200000}
```

The content of the event:

<!-- vector event -->
```json
{
  "algorithm": "dev.petalnet.draft.v1.xchacha20-poly1305",
  "key_id": "A6EHv/POEL4dcN0Y50vAmWfk1jCbpQ1fHdyGZBJVMbg",
  "nonce": "QEFCQ0RFRkdISUpLTE1OT1BRUlNUVVZX",
  "ciphertext": "rsVxiTugk6jGSiUmwLbSHNDSnfIKniafZg1xIehqFBZ4BCJxCxCGURhmQvRJqa99zQ1yt0IP+aF1v90YjB6d/qPoNQgHryOVdob5ASx6DzfScZqJtsz8SgyfPdBVZIvZ0dBbaIExDjq/O6XgaCQuLlYoOz7aNhozmKfh0e9AoSfeMIsu+GGqNgp+D3fvTcvC26D9PUy68w/2g4YwJ3xHbwrB08l2hMnMDlc59VRkecyrq6IjR0r7clkrtxm0imOHLHPCulbVV6GbCQgPZ/aRDR9bA4GV9o+FcHhhnI9AKLid/7vwChvP2VHY1ahnn2AJueWWsPMHL0QxNzSlLf5DD1ft62lOZzzPZxifnIZi738"
}
```

## Potential issues

Reading before writing doesn't close the gap between the two. Two devices that
write in the same moment still replace one another, which `replaces` lets the
first of them notice, if it is used again. Until then the other devices show
only the second draft.

Keeping both texts can repeat words when the same draft was changed in the
middle on two devices. Repeated words can be deleted; lost ones can't be
brought back.

A device whose clock is far ahead gives drafts late times. Others follow with
times just after those, so nothing stops working, but `ts` then no longer tells
the time.

Homeservers don't offer to delete account data, so an entry stays in every room
that ever had a draft.

## Alternatives

- **A room for drafts**, as in MSC4146, and **the key of MSC4483**: see
  [Earlier proposals](#earlier-proposals).
- **Global account data** with all rooms' drafts in one event. Every change
  would send them all, and two rooms' drafts would overwrite one another.
- **To-device messages** between the account's devices. A device that is offline
  for long, or signed in later, would never get the draft, and nothing would be
  left after the last device signs out.
- **A key of its own**, random and shared between devices or kept in secret
  storage. It could be changed without resetting cross-signing, but devices
  would have to share, store and agree on one more secret, and a device
  verified by an older client would lack it.
- **The room's Megolm session.** It is shared with the room's other members.
- **AES-CTR with HMAC-SHA-256**, as in secret storage. It works as well, but
  has no associated data, so binding a draft to its room would have to be added
  by hand. The large nonce of XChaCha20-Poly1305 can be random without a count
  of the messages.

## Security considerations

**What the homeserver sees**: that a room has a draft, when it changes and from
which of the user's devices, its length in steps of 256 bytes, and the public
self-signing key, which it has already. It can tell a cleared draft from a long
one, and see from the time of writing that somebody is typing. Clients that
offer to hide typing should say that syncing drafts still shows this to the
homeserver.

A device that opens a draft with a reply and doesn't have the message replied
to asks the homeserver for that event. This tells the homeserver which message
an unsent draft answers. A client should look among the messages it has first,
and not repeat a request that failed by itself.

**What the homeserver can do**: hold back an entry, delete it, or bring back an
old one of the same room and account, as nothing in Matrix orders account data
for the client. A device that has seen a later draft or clearing ignores the
old one by its `ts`. One that has just signed in can't tell. It can't write or
change a draft, nor move one to another room, account or type, as these are in
the associated data.

**The self-signing key** gets a second use. HKDF with a salt and info of their
own keeps the encryption key apart from it: learning the draft key tells nothing
of the self-signing key. In the other direction, whoever has the private
self-signing key can read every draft the homeserver kept. They could also sign
a device of their own as verified, which would be given the messages too. There
is no forward secrecy.

**Signing out a device** doesn't take the key from it. A device that was stolen
can read drafts if it also gets at the entries, which needs a login; only
resetting cross-signing changes the key.

**Nonces** are random. With 192 bits a repeat is out of reach for any number of
drafts a person can type.

**Showing a draft**: the plaintext comes from the account's own devices, but a
client should still treat it as input. It is put in the message box as text and
is never sent without the person doing so. The event ID is looked up only in
the draft's own room.

## Unstable prefix

Until this is accepted, implementations use these names everywhere, including
the salt, info and associated data. Drafts under the two sets of names have
different keys.

| Stable | Unstable |
|---|---|
| `m.draft` | `dev.petalnet.draft` |
| `m.draft.v1.xchacha20-poly1305` | `dev.petalnet.draft.v1.xchacha20-poly1305` |

## Dependencies

None.

[template]: https://github.com/matrix-org/matrix-spec-proposals/blob/main/proposals/0000-proposal-template.md
[MSC4146]: https://github.com/matrix-org/matrix-spec-proposals/pull/4146
[MSC4483]: https://github.com/matrix-org/matrix-spec-proposals/pull/4483
[mautrix]: https://github.com/mautrix/go/blob/main/event/type.go
[account data]: https://spec.matrix.org/v1.18/client-server-api/#client-config
[cross-signing]: https://spec.matrix.org/v1.18/client-server-api/#cross-signing
[base64]: https://spec.matrix.org/v1.18/appendices/#unpadded-base64
