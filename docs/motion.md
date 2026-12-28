# Motion

How things move in Loom, on the web and on Android: the values, the rule that
every animation is frame perfect, and what each kind of change does. Written
for #386, #390 and #56, December 2026.

It is a fresh spec. No earlier preset was recovered, and this one replaces the
provisional tab transition. It is grounded in two sources:

- **Material 3 Expressive** for the springs and for how a page changes.
  Flutter's `Springs`, `Durations` and `Easing` in `material_ui` are generated
  from the Material token database, so the numbers below come from there.
- **[OpenBubbles](https://github.com/OpenBubbles/openbubbles-app/tree/eed1b6332efbb17adbf5ebfa2263ad770169f75e)**
  for how a chat behaves under a finger. Paths below are inside its
  `lib/app/layouts/`.

The numbers are engineering defaults, open to change by whoever looks at them
on a phone. Change the value here and in
[`theme.dart`](../ui/lib/src/app/theme.dart) together.

## The rule: frame perfect

1. **One driver per change.** One value (a finger, a spring or a clock) runs
   the change, and everything that moves, fades or recolours is worked out
   from it on the same frame. Two animations started together with the same
   duration are not one driver: catching or reversing one leaves the other
   behind.
2. **No steps.** From one frame to the next a value moves only as far as its
   driver's speed takes it. A change that is caught, reversed or let go starts
   from the place, brightness and speed on screen, not from an end.
3. **Parts land together.** Every part reaches its final value on the same
   frame.
4. **Only places go past their end.** A position or size may overshoot.
   Opacity and colour never do. When a finger's speed carries something past
   its place, what goes with it is complete from the first time it gets there.
5. **Nothing pops.** What leaves stays built until it has gone. What arrives
   is built before it shows.
6. **Reduced motion goes to the end.** With `MediaQuery.disableAnimations` on,
   the next frame is the final one and nothing keeps ticking. The one thing
   that still moves is what is directly under a finger.

To test it, pump 8 ms frames and record each part. Check that no two frames
differ by more than the driver's speed allows, that the parts' last changes are
on one frame, and that with reduced motion one `pump()` reaches the end with
`hasRunningAnimations` false. `ui/test/inbox_tabs_test.dart` is the model.

## Values

All are in `ui/lib/src/app/theme.dart`. `c` is a `BuildContext`; its durations
are zero under reduced motion.

| Name | Value | Use | Source |
|---|---|---|---|
| `moveSpring` | stiffness 700, damping ratio 1 | A small part between two places: the bar's marker | M3 standard default spatial (700, 0.9), damped to 1 |
| `pageSpring` | stiffness 300, damping ratio 1 | A whole page under a pull | M3 standard slow spatial (300, 0.9), damped to 1 |
| `fadeSpring` | stiffness 1600, damping ratio 1 | Opacity and colour where a spring fits | M3 default effects, the same in both schemes |
| `springTo`, `springRest` | ends within 0.002 of a whole change, at under 0.05 a second, then exactly there | Every spring | Loom |
| `c.motion` | 180 ms | Small changes in place: menus, folds, fades | Between OpenBubbles' 150 ms (`message_popup.dart`, `select_checkbox.dart`) and 250 ms (`message_holder.dart`) |
| `c.leaveMotion` with `easeLeave` | 90 ms, `Curves.easeIn` | The half of a fade through nothing that leaves | M3 fade through |
| `c.enterMotion` with `easeEnter` | 216 ms, `Curves.easeOutCubic` | The half that arrives | M3 fade through |
| `c.springMotion` with `springy` | 360 ms, `Cubic(.34, 1.56, .64, 1)` | A shape that should feel lively | OpenBubbles' `easeOutBack`, 250 to 500 ms (`message_popup.dart`) |
| `swift` | `Cubic(.22, 1, .36, 1)` | Colour and small moves over `c.motion` | Loom's design spec, near M3 emphasized decelerate |
| `arrivalMotion` (`message_arrival.dart`) | 280 ms, `Easing.standard` | A message arriving | M3 standard easing; OpenBubbles' insertion opens and slides on one animation (`messages_view.dart`) |
| Page open (`openPage`) | 220 ms in, 180 ms back | A page over another | M3 short4 to medium1 |

**Why a damping ratio of 1.** M3's spatial springs overshoot a little. A marker
that was tapped has no speed of its own to spend, so it should not double back,
and what goes with it could not land on one frame if it did. The life comes
from the finger: a flick carries its speed in, and that can take the marker
past its place and back.

**Which to use.** If a finger can start, catch or reverse it, use a spring and
hand it the finger's speed. If it only opens and closes, use a duration and a
curve.

## What each change does

"At once" under reduced motion means on the next frame.

| Change | Driver | Values | With reduced motion |
|---|---|---|---|
| **Tab change** | The marker's position | `moveSpring`. [Below](#the-bottom-bar) | At once; a finger still moves the marker |
| **View of Chats** | One fade | `c.leaveMotion`, the swap, `c.enterMotion`; nothing slides, since the marker does not move | At once |
| **Row swipe** | The row's offset | Follows the finger to 72 dp, then gives by up to 24 more. The action's strip and icon come in with the offset, and light up over `c.motion`, `swift`, when it arms at 48 dp. Goes back on `moveSpring` with the finger's speed. Both directions are the same. [Below](#the-row-swipe) | The offset follows the finger and goes back at once |
| **Swipe to reply**, and the pull that shows the times | The offset | Follows the finger, and goes back over `c.motion`, `easeEnter` | The offset follows the finger and goes back at once |
| **Menu** | The route's animation | The menu fades over `c.motion`, and one that opens out of a label also grows from 0.96 with `swift`. The item that was held is in place from the first frame | At once |
| **Fold** (`Unfold`) | One value, 0 to 1 | `c.motion`, `easeEnter`, for height and opacity together. The content stays until it has closed. The chevron of a menu's More turns over with it | At once |
| **Message arrival** | One value, 0 to 1 | `arrivalMotion`. The row opens on `Easing.standard` while the bubble fades in over the first 70% on `Easing.standardDecelerate`. A typing bubble leaves on the same value. More than three at once is a catch-up and shows at once | At once |
| **List entry** | One value for each row | Opens and fades like a fold | At once |
| **List exit** | The same value, reversed | Closes and fades like a fold. A row that was swiped away closes while it is open on its action | At once |
| **List reorder** | One value for the whole move | Every row that changes place slides from its old one over `c.motion`, `swift`, and they land together. A row coming from off screen starts at the edge. Rows that enter or leave with it go on the same value. More than three rows entering or moving at once is a catch-up and shows at once | At once |
| **Message bar panels** (emoji, attachments, reply, recording) | The panel's height | `c.motion`, `easeEnter`. The bar and the chat above ride the height. When the keyboard gives way to a panel, or a panel to the keyboard, the total height does not dip. While a search in the panel is typed, the panel stands on the keyboard. Based on OpenBubbles' 250 ms `AnimatedSize` (`conversation_text_field.dart`) | At once |
| **Held option** (Dictate, above the mic) | One value, 0 to 1 | `c.motion`, `swift`: the pill rises out of the button as it fades in, and goes back the same way. Reaching it changes its colour over the same time | At once |
| **Dictating** | One value, 0 to 1 | `c.motion`: the add button crosses to a red microphone, which breathes every 1.2 s while it listens | At once; the microphone is steady |
| **Reaction pills** | One value for each pill | A new pill grows from 0.6 over `c.springMotion`, `springy`, and is opaque by halfway. One that leaves shrinks and fades over `c.leaveMotion`, `easeLeave`. The line opens and closes like a fold on the same value. Your own tint changes over `c.motion` | At once |
| **Pins, all or the first two rows** | One value for the grid | Folds like a fold: the rows, the button and the chats below it move together, and the button's icon and label turn with them. A drag shows all the pins the same way | At once |
| **What a list is filtered by** (a chip in Search, a server in Channels) | One fade | As a view of Chats. The chips stay where they are and show the choice at once; typing a search does not fade | At once |
| **Pin drag** | The finger, then one value | The tile lifts to 1.05 over `c.motion`, `swift`, and follows the finger exactly. The others slide aside as in a reorder. Let go, it travels from the finger to its slot on `moveSpring` with the finger's speed while it shrinks back | It follows the finger; lift, slots and drop are at once |
| **Pane change** (another chat in a wide window) | One fade | The two chats cross over `c.motion`: `easeEnter` in, `easeLeave` out. The sidebar does not move. Never more than two are there | At once |
| **A face flying to or from the header** | The route's animation | The network's mark shrinks away at one corner of the face by halfway and grows at the other, since the header's lock has the lower right one | No flight |
| **Chat header** | How far messages have gone under it | From the page's colour to `surfaceContainer` over the first 16 dp, with what sits between it and the messages | The same: it follows the scroll |
| **The thread's word** | One value, 0 to 1 | The old word runs out to the right and the new one follows it from the left, on one smooth curve over 1.3 to 2.8 s by its length. [Below](#the-thread) | At once |
| **What a word does**, and a pluck | One clock | 2 to 3.4 s, once. Starts and ends exactly where the thread lies | Nothing |
| **The network switcher** | The marker's position, and how far it is taken up | The marker holds on to its network and gives up to 0.3 of the way to the next; past 0.64 of the finger's 54 dp it leaps there on a spring, and once let go it springs home with the finger's speed, a touch past its place. The name opens and the pill's width follow the marker. In hand, the marks near it grow by up to a fifth. Past the last network it stretches | A finger still moves the marker; the rest is at once |
| **A network's knot** | One value, 0 to 1 | Pulls tight, or comes loose, over 700 ms, `Curves.easeInOut` | At once |
| **Swiping a photo or video away** (the viewer) | The photo's place, in screen heights | Up or down, it follows the finger while the black and the controls fade by how far it has gone, so the chat shows through. Let go past a fifth of the screen, or flicked on at 600 dp a second, it leaves; otherwise, or flicked back, it returns. `pageSpring` with the finger's speed. A zoomed photo pans instead | The photo follows the finger, and is gone or back as it lifts |
| **Page open** | The route's animation | Fades in while it grows from 0.97, over 220 ms in and `c.motion` back | At once |
| **A shared post opening** | The route's animation | The viewer grows out of the card with `easeEnter` over 1.2 `c.motion`, and goes back into it over `c.motion`. Once another post is on screen, or the card has gone, it fades where it is | At once |
| **The next shared post** | The page's position | Follows the finger, then lands one page on or back on `pageSpring`. The wheel and arrows move one over `c.enterMotion`, `easeEnter`. The glow behind a reel holds still | The page follows the finger and lands as it lifts; a wheel or arrow moves at once |
| **Holding a reel** | One fade | The words and buttons go, and come back on letting go, over `c.motion` | At once |

Pressing something is not a change of this kind: ink ripples and M3's own state
layers keep their Material timing.

## The row swipe

A finger swipes a chat's row to run the action picked for that side. The code
is [`swipe_row.dart`](../ui/lib/src/features/inbox/presentation/swipe_row.dart).

**Arming.** The action arms at 48 dp, and lets go again at 40, so that a finger
that trembles at the edge does not rattle. Until then the strip is only a hint;
armed, it takes the primary colour as its icon comes up to full size.

**Letting go.** An armed action runs, unless the finger is on its way back at
300 dp a second: that is a change of mind. A flick of 900 dp a second runs it
from 24 dp on: the row goes out at the finger's speed until its action shows
whole, and turns back in one move. It never comes out on the other side.

**A row that leaves** (Archive, Low priority) stays open on its action, and the
list closes it like that. If it is still there after 600 ms, it goes back.

**What is felt.** One thud (`mediumImpact`) as the action arms, which promises
that letting go will do it, so letting go then is silent. A flick thuds as it is
let go. Backing out is a faint click (`selectionClick`), and so is arming the
gear, which only opens. The start, the give and the way back are never felt.
Flutter's `heavyImpact` is not used: on Android it is a weaker tick than
`mediumImpact`.

## A message coming in

In an open chat, someone else's message ticks once (`selectionClick`) as it
comes in, and up to three together tick once. Nothing else that fills the chat
is felt: the first load, older history, a catch-up after a gap, a message
written before the chat was opened or more than two minutes ago, or your own.
Tapping a chat ticks once, and nothing that loads after it ticks again.

## The bottom bar

The bar holds Search, Chats and Channels. Its marker's position, counted in
tabs from 0 to 2, is the one driver. The slots, icons, labels and page are all
functions of it, whoever moves it. The code is
[`tab_motion.dart`](../ui/lib/src/features/inbox/presentation/tab_motion.dart).

**The finger.** 64 dp of travel is one tab. The marker follows from where the
drag begins, after the touch slop. A mouse clicks a tab and does not drag. The
bar stays where it is while the page changes.

**The page.** One page is on screen at a time.

- The tab nearest the marker is the one that shows, so the page changes when
  the marker is halfway.
- Its opacity is `1 − 2 × distance`, where distance is how far the marker is
  from that tab, in tabs. It is full on the tab and nothing at the halfway
  point, which a moving marker only passes through.
- It moves 30 dp as it fades: out toward the side the marker leaves, and in
  from the side it comes to (M3 shared axis).
- Changing the tab clears the ticked chats, scrolls to the top and gives a
  tick. A finger that goes to another tab and back finds Chats in the view it
  left. Search starts afresh each time.
- Search's keyboard opens when the finger lets go there, not as the page passes
  under it. A tap opens it as the page comes in.

**Holding still.** A finger may stop at the halfway point, and the screen does
not stay empty under it. Once it has been still for 80 ms (within 4 dp), the
nearest page comes in fully on `fadeSpring`, wherever the marker is. It then
stays until the marker comes to rest on a tab or is 0.6 of a tab from it, past
halfway so that a trembling finger does not flick between two pages. There it
fades out on `fadeSpring`, the tab changes while nothing shows, and the page
under the marker comes in the same way. The sideways place still follows the
marker.

**Letting go.** Below 300 dp a second the marker goes to the nearest tab, so
the halfway point is the threshold. From 300 dp a second it goes on to the next
tab in the direction of the flick, and never more than one from where the
finger left it.

**Carry-over.** The marker leaves the finger at the finger's speed, on
`moveSpring`. A spring's first frame shows its starting place, which the finger
has already shown, so the settle starts one frame in; otherwise the marker
would stand still for a frame. At 8 ms a frame and up to 1000 dp a second, the
first frame after release is within 15% of the finger's speed, and no later
frame changes the speed by more than a quarter of it.

**Past the end.** A flick may take the marker past its tab, and a finger may
pull it past Search or Channels. It slows down smoothly over the last tenth of
a tab (about 5 dp), which stays inside the bar's 7 dp edge. Only the marker
goes past. The slots, labels and page are complete from the first time it
reaches the tab.

**Marker, slots, icons and labels.** How selected a slot is runs from 0 to 1 as
the marker comes within a tab of it. From that value:

- the slot's width goes from 38 dp to its label's width;
- the icon fills, takes its selected colour and moves from the middle of the
  slot to 14 dp in;
- the label fades in over the second half, when there is room for it;
- the divider beside Search is gone while the marker is halfway across it.

The marker itself runs straight between the resting places of two slots, so it
never doubles back while they change width.

**Tapping a tab.** The marker springs there with no speed of its own and does
not go past. Picking another tab on the way turns it round from where it is, at
the speed it has. Tapping the tab you are on rolls its list to the top over
`c.springMotion`, `easeEnter`.

**Catching it.** A finger that starts a drag during a change stops the marker
where it is seen, with the page as bright as it is, and moves both from there.
Letting go settles on a tab as usual, with the page fully shown.

**Search to Channels, and back.** A tap takes the marker over Chats, and Chats
never shows: Search is gone by the time the marker is halfway to Chats, and
Channels comes in from halfway past it. A finger dragged across does show
Chats. If the marker is caught, or Chats is tapped, while it is passing over,
Chats fades in where it is on `fadeSpring`. This and a finger that holds still
are the only times the page has a clock of its own, because the page would
otherwise stay empty.

**A pull or Back, to and from Search.** The pull drives the page, and the
marker goes with it.

- While the finger pulls, the marker stays on its tab, because the pull may yet
  be let go.
- One thud (`mediumImpact`) as the pull arms at 130 dp, or as a flick is let
  go, and a faint click for backing out, which takes 13 dp. Nothing is felt on
  the way there, or again as the page changes. Back ticks once instead.
- Once it is let go far or fast enough, the pull springs the rest of the way on
  `pageSpring`. The marker covers its own distance in the same proportion and
  lands on the same frame. From Channels it passes over Chats, which does not
  show.
- Back, and the arrow in Search, are the same change with no finger.
- One change of page at a time. From when the finger pulls until the page has
  landed, a tab that is picked and a finger on the bar are ignored. Back during
  a pull takes the page from the finger, which has to be put down again.
- Back while a tab is still coming in turns the marker round, back to the
  window Search was opened from.

**Reduced motion.** A tap, a release, a pull and Back all change the tab at
once. A finger on the bar still moves the marker, and the page changes when it
lets go. The thread still hangs under a pull, and opens or closes the search bar
at once.

## The thread

One thread runs across the top of the inbox. It underlines the view's name with
small loops, ties a word and ends in a loop round the account's picture. The
code is
[`thread_bar.dart`](../ui/lib/src/features/inbox/presentation/thread_bar.dart);
its shape is worked out in
[`thread_track.dart`](../ui/lib/src/features/inbox/presentation/thread_track.dart).

**It is one line.** It has one width and never fades, shrinks or breaks. What
leaves always runs out along itself. Letters lie over themselves the way a real
thread would.

**To Search and back.** The pull, or the marker when the bar is dragged, is the
driver. Under a finger the thread hangs up to 30 dp down and the view's name
stays perfectly still. Let go, the word unwinds to the right and round into the
outline of the search bar, and settles to `outlineVariant` over the last
quarter. The chevron turns into Back's arrow, wipes the name away and shows
the hint behind it. Everything lands with the page.

**Between Chats and Channels.** The view's name fades and moves with the page,
under a finger on the bottom bar too. The thread does not move.

**Words.** A word changes when Loom opens, or when someone comes back to it
after an hour, and never while they look at it. A finger on the page makes one
that is changing hurry to its end, and the page waits for it. A tap plucks the
thread as a string pinned at both ends. Several plucks add up, so that a new one
never makes it jump.

**Colours.** All of the account's networks, each once, in the order of the
colour wheel. One whose mark was changed for another picture, emoji or symbol
takes the colour that stands out most in that.

**Knots.** While a network is down, the logo takes the word's place in that
network's colour. Both its ends are pulled until it jams, as in the loading
animation when it fails, and the thread turns red on both its sides. A
tap opens the page that says what is wrong and puts it right.

### Adding a word

Add a line to `threadLines` in
[`thread_lines.dart`](../ui/lib/src/features/inbox/domain/thread_lines.dart):

```dart
Line("knit happens"),
Line("string theory", act: Act.hum),
Line.moment("happy friday", (m) => m.at.weekday == DateTime.friday),
Line.day("merry knitmas", days(12, 18, 12, 25)),
```

It may have 17 characters, of those on an English keyboard. A test checks that
all of them fit and can be tied. How often each comes up is at the top of
[`thread_dice.dart`](../ui/lib/src/features/inbox/domain/thread_dice.dart).

## What does not conform yet

#390 is the standing issue for animations that break the rule. When this was
last changed these were still open there: channels that change places inside a
server's card; and, in a chat, the corners of a bubble whose first reaction
arrives, the line that offers a failed reaction again, the mention list, and the
upload and error lines of the message bar, none of which have a motion of their
own. The table above is what each should become.

These have private times, and are not in the tables above:

- **Ghost Mode** (`ghost_ui.dart`): the pill, the header's tint, and the fade
  and mark on a chat's row, all over 220 ms. The pill should open and fade like
  a fold, the tint and the row should change over `c.motion` with `swift`, and
  the mark should come and go on the row's value.
