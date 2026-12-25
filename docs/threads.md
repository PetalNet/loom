# Threads

How Beeper does threads on phones, what Loom takes from it, and what the core
gives the app to build it with. Written for #236, December 2026.

Beeper turned threads on across its apps in December 2026. What follows is from
its public pages only: the [help article][help], the [launch post][blog] and
its picture, and the [Android][android], [iOS][ios] and [desktop][desktop]
release notes. Nobody opened a Beeper account or its app for this.

## How Beeper does it

| | Beeper | Source |
|---|---|---|
| The root in the chat | A small pill button under the bubble: up to three overlapping faces, "3 replies" and a chevron. The faces are of the first people who replied. No text of the latest reply | help, launch picture |
| Replies in the main chat | Not shown there: "Now they stay in their thread" | launch post |
| ... unless | **Also send to chat** is ticked while replying (Slack and Beeper chats) | help |
| Opening | Tap the button. The thread gets a screen of its own; beside the chat on a wide iPad, and in a side panel on desktop | help |
| Header | Back, a pill titled "Thread" with a small date and time under it, and a "..." button: Follow or Unfollow Thread, and on iOS also Mark as Read and View in Chat | help, launch picture |
| Inside | The original message, a thin divider that says "3 replies", then the replies in the chat's own bubbles | launch picture |
| Composer | A message box of its own. Its draft stays on the device | help |
| Starting one | Hold a message, **Reply in Thread**. On Android a swipe to reply opens the thread too, in chats that have threads | help |
| Replying to a reply | Goes to the same thread; threads do not nest. A message in the thread can still be quoted | help |
| Read state | Kept apart: reading a chat leaves its threads unread, and reading a thread leaves the chat unread. An **Unread Threads** button at the top of the inbox lists the followed ones | help |
| Where | Only on networks with threads. Elsewhere a reply is a quote in the chat, as before | help |

Not confirmed:

- **How the date in the header is chosen.** The picture shows "Today at 11:54",
  which could be the original's time or the latest reply's. Loom's default: the
  original's time.
- **What the thread's message box says while empty.** Loom's default: the
  chat's own hint.
- **What the button shows while a reply is being sent.** Loom's default: it
  counts at once, and is the latest reply.
- **What happens to the button when every reply is deleted.** Loom's default:
  it goes away.

## What Loom does

- **A reply in a thread shows only in the thread**, as in Beeper. The core has
  this as an option, off until the app has a thread view, because without one
  those messages could not be reached (`set_thread_replies_hidden`). Even when
  it is on, a reply stays in the chat where hiding it would lose it: on a
  network without threads, when it could not be decrypted, and when its
  original is not shown because you deleted it for yourself or ignore its
  sender.
- **An ordinary reply is not a thread.** It keeps its quote and its place in
  the chat.
- **The summary is a button, not a line.** Loom already draws `ThreadLine`, a
  thin muted stroke in the gutter that joins a *quoted reply* to its original.
  It runs beside the bubbles, has no words and cannot be tapped. A thread's
  summary sits under the root's bubble, within the bubble's width, as a filled
  pill with faces and words, and opens the thread. It never uses the gutter,
  and `ThreadLine` is never drawn for a thread.
- **Threads follow the network.** A plain Matrix room has them. A bridged room
  has them when its bridge declares `thread` as partial (1) or full (2) in
  `com.beeper.room_features`; [mautrix's levels][levels] run from -2
  (rejected) to 2. Local iMessage chats never do.
- **Reading is simpler than Beeper's.** Loom has no list of unread threads, so
  a thread reply counts as unread in its chat, or it would show nowhere.
  Marking the chat read covers its threads too. Opening a thread sends a
  receipt for that thread alone, private when read receipts are private.

Two limits, both after Loom restarts: what is left of a deleted reply shows in
the chat again, as deleting it took away the thread it was in; and a thread
this device only has in part counts the replies it has, until it is opened.

Left out for now: following threads, the Unread Threads list, Also send to
chat, and starting a poll in a thread.

## For the thread view

What the core gives the app, all in `core/src/threads.rs`:

- `TimelineEntry.thread` on a root: how many replies, the first three people
  who replied, and the latest reply's sender, text and time. It leaves out
  people you ignore and messages you deleted for yourself. The latest reply is
  null while this device does not have it. Inside a thread it is always null.
- Every call that shows, sends or acts on messages takes the thread's root:
  `timeline`, `paginate_back`, `send_text`, `send_location`, `send_media`,
  `timeline_action` and `hide_for_me`. An item ID belongs to the view it came
  from; in any other it is refused, never taken for another message.
- `timeline` with a thread loads the first page of replies by itself. The
  original comes with the oldest page, so a long thread, or one opened
  offline, can start without it. The chat has it.
- `mark_thread_read` marks a thread read. Opening a thread does not call it,
  so Ghost Mode stays in charge. The chat's own unread count includes thread
  replies: call `mark_read` as well when a reply arrives in an open thread and
  the chat was read before it.

[help]: https://help.beeper.com/en_US/quick-references/what-are-threads-in-beeper-and-how-do-i-use-them
[blog]: https://blog.beeper.com/2026/12/11/new-reply-in-threads/
[android]: https://www.beeper.com/changelog/android/4.70.2
[ios]: https://www.beeper.com/changelog/ios/4.6.0-41777
[desktop]: https://www.beeper.com/changelog/desktop/4.3.446
[levels]: https://github.com/mautrix/go/blob/main/event/capabilities.go
