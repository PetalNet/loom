import "dart:async";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart";
import "package:flutter/gestures.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/domain/photo_stack.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_arrival.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/photo_stack.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/tapback.dart"
    show TapbackRetry;
import "package:loom_ui_shell/src/features/conversation/presentation/time_reveal.dart";
import "package:loom_ui_shell/src/features/media/presentation/lightbox.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

/// The chat's messages, which a test adds to as if they came in.
class _Feed extends Notifier<IList<Event>> {
  new(this._seed);
  final IList<Event> _seed;

  @override
  IList<Event> build() => _seed;
  void show(List<Event> events) => state = events.toIList();
}

final _feed = NotifierProvider<_Feed, IList<Event>>(
  () => _Feed(const IListConst([])),
);

const _agent = "@marquee:example.org";

class _Loom extends MockLoom {
  new()
    : super(
        agents: true,
        dmUsers: const {"!marquee-discord:example.org": _agent},
      );

  /// The reactions tried again: the message, and the emoji.
  final tried = <(String, String)>[];

  /// When set, holds [mediaBytes] until completed so a test can observe the
  /// placeholder before the photo's bytes arrive.
  Completer<void>? mediaGate;

  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) async {
    if (mediaGate case final gate?) await gate.future;
    return await super.mediaBytes(
      source: source,
      width: width,
      height: height,
      cancellation: cancellation,
    );
  }

  @override
  Future<void> retryReaction({
    required String roomId,
    required String itemId,
    required String key,
  }) async => tried.add((itemId, key));
}

