# The Channels tab

What the Channels tab does, the rules behind it, and how it compares with
its design references. Written for #42, #248 and #436, December 2026.

## Rules

- **Channels holds server-style rooms; Chats holds people.** A Discord
  server's and a Slack workspace's channels go to Channels on their own,
  because those networks say plainly that a room is a channel. Their DMs and
  group DMs stay in Chats.
- **Nothing ambiguous is moved for you.** A Matrix space's rooms, and a group
  in a community on any other bridged network (a WhatsApp community, an IRC
  network), stay in Chats until you send them over. This is the owner's rule
  from the 23 December review.
- **Sending is by hand, and so is undoing it.** Press and hold a chat, open
  More, pick Move to Channels. A chat sent by hand offers Move back to Chats.
  The choice is stored with the contact (`channel/<id>`), so every verified
  device agrees.
- **A whole space can go at once.** A space or community with chats still in
  Chats has a tile in the server strip. Its page lists those chats under
  "Still in Chats" with one button, Move all to Channels. This is still a
  deliberate press; it is the only way a chat changes tab besides its own
  hold menu.
- **A channel is left by a drag; a chat is not.** On a phone, dragging right
  anywhere in an open channel slides it away to the inbox (#466), so swipe to
  reply goes left on every message there. Chats keep their own swipes. The
  table of what each drag does is in [`ui/README.md`](../ui/README.md).

## Matrix spaces (#248)

The core reads each joined space's `m.space.child` events and gives every
Matrix room the name of the space it sits in (`RoomSummary.server`). The
space's own child list decides; a room that only claims a parent is ignored.
A room in a space inside a space takes the outermost space, as a channel in
a Discord category belongs to the server. A room in several spaces takes the
first by name. Beeper's per-account bridge spaces are not communities and
name nothing.

In the app a space is then one more group on the Channels tab:

- a tile in the strip, so the space can be picked and its rooms browsed,
  whether or not any of them has been sent to Channels;
- a card under "Servers & communities" once at least one of its rooms is in
  Channels;
- "Still in Chats" on the space's page for the rest.

Decided, not missing:

- The space's unread badge counts only its rooms in Channels. A room still
  in Chats is counted by Chats, and counting it twice would be wrong.
- Chats has no space filter. Browsing by space lives in Channels, which is
  where the owner wants communities to end up.
- Rooms of a space that you have not joined are not listed, and there is no
  space directory. The README lists this as not implemented.
- Two spaces that share a name on one network are one group. Groups are told
  apart by network and name, so a space and a Discord server with the same
  name stay two groups.

The space map is built once and kept between room-list passes. When a space
changes, only that space is read again, and only the Matrix rooms whose
space changed are summarized again. Bridges add each new portal to a
per-account space, so redoing every room on each space change would stall
the web app (#100).

## Compared with the design references

The reviewers on 23 December said a Channels design doc and demos exist and
the tab did not match them (#42). Two references are in this repository and
its issues, and the tab is compared with both below. No other Channels
design doc or demo file is in the repository or its history; if one lives
elsewhere, it has not been compared.

### The #436 specification

| #436 asks for | Now |
| --- | --- |
| Squared 14 dp avatars for channels, round for people | Matches. |
| A tonal `#` tile for a channel inside a server card | Matches. A channel without a server keeps its own small square. |
| Strip: All, one tile per server, workspace or space, then Communities | Matches. Spaces and bridged communities have tiles as described above. |
| Strip ordered by unread, then activity | Matches. A space with nothing in Channels yet comes after the servers; Communities is last. |
| Pinned channels as one line of chips | Matches. A pinned channel also stays in its server's card. |
| "Active now": unread, unmuted channels tagged with their server | Matches. |
| A folding tonal card per server; all-muted servers folded and dimmed | Matches. |
| Fold state kept per device | Matches. It is keyed by the group's name, or by network and name when two groups share one. |
| Focused server page: header, channels, dimmed Muted section | Matches, plus "Still in Chats" for a space or community. |
| Search flattens channels and tags each with its server | Matches. |
| Rows, swipes, hold menu, ghost marks reuse the inbox's own | Matches: the rows are the inbox's rows. |
| No bottom drawers, theme roles only | Matches. |
| Matrix spaces and Telegram broadcast channels belong in Channels | Different on purpose. #436 listed classifying these automatically as an optional follow-up; the owner's rule is that an ambiguous chat is never moved automatically. Spaces are grouped and offered as above. A Telegram broadcast channel carries no community in its bridge data, so it stays in Chats until sent by hand and then sits in Communities. |

### The #103 screenshot (`103/channels-grouped.png`, 8 December)

The earlier design: one flat list with a plain heading per server or
network, round avatars, no strip. #436 replaced it. Two things it showed
are deliberately gone:

- Grouping by network ("Matrix", "Google Chat") for rooms without a server.
  Those rooms now share Communities, since a network is not a community.
- Full two-line rows for every channel. Cards use compact rows; the full
  row appears under "Active now".

## Not done

- Channel order inside a server follows activity, not the network's own
  order (Discord position and category). #103 tracks it.
- Leaving or joining a space, and browsing a space's rooms you have not
  joined.
