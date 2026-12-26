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
again when sync reconnects and when the device gets the account's keys.

Signing out tries once more. It also asks the server for the drafts that did
sync: after the account's identity was reset it can't return those from before,
and they are sent again. This takes five seconds at most. The confirmation
counts the drafts that couldn't be sent and, on a line of their own, those that
couldn't be checked, as when offline.

Ghost Mode hides typing from the people in the chat, not from the homeserver:
drafts still sync, and it says so there.

A chat that is open takes a newer draft from another device as long as nobody
has typed in it since it opened, came back to the front or sent its last
message. After that the message box stays as it is, and typing on keeps the
other text below.

## Builds before 2027

Until December 2026 Loom wrote `dev.petalnet.loom.draft.v1`: the app's own JSON
with a cached copy of the message being replied to, sealed with the contact
book's key. New drafts go to `dev.petalnet.draft` only. The old entry is still
read:

- What an old build typed is put before the draft in the new entry, whichever
  is later: it may have been typed offline and uploaded long after. With no
  draft in the new entry it is the draft. It moves to the new entry the next
  time the draft changes.
- The new entry notes the `ts` of each old draft it has taken over, in a field
  beside the proposal's, so that each is taken over once:
  `"dev.petalnet.loom.old": [1766707200000]`. A cleared draft keeps the note.
- Once the new entry is written, the old one is replaced by a cleared draft,
  sealed as before and dated just after the one it held, with `"moved": true`.
  Deleting it wouldn't do: an old build takes `{}` for no entry and keeps its
  copy. If this step fails the note keeps the old entry from being read again,
  and the next write tries again. An old draft that isn't in the note, as one
  that arrived in between, is left for the next time.
- An old build doesn't know of the new entry, so what it clears is only its own.

**What an old build sees.** Drafts from new builds don't show there. A draft it
wrote is gone when the chat is next opened there after a new build has changed
it, as if it had been sent on another device; text it has not synced yet stays.
What it types reaches new builds, until it is updated.

**What the homeserver can do with it.** It can bring back an old entry from
before the notes, or one that was never taken over, such as an earlier version
of a draft. Its text then shows once more, before whatever is in the chat. It
removes nothing and is never sent by itself, and once the draft has changed or
been cleared that entry is in the note too. The note has the latest 32 times;
once it is full, everything before the first of them counts as taken over, so
this ends. The price is that a draft typed offline on an old build before 32
others that were taken over in the same chat is not read.

Another client that writes the new entry without knowing the note drops it. An
old entry that is still there would then show once more.

**How long.** Reading the old entry stays until at least January 2028, a year
after the last build that wrote it. A draft untouched for that long is then no
longer read from the account, though a device that has it keeps it. Then `OLD`,
`TAKEN`, `open_old`, `merged` and `clear_old_draft` in `core/src/drafts.rs` can
go, `old` in `room_drafts.dart`, and with them the second request before each
write.

Drafts already in a device's settings keep their form there and need no
conversion. One that hadn't synced when the device was updated doesn't say what
it was written over, so if the account has another, both are kept. That can
repeat words.
