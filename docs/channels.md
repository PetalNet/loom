# The Channels tab

What the Channels tab does, the rules behind it, and how it compares with
its design references. Written for #42, #248 and #436, December 2026.

## Rules

- **Channels holds server-style rooms; Chats holds people.** These go to
  Channels on their own:
  - a Discord server's and a Slack workspace's channels, because those
    networks say plainly that a room is a channel;
  - a GroupMe group with topics, and each of its topics (below);
  - the rooms of a Matrix space you have joined, when the space has a name,
    other people are in it, and the room is plainly the space's (below);
  - a Telegram broadcast channel, where only its owners post.

  The owner decided this in December 2026. Until then a Matrix space's rooms
  and Telegram broadcasts stayed in Chats until sent over by hand.
- **Nothing ambiguous is moved for you.** Every other group moves only by
  hand: a group in a community on any other bridged network (a WhatsApp
  community, an IRC network), a Telegram group of any kind, a GroupMe group
  without topics, a Matrix room in no space. Direct chats, group DMs and invites are never channels, even when
  a space lists them. Whatever Loom does not recognise is a chat.
- **Your own choice always wins.** Press and hold a chat, open More, pick
  Move to Channels. A chat you sent there offers Move back to Chats, and so
  does a Matrix space's room, a Telegram channel or a GroupMe room that Loom
  placed. A Discord
  server's and a Slack workspace's own channels offer neither. The choice is
  stored with the contact (`channel/<id>`), so every verified device agrees,
  and nothing Loom works out later changes it. When a room is upgraded and
  both rooms say so, the new one takes the choice over, unless it has one of
  its own (#246).
- **Loom says so, once.** The first time a chat that was in Chats goes to
  Channels by itself, one line at the head of Chats says where it is and how
  to have it back. It is said once on each device: it goes when dismissed, or
  when Loom is next started. Nobody sees it for whom nothing moved.
- **The tab shows when a channel is unread.** Chats' Unread view lists no
  channels, so the Channels tab has a dot while a channel that isn't muted is
  unread. It has no number. In a narrow computer window, which has no tabs
  until the panel is open, the dot is on the rail's search button.
- **A whole space or community can go at once.** One with chats still in
  Chats has a tile in the server strip. Its page lists those chats under
  "Still in Chats" with one button, Move all to Channels. For a Matrix space
  these are the rooms you moved back, and any that Loom left in Chats.
- **A channel is left by a drag; a chat is not.** On a phone, dragging right
  anywhere in an open channel slides it away to the inbox (#466), so swipe to
  reply goes left on every message there. Chats keep their own swipes. The
  table of what each drag does is in [`ui/README.md`](../ui/README.md).

## Matrix spaces (#248)

The core reads each joined space's `m.space.child` events and gives every
Matrix room the name of the space it sits in (`RoomSummary.server`), which
also makes the room a channel (`RoomSummary.is_channel`). The space's own
child list decides; a room that only claims a parent is ignored.
A room in a space inside a space takes the outermost space, as a channel in
a Discord category belongs to the server. A room in several spaces takes the
first by name. A space nobody has named says nothing about its rooms, so they
stay chats. Beeper's per-account bridge spaces are not communities and name
nothing.

Some rooms keep the space's name and stay chats, until sent over by hand:

- A room this account's `m.direct` lists.
- A room with two people or fewer in it, counting those invited: a private
  chat in a space need not be marked direct. The service members a room
  declares, such as a helper bot, are not counted; a bot that nobody declared
  is. One whose join rule is public or restricted (`knock_restricted` too) is
  the space's however few are in it. A room whose member count is not known
  yet waits in Chats.
- A room only listed by spaces that nobody else has joined. Such a space is
  often a folder of your own, and would move ordinary groups. This is Loom's
  default, not something the owner decided. When someone joins the space its
  rooms move, and a space whose member count is not known counts as yours
  alone.

In the app a space is then one more group on the Channels tab:

- a tile in the strip, so the space can be picked and its rooms browsed;
- a card under "Servers & communities", unless all its rooms were moved back;
- "Still in Chats" on the space's page for the ones that were.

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
changes, only that space is read again, and only the Matrix rooms for which
it now says something else are summarized again, so a room added to a space moves to
Channels at once, and one that is dropped moves back. Bridges add each new
portal to a per-account space, so redoing every room on each space change
would stall the web app (#100).

## Telegram broadcast channels (#42)

The Telegram bridge does not say that a room is a broadcast channel, so the
core goes by the power levels it gives one: 42 to send a message, and 75 for
the channel's own ghost, which is who posts there. Both must match exactly, in
a room whose bridge event names a Telegram channel and not a forum's topic.
This was checked against mautrix-telegram's `pkg/connector/chatinfo.go` on 25
December 2026 (last changed on 21 December), and v26.04, v26.10 and v26.12
give the same two levels. Up to v26.10 a group where only admins may send
also needed 42, which is why the ghost's level is asked for too.

If the bridge changes these levels, new channels stay in Chats until sent over
by hand, as do those of any other Telegram bridge that gives other levels.

A broadcast channel sits under its community when the bridge names one, and
otherwise in Communities.

## GroupMe topics

A GroupMe group with topics is a server: a tile and a card with the group's
name, holding the group's own room and one channel for each topic. A group
without topics is a chat, and becomes a server when its first topic arrives.
The server's tile and card show the group's picture, taken from the group's
own room, and its initials when the group has none.
Under the server's heading a topic goes by its own name; elsewhere it keeps
the group's too.

The GroupMe bridge (beeper/groupme) does not say which group a topic is in.
Two things tell, checked against its source on 27 December 2026:

- a topic's `com.beeper.room_features` has an `id` ending in `.subgroup`;
- a topic's room is named "group / topic".

So the core looks for the group of that name on the same account, and takes
the longest name that fits, since either may hold a " / " itself. When two
groups share the name, both stay in Chats and only the topic is a channel.
When there is no such group, the topic's server is what comes before the first
" / ". If the bridge changes the first of the two, new topics stay in Chats; if
it changes the second, a group is no longer found by its topics' names.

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
| Matrix spaces and Telegram broadcast channels belong in Channels | Matches. Both are placed automatically, and either can be moved back to Chats. |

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
