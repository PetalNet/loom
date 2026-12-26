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

A device that still has the identity from before a reset can read and write
under it, but no other device could read that. So signing out first asks the
server whether the account still has this device's identity. If not, or if that
can't be told, nothing is sent and every draft counts as one or the other.

After a reset a clear from before it can't be read either. If a draft was sent
or deleted on another device and this one hadn't heard of it before the reset,
signing out here may put that draft back in the account.

Ghost Mode hides typing from the people in the chat, not from the homeserver:
drafts still sync, and it says so there.

A chat that is open takes a newer draft from another device as long as nobody
has typed in it since it opened, came back to the front or sent its last
message. After that the message box stays as it is, and typing on keeps the
other text below.

## Joined drafts

When text typed here and the account's draft hadn't seen one another, both are
kept, the account's below. The result names the drafts it was joined with and
still ends with, by their `ts`, in a field beside the proposal's:
`"dev.petalnet.loom.joined": [1766707200000]`. Changing the text drops the field.

The device that wrote one of those may have sent it by the time the joined draft
arrives, or have typed on. It then takes its own part out again: the whole of
it, only where it was put, at the end after a line break, and only if named.
The same words anywhere else are somebody's own and stay. If the text was
changed after joining, what was sent stays in it and has to be deleted by hand.

A device that only ever saw the joined draft sends all of it. If an old build
changes its own part meanwhile, that comes back joined with the other part
again, though both were sent: this device never had the other part by itself, so
it can't tell it apart.

## Builds before 2027

Until December 2026 Loom wrote `dev.petalnet.loom.draft.v1`: the app's own JSON
with a cached copy of the message being replied to, sealed with the contact
book's key. New drafts go to `dev.petalnet.draft` only. The old entry is still
read:

- What an old build typed is put before the draft in the new entry, whichever
  is later: it may have been typed offline and uploaded long after. With no
  draft in the new entry it is the draft. It moves to the new entry the next
  time the draft changes.
- The new entry notes the `ts` of the old entry last taken over, in a field
  beside the proposal's: `"dev.petalnet.loom.old": 1766707200000`. There is only
  one old entry per room, so one with that time is known and one with any other
  is new, earlier or later. A cleared draft keeps the note. A device notes only
  what it has read.
- If both drafts have a reply, the one in the new entry stays and the old
  draft's is dropped. Its text is kept.
- Once the new entry is written, the old one is replaced by a cleared draft,
  sealed as before and dated just after the one it held, with `"moved": true`.
  Deleting it wouldn't do: an old build takes `{}` for no entry and keeps its
  copy. If this step fails the note keeps the old entry from being read again,
  and the next write tries again. An old draft that isn't the one in the note,
  as one that arrived in between, is left for the next time.
- An old build doesn't know of the new entry, so what it clears is only its own.
  The draft in the new entry is then read without the old one and dated after
  it, so that it goes from the devices that showed it. This is noted too.

**What an old build sees.** Drafts from new builds don't show there. A draft it
wrote is gone when the chat is next opened there after a new build has changed
it, as if it had been sent on another device; text it has not synced yet stays.
What it types reaches new builds, until it is updated.

**What the homeserver can do with it.** It can bring back any old entry but the
one in the note, and it can serve two in turn, each of which is then new again.

- A draft that still has their text doesn't grow: an old draft is only added if
  the text isn't there already, on lines of its own or as the beginning. Nor
  does it take the place of a reply.
- Reading them writes nothing. A draft that is being sent takes in what is new
  and is then written, once for each entry served at most.
- After that text was sent or cleared it can show again, and with other entries
  served in between, more than once.

The last is accepted. It can only be what the same person once typed, from an
old entry of the same chat, nothing is sent or removed by it, and it ends when
the old entry is no longer read. To tell every entry apart the note would have
to grow without end. A shorter one would have to guess about the entries it no
longer has, and could take a draft nobody has read for one that is known.

Another client that writes the new entry without knowing the note drops it. An
old entry that is still there would then show once more.

**Clocks.** If an old build's clock was fast, a device here that read its draft
may not show an old one with an earlier time at once. It stays in the account
and joins the next draft written in that chat.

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
