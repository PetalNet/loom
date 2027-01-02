// Shared reels, posts and stories (docs/shared-posts.md, step 1): the cards,
// both viewers, the feed and what they ask of nobody but the chat server.
import "dart:io";

import "package:checks/checks.dart";
import "package:flutter/gestures.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart" hide setUp, test, testWidgets;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:http/http.dart" as http;
import "package:loom_ui_shell/src/features/conversation/data/event_cache.dart";
import "package:loom_ui_shell/src/features/conversation/domain/photo_stack.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_menu.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/shares/presentation/share_card.dart";
import "package:loom_ui_shell/src/features/shares/presentation/share_viewer.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:video_player_platform_interface/video_player_platform_interface.dart";

import "fixed_clock.dart";
import "player_fake.dart";

const _launcher = MethodChannel("plugins.flutter.io/url_launcher");

/// The chat server, and what else was asked for.
class _Account extends MockLoom {
  final forwarded = <(String item, String to)>[];
  final previewed = <String>[];
  int paged = 0;

  @override
  Future<LinkPreview?> linkPreview({
    required http.Client client,
    required String url,
    String? shown,
  }) {
    previewed.add(url);
    return super.linkPreview(client: client, url: url, shown: shown);
  }

  @override
  Future<void> forward({
    required String roomId,
    required String itemId,
    required String toRoom,
  }) async => forwarded.add((itemId, toRoom));

  @override
  Future<bool> paginateBack({required String roomId, required int count}) {
    // More than the chat shows, so older history stays to be asked for.
    return Future.syncValue(++paged > 40);
  }
}

/// Counts whoever opens a connection of their own.
final class _NoWeb extends HttpOverrides {
  int asked = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    asked++;
    return super.createHttpClient(context);
  }
}

/// Says how loud each video was told to be.
class _Player extends FakePlayer {
  final volumes = <double>[];
  final speeds = <double>[];
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async =>
      speeds.add(speed);

  @override
  Future<void> setVolume(int playerId, double volume) async =>
      volumes.add(volume);
}

/// A clip this device cannot decode.
class _Broken extends FakePlayer {
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) =>
      Stream.error(PlatformException(code: "VideoError", message: "no codec"));
}

