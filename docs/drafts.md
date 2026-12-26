# Drafts

What Loom does with unsent messages beyond the format, which is in
[`draft-sync-msc.md`](draft-sync-msc.md). Written for #413 and #465, December
2026.

## Where they are

A chat's text and reply target are saved in the device's settings while typing
and sent to the account once typing pauses. The device's copy is the one a chat
opens with; the account's never holds that up. A thread's draft, staged files
and iMessage drafts stay on the device.

A draft that can't be sent, offline or before the device is verified, is tried
again when sync reconnects and when the device gets the account's keys. Signing
out tries once more, and asks first if some drafts exist nowhere else.

A chat that is open takes a newer draft from another device as long as nobody
has typed in it since it opened, came back to the front or sent its last
message. After that the message box stays as it is, and typing on keeps the
other text below.

## Builds before 2027

Until December 2026 Loom wrote `dev.petalnet.loom.draft.v1`: the app's own JSON
with a cached copy of the message being replied to, sealed with the contact
book's key. New drafts go to `dev.petalnet.draft` only. The old entry is still
read:

- The newer of the two entries counts. An old one is shown with its text and
  its reply, and moves to the new entry the next time the draft changes.
- Once the new entry is written, the old one is replaced by a cleared draft,
  sealed as before and dated just after the one it held, with `"moved": true`.
  Deleting it wouldn't do: an old build takes `{}` for no entry and keeps its
  copy. If this step fails the old entry is the older one and isn't read; the
  next write tries again.
- An old build doesn't know of the new entry. What it types later is put before
  a draft in the new entry, not in its place, and what it clears is only its
  own.

**What an old build sees.** Drafts from new builds don't show there. A draft it
wrote is gone when the chat is next opened there after a new build has changed
it, as if it had been sent on another device; text it has not synced yet stays. What it types
reaches new builds, until it is updated.

If the clock of a device with an old build is behind, a draft typed there within
that time after one on a new build counts as the older one and is cleared when
the new build next writes to that room.

**How long.** Reading the old entry stays until at least January 2028, a year
after the last build that wrote it. A draft untouched for that long is then no
longer read from the account, though a device that has it keeps it. Then `OLD`,
`open_old`, `merged` and `clear_old_draft` in `core/src/drafts.rs` can go, and
with them the second request before each write.

Drafts already in a device's settings keep their form there and need no
conversion.
