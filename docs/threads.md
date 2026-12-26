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
  this as an option, off by default, because without a thread view those
  messages could not be reached (`set_thread_replies_hidden`). The app turns
  it on. Even so, a reply stays in the chat until its original is there too, as
  nothing else would lead to it. So a new reply to an old message shows in the
  chat, and moves under the original once you scroll back that far. It stays
  for good on a network without threads, when you deleted the original for
  yourself or ignore its sender, and when what it names is no message of the
  chat, such as a reaction or a reply in another thread.
- **An ordinary reply is not a thread.** It keeps its quote and its place in
  the chat.
- **The summary is a button, not a line.** Loom already draws `ThreadLine`, a
  thin muted stroke in the gutter that joins a *quoted reply* to its original.
  It runs beside the bubbles, has no words and cannot be tapped. A thread's
  summary sits under the root's bubble, within the bubble's width, as a filled
  pill with faces and words, and opens the thread. It never uses the gutter,
  and `ThreadLine` is never drawn for a thread. Unlike Beeper's, it has the
  latest reply on the same line, cut to fit: at most 360 dp wide.
- **The thread is the chat window, over the chat.** It opens and closes as any
  page does, and Back leaves the chat where it was. The bar over it says
  "Thread", whose chat it is in and when the original was sent. A notification
  or a link closes it first, whichever chat that leads to and also when another
  chat was opened from it, so that an answer never goes to somebody else. What
  was being written there is kept. It stays on the original's own room,
  so a person on several networks has none to pick there. Where the network
  carries no threads it can still be read, without a message box.
- **Reply in thread** is in a sent message's menu and beside it under the
  mouse, where the network has threads. A swipe still replies in the chat.
- **What leads to a message leads to its thread.** A quote, a pin, a search
  hit or a tapped notification that names a reply in a thread opens the
  thread; a pin, a quote or a search hit also scrolls to it. A reply sent from
  a notification goes to the thread its message is in, or to the chat if that
  can't be told within a few seconds. The app asks the
  core which thread that is (`thread_of`). The core knows it for a message on
  this device and asks the server for any other, so without a connection such
  a reply may not be found.
- **Its photos and videos are in the chat's** once the thread has been opened,
  for as long as that chat is open.
- **Its draft is its own** and stays on the device, as Beeper's does: the
  account's synced draft is the chat's.
- **Nobody is shown typing in a thread**, since Matrix does not say where in a
  room somebody types.
- **Threads follow the network.** A plain Matrix room has them. A bridged room
  has them when its bridge declares `thread` as partial (1) or full (2) in
  `com.beeper.room_features`; [mautrix's levels][levels] run from -2
  (rejected) to 2. One whose bridge declares nothing has none. Local iMessage
  chats never do.
- **Reading is simpler than Beeper's.** Loom has no list of unread threads, so
  a thread reply counts as unread in its chat, or it would show nowhere.
  Marking the chat read covers its threads too. So there is one rule:
  - **A thread is read** once it is in front at its newest reply. That sends a
    receipt for the thread alone, private when read receipts are private.
  - **A chat is read** once everything in it was seen: its newest message, in
    the chat in front, and the latest reply of each of its threads, in the
    thread, in its summary on screen, or by the chat saying "New reply in a
    thread" over its messages. While anything is unseen the chat stays unread,
    also when a thread of it is read. Your own replies need no seeing.
  - "Unseen" goes by the reply itself, not only its time, as one can arrive
    late with an earlier time than what was seen. A thread that changed to an
    older reply without growing only lost a deleted one, and has nothing new.
    Time alone decides for what came in while the chat was closed, and for a
    thread whose original was not loaded when the chat was last read. The app
    keeps all of it in `SeenUpTo`.
  - **What was seen under Ghost Mode stays unread** after it is turned off,
    in the chat and in its threads, whatever else is read in a thread. It is
    not told of again. Opening the chat or that thread again reads it, and so
    does something new coming in there.
- **A new reply out of sight is told of.** While the summary is not on screen,
  "New reply in a thread" stands under the chat's header until the summary or
  the thread is seen, and opens that thread. The pill for unread messages
  counts and leads to the chat's own messages only.
- **Answering in a thread reads nothing in the chat.** Someone who replies
  there may not have seen the chat, so they stay where they had read to.

Four limits:

- After Loom restarts, what is left of a deleted reply shows in the chat
  again, as deleting it took away the thread it was in.
- After Loom restarts, a thread this device only has in part counts the
  replies it has.
- After a long time offline, a thread whose original is not loaded in the
  chat can lack replies from that time. The next reply somebody sends there
  brings them, and so does scrolling the chat back over them. Until then
  nothing tells the device that they exist. Opened from its original in the
  chat, a thread has them all.
- A poll of the final `m.poll.*` types is in its thread once the chat has
  loaded back to it: the SDK leaves it out of a thread's own history.

Left out for now: following threads, the Unread Threads list and Also send to
chat.

## For the thread view

What the core gives the app, all in `core/src/threads.rs`:

- `TimelineEntry.thread` on a root: how many replies, the first three people
  who replied, and the latest reply's sender, text and time. It leaves out
  people you ignore and messages you deleted for yourself. The latest reply is
  null while this device does not have it. Inside a thread it is always null.
  Draw it wherever it is set, under a removed message too: with replies
  hidden, it is all that leads to them.
- Every call that shows, sends or acts on messages takes the thread's root:
  `timeline`, `paginate_back`, `send_text`, `send_location`, `send_media`,
  `timeline_action` and `hide_for_me`. An item ID belongs to the view it came
  from; in any other it is refused, never taken for another message.
- `timeline` with a thread shows every reply the chat has loaded, offline
  too. When the chat does not go back to the original, it loads the first page
  of replies by itself, and tries again after a sync if it cannot. It does so
  again for an open thread when a reply comes after a sync that left some out.
  A long thread can start without its original until the oldest page is there.
- `paginate_back` on a thread can return true and later have more to load,
  after such a sync: do not remember it for as long as the view is open. When
  the sync left out more than a page, the oldest of it comes this way.
- **The thread view must call `mark_thread_read` when it opens**, and again
  for a reply that arrives while it is open. `timeline` does not do it, so
  that Ghost Mode stays in charge; the app's `Receipts` does. It loads the
  replies when there are none yet. `Nothing` means nobody answered the
  message; `Unreachable` is to be tried again.
- The chat's own unread count includes thread replies: call `mark_read` as
  well when a thread is read and nothing else in the chat is unseen.
- `thread_of` says which thread a message is in, to open one that the chat
  leaves out.

[help]: https://help.beeper.com/en_US/quick-references/what-are-threads-in-beeper-and-how-do-i-use-them
[blog]: https://blog.beeper.com/2026/12/11/new-reply-in-threads/
[android]: https://www.beeper.com/changelog/android/4.70.2
[ios]: https://www.beeper.com/changelog/ios/4.6.0-41777
[desktop]: https://www.beeper.com/changelog/desktop/4.3.446
[levels]: https://github.com/mautrix/go/blob/main/event/capabilities.go
