# Networks on this device

iMessage runs on the phone: the engine the user imports speaks to Apple, and no
homeserver is part of it. Loom turns what the engine says into Matrix events and
hands them to the same Matrix client that syncs the account. From there an
iMessage chat is a room like any bridged one. The inbox, the timeline, the
composer, search, receipts, reactions, drafts and mute all use the one path
there is. What the UI still has of iMessage is its setup, its settings, and
carrying the engine's news and the core's questions between the two, since the
engine runs in a process of Android's (`openbubbles/application/rooms.dart`).

There is no homeserver on the device, no socket and no second client. The core
itself is what the bridge feeds.

```
engine ──news──▶ connector ──▶ events ──▶ encrypted store ──▶ SDK ──▶ Loom
       ◀──ask──  connector ◀── outbox ◀── room requests   ◀── SDK ◀──
```

See [Sharing a phone’s local connectors](local-bridge-sharing.md) for the
proposed companion-device transport and its rollout gates.

## The parts

| Where | What it does |
| --- | --- |
| `core/src/local/connector.rs` | The trait a network implements: read its news, word a question to its engine, judge the answer. No Matrix in it. |
| `core/src/local/imessage.rs` | iMessage's connector. |
| `core/src/local/mod.rs` | Everything about Matrix, once for all networks: which events a change makes, telling the SDK, the outbox. |
| `core/src/local/answer.rs` | The SDK's requests about these rooms, answered from the store. |
| `core/src/local/store.rs` | Loom's own copy, encrypted. It is the only copy that can be read again. |
| `vendor/matrix-sdk` | The SDK with a handful of changes, each marked `Loom:`. |

The changes to the SDK are: a request about a room whose server ends in
`.loom.localhost` goes to the core and never to the network; rooms can be handed
in without a sync, and without touching the sync token; files sent to such a room
are uploaded to the core; and such rooms in a homeserver's sync are dropped.

A new network is one more connector, and an engine for it.

## IDs

These never change once a release has them: they are what stored chats,
settings and Android's own notifications are found by.

| What | ID |
| --- | --- |
| Server | `<network>.loom.localhost`. No server can have this name: `.localhost` is reserved. |
| Room | `!<hex SHA-256 of the chat's key>:<server>`. An iMessage chat's key is the JSON `[login, own address, other address]`, an imported archive's is `["archive", its ID]`. |
| Event from the network | `$<hash of room, "message", its ID on the network>` |
| Event of the account's own | `$<hash of room, "sent", type, transaction ID>`. Its ID on the network is made from this one, so asking twice asks for the same message. |
| Person | `@<network>_<hash of their address>:<server>` |
| Bridge bot | `@<network>bot:<server>` |

The account's own messages are from its own Matrix ID. The hash is SHA-256 over
the parts, each with its length before it. No address of anyone's is in an ID.

A room is trusted to be the device's own by its server name alone, so a
homeserver must never be able to bring one in. That is why the SDK drops them
from its syncs.

## Returning to iMessage after a new login

A previous login's rooms stay read-only. A direct chat can show their
history together with a new room when both Apple addresses match. The
comparison keeps phone handles exact and ignores case in local Apple
email handles. Other bridges keep their own opaque login identifiers.

When exactly one writable route has the same pair, Loom treats older logins
as history on that route before applying Combine networks. This also works
when other networks are split or linked by hand. The sender picker lists
the live address once. Old previews and search hits open that timeline,
keeping each message and failed send in its original room. Loom never
transfers drafts, retries old sends or moves edits across logins. Imported
archives and ambiguous matches keep their original rooms.

## Sending

The event is stored and shown at once, and put in the outbox in the same step.
The outbox is worked through one at a time:

- Before the engine is asked, the message is marked as handed over. If the app
  dies then, nobody knows whether it was sent. It is shown as unconfirmed, and
  **never sent again by itself**.
- With no connection the engine sends nothing, and the message waits.
- While an earlier change to the same message is under way, the next one waits.
- What a network refuses is marked as failed, with the reason. So is what waits
  for a login that is no longer signed in; it holds nothing else up.
- A message still waiting has not left. Deleting it withdraws it, and editing it
  changes what will be sent.
- Unsending hides a message at once, but its words are kept until the network
  says it is gone. If it was refused, or nobody knows, the message is shown
  again.

How a message is getting on comes back as `com.beeper.message_send_status`, like
from any other bridge, and a read message as an ordinary receipt.

Typing and read receipts are worth nothing later, so they are never kept. The
other person is told of a read message only by a public receipt (`m.read`).

## What the news says besides messages

- `readThrough`: how far each chat was read before it moved here. It is taken
  once for a chat and never moves a reading back.
- The account's own address in a chat is in the room's `m.bridge`, which is how
  chats with the same person from two addresses are told apart.
- `archives`: imported history. Its rooms are read-only by their power levels.

## Chats from before

Chats an earlier Loom had are moved the first time iMessage connects. Android
still has every message of theirs, and says all of them at each start, so a move
that was cut off is done over and nothing is there twice. The core knows a
message by its ID alone.

- Messages go in by time, but none before what it answers: earlier versions gave
  a message that Apple delivered twice the later time.
- Settings such as mute and archive are set once the chat's room is there. One
  that can't be set stays saved and is tried again; until then Android goes on
  treating a muted chat as one.
- Drafts move only with news of all messages (`historyRestored`), as the latest
  ones alone don't name every chat. Messages that never went out become drafts.
  One the engine was given and never confirmed is shown as unconfirmed. Nothing
  is ever sent by the move.

## Notifications

The engine's process posts them (`IMessageAlerts` on Android), one for each
chat, as it receives messages with the app swiped away too. It uses the Android
ID the app uses for the room. The core's notices reach the app only while its
screen's engine carries the news, and for these rooms it only fills in a
notification that shows, with the unread messages and the Reply, Mark as read
and Mute buttons. It never posts one of its own, which would be a second.

## What Matrix has nothing for

A place this account shares goes out as the text `Location: …` with a `geo:`
line, and that same text from this account is shown as a place.

An iMessage game, for one, is an `m.room.message` whose text says what it is,
with the rest under `dev.petalnet.loom.<network>.<kind>`. Loom shows the text
until it learns to draw the kind.

## What is kept, and where

The store is SQLite with every row encrypted (XChaCha20-Poly1305) by a key from
the system's keystore. Only hashed IDs, the order of things and the length of
rows can be seen without it. Signing out of iMessage deletes the store, the key,
and the chats in the SDK's own database. A store whose key is gone, or that is
another account's, can't be read, so it starts empty. The SDK's database is not
encrypted, for these chats as for all others.

Nothing of these chats is on the homeserver, so they are not on the account's
other devices. Two lists in the account's data can name them, by hashed ID only:
messages hidden for this account, and the people whose chats the user joined
into one. Drafts of these chats are never synced, and are kept with their files
in the app's encrypted draft store rather than in its settings.