/// #399: photos sent close together draw as one stack, as in Beeper; photos
/// sent apart stay separate messages.
void main() {
  final session = _Loom();
  final Contact person = session.book.contacts.firstWhere(
    (p) => p.id == "ines",
  );
  final String room = person.routes.first.roomId;
  final start = DateTime(2026, 3, 4, 10);
  Event event(
    String id,
    int seconds, {
    bool photo = true,
    String? caption,
    ReplyQuote? reply,
    bool own = false,
    String sender = "@tester:example.org",
    Delivery? delivery,
    String kind = "text",
    Map<String, List<String>> reactions = const {},
    String? unsized,
  }) => Event(
    id: id,
    roomId: room,
    eventId: id,
    body: id,
    time: start.add(Duration(seconds: seconds)),
    delivery: delivery ?? (own ? Delivery.sent : Delivery.received),
    media: photo
        ? MediaInfo(
            source:
                unsized ??
                MockLoom.photos.keys.elementAt(
                  seconds % MockLoom.photos.length,
                ),
            filename: "$id.jpg",
            mimetype: "image/jpeg",
            width: unsized == null ? 512 : null,
            height: unsized == null ? 512 : null,
            caption: caption,
          )
        : null,
    reply: reply,
    sender: own ? "@me:example.org" : sender,
    kind: kind,
    readers: [],
    reactions: reactions,
    myReactions: {},
    tapbacks: {},
  );

  group("which photos stack", () {
    test("photos seconds apart stack; a minute or more apart do not", () {
      check(photoStacks([event("a", 0), event("b", 5), event("c", 40)]))
          .deepEquals({0: 3});
      check(photoStacks([event("a", 0), event("b", 60)])).isEmpty();
      // Consecutive, yet sent an hour apart.
      check(photoStacks([event("a", 0), event("b", 3600)])).isEmpty();
    });

    test("a text, another sender or another side ends the stack", () {
      check(
        photoStacks([
          event("a", 0),
          event("b", 2),
          event("text", 4, photo: false),
          event("c", 6),
        ]),
      ).deepEquals({0: 2});
      check(
        photoStacks([
          event("a", 0),
          event("b", 2, sender: "@other:example.org"),
        ]),
      ).isEmpty();
      check(photoStacks([event("a", 0), event("b", 2, own: true)])).isEmpty();
    });

    test("a caption or a reply on the first photo is the whole stack's", () {
      const reply = ReplyQuote(eventId: "x", body: "hello");
      check(
        photoStacks([
          event("a", 0, caption: "The pier", reply: reply),
          event("b", 2),
          event("c", 4),
        ]),
      ).deepEquals({0: 3});
      // Some bridges repeat the reply on every photo.
      check(
        photoStacks([event("a", 0, reply: reply), event("b", 2, reply: reply)]),
      ).deepEquals({0: 2});
      // A second caption is a second message.
      check(
        photoStacks([
          event("a", 0, caption: "The pier"),
          event("b", 2),
          event("c", 4, caption: "The boats"),
          event("d", 6),
        ]),
      ).deepEquals({0: 2, 2: 2});
    });

    test("a later caption, a later reply or a failed send ends the stack", () {
      check(photoStacks([event("a", 0), event("b", 2, caption: "The pier")]))
          .isEmpty();
      check(
        photoStacks([
          event("a", 0),
          event(
            "b",
            2,
            reply: const ReplyQuote(eventId: "a", body: "photo"),
          ),
        ]),
      ).isEmpty();
      check(
        photoStacks([
          event("a", 0, own: true),
          event("b", 2, own: true, delivery: Delivery.failed),
          event("c", 4, own: true),
          event("d", 6, own: true),
        ]),
      ).deepEquals({2: 2});
    });

    test("a sticker is not a photo, and never joins or starts a stack", () {
      check(
        photoStacks([
          event("a", 0, kind: "sticker"),
          event("b", 2, kind: "sticker"),
        ]),
      ).isEmpty();
      check(
        photoStacks([
          event("a", 0),
          event("b", 2),
          event("c", 4, kind: "sticker"),
          event("d", 6),
        ]),
      ).deepEquals({0: 2});
    });

    test("photos either side of midnight do not stack", () {
      final int late = DateTime(
        2026,
        3,
        4,
        23,
        59,
        50,
      ).difference(start).inSeconds;
      check(photoStacks([event("a", late), event("b", late + 20)])).isEmpty();
    });
  });

  group("layout", () {
    test("every count fills the width with no overlap", () {
      for (final count in [2, 3, 4, 5, 9]) {
        final List<Rect> cells = stackLayout(count, 300);
        check(cells.length).equals(count > stackShown ? stackShown : count);
        for (final (i, a) in cells.indexed) {
          check(a.left).isGreaterOrEqual(0);
          check(a.right).isLessOrEqual(300.001);
          for (final Rect b in cells.skip(i + 1)) {
            check(a.overlaps(b)).isFalse();
          }
        }
        check(cells.map((r) => r.right).reduce((a, b) => a > b ? a : b))
            .isCloseTo(300, .001);
      }
    });
  });

  Future<void> show(
    WidgetTester t,
    List<Event> events, {
    Size size = const Size(440, 800),
    bool agent = false,
  }) async {
    await t.binding.setSurfaceSize(size);
    addTearDown(() => t.binding.setSurfaceSize(null));
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(session),
          _feed.overrideWith(() => _Feed(events.toIList())),
          mergedConversationProvider(
            session,
            person.id,
          ).overrideWith((ref) => AsyncData(ref.watch(_feed))),
        ],
        child: MaterialApp(
          home: Conversation(
            person: agent
                ? person.copyWith(agent: true, kind: Kind.agents)
                : person,
            initialRoom: room,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  /// More messages come in to the open chat.
  void arrive(WidgetTester t, List<Event> events) =>
      ProviderScope.containerOf(t.element(find.byType(Conversation)))
          .read(_feed.notifier)
          .show(events);

  final Finder cells = find.descendant(
    of: find.byType(PhotoStack),
    matching: find.byType(MediaView),
  );

  /// [e] with a reaction of yours that [step] says how far it got.
  Event reacted(Event e, Tapback step) => e.copyWith(
    reactions: {
      "👍": ["@me:example.org"],
    },
    tapbacks: {"👍": step},
  );
  const failed = Tapback(step: "failed", retry: false);
  const stuck = Tapback(step: "sent", retry: true);

  for (final (String name, Tapback step, String line) in [
    ("failed", failed, "Tap to retry"),
    ("can be sent again", stuck, "Retry"),
  ]) {
    for (final on in ["a", "c"]) {
      testWidgets(
        "a reaction that $name on photo $on of a stack is tried again "
        "there",
        (t) async {
          session.tried.clear();
          await show(t, [
            for (final (i, id) in ["a", "b", "c"].indexed)
              if (id == on)
                reacted(event(id, i * 3), step)
              else
                event(id, i * 3),
          ]);
          check(find.byType(PhotoStack).evaluate()).length.equals(1);
          await t.tap(find.text(line));
          await t.pumpAndSettle();
          check(session.tried).deepEquals([(on, "👍")]);
        },
      );
    }
  }

  testWidgets("only a failed reaction shows Retry, on any message", (t) async {
    session.tried.clear();
    const sent = Tapback(step: "sent", retry: false);
    await show(t, [
      reacted(event("a", 0), sent),
      event("b", 3),
      event("text", 200, photo: false),
    ]);
    check(find.byType(TapbackRetry).evaluate()).isEmpty();
    arrive(t, [
      event("a", 0),
      reacted(event("text", 200, photo: false), failed),
    ]);
    await t.pumpAndSettle();
    await t.tap(find.text("Tap to retry"));
    await t.pumpAndSettle();
    check(session.tried).deepEquals([("text", "👍")]);
  });

  testWidgets("three photos sent together are one stack", (t) async {
    await show(t, [
      event("hello", 0, photo: false),
      event("a", 100),
      event("b", 103),
      event("c", 106),
    ]);
    check(find.byType(PhotoStack).evaluate()).length.equals(1);
    check(
      find
          .descendant(
            of: find.byType(PhotoStack),
            matching: find.byType(MediaView),
          )
          .evaluate(),
    ).length.equals(3);
    // No photo is also drawn on its own.
    check(find.byType(MediaView).evaluate()).length.equals(3);
    // Less room than three tiles: the stack is no taller than it is wide.
    final Size size = t.getSize(find.byType(PhotoStack));
    check(size.height).isLessOrEqual(size.width);
  });

  testWidgets("photos take the corners of the run they are in", (t) async {
    const round = Radius.circular(20);
    const tucked = Radius.circular(6);
    const inner = Radius.circular(4);
    for (final own in [false, true]) {
      BorderRadius grouped({required Radius side, required Radius far}) => own
          ? BorderRadius.horizontal(left: far, right: side)
          : BorderRadius.horizontal(left: side, right: far);
      await show(t, [
        event("hello", 0, photo: false, own: own),
        event("a", 100, own: own),
        // A stack of two between messages.
        event("b", 200, own: own),
        event("c", 203, own: own),
        event("bye", 290, photo: false, own: own),
      ]);
      BorderRadiusGeometry clip(Finder photo) => t
          .widget<ClipRRect>(
            find.ancestor(of: photo, matching: find.byType(ClipRRect)).first,
          )
          .borderRadius;
      final Finder lone = find.byWidgetPredicate(
        (w) => w is MediaView && w.media.filename == "a.jpg",
      );
      check(
        because: "own: $own",
        t.widget<MediaView>(lone).corners,
      ).equals(grouped(side: tucked, far: round));
      check(because: "own: $own", clip(cells.first)).equals(
        BorderRadius.horizontal(left: own ? round : tucked, right: inner),
      );
      check(because: "own: $own", clip(cells.last)).equals(
        BorderRadius.horizontal(left: inner, right: own ? tucked : round),
      );
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets("agent photos leave my outgoing caption in its regular bubble", (
    t,
  ) async {
    await show(t, [
      event("one", 2, caption: "My photo", own: true),
    ], agent: true);
    final Rect caption = t.getRect(
      find.text("My photo", findRichText: true).first,
    );
    final Rect image = t.getRect(find.byType(MediaView).first);
    check(caption.left).isGreaterThan(image.left);
  });

  testWidgets(
    "agent photos stand alone, with captions below single images and stacks",
    (t) async {
      for (final stacked in [false, true]) {
        await show(t, [
          event("prompt", 0, photo: false, own: true),
          event("one", 2, caption: "The pier", sender: _agent),
          if (stacked) event("two", 3, sender: _agent),
        ], agent: true);
        final Finder caption = find.text("The pier", findRichText: true).first;
        final Rect image = t.getRect(
          find.byType(stacked ? PhotoStack : MediaView).first,
        );
        check(t.getRect(caption).top).isGreaterThan(image.bottom);
        check(t.getRect(caption).left).isCloseTo(image.left, .01);
        final Finder bubble = find
            .ancestor(
              of: caption,
              matching: find.byWidgetPredicate(
                (w) =>
                    w is Container &&
                    w.decoration is BoxDecoration &&
                    (w.decoration! as BoxDecoration).borderRadius != null,
              ),
            )
            .first;
        check((t.widget<Container>(bubble).decoration! as BoxDecoration).color)
            .isNull();
        await t.pumpWidget(const SizedBox());
      }
    },
  );

  testWidgets("a caption sits under its photo, which keeps its own shape", (
    t,
  ) async {
    final Event square = event("a", 0, caption: "The pier");
    for (final (int w, int h) in [(512, 512), (300, 650), (640, 360)]) {
      // The sender's size stands until the photo loads.
      await show(t, [
        square.copyWith(
          media: MediaInfo(
            source: "missing",
            filename: "a.jpg",
            mimetype: "image/jpeg",
            width: w,
            height: h,
            caption: "The pier",
          ),
        ),
      ], size: const Size(1280, 800));
      final Rect photo = t.getRect(find.byType(MediaView));
      check(
        because: "$w by $h",
        photo.width / photo.height,
      ).isCloseTo(w / h, .01);
      // Wider than a bare tile's 360 where its shape allows.
      check(
        because: "$w by $h",
        photo.width,
      ).isCloseTo(w > h ? 480 : 360 * w / h, .01);
      final Finder caption = find
          .textContaining("The pier", findRichText: true)
          .first;
      check(t.getRect(caption).top).isGreaterThan(photo.bottom);
      // Edge to edge in the bubble that clips both.
      final Rect box = t.getRect(
        find
            .ancestor(
              of: caption,
              matching: find.byWidgetPredicate(
                (w) =>
                    w is ClipRRect &&
                    w.borderRadius == BorderRadius.circular(20),
              ),
            )
            .first,
      );
      check((box.left, box.right, box.top))
          .equals((photo.left, photo.right, photo.top));
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets("a stack shows its caption and the message it answers", (
    t,
  ) async {
    await show(t, [
      event("hello", 0, photo: false),
      event("between", 50, photo: false),
      event(
        "a",
        100,
        own: true,
        caption: "The pier",
        reply: const ReplyQuote(eventId: "hello", body: "quoted hello"),
      ),
      event("b", 103, own: true),
    ]);
    check(find.byType(MediaView).evaluate()).length.equals(2);
    final Rect block = t.getRect(find.byType(PhotoStack));
    check(t.getRect(find.text("quoted hello")).bottom).isLessThan(block.top);
    final Finder caption = find.text("The pier", findRichText: true);
    check(t.getRect(caption).top).isGreaterThan(block.bottom);
  });

  testWidgets("photos sent apart stay separate", (t) async {
    await show(t, [event("a", 0), event("b", 600)]);
    check(find.byType(PhotoStack).evaluate()).isEmpty();
    check(find.byType(MediaView).evaluate()).length.equals(2);
  });

  testWidgets("more than five show five and count the rest", (t) async {
    await show(t, [for (var i = 0; i < 8; i++) event("p$i", i * 2)]);
    check(
      find
          .descendant(
            of: find.byType(PhotoStack),
            matching: find.byType(MediaView),
          )
          .evaluate(),
    ).length.equals(5);
    check(find.text("+3").evaluate()).length.equals(1);
  });

  testWidgets("a tap opens that photo without moving the chat", (t) async {
    // Wide enough for the lightbox's controls in the test font.
    await show(t, [
      event("hello", 0, photo: false),
      event("a", 100),
      event("b", 103),
    ], size: const Size(900, 800));
    final Rect before = t.getRect(find.byType(PhotoStack));
    final Finder first = find
        .descendant(
          of: find.byType(PhotoStack),
          matching: find.byType(MediaView),
        )
        .first;
    await t.tap(first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    final Lightbox box = t.widget<Lightbox>(find.byType(Lightbox));
    check(box.items[box.initial].id).equals("a");
    check(t.getRect(find.byType(PhotoStack, skipOffstage: false)))
        .equals(before);
  });

  testWidgets("each photo's reactions show under the stack", (t) async {
    await show(t, [
      event(
        "a",
        100,
        reactions: {
          "🌊": ["@tester:example.org"],
        },
      ),
      event("b", 103),
    ]);
    check(find.byType(PhotoStack).evaluate()).length.equals(1);
    check(find.textContaining("🌊").evaluate()).isNotEmpty();
  });

  // The bubble is narrower than a tile may be on a phone (70% of the screen
  // against 72%), and the stack used to be laid out for the tile's width
  // and lose its right edge.
  for (final count in [2, 3, 4, 6]) {
    testWidgets("a stack of $count fits its bubble on a phone", (t) async {
      t.view.physicalSize = const Size(412, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await show(t, [
        for (var i = 0; i < count; i++) event("p$i", i * 2),
      ], size: const Size(412, 900));
      final Rect block = t.getRect(find.byType(PhotoStack));
      check(block.width).isLessOrEqual(412 * .70 + .01);
      final List<Rect> boxes = [
        for (final e in cells.evaluate()) t.getRect(find.byWidget(e.widget)),
      ];
      for (final box in boxes) {
        check(box.left).isGreaterOrEqual(block.left - .01);
        check(box.right).isLessOrEqual(block.right + .01);
      }
      check(boxes.map((r) => r.right).reduce((a, b) => a > b ? a : b))
          .isCloseTo(block.right, .01);
      // The top row's two photos are as wide as each other.
      if (count != 3) check(boxes[0].width).isCloseTo(boxes[1].width, .01);
    });
  }

  testWidgets("a photo joins a stack in one motion", (t) async {
    final List<Event> first = [
      event("hello", 0, photo: false),
      event("a", 100),
    ];
    await show(t, first);
    final Rect tile = t.getRect(find.byType(MediaView));
    double above() => t.getRect(find.text("hello")).top;
    final double rest = above();

    // The second photo comes in: the lone tile's row folds away and a new
    // row draws both. It starts as exactly the tile that was there.
    arrive(t, [...first, event("b", 103)]);
    await t.pump();
    check(find.byType(PhotoStack).evaluate()).length.equals(1);
    check(t.getRect(find.byType(PhotoStack))).equals(tile);
    check(
      t.getRect(
        find.descendant(
          of: find.byType(PhotoStack),
          matching: find.byKey(ValueKey((room, "a"))),
        ),
      ),
    ).equals(tile);
    check(above()).isCloseTo(rest, .01);

    final heights = <double>[];
    final tops = <double>[];
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 16));
      heights.add(t.getSize(find.byType(PhotoStack)).height);
      tops.add(above());
    }
    await t.pumpAndSettle();
    final Rect block = t.getRect(find.byType(PhotoStack));
    check(block.height).isLessThan(tile.height);
    check(heights.last).equals(block.height);
    // The block only ever shrinks towards its new size, a little a frame,
    // and what is above follows it.
    final double step = (tile.height - block.height) * .34;
    for (var i = 1; i < heights.length; i++) {
      check(heights[i]).isLessOrEqual(heights[i - 1] + .01);
      check(heights[i - 1] - heights[i]).isLessThan(step);
      check((tops[i] - tops[i - 1]).abs()).isLessThan(step);
    }
    final List<Rect> boxes = [
      for (final e in cells.evaluate()) t.getRect(find.byWidget(e.widget)),
    ];
    check(boxes).length.equals(2);
    check(boxes[0].width).isCloseTo(boxes[1].width, .01);

    // A third: from the two-up layout to the three-up one, again from
    // where it stood.
    arrive(t, [...first, event("b", 103), event("c", 106)]);
    await t.pump();
    check(t.getRect(find.byType(PhotoStack))).equals(block);
    await t.pumpAndSettle();
    check(cells.evaluate()).length.equals(3);
    check(t.getSize(find.byType(PhotoStack)).height)
        .isGreaterThan(block.height);
  });

  /// Lets a photo download and decode, without moving the clock.
  Future<void> load(WidgetTester t) async {
    for (var i = 0; i < 5; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
  }

  testWidgets("a photo sent without a size eases to its shape, and a stack "
      "starts from there", (t) async {
    // 640 by 360, so its placeholder's 4:3 is too tall.
    final gate = Completer<void>();
    session.mediaGate = gate;
    addTearDown(() {
      session.mediaGate = null;
      if (!gate.isCompleted) gate.complete();
    });
    final List<Event> first = [
      event("hello", 0, photo: false),
      event("a", 100, unsized: "launch"),
    ];
    await show(t, first);
    Rect tile() => t.getRect(find.byType(MediaView));
    double above() => t.getRect(find.text("hello")).bottom;
    final Rect before = tile();
    final double gap = before.top - above();
    check(before.width / before.height).isCloseTo(4 / 3, .02);

    gate.complete();
    await load(t);
    final List<double> heights = [before.height];
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 16));
      heights.add(tile().height);
      // The newest edge stays put and what is above comes along.
      check(tile().bottom).isCloseTo(before.bottom, .01);
      check(tile().top - above()).isCloseTo(gap, .01);
    }
    final Rect after = tile();
    check(after.width / after.height).isCloseTo(16 / 9, .02);
    final double step = (before.height - after.height) * .34;
    for (var i = 1; i < heights.length; i++) {
      check(heights[i]).isLessOrEqual(heights[i - 1] + .01);
      check(heights[i - 1] - heights[i]).isLessThan(step);
    }

    arrive(t, [...first, event("b", 103)]);
    await t.pump();
    check(t.getRect(find.byType(PhotoStack))).equals(after);
  });

  testWidgets("a photo crossfades in from its placeholder", (t) async {
    await show(t, [event("a", 100)]);
    final Finder picture = find.descendant(
      of: find.byType(MediaView),
      matching: find.byType(Opacity),
    );
    double shown() => t.widget<Opacity>(picture).opacity;
    await load(t);
    check(shown()).equals(0);
    await t.pump(const Duration(milliseconds: 140));
    check(shown()).isCloseTo(.5, .1);
    await t.pumpAndSettle();
    check(shown()).equals(1);
  });

  testWidgets("reduced motion shows a photo's own shape at once", (t) async {
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await show(t, [event("a", 100, unsized: "launch")]);
    await load(t);
    final Size size = t.getSize(find.byType(MediaView));
    check(size.width / size.height).isCloseTo(16 / 9, .02);
  });

  testWidgets("reduced motion shows a joined photo at once", (t) async {
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final List<Event> first = [
      event("hello", 0, photo: false),
      event("a", 100),
    ];
    await show(t, first);
    arrive(t, [...first, event("b", 103)]);
    await t.pump();
    final Size size = t.getSize(find.byType(PhotoStack));
    await t.pumpAndSettle();
    check(t.getSize(find.byType(PhotoStack))).equals(size);
    check(size.height).isCloseTo((size.width - stackGap) / 2, .01);
  });

  testWidgets("a stack says it is sending while any of its photos is", (
    t,
  ) async {
    await show(t, [
      event("hello", 0, photo: false),
      event("a", 100, own: true, delivery: Delivery.queued),
      event("b", 103, own: true),
    ]);
    check(find.byType(PhotoStack).evaluate()).length.equals(1);
    check(find.text("Sending…").evaluate()).length.equals(1);
  });

  // #399 asked for a way to see when a stack was sent, and #400's sideways
  // swipe is it: the stack slides over with every other row, and its time,
  // that of its newest photo, comes in level with it.
  testWidgets("a sideways swipe shows a stack's time beside it", (t) async {
    await show(t, [
      event("hello", 0, photo: false),
      event("a", 100),
      event("b", 130),
      event("c", 150),
    ]);
    check(find.byType(PhotoStack).evaluate()).length.equals(1);
    final double width = t.getSize(find.byType(Conversation)).width;
    // One time for the text and one for the stack: the photos folded into
    // it have none of their own.
    final Finder times = find.byKey(TimeSlot.label, skipOffstage: false);
    check(times.evaluate()).length.equals(2);
    final Finder stamp = find.descendant(
      of: find.ancestor(
        of: find.byType(PhotoStack),
        matching: find.byType(TimeSlot),
      ),
      matching: times,
    );
    check(t.widget<Text>(stamp).data).equals("10:02");
    final ({Rect hello, Rect stack, Rect stamp}) rest = (
      stack: t.getRect(find.byType(PhotoStack)),
      stamp: t.getRect(stamp),
      hello: t.getRect(find.text("hello")),
    );
    // At rest the time waits past the end edge.
    check(rest.stamp.left).isGreaterOrEqual(width);

    // The swipe starts on the stack itself.
    final TestGesture drag = await t.startGesture(
      t.getCenter(find.byType(PhotoStack)),
    );
    for (var i = 0; i < 6; i++) {
      await drag.moveBy(const Offset(-30, 0));
      await t.pump();
    }
    const over = Offset(-TimeReveal.width, 0);
    check(t.getRect(find.byType(PhotoStack))).equals(rest.stack.shift(over));
    check(t.getRect(find.text("hello"))).equals(rest.hello.shift(over));
    final Rect open = t.getRect(stamp);
    check(open).equals(rest.stamp.shift(over));
    check(open.left).isGreaterOrEqual(width - TimeReveal.width);
    check(open.right).isLessOrEqual(width);
    check(open.center.dy).isCloseTo(rest.stack.center.dy, 1);

    // Letting go puts it all back, and no photo was opened by the swipe.
    await drag.up();
    await t.pumpAndSettle();
    check(t.getRect(find.byType(PhotoStack))).equals(rest.stack);
    check(t.getRect(stamp)).equals(rest.stamp);
    check(find.byType(PhotoStack).evaluate()).length.equals(1);
  });

  testWidgets("a stack you sent says what became of it beside its time", (
    t,
  ) async {
    await show(t, [
      event("a", 100, own: true, delivery: Delivery.delivered),
      event("b", 103, own: true, delivery: Delivery.delivered),
    ]);
    String? status() => t
        .widget<TimeSlot>(
          find.ancestor(
            of: find.byType(PhotoStack),
            matching: find.byType(TimeSlot),
          ),
        )
        .status;
    check(status()).equals("Delivered");
    // While a photo in it is still going, "Sending…" under the stack says
    // so, and the time doesn't claim otherwise.
    arrive(t, [
      event("a", 100, own: true, delivery: Delivery.queued),
      event("b", 103, own: true, delivery: Delivery.delivered),
    ]);
    await t.pumpAndSettle();
    check(find.text("Sending…").evaluate()).length.equals(1);
    check(status()).isNull();
  });

  testWidgets("a mouse acts on the photo it is over", (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      await show(t, [
        event("hello", 0, photo: false),
        event("a", 100),
        event("b", 103),
        event("c", 106),
      ], size: const Size(900, 800));
      // Copy tells which photo the menu is for: a photo's body is its ID.
      var copied = "";
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == "Clipboard.setData") {
            final data = call.arguments as Map<Object?, Object?>;
            copied = data["text"]! as String;
          }
          return null;
        },
      );
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      Future<String> menuFor() async {
        await t.tap(find.widgetWithText(MenuItemButton, "Copy"));
        await t.pumpAndSettle();
        return copied;
      }

      final TestGesture mouse = await t.createGesture(
        kind: PointerDeviceKind.mouse,
      );
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(t.getCenter(cells.first));
      await t.pumpAndSettle();
      // More is just above the stack: the pointer leaves the photo for it.
      final Rect block = t.getRect(find.byType(PhotoStack));
      final Finder more = find.byElementPredicate(
        (e) =>
            e.widget is IconButton &&
            (e.widget as IconButton).tooltip == "More" &&
            block.inflate(400).contains(t.getCenter(find.byWidget(e.widget))) &&
            t.getCenter(find.byWidget(e.widget)).dy >= block.top - 48 &&
            t.getCenter(find.byWidget(e.widget)).dy < block.bottom,
      );
      await mouse.moveTo(t.getCenter(more));
      await t.pump();
      await mouse.down(t.getCenter(more));
      await mouse.up();
      await t.pumpAndSettle();
      check(await menuFor()).equals("a");

      // A right click is for the photo under it too.
      await t.tap(
        cells.at(1),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await t.pumpAndSettle();
      check(await menuFor()).equals("b");
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets("the aim follows the mouse, and a finger, and lets go", (
    t,
  ) async {
    final List<Event> photos = [event("a", 100), event("b", 103)];
    final aim = StackAim();
    addTearDown(aim.dispose);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: PhotoStack(
              photos: photos,
              corners: BorderRadius.circular(20),
              aim: aim,
              arrival: Arrival(joined: 1)..expire(),
              onOpen: (_) {},
              onMenu: (_, _, _) {},
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    check(aim.photo).isNull();
    final TestGesture mouse = await t.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(700, 500));
    await mouse.moveTo(t.getCenter(cells.at(1)));
    await t.pump();
    check(aim.photo?.id).equals("b");
    check(aim.hovered?.id).equals("b");
    // Off the stack it still means that photo, until the row says the
    // mouse has left.
    await mouse.moveTo(const Offset(700, 500));
    await t.pump();
    check(aim.photo?.id).equals("b");
    aim.clear();
    check(aim.photo).isNull();

    // A finger means the photo it came down on, which is not marked, and a
    // touch anywhere else forgets it.
    final TestGesture finger = await t.startGesture(t.getCenter(cells.first));
    await finger.moveBy(const Offset(40, 0));
    check(aim.photo?.id).equals("a");
    check(aim.hovered).isNull();
    await finger.up();
    await t.pumpAndSettle();
    check(aim.photo?.id).equals("a");
    final TestGesture away = await t.startGesture(const Offset(700, 500));
    check(aim.photo).isNull();
    await away.up();
    await t.pumpAndSettle();
  });

  testWidgets(
    "multi-attachment iMessage photos at the same timestamp stack with one caption",
    (t) async {
      await show(t, [
        event("imsg", 0, caption: "Two park photos"),
        event("imsg#1", 0),
      ]);
      check(find.byType(PhotoStack).evaluate()).length.equals(1);
      check(cells.evaluate()).length.equals(2);
      check(find.text("Two park photos", findRichText: true).evaluate()).length
          .equals(1);
      check(find.textContaining("[Attachment]", findRichText: true).evaluate())
          .isEmpty();
    },
  );
}