void main() {
  late _Account account;
  late _Player player;
  late List<String> launched;
  late _NoWeb web;

  const phone = Size(420, 900);
  const narrow = Size(900, 800);
  const wide = Size(1400, 900);

  setUp(() {
    player = _Player();
    launched = [];
    web = _NoWeb();
    HttpOverrides.global = web;
    addTearDown(() => HttpOverrides.global = null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_launcher, (call) async {
          if (call.method == "launch") {
            launched.add((call.arguments as Map)["url"] as String);
          }
          return true;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_launcher, null),
    );
  });

  Future<void> open(
    WidgetTester t, {
    Size size = phone,
    bool still = false,
  }) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    account = _Account()..addShares();
    final Contact robin = account.book.contacts.firstWhere(
      (p) => p.id == "robin",
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(account)],
        child: MaterialApp(
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(disableAnimations: still),
            child: child!,
          ),
          home: Conversation(
            person: robin,
            initialRoom: robin.routes.last.roomId,
          ),
        ),
      ),
    );
    await settle(t);
  }

  final Finder viewer = find.byType(ShareViewer);
  Finder card(String id) => find.byWidgetPredicate(
    (w) => w is ShareCard && w.event.id == id,
    description: "the card of $id",
  );
  Finder inViewer(Finder f) => find.descendant(of: viewer, matching: f);
  // By its tooltip over a picture, by its name under a post.
  Finder button(String name) => inViewer(
    find.byWidgetPredicate(
      (w) => w is Tooltip && w.message == name || w is Text && w.data == name,
      description: "the $name button",
    ),
  );
  Finder words(String text) => inViewer(find.textContaining(text));

  Future<void> show(WidgetTester t, String id) async {
    await t.scrollUntilVisible(
      card(id),
      200,
      scrollable: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.up,
      ),
    );
    await t.ensureVisible(card(id));
    await settle(t);
  }

  Future<void> view(WidgetTester t, String id) async {
    await show(t, id);
    await t.tap(card(id));
    await settle(t);
  }

  Future<void> swipeToOlder(WidgetTester t) async {
    await t.fling(viewer, const Offset(0, 300), 1500);
    await settle(t);
  }

  testWidgets("a reel's card is a tall poster with a play button", (t) async {
    await open(t);
    await show(t, "share-reel");
    final Size size = t.getSize(card("share-reel"));
    check(size.width / size.height).isCloseTo(9 / 16, .01);
    check(find.descendant(of: card("share-reel"), matching: find.text("Reel")))
        .findsOne();
    check(find.textContaining("facebook.com")).findsNothing();
    check(find.text("this is so you", findRichText: true)).findsOne();
  });

  testWidgets("a reel that was not downloaded has no play button", (t) async {
    await open(t);
    Finder play(String id) => find.descendant(
      of: card(id),
      matching: find.byIcon(Symbols.play_arrow_rounded),
    );
    await show(t, "share-reel");
    check(play("share-reel")).findsOne();
    await show(t, "share-poster");
    check(play("share-poster")).findsNothing();
  });

  testWidgets("a post's card keeps its shape, to 3:4 at the tallest", (
    t,
  ) async {
    await open(t);
    await show(t, "share-old-post");
    final Size picture = t.getSize(
      find.descendant(
        of: card("share-old-post"),
        matching: find.byType(SharePoster),
      ),
    );
    check(picture.width / picture.height).isCloseTo(4 / 5, .01);
    check(
      t
          .widget<Text>(
            find.descendant(
              of: card("share-old-post"),
              matching: find.textContaining("Slow morning"),
            ),
          )
          .maxLines,
    ).equals(4);
  });

  testWidgets("a video post says how long it is", (t) async {
    await open(t);
    await show(t, "share-video-post");
    check(
      find.descendant(
        of: card("share-video-post"),
        matching: find.text("0:14"),
      ),
    ).findsOne();
  });

  testWidgets("a story says it was sent", (t) async {
    await open(t);
    await show(t, "share-story");
    check(find.text("Sent a story")).findsOne();
  });

  testWidgets("the bubble's corners cut nothing off a story's line", (t) async {
    await open(t);
    await show(t, "share-story");
    final Iterable<ClipRRect> clips = t.widgetList<ClipRRect>(
      find.ancestor(
        of: find.text("Sent a story"),
        matching: find.byType(ClipRRect),
      ),
    );
    check(clips.where((c) => c.clipBehavior != Clip.none)).isEmpty();
  });

  testWidgets("a reply to your story sits above the reply's words", (t) async {
    await open(t);
    await show(t, "share-story-reply");
    final Offset note = t.getTopLeft(find.text("Replied to your story"));
    final Offset reply = t.getTopLeft(
      find.text("where is that?", findRichText: true),
    );
    check(reply.dy).isGreaterThan(note.dy);
  });

  test("shares sent together do not stack into one bubble", () {
    final account = MockLoom()..addShares();
    final Contact robin = account.book.contacts.firstWhere(
      (p) => p.id == "robin",
    );
    Event photo(String id, {SharedPost? share}) => Event(
      id: id,
      roomId: robin.routes.first.roomId,
      body: "",
      time: start,
      delivery: Delivery.received,
      share: share,
      media: MediaInfo(
        source: "brick",
        filename: "brick.jpg",
        mimetype: "image/jpeg",
        size: BigInt.one,
      ),
    );
    const share = SharedPost(kind: ShareKind.post);
    check(stacksWith(photo("a"), photo("b"))).isTrue();
    check(stacksWith(photo("a"), photo("b", share: share))).isFalse();
    check(stacksWith(photo("a", share: share), photo("b"))).isFalse();
  });

  test("a share is still one after the chat is cached", () {
    final event = Event(
      id: "a",
      roomId: "!r:example.org",
      body: "",
      time: start,
      delivery: Delivery.received,
      share: const SharedPost(
        kind: ShareKind.reel,
        url: "https://www.instagram.com/reel/EXAMPLE/",
        caption: "c",
        words: "w",
      ),
    );
    check(eventFromJson(eventToJson(event)).share).equals(event.share);
  });

  for (final (String name, Size size) in [
    ("a phone", phone),
    ("a narrow window", narrow),
    ("a wide window", wide),
  ]) {
    testWidgets("on $name a reel has who sent it, Send and Open, and no more", (
      t,
    ) async {
      await open(t, size: size);
      await view(t, "share-reel");
      check(words("From Robin")).findsOne();
      check(words("last swim of the year")).findsOne();
      check(button("Send")).findsOne();
      check(button("Open")).findsOne();
      for (final absent in ["Like", "Comments", "Repost", "Save"]) {
        check(button(absent)).findsNothing();
      }
    });

    testWidgets("on $name a post's picture keeps its shape", (t) async {
      await open(t, size: size);
      await view(t, "share-old-post");
      final Size picture = t.getSize(inViewer(find.byType(SharePoster)).first);
      check(picture.width / picture.height).isCloseTo(4 / 5, .01);
      check(words("Slow morning")).findsOne();
      check(button("Save")).findsNothing();
    });
  }

  testWidgets("on a short screen a post still fits, its shape kept", (t) async {
    await open(t);
    await view(t, "share-old-post");
    t.view.physicalSize = const Size(800, 390);
    await settle(t);
    final Size picture = t.getSize(inViewer(find.byType(SharePoster)).first);
    check(picture.width / picture.height).isCloseTo(4 / 5, .01);
    check(button("Send")).findsOne();
    check(t.takeException()).isNull();
  });

  testWidgets("a wide window puts a post's words beside its picture", (
    t,
  ) async {
    await open(t, size: wide);
    await view(t, "share-old-post");
    check(
      t.getTopLeft(words("Slow morning")).dx,
    ).isGreaterThan(t.getTopRight(inViewer(find.byType(SharePoster)).first).dx);
  });

  testWidgets("a narrow window puts a post's words under its picture", (
    t,
  ) async {
    await open(t, size: narrow);
    await view(t, "share-old-post");
    check(t.getTopLeft(words("Slow morning")).dy).isGreaterThan(
      t.getBottomLeft(inViewer(find.byType(SharePoster)).first).dy,
    );
  });

  testWidgets("Open opens the post, and nothing before it did", (t) async {
    await open(t);
    await view(t, "share-reel");
    for (var i = 0; i < 5; i++) {
      await swipeToOlder(t);
    }
    check(launched).isEmpty();
    check(account.previewed).isEmpty();
    check(web.asked).equals(0);
    await t.tap(button("Open"));
    await settle(t);
    check(launched).deepEquals(["https://www.instagram.com/p/EXAMPLE1/"]);
  });

  testWidgets("Send forwards through Loom's picker, over the viewer", (
    t,
  ) async {
    await open(t);
    await view(t, "share-reel");
    await t.tap(button("Send"));
    await settle(t);
    await t.tap(find.text("Theo Ellis").hitTestable());
    await settle(t);
    await t.tap(find.byWidgetPredicate((w) => w is FilledButton).hitTestable());
    await settle(t);
    check(account.forwarded.map((f) => f.$1)).deepEquals(["share-reel"]);
    check(viewer).findsOne();
  });

  testWidgets("pulling down reaches older shares across both networks", (
    t,
  ) async {
    await open(t);
    await view(t, "share-reel");
    check(words("last swim")).findsOne();
    await swipeToOlder(t);
    // The Instagram reel: the story and the reply to one are not in the feed.
    check(words("last swim")).findsNothing();
    check(button("Open")).findsOne();
    await swipeToOlder(t);
    check(words("Opening the kiln")).findsOne();
    await swipeToOlder(t);
    check(words("Slow morning")).findsOne();
  });

  testWidgets("the arrow that would do nothing is not there", (t) async {
    await open(t, size: wide);
    await view(t, "share-reel");
    check(button("Next")).findsNothing();
    check(button("Previous")).findsOne();
    for (var i = 0; i < 3; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await settle(t);
    }
    check(words("Slow morning")).findsOne();
    check(button("Next")).findsOne();
    check(button("Previous")).findsNothing();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(t);
    check(words("Opening the kiln")).findsOne();
  });

  testWidgets("one turn of the wheel moves one item", (t) async {
    await open(t, size: wide);
    await view(t, "share-reel");
    final mouse = TestPointer(1, PointerDeviceKind.mouse)
      ..hover(t.getCenter(viewer));
    for (var i = 0; i < 6; i++) {
      await t.sendEventToBinding(mouse.scroll(const Offset(0, -120)));
      await t.pump(const Duration(milliseconds: 40));
    }
    await settle(t);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settle(t);
    // Two on from the first: one for the wheel, one for the key.
    check(words("Opening the kiln")).findsOne();
  });

  testWidgets("older history is asked for as the end comes near", (t) async {
    await open(t);
    await view(t, "share-reel");
    final int asked = account.paged;
    await swipeToOlder(t);
    check(account.paged).equals(asked);
    await swipeToOlder(t);
    check(account.paged).isGreaterThan(asked);
  });

  testWidgets("a story opens by itself", (t) async {
    await open(t, size: wide);
    await view(t, "share-story");
    check(button("Open")).findsOne();
    check(button("Previous")).findsNothing();
    check(button("Next")).findsNothing();
  });

  testWidgets("a short upward flick brings the newer reel into view", (
    t,
  ) async {
    await open(t);
    await view(t, "share-reel");
    await swipeToOlder(t);
    check(words("last swim")).findsNothing();
    await t.fling(viewer, const Offset(0, -86), 1050);
    await settle(t);
    check(words("last swim")).findsOne();
  });
  testWidgets("edge hold doubles speed and releasing restores playback", (
    t,
  ) async {
    await open(t);
    await view(t, "share-reel");
    final TestGesture finger = await t.startGesture(const Offset(38, 410));
    await t.pump(const Duration(milliseconds: 650));
    check(player.speeds.last).equals(2);
    check(find.text("2×")).findsOne();
    await finger.up();
    await settle(t);
    check(player.speeds.last).equals(1);
    check(find.text("2×")).findsNothing();
  });
  testWidgets(
    "the progress rail seeks on tap and commits just the final drag position",
    (t) async {
      await open(t);
      await view(t, "share-reel");
      final Rect rail = t.getRect(
        inViewer(find.byType(LinearProgressIndicator)).last,
      );
      Offset at(double fraction) =>
          Offset(rail.left + fraction * rail.width, rail.bottom - 14);
      await t.tapAt(at(.25));
      await settle(t);
      check(player.at).equals(const Duration(seconds: 15));
      final TestGesture finger = await t.startGesture(at(.1));
      await finger.moveTo(at(.45));
      await finger.moveTo(at(.8));
      await t.pump();
      check(player.at).equals(const Duration(seconds: 15));
      await finger.up();
      await settle(t);
      check(player.at).equals(const Duration(seconds: 48));
    },
  );

  testWidgets("a reel plays silent", (t) async {
    await open(t);
    await view(t, "share-reel");
    check(player.calls).contains("play");
    check(player.volumes).isNotEmpty();
    check(player.volumes).every((v) => v.equals(0));
  });

  testWidgets("sound once on stays on until the viewer closes", (t) async {
    await open(t);
    await view(t, "share-reel");
    await t.tap(button("Turn sound on"));
    await settle(t);
    check(player.volumes.last).equals(1);
    await swipeToOlder(t);
    await t.fling(viewer, const Offset(0, -300), 1500);
    await settle(t);
    check(player.volumes.last).equals(1);
    await t.tap(button("Close"));
    await settle(t);
    await view(t, "share-reel");
    check(player.volumes.last).equals(0);
  });

  testWidgets("a video that cannot play has no sound button", (t) async {
    await open(t);
    _Broken();
    await view(t, "share-reel");
    check(button("Turn sound on")).findsNothing();
    check(button("Close")).findsOne();
  });

  testWidgets("a video in a post plays silent, even with sound on", (t) async {
    await open(t);
    await view(t, "share-reel");
    await t.tap(button("Turn sound on"));
    await settle(t);
    await swipeToOlder(t);
    player.volumes.clear();
    await swipeToOlder(t);
    check(player.volumes).isNotEmpty();
    check(player.volumes).every((v) => v.equals(0));
    check(button("Turn sound off")).findsNothing();
  });

  testWidgets("a tap pauses a reel", (t) async {
    await open(t);
    await view(t, "share-reel");
    player.calls.clear();
    await t.tapAt(t.getCenter(viewer));
    await settle(t);
    check(player.calls).contains("pause");
  });

  testWidgets("Reply closes the viewer and answers that message", (t) async {
    await open(t);
    await view(t, "share-reel");
    await t.tap(inViewer(find.text("Reply to Robin")));
    await settle(t);
    check(viewer).findsNothing();
    check(find.byTooltip("Cancel reply")).findsOne();
  });

  testWidgets("an emoji on the reply bar reacts in the chat", (t) async {
    await open(t);
    await view(t, "share-reel");
    await t.tap(inViewer(find.text("❤️")));
    await settle(t);
    check(viewer).findsOne();
    check(
      t
          .widget<IconButton>(
            find.ancestor(
              of: inViewer(find.text("❤️")),
              matching: find.byType(IconButton),
            ),
          )
          .isSelected,
    ).equals(true);
  });

  testWidgets("holding a card lifts its name, not an empty bubble", (t) async {
    await open(t);
    await show(t, "share-story");
    await t.longPress(card("share-story"));
    await settle(t);
    check(find.widgetWithText(PlainBubble, "Story")).findsOne();
  });

  testWidgets("Escape closes the viewer", (t) async {
    await open(t);
    await view(t, "share-reel");
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    check(viewer).findsNothing();
  });

  // The page as it is drawn, wherever the route has put it.
  Rect drawn(WidgetTester t) {
    final RenderBox box = t.renderObject(
      find.ancestor(of: viewer, matching: find.byType(ClipRRect)).last,
    );
    return box.localToGlobal(Offset.zero) & box.size;
  }

  // Taps the card and stops at the viewer's first frame: a message row waits
  // a moment for a second tap before the first one counts.
  Future<void> tapCard(WidgetTester t, String id) async {
    await t.tap(card(id));
    for (var i = 0; i < 100 && viewer.evaluate().isEmpty; i++) {
      await t.pump(const Duration(milliseconds: 8));
    }
  }

  testWidgets("opening grows out of the card, with no step", (t) async {
    await open(t);
    await show(t, "share-reel");
    final Rect from = t.getRect(card("share-reel"));
    await tapCard(t, "share-reel");
    Rect last = drawn(t);
    // The route's first visible frame is already a few milliseconds in.
    check((last.center - from.center).distance).isLessThan(40);
    check(last.width - from.width).isLessThan(60);
    for (var i = 0; i < 40; i++) {
      await t.pump(const Duration(milliseconds: 8));
      final Rect now = drawn(t);
      check(now.width).isGreaterOrEqual(last.width);
      // The fastest an ease-out goes: three times the average.
      check(now.height - last.height).isLessThan(900 * 3 * 8 / 216);
      last = now;
    }
    check(last).equals(Offset.zero & phone);
    await settle(t);
  });

  testWidgets("closing returns to the card", (t) async {
    await open(t);
    await view(t, "share-reel");
    final Rect to = t.getRect(card("share-reel"));
    await t.tap(button("Close"));
    await t.pump();
    Rect last = drawn(t);
    while (viewer.evaluate().isNotEmpty) {
      last = drawn(t);
      await t.pump(const Duration(milliseconds: 8));
    }
    check((last.center - to.center).distance).isLessThan(40);
  });

  testWidgets("with another post on screen, closing fades where it is", (
    t,
  ) async {
    await open(t);
    await view(t, "share-reel");
    await swipeToOlder(t);
    await t.tap(button("Close"));
    await t.pump();
    await t.pump(const Duration(milliseconds: 90));
    check(drawn(t)).equals(Offset.zero & phone);
    await settle(t);
  });

  testWidgets("with reduced motion the viewer is there and gone at once", (
    t,
  ) async {
    await open(t, still: true);
    await show(t, "share-reel");
    await tapCard(t, "share-reel");
    check(drawn(t)).equals(Offset.zero & phone);
    await t.tap(button("Close"));
    await t.pump();
    await t.pump();
    check(viewer).findsNothing();
    await settle(t);
  });

  testWidgets("with reduced motion a swipe lands as the finger lifts", (
    t,
  ) async {
    await open(t, still: true);
    await view(t, "share-reel");
    await t.fling(viewer, const Offset(0, 300), 1500);
    await t.pump();
    await t.pump();
    final ScrollPosition pages = t
        .state<ScrollableState>(inViewer(find.byType(Scrollable)).first)
        .position;
    check(pages.pixels).equals(pages.viewportDimension);
    await settle(t);
  });
}

/// A video that loops never settles: step long enough for any change.
Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
  // Reading a picture's colours gives up after five seconds, which a test's
  // clock has to reach.
  await t.pump(const Duration(seconds: 6));
}
