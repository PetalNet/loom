# Shared posts

How Loom shows the reels, posts, stories and profiles that people send each
other on Instagram and Messenger, and how its buttons act on the real post.

**Status: the agreed design. Step 1 of [Order](#order) is built; the rest is
not.** December 2026. A throwaway preview of the cards and both viewers was made
first, and the look described here is the look of that preview.

## Why

People send each other reels and posts all day. In Loom each one is a bare
picture or video with a link under it: no author, no song, nothing that tells a
reel from a photo someone took. To like it, or to read the comments, you leave
for Instagram. That should all happen in Loom, without the phone or the browser
ever talking to Instagram.

**Goals**

- A shared reel, post, story or profile is recognised at a glance in the chat.
- Tapping one opens it full screen. Swiping goes through everything shared in
  that chat, on every network merged into it.
- Reels look like reels and posts look like posts.
- Like, comment, repost, save and send work on the real post.
- One format that any bridge can fill in, and a useful card from bridges that
  don't.

**Not in this**

- A card for a song shared by itself. Songs show only on a post, reel or story.
- Browsing Instagram: no feed, no profile pages, no follow, no search.
- A feed across chats. The viewer stays in the chat it was opened from.
- Snapchat, TikTok and others. The format leaves room for them.
- Instagram on the device, without a server. [Later](#later) says what it needs.

**It has failed if** the device contacts Instagram or Facebook without a tap on
Open, if something public happens that the person did not mean, or if a button
is shown that does nothing.

## Approaches

### Where the details come from

| | Works with | Trade-off |
|---|---|---|
| **A. The bridge puts them in the message** (chosen) | Any bridge that adds the field; others get a plainer card | Needs a patched bridge for the full card |
| B. The app reads Instagram's public embed page | Every bridge | The device tells Meta what was opened and when. Breaks the first rule above |
| C. The app reads only what bridges send today | Every bridge | Media and a link, sometimes a caption. No author picture, song, further photos or counts |

A, with C as what an unpatched bridge gets.

### How a button reaches Instagram

| | Trade-off |
|---|---|
| **A. A message to the bridge's own bot** (chosen) | Nothing new is exposed: it goes through the chat server like everything else, encrypted where the chat with the bot is. Loom can already message such a bot and checks that nobody else is in the chat (`core/src/bridge_bots.rs`). It costs a round trip through the server, and leaves events in the chat with the bot that have to be hidden and cleaned up |
| B. The bridge's web API | Direct answers, and the bridge framework lets a bridge add its own routes. But every self-hosted bridge would need a public address, Loom would have to learn it safely, and the device would contact a second server. Loom has no client for it today |
| C. Tie it to a reaction in the chat | No new path at all, but a private heart to a friend and a public like would be the same tap. Ruled out |

The rest of this document assumes A in both.

## In the chat

The cards replace the media bubble. Reactions, replies, holding and selecting
work on them as on any message. They are the size of what they show and never
wider than the bubble column.

| What | Card |
|---|---|
| **Reel** | The poster, 9:16, with the author over the top, a play button, and the song along the bottom. It does not play in the chat |
| **Post** | The author above, the picture at its own shape (3:4 to 1.91:1), then up to four lines of caption and the song. "1 of 4" over a set of photos, the length over a video |
| **Story** | "Sent lena.outside's story", over a small 9:16 picture |
| **Reply to a story** | A small picture of the story with "Replied to your story" beside it, above the reply's own bubble |
| **Profile** | Picture, name and username in one row, with Open |

- A reel the bridge has not downloaded, which is usual for old messages, shows
  **Load reel** over its poster. It is there only if the bridge can load it, and
  it works for messages from before the patch too.
- A post that is gone keeps its card, says "No longer available", and has no
  buttons but Open.
- The inbox says "Reel" and notifications say "Sent a Reel". Other shares show "Post from kilnandoak", "Story" or
  "Profile", never the link.
- Text the sender wrote with a share is a message of its own under the card.

## The viewer

Opening grows it out of the card; Back, Escape or the system's back gesture
returns it there. If another post is on screen by then, it fades instead.

**The feed** is every reel and post in this chat, with newer items below. Flick up
for newer shares and pull down for older ones. It covers the networks the chat has combined, and loads older
history as the end comes near. Stories and profiles are not in it: a story opens
by itself in the reel layout, and a profile only has Open.

One swipe, wheel gesture or arrow key moves one item. At either end the arrow
that would do nothing is not there.

### A reel

- **Phone:** the video fills the screen. Author, "From Robin · Dec 27", two
  lines of caption and the song are at the bottom left, the buttons in a column
  at the bottom right, and a progress line along the bottom that can be dragged.
- **Wide:** the video stands in the middle at 9:16 over a soft glow of its own
  colours, with the words to its left, the buttons to its right, and up and down
  buttons at the window's edge.
- It plays by itself, silent until sound is turned on; that choice holds until
  the viewer closes. Tap pauses, double-tap likes, holding the middle hides the controls.
  Hold either edge for 2× speed until release. Tap the progress line or drag
  and release to seek.

### A post

- **Phone and narrow windows:** who posted it, the picture at its own shape, a
  row of buttons with Save at the far end, then the caption.
- **Wide (1100 dp and up):** one card, the picture on the left, and on the right
  the author, caption, comments, buttons and comment field.
- It lies on a plain page, with no glow. A set of photos is swiped sideways,
  with dots under it. A video in a post plays in place, silent.

### Buttons

In Instagram's order. All but Send and Open appear only when the bridge says it
can do them for this post.

| Button | What it does | Seen by |
|---|---|---|
| Like, or double-tap | Likes the post on Instagram; again to undo, though a double-tap never undoes | Everyone |
| Comments | Opens them: a sheet on a phone, a panel when wide | |
| Repost | Reposts on Instagram at once; tapping again takes it back | Everyone |
| Send | Loom's own forward picker, to any chat on any network | That chat |
| Save | Saves on Instagram | You |
| Open | Opens the post in Instagram, without the codes that say who shared it | |

A button changes at once and changes back if the bridge says it failed, with a
line beside the buttons saying so. No toast. A count shows only if the bridge
gave one.

**Public and private never look alike.** The bar at the bottom says "Reply to
Robin" and holds the emoji reactions: both go to the chat. The field in the
comments says "Comment publicly". Where a bridge can't like posts, a double-tap
does nothing.

### Comments

Twenty at a time, the post's own order, more on scrolling. Each has the
username, age, text and like count, with replies folded under it. The first
version can read them, like them, and write a new one; answering a comment comes
later. Faces are initials, since fetching everyone's picture would either
contact Instagram or fill the server.

## The format

The bridge adds one field to the message it already sends. Everything else in
the message stays as it is, so other apps see no change.

```json
{
  "msgtype": "m.video",
  "body": "…", "url": "mxc://…", "info": {},
  "external_url": "https://www.instagram.com/reel/EXAMPLE/",
  "dev.petalnet.shared_post": {
    "version": 1,
    "network": "instagram",
    "kind": "reel",
    "url": "https://www.instagram.com/reel/EXAMPLE/",
    "author": {
      "username": "lena.outside", "name": "Lena", "verified": false,
      "avatar": {"url": "mxc://…"}
    },
    "caption": "last swim of the year",
    "audio": {"title": "Slow Harbor", "artist": "Night Ferries"},
    "items": [
      {"type": "video", "url": "mxc://…", "thumbnail": {"url": "mxc://…"},
       "w": 1080, "h": 1920, "duration": 14200}
    ],
    "media": "ready",
    "can": ["state", "like", "comments", "comment", "save"]
  }
}
```

| Field | Rule |
|---|---|
| `version` | Loom ignores the field if it is newer than it knows, and uses the plain card |
| `kind` | `reel`, `post`, `story`, `story_reply` or `profile`. An unknown kind gets the plain card |
| `url` | `https`, with no query and no fragment |
| `author`, `caption`, `audio` | Left out when not known, never empty or guessed |
| `items` | Every photo and video in order; the first is the message's own media. In an encrypted chat each has `file` in place of `url`, as Matrix media does |
| `media` | `ready`; `not_loaded`, with a poster only; or `gone` |
| `can` | What the bridge can do with this post. Counts are never here: they would be out of date by the time they are read |

**Showing it needs no trust; acting on it does.** Loom reads the field in any
room it takes for a bridge's portal, whoever sent it: what you share yourself
arrives as your own message, and on a self-hosted bridge Loom can't always prove
whose bridge it is. A made-up field in a made-up room can only draw a card, so
it is held to what a card may hold: every string is plain text, links must be
`https` on the network's own domains, and a web address where an `mxc` one
belongs is dropped. The buttons rest on something else, which bot is yours. See
[Asking the bridge](#asking-the-bridge).

**From a bridge without the field**, Loom makes what it can from
`external_url`, the media, and `com.beeper.meta.full_post_title` or
`com.beeper.meta.caption_body_text` for the caption. `/reel/` and `/reels/` make
a reel, `/p/` a post, `/stories/` a story. There is no author, song or count, and
the buttons are Send and Open. A link somebody typed stays a link. A `/share/`
link is itself the code that says who shared it, so it has no Open. Send and
Copy never pass a link on with those codes. A reply to a
story can be told only on Messenger, by `com.beeper.relation_preview_type`; the
Instagram bridge says it in words alone, so there it waits for the patch.

## Asking the bridge

A request is one line of text to the bridge's bot, in the chat with it, sent by
the existing `send_bot_command`:

```
!ig share {"id":"7f3a","do":"like","room":"!…","event":"$…","on":true}
```

The bot answers with an `m.notice` that carries
`"dev.petalnet.shared_post.answer": {"id": "7f3a", "ok": true, …}`.

| `do` | Sent with it | Answer |
|---|---|---|
| `about` | No message | The version, and everything this bridge can do |
| `state` | | `likes`, `comments`, `reposts`, `shares`, each only if known; `liked`, `saved`, `reposted`; the current `can` |
| `load` | | `ok`; the media and the full field arrive as an edit of the message |
| `like`, `save`, `repost` | `on` | `ok` |
| `comments` | `next`, or `under` for the replies to one | `items`, `next` |
| `like_comment` | `comment`, `on` | `ok` |
| `comment` | `text` | The new comment |

- **The post is named by its message, never by its link or ID.** The bridge
  looks the message up in its own database and checks that the person asking is
  signed in and in that chat. A made-up request can't reach any other post.
- **`on` says how it should end up**, so sending it twice does no harm. A comment
  is never sent again by itself; if no answer came, Loom says that it is not
  known whether it was posted and leaves the text in the field.
- **Failures** are `{"ok": false, "error": …}` with `gone`, `signed_out`,
  `slow_down`, `unsupported` or `failed`. "Unknown command", or no answer in 15
  seconds to `about`, hides the bridge's buttons until Loom restarts.
- **`state` is asked once per item**, when it has been on screen for half a
  second, never for cards in the chat or items only swiped past.
- **Which bot:** one that Settings > Bridges lists as yours for that network. On
  Beeper, bridges you host included, Loom finds it from the account's own bridge
  state. With a bridge on your own homeserver you add the bot there by hand once,
  as today. No bot of yours, no bridge buttons, whatever a message claims.
- **Opening a post never starts a chat with a bot.** `about` is asked once after
  Loom starts, when the first shared post is opened, and only if there is a chat
  with the bot already. If there is none, the viewer has one line, "Connect to
  like and comment", which starts it.
- **Tidying up:** Loom hides these requests and answers from the chat with the
  bot, its preview, its unread count and notifications. The bridge removes both
  five minutes later, so other apps don't fill up and comments don't stay on the
  server.

## The bridge patch

Against [mautrix-meta](https://github.com/mautrix/meta), read at `fcd011b`. It
is a small set of commits on a public fork (the bridge is AGPL), offered
upstream once it has settled. The bridge framework itself is not changed.

**Instagram** (`pkg/igconnector`, `pkg/msgconv/igconv/xma.go`)

- The bridge already fetches the whole post with the person's session when it
  downloads a reel (`FetchMedia`), and drops all but the video. That response
  has the author, caption, like and comment counts, whether you liked it, the
  other photos and, for reels, the audio. The patch keeps them.
- The song of a photo post is in that response too, but the bridge has no shape
  for it yet (`MusicMetadata` is untyped).
- The bridge writes down which post a message holds only when it did not download
  it. The patch always does (`XMAFetchMeta`), since every request needs it.
- Media goes the way the bridge already sends it, with its size limit. A set
  brings at most ten.
- `load` uses the framework's `ResolveMedia`, which ends in the bridge's own
  `FetchUnresolvedXMA` and sends the edit. That wants the message's
  `com.beeper.unresolved_media`, which is not in the bridge's database and may be
  too long for a request, so the bridge reads the message back from the server.
- The `share` command is added the way the Messenger half already adds
  `toggle-encryption`.
- Like, save, repost and comments are new calls. **None of them exists in the
  bridge, and none has been tried.** The bridge has two kinds of Instagram
  session, web and app, and each call must be proven on both. `can` leaves out
  whatever is not proven for the session in use.

**Messenger** (`pkg/connector`, `pkg/msgconv/from-meta.go`) runs on another
protocol. It fills in the format from what the message already has: kind, title,
caption, link and picture. No `can` in this version, so Send and Open only.

**Messages from before the patch** keep the plain card. The exception is one
that was never downloaded, marked by `com.beeper.unresolved_media`: if the
bridge's `about` has `load`, it shows Load reel, and once loaded it has
everything a new one has.

## Privacy and safety

- The device talks to its chat server and nothing else until Open is tapped.
- The bridge looks at a post on Instagram when a message arrives, as it does
  now, and again for `state` and `comments`. Instagram can see that from the
  server's address and the person's account. Nothing else is sent.
- Opening a story must not tell its author. The bridge's story call only fetches
  as far as its code shows; this is checked on a real account before stories
  ship, and stories stay a picture if it does.
- These are Instagram's private calls. They can break, and an account that looks
  automated can be challenged. So only a real tap writes anything; nothing is
  retried by itself, done in bulk or fetched ahead; and the bridge allows one
  write a second for each account and stops for ten minutes on `slow_down`.
- Neither Loom nor the bridge logs post links, comment text or usernames.

## In Loom

| Where | What |
|---|---|
| `core/src/shares.rs` (new) | Reads the field or falls back; words requests, matches answers to them, hides both |
| `core/rust/src/api/loom.rs` | An optional share on each event; one call for each request |
| `ui/lib/src/features/shares/` (new) | The cards, both viewers, the comments |
| `ui/lib/src/features/preview/` | Made-up shares for the preview and the tests |

Motion follows [`motion.md`](motion.md), and each new change gets a row there:
opening, the feed's swipe, the comments sheet, the like. With reduced motion
they are all at once and the glow is still. Colours come from the picture on
screen. Android and the web ship together.

## Tests

Following [`testing.md`](testing.md):

- **Core:** the field, each kind; a newer version; a missing part; a field from
  a room that is no portal; your own share; a web address where media belongs; every
  fallback; answers late, doubled, out of order and from the wrong sender.
- **App:** each card, and both viewers at phone, narrow and wide sizes; the feed
  across two merged networks, and its ends; a like that fails and goes back; no
  button without its `can`; a comment that got no answer; the motion tests that
  `motion.md` asks for.
- **Privacy:** opening and swiping the whole feed makes no request to any host
  but the chat server.
- **Bridge:** conversion from recorded responses with everything personal
  replaced; a request for a message in someone else's chat; both session kinds.
- **By hand, on a test account:** each write, once with each kind of session.

## Order

Each step is worth having if the next never comes.

1. **Cards and both viewers**, from what bridges send today, with Send and Open.
   No profiles, and no replies to stories from Instagram.
2. **The format**, in Loom and in the bridge: author, caption, song, sets of
   photos, profiles, replies to stories, Load reel. Requests to the bot start
   here, with `about` and `load`.
3. **Reading:** counts and comments.
4. **Writing:** like, save, comment, then repost. Each goes in only after its
   call is proven on a test account. Repost is last, because there is nothing
   to go by for it yet.

## Later

- **Instagram on the device.** Networks on the device already turn what they
  receive into Matrix events ([`local-networks.md`](local-networks.md)). A local
  Instagram would add the same field, and answer the same requests through its
  connector in place of a bot, so nothing in the app changes. The hard part, an
  Instagram engine that runs on the phone, is a project of its own.
- Buttons for Messenger's posts, answering comments, and other networks.

## Calls made while writing

Smaller choices that were not talked through one by one, so the first to change
if they turn out wrong:

1. Buttons go through the bridge's bot, not its web API.
2. A double-tap is a public like, as on Instagram, and not a private reaction.
3. Repost happens on one tap, with no question first. Tapping again takes it
   back, but it was public in between.
4. Commenters are shown as initials.
5. The feed leaves out stories.
6. The patch lives in a public fork first.
7. On your own homeserver, the bridge's bot is added by hand once before the
   buttons work.
