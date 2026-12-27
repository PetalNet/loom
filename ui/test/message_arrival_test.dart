import "package:checks/checks.dart";
import "package:flutter/services.dart" show SystemChannels;
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_arrival.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

/// #25: a message that comes in while the chat is open eases in, and what
/// is above it moves up with it instead of jumping a whole row.
void main() {
  group("arrivedKeys", () {
    test("names what was added at the newest end", () {
      check(arrivedKeys(["a", "b"], ["a", "b", "c"])).deepEquals({"c"});
      check(arrivedKeys(["a", "b"], ["a", "b", "c", "d"]))
          .deepEquals({"c", "d"});
    });
    test("ignores the first load, older pages and unchanged lists", () {
      check(arrivedKeys(<String>[], ["a", "b"])).isEmpty();
      check(arrivedKeys(["c", "d"], ["a", "b", "c", "d"])).isEmpty();
      check(arrivedKeys(["a", "b"], ["a", "b"])).isEmpty();
      check(arrivedKeys(["a", "b"], ["a"])).isEmpty();
      check(arrivedKeys(["a", "b"], <String>[])).isEmpty();
    });
    test("a row that replaced the newest one did not arrive", () {
      check(arrivedKeys(["a", "local"], ["a", "sent"])).isEmpty();
      check(arrivedKeys(["a", "local"], ["a", "sent", "b"])).deepEquals({"b"});
    });
    test("a catch-up or a different timeline shows at once", () {
      check(arrivedKeys(["a"], ["a", "b", "c", "d", "e"])).isEmpty();
      check(arrivedKeys(["a", "b"], ["x", "y", "z"])).isEmpty();
    });
  });

  Future<(MockLoom, String)> open(WidgetTester t, {bool still = false}) async {
    await t.binding.setSurfaceSize(const Size(440, 700));
    addTearDown(() => t.binding.setSurfaceSize(null));
    // The preview's messages are from yesterday: today's are still to come
    // until the morning, and a new one would not be the newest.
    final session = MockLoom(
      now: DateTime.now().subtract(const Duration(days: 1)),
    );
    final Contact person = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
    final String room = person.routes.first.roomId;
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(c).copyWith(disableAnimations: still),
            child: child!,
          ),
          home: Conversation(person: person, initialRoom: room),
        ),
      ),
    );
    await t.pumpAndSettle();
    return (session, room);
  }

  // The rows that are easing in: only those build the clip.
  final Finder easing = find.descendant(
    of: find.byType(MessageArrival),
    matching: find.byType(ClipRect),
  );
  double heightOf(WidgetTester t, Finder f) => t.getSize(f).height;

  testWidgets("opening a chat eases nothing in", (t) async {
    await open(t);
    check(find.byType(MessageArrival).evaluate()).isNotEmpty();
    check(easing.evaluate()).isEmpty();
  });

  testWidgets("a new message opens gradually and takes the rest with it", (
    t,
  ) async {
    final (MockLoom session, String room) = await open(t);
    // The newest message before the new one: it must glide up, not jump.
    final Finder list = find.byWidgetPredicate(
      (w) => w is ScrollView && w.reverse,
    );
    final Finder rows = find.descendant(
      of: list,
      matching: find.byType(MessageArrival),
    );
    Element newestBefore() => rows
        .evaluate()
        .where(
          (e) => t.getSize(find.byElementPredicate((x) => x == e)).height > 0,
        )
        .reduce(
          (a, b) =>
              t.getTopLeft(find.byElementPredicate((x) => x == a)).dy >
                  t.getTopLeft(find.byElementPredicate((x) => x == b)).dy
              ? a
              : b,
        );
    final Element anchor = newestBefore();
    double anchorTop() =>
        t.getTopLeft(find.byElementPredicate((x) => x == anchor)).dy;
    final double restingTop = anchorTop();

    await session.sendText(roomId: room, body: "Meet at the fountain");
    await t.pump();
    // The first frame's row has no height yet, so finders skip it.
    await t.pump(const Duration(milliseconds: 16));
    check(easing.evaluate().length).equals(1);
    check(find.text("Meet at the fountain").evaluate()).isNotEmpty();

    // Step through the motion: the row only ever grows, and the message
    // above only ever rises, a little at a time.
    final heights = <double>[heightOf(t, easing)];
    final tops = <double>[anchorTop()];
    for (var i = 0; i < 40; i++) {
      await t.pump(const Duration(milliseconds: 16));
      heights.add(heightOf(t, easing));
      tops.add(anchorTop());
    }
    await t.pumpAndSettle();
    final double full = heightOf(t, easing);
    final double settledTop = anchorTop();
    check(full).isGreaterThan(30);
    check(heights.first).isLessThan(full * .5);
    check(heights.last).equals(full);
    check(restingTop - settledTop).isCloseTo(full, 1);
    for (var i = 1; i < heights.length; i++) {
      check(heights[i]).isGreaterOrEqual(heights[i - 1]);
      check(tops[i]).isLessOrEqual(tops[i - 1] + .01);
      // No frame moves the chat by more than a third of the row.
      check(tops[i - 1] - tops[i]).isLessThan(full * .34);
    }
    check(tops.first - settledTop).isGreaterThan(full * .5);
    // Settled, the row no longer clips what it draws past its edge.
    check(t.widget<ClipRect>(easing).clipBehavior).equals(Clip.none);
    check(
      t
          .widget<FadeTransition>(
            find.descendant(of: easing, matching: find.byType(FadeTransition)),
          )
          .opacity
          .value,
    ).equals(1);
  });

  testWidgets("only a new message from someone else is felt", (t) async {
    var ticks = 0;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == "HapticFeedback.vibrate") ticks++;
        return null;
      },
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final (MockLoom session, String room) = await open(t);
    check(ticks, because: "the first load").equals(0);
    // Back through the history.
    await t.drag(
      find.byWidgetPredicate((w) => w is ScrollView && w.reverse),
      const Offset(0, 2000),
    );
    await t.pumpAndSettle();
    check(ticks, because: "older messages").equals(0);
    session.receive(
      room,
      "Sent while you were away",
      DateTime.now().subtract(const Duration(hours: 1)),
    );
    await t.pumpAndSettle();
    check(ticks, because: "a message that is only now loaded").equals(0);
    session.receive(
      room,
      "Sent just before you opened this",
      DateTime.now().subtract(const Duration(seconds: 30)),
    );
    await t.pumpAndSettle();
    check(ticks, because: "it would double the tap's tick").equals(0);
    session.receive(room, "I'm at the fountain", DateTime.now());
    await t.pumpAndSettle();
    check(ticks).equals(1);
    await session.sendText(roomId: room, body: "On my way");
    await t.pumpAndSettle();
    check(ticks, because: "your own message").equals(1);
  });

  testWidgets("a message that arrives sits on its own side", (t) async {
    final (MockLoom session, String room) = await open(t);
    await session.sendText(roomId: room, body: "Meet at the fountain");
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    // Yours, so its bubble ends 16 dp from the right edge and its text 13 dp
    // before that, while it moves and after.
    double end() => t.getRect(find.text("Meet at the fountain")).right;
    check(end()).isCloseTo(440 - 16 - 13, 2);
    await t.pumpAndSettle();
    check(end()).isCloseTo(440 - 16 - 13, 2);
  });

  testWidgets("reduced motion shows a new message at once", (t) async {
    final (MockLoom session, String room) = await open(t, still: true);
    await session.sendText(roomId: room, body: "Meet at the fountain");
    await t.pump();
    final double first = heightOf(t, easing);
    await t.pumpAndSettle();
    check(first).isGreaterThan(30);
    check(heightOf(t, easing)).equals(first);
  });

  // The typing bubble used to vanish in one frame as the message it gave
  // way to started opening from nothing: a drop, then a glide.
  testWidgets("what leaves as a message arrives closes with it", (t) async {
    Widget page({required bool typing, Arrival? arrival}) => MaterialApp(
      home: Align(
        alignment: Alignment.bottomCenter,
        child: Column(
          key: const Key("chat"),
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 40),
            if (arrival != null)
              MessageArrival(
                key: const Key("row"),
                arrival: arrival,
                child: const SizedBox(height: 120),
              ),
            ArrivalSlot(child: typing ? const SizedBox(height: 48) : null),
          ],
        ),
      ),
    );
    final Finder chat = find.byKey(const Key("chat"));
    await t.pumpWidget(page(typing: true));
    // There when the chat opened: shown at once.
    check(t.getSize(chat).height).equals(88);

    await t.pumpWidget(page(typing: false, arrival: Arrival()));
    final heights = <double>[t.getSize(chat).height];
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 16));
      heights.add(t.getSize(chat).height);
    }
    await t.pumpAndSettle();
    // No drop on the first frame, and then it only grows.
    check(heights.first).isCloseTo(88, .01);
    for (var i = 1; i < heights.length; i++) {
      check(heights[i]).isGreaterOrEqual(heights[i - 1] - .01);
    }
    check(t.getSize(chat).height).equals(160);

    // Typing again opens the slot gradually, and stopping closes it.
    await t.pumpWidget(page(typing: true, arrival: Arrival()..expire()));
    await t.pump(const Duration(milliseconds: 60));
    check(t.getSize(chat).height).isGreaterThan(160);
    check(t.getSize(chat).height).isLessThan(208);
    await t.pumpAndSettle();
    check(t.getSize(chat).height).equals(208);
    await t.pumpWidget(page(typing: false, arrival: Arrival()..expire()));
    await t.pump(const Duration(milliseconds: 60));
    check(t.getSize(chat).height).isLessThan(208);
    check(t.getSize(chat).height).isGreaterThan(160);
    await t.pumpAndSettle();
    check(t.getSize(chat).height).equals(160);
  });

  testWidgets("reduced motion swaps the slot at once", (t) async {
    Widget page({required bool typing}) => MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Align(
          child: Column(
            key: const Key("slot"),
            mainAxisSize: MainAxisSize.min,
            children: [
              ArrivalSlot(child: typing ? const SizedBox(height: 48) : null),
            ],
          ),
        ),
      ),
    );
    await t.pumpWidget(page(typing: false));
    await t.pumpWidget(page(typing: true));
    check(t.getSize(find.byKey(const Key("slot"))).height).equals(48);
    await t.pumpWidget(page(typing: false));
    check(t.getSize(find.byKey(const Key("slot"))).height).equals(0);
  });
}
