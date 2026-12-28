# Writing tests

A test earns its place when a plausible mistake in Loom makes it fail and
nothing else does. Each rule below has a counterexample from this repository's
history, with the commit that fixed it.

## See it fail

Break the code the test is about, run the test, and watch it go red. Flip a
condition or return early; it takes a minute. A test nobody has seen fail may
be checking nothing.

Do this once, by hand, for the test in front of you. Mutation testing never
runs in CI: it would rerun the suite for every small break it makes.

When a test goes red later, find out which side is wrong before editing it.
A contact's page once showed two controls called Chat, and the test was made
to agree ([`58ad7e63`](https://github.com/PetalNet/loom/commit/58ad7e63)):

```dart
// Wrong: the page broke "one way in", and the test signed it off.
check(find.text("Chat")).findsExactly(2);
```

The second Chat was the bug, reported later as #406. The right assertion was
the one the commit replaced:

```dart
check(find.text("Chat")).findsOne();
```

Work out the expected value by hand, too. An expectation computed by the
function under test agrees with whatever that function does.

## Test the app, not the repository

A unit test runs Loom's code and looks at what it does. It doesn't open
Markdown, source files, manifests or workflows. Such a test passes or fails on
how something is written, and depends on the folder it runs from.

```dart
// Wrong: a unit test that reads documentation.
final String sources = File("assets/SOURCES.md").readAsStringSync();
check(sources).contains("| `$name` |");
```

Some of those rules are worth enforcing. They belong in a check that says what
it is, which CI runs:

| Rule about | Goes in |
|---|---|
| Dart source | A rule in `tool/loom_lints`, an analyzer plugin. It shows in the editor and in `flutter analyze` |
| Assets, web pages, the Android manifest, examples in `docs/` | `ui/tool/check_assets.dart` |
| The committed icons | `ui/tool/check_icons.dart` |
| The CI workflow | `tool/check_load_workflow.dart` |

Write tools and checks in Dart. A lint rule is code, so it has unit tests, and
those give it made-up source:

```dart
Future<void> test_words_about_them() => reports("""
// No SnackBar here.
const a = "showToast";
""");
```

Where a rule doesn't fit, ignore it on that line and say why, as the dialogs
with `// ignore: loom_lints/shared_confirm` do.

**Data a test needs goes in the test.** The one exception is
`core/testdata/`: cases that the Rust core must agree on with the Dart app or
with a proposal in `docs/`, where a copy in each would drift apart. The
`test_files` lint reports a Dart test that opens any other file by a fixed path.
Files a test writes itself go in its own temporary folder.

A few scripts can't be imported, such as the service worker and those inside
`ui/web/*.html`. Their tests load the file to run it, and assert only on what
it does.

## Bring your own clock

Tests run at any hour, in any time zone. The offline preview puts its chats at
fixed times of today, so before about 9:30 they were later than the test's
"new" message, and the test failed only in the morning
([`a0f9724e`](https://github.com/PetalNet/loom/commit/a0f9724e), and the same
mistake again in
[`e7655b35`](https://github.com/PetalNet/loom/commit/e7655b35)).

```dart
// Wrong: which message is newest depends on when the test runs.
final session = MockLoom();
session.receive(room, "I'm at the fountain", DateTime.now());
```

Both fixes first bent the test: they moved the preview's messages to yesterday.
The next test had to know to do the same. **When a test is hard to write,
refactor the code under test**, here to ask a clock it can be given:

```dart
// Right, in the app: package:clock, which a test can set.
final now = clock.now();

// Right, in the test: every test starts on a Tuesday at two.
import "package:flutter_test/flutter_test.dart" hide setUp, test, testWidgets;
import "fixed_clock.dart";

session.receive(room, "I'm at the fountain", clock.now());
```

`ui/test/fixed_clock.dart` wraps `setUp`, `test` and `testWidgets`. For a later
time, use `withClock(Clock.fixed(start.add(...)), ...)`; in a widget test,
`pump` moves the clock. The `injected_clock` lint reports `DateTime.now()`.

The same goes for anything else a test would have to work around, such as
randomness, the network or a platform channel: pass it in.

## Wait for the event, not for a while

A sleep is a guess about someone else's machine. It fails on a slow one and
wastes time on a fast one
([`8333cfc5`](https://github.com/PetalNet/loom/commit/8333cfc5)).

```rust
// Wrong: hopes the member list has been asked for by then.
tokio::time::sleep(Duration::from_millis(200)).await;
sync_room(&server, &loom, "s2", zed_joins).await;

// Right: the mock server says when it has the request.
reached.notified().await;
sync_room(&server, &loom, "s2", zed_joins).await;
```

- **To hold a step back**, have the mock wait on a channel the test releases,
  not on a delay
  ([`84764e8a`](https://github.com/PetalNet/loom/commit/84764e8a)).
- **When everything is in memory**, `await pumpEventQueue()` in a Dart `test`
  lets pending work finish without a clock. In a widget test, `pump` moves a
  fake one.
- **To show that nothing happens**, first wait for something that comes after
  the point where it would have. A sleep followed by "still zero" also passes
  when the machine was only slow.

## Share nothing

Another test's leftovers must not reach yours. CI runs many of the UI's test
files in one process (`ui/tool/test_bundled.dart`), so that goes for other files
too: set things up in `setUp`, not in the body of `main`, which runs before any
test. `ui/test/flutter_test_config.dart` resets the queues the app itself keeps.

```dart
// Wrong: this registers the plugin for every file in the bundle.
void main() {
  AndroidFlutterLocalNotificationsPlugin.registerWith();

// Right: for this file's tests, and taken back after each.
setUp(() {
  AndroidFlutterLocalNotificationsPlugin.registerWith();
  addTearDown(() => FlutterLocalNotificationsPlatform.instance = _None());
});
```

`MatrixMockServer::new()` takes
its server from a pool, so a client left over from one test could still be
asking when the next one counted requests
([`743bca97`](https://github.com/PetalNet/loom/commit/743bca97),
[`283645bf`](https://github.com/PetalNet/loom/commit/283645bf)).

```rust
// Wrong for a test that counts requests: the server is reused.
let server = MatrixMockServer::new().await;

// Right: nobody else has this one's address.
let server = own_server().await;
```

Keep the server for the whole test. `_` drops it on the spot, and whether it
still answers is a race
([`9c2726d5`](https://github.com/PetalNet/loom/commit/9c2726d5)):

```rust
let (_, _, loom) = room(100, vec![]).await;       // wrong: already gone
let (_server, _, loom) = room(100, vec![]).await; // right
```

In Dart, put back whatever you replace (a channel handler, a platform instance,
the view's size) with `addTearDown`, on the line after you replace it. Give
each test its own temporary folder and delete it the same way. To look for
tests that lean on each other, shuffle them, within a file or across a bundle:

```bash
cd ui && flutter test --test-randomize-ordering-seed=random
cd ui && dart tool/test_bundled.dart 4 --test-randomize-ordering-seed=random
```

## Search for text that can't be there by chance

"The log doesn't contain the token" failed now and then because the SDK's test
token is `1234`, and so are some timestamps. "The sealed draft doesn't contain
`late`" failed when the ciphertext spelled it
([`8b4f9c70`](https://github.com/PetalNet/loom/commit/8b4f9c70)).

```rust
// Wrong: base64 can spell "late".
assert!(!sealed.to_string().contains("late"));

// Right: base64 has no spaces.
assert!(!sealed.to_string().contains("minutes late"));
```

An assertion that something is absent also passes when nothing was produced at
all. Assert first that the log, page or list has what it should.

## One behaviour each

Name the test after one thing the user would notice, and stop once it's shown.
One test of a contact's page ran to nearly 200 lines, with this name:

```dart
// Wrong: a failure in the first step hides the other seven.
testWidgets(
  "contact page deduplicates phone channels, toggles Ghost without snackbar, "
  "and confirms unlink", …

// Right: a shared open(), and a test for each.
testWidgets("copies the number in place, with no snackbar", …
testWidgets("unlinks a network only after a yes", …
```

An "and" in the name usually means two tests. Length alone doesn't: a test that
follows one gesture frame by frame, or one long table of cases, is still one
behaviour.

Test at the lowest level that can show the mistake. If a plain function has the
rule, call the function; don't open a page to reach it.

## Make sure it runs

CI runs what `.github/workflows/ci.yml` names, not whatever looks like a test. A
new crate, package or folder of tests has to be added there. Check that the
count in the job's log went up.

A test that skips itself when a tool is missing is green without having run.
Let it fail instead, and say what to install, as `tool/test_media_drafts.mjs`
does for Chrome.
