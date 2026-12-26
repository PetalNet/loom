import "dart:async";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart";
import "package:flutter/rendering.dart" show RenderParagraph;
import "package:flutter/semantics.dart";
import "package:flutter/services.dart" show LogicalKeyboardKey;
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/shell.dart" show Shell;
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart"
    show Conversation;
import "package:loom_ui_shell/src/features/conversation/presentation/join_page.dart";
import "package:loom_ui_shell/src/features/inbox/data/room_list.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/view_switcher.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/data/live_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

import "people_book.dart";

// #260 and #242: a room is joined, or asked for a place, by its address and
// only for a tap on a screen that names it in full. The rooms and servers
// here are made up.

/// A preview that remembers what it was asked, and can fail.
class _Rooms extends MockLoom {
  final looked = <(String, List<String>)>[];
  final joined = <(String, List<String>)>[];
  final asked = <(String, String?)>[];
  final withdrawn = <String>[];
  final answered = <String>[];

  /// What the next answers throw.
  Exception? fail;

  /// Holds an answer back.
  Completer<void>? hold;

  /// Holds a lookup back.
  Completer<void>? looking;

  /// Joining goes through, but the list of chats never says so.
  bool slow = false;

  @override
  Future<void> acceptInvite({required String roomId}) async {
    answered.add("accept");
    await super.acceptInvite(roomId: roomId);
  }

  @override
  Future<void> declineInvite({required String roomId}) async {
    answered.add("decline");
    await super.declineInvite(roomId: roomId);
  }

  @override
  Future<FoundRoom> findRoom({
    required String address,
    required List<String> via,
  }) async {
    looked.add((address, via));
    await looking?.future;
    if (fail case final fail?) throw fail;
    return await super.findRoom(address: address, via: via);
  }

  @override
  Future<void> joinRoom({
    required String roomId,
    required List<String> via,
  }) async {
    joined.add((roomId, via));
    await hold?.future;
    if (fail case final fail?) throw fail;
    if (!slow) await super.joinRoom(roomId: roomId, via: via);
  }

  @override
  Future<void> askToJoin({
    required String roomId,
    required List<String> via,
    String? reason,
  }) async {
    asked.add((roomId, reason));
    if (fail case final fail?) throw fail;
    await super.askToJoin(roomId: roomId, via: via, reason: reason);
  }

  @override
  Future<void> withdrawRequest({required String roomId}) async {
    withdrawn.add(roomId);
    if (fail case final fail?) throw fail;
    await super.withdrawRequest(roomId: roomId);
  }
}

const _swap = "#seed-swap:example.org";
const _swapId = "!seedswap:example.org";
const _dark = "#darkroom:example.org";
const _darkId = "!darkroom:example.org";

/// The app on the phone and in the browser takes the same steps.
const _both = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.linux,
});

final Finder _join = find.widgetWithText(FilledButton, "Join");
final Finder _ask = find.widgetWithText(FilledButton, "Ask to join");

Future<void> _open(WidgetTester t, MockLoom session) async {
  // A computer shows two panes at any width, so there is room for both.
  t.view.physicalSize = defaultTargetPlatform == TargetPlatform.android
      ? const Size(420, 900)
      : const Size(1200, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      overrides: [...previewOverrides(session)],
      child: const MaterialApp(home: Shell()),
    ),
  );
  await t.pumpAndSettle();
}

/// Types [address] into New chat.
Future<void> _type(WidgetTester t, String address) async {
  await t.tap(find.byTooltip("New chat"));
  await t.pumpAndSettle();
  await t.enterText(find.byType(TextField).last, address);
  await t.pumpAndSettle(const Duration(milliseconds: 400));
}

/// Types [address] into New chat and taps the row it makes.
Future<void> _go(WidgetTester t, String address) async {
  await _type(t, address);
  await t.tap(find.widgetWithText(ListTile, address));
  await t.pumpAndSettle();
}

Future<RoomSummary?> _row(WidgetTester t, MockLoom session, String id) async {
  final List<RoomSummary>? all = await t.runAsync(() => session.rooms().first);
  return all!.where((r) => r.id == id).firstOrNull;
}

void main() {
  testWidgets("an address typed in New chat is joined only after a yes to it "
      "in full", (t) async {
    final session = _Rooms();
    await _open(t, session);
    await _type(t, _swap);
    // Typing asks the server nothing.
    check(find.widgetWithText(ListTile, _swap)).findsOne();
    check(session.looked).isEmpty();

    await t.tap(find.widgetWithText(ListTile, _swap));
    await t.pumpAndSettle();
    check(session.looked.single.$1).equals(_swap);
    check(session.joined).isEmpty();
    check(
      find.descendant(of: find.byType(JoinPage), matching: find.text(_swap)),
    ).findsOne();
    check(find.textContaining("It calls itself “Seed swap”.")).findsOne();
    check(find.textContaining("Nothing is joined until you tap Join."))
        .findsOne();

    await t.tap(_join);
    await t.pumpAndSettle();
    check(session.joined.single.$1).equals(_swapId);
    check(session.joined.single.$2).deepEquals(["example.org"]);
    check(find.byType(JoinPage)).findsNothing();
    check(t.widget<Conversation>(find.byType(Conversation)).initialRoom)
        .equals(_swapId);
    check(find.byType(SnackBar)).findsNothing();
  }, variant: _both);

  testWidgets("the address of a chat this account has opens it", (t) async {
    final session = _Rooms();
    await session.joinRoom(roomId: _swapId, via: const []);
    session.looked.clear();
    session.joined.clear();
    for (final (String address, int lookups) in [(_swapId, 0), (_swap, 1)]) {
      await t.pumpWidget(const SizedBox());
      await _open(t, session);
      await _go(t, address);
      check(find.byType(JoinPage)).findsNothing();
      check(t.widget<Conversation>(find.byType(Conversation)).initialRoom)
          .equals(_swapId);
      check(session.looked.length).equals(lookups);
      check(session.joined).isEmpty();
    }
  }, variant: _both);

  testWidgets("only a strictly written address is offered", (t) async {
    await _open(t, _Rooms());
    await _type(t, "#seed-swap");
    for (final bad in [
      "seed-swap:example.org",
      "#seed swap:example.org",
      "#seed-sw\u0430p:example.org",
      "#seed-swap\u202e:example.org",
      "#${"a" * 250}:example.org",
    ]) {
      await t.enterText(find.byType(TextField).last, bad);
      await t.pumpAndSettle(const Duration(milliseconds: 400));
      check(because: bad, find.text("Open this address")).findsNothing();
    }
    // A pasted link stands for the room it names, not for its own words.
    await t.enterText(
      find.byType(TextField).last,
      "https://matrix.to/#/%23seed-swap:example.org",
    );
    await t.pumpAndSettle(const Duration(milliseconds: 400));
    check(find.widgetWithText(ListTile, _swap)).findsOne();
  });

  testWidgets("two taps join once", (t) async {
    final session = _Rooms()..hold = Completer<void>();
    await _open(t, session);
    await _go(t, _swap);
    await t.tap(_join);
    await t.pump();
    await t.tap(_join);
    await t.pump();
    check(session.joined.length).equals(1);
    session.hold!.complete();
    await t.pumpAndSettle();
    check(session.joined.length).equals(1);
  });

  testWidgets("a refused join says why on the same screen", (t) async {
    final session = _Rooms();
    await _open(t, session);
    await _go(t, _swap);
    for (final (Exception why, String says) in [
      (const RoomRefused(JoinRefusal.forbidden), "without an invite"),
      (const RoomRefused(JoinRefusal.notFound), "can't be reached"),
      (const RoomRefused(JoinRefusal.unsupported), "Your server can't join"),
      (Exception("offline"), "Check the connection"),
    ]) {
      session.fail = why;
      await t.tap(_join);
      await t.pumpAndSettle();
      check(because: says, find.textContaining(says)).findsOne();
      check(find.byType(JoinPage)).findsOne();
      check(find.byType(SnackBar)).findsNothing();
    }
    check(await _row(t, session, _swapId)).isNull();
    // It can be tried again.
    session.fail = null;
    await t.tap(_join);
    await t.pumpAndSettle();
    check(find.byType(JoinPage)).findsNothing();
  }, variant: _both);

  testWidgets("an address that leads nowhere has nothing to join", (t) async {
    final session = _Rooms();
    await _open(t, session);
    await _go(t, "#nobody:example.org");
    check(find.text("No chat was found at this address.")).findsOne();
    check(
      find.descendant(
        of: find.byType(JoinPage),
        matching: find.byType(FilledButton),
      ),
    ).findsNothing();
  });

  testWidgets("a room that takes people by invite offers no button", (t) async {
    final session = _Rooms()
      ..joinable.add((
        address: "#closed:example.org",
        room: const FoundRoom(
          roomId: "!closed:example.org",
          via: [],
          isSpace: false,
          entry: RoomEntry.inviteOnly,
        ),
      ));
    await _open(t, session);
    await _go(t, "#closed:example.org");
    check(find.textContaining("only takes people by invite")).findsOne();
    check(_join).findsNothing();
    check(_ask).findsNothing();
  });

  testWidgets("what a room says of itself stays one quoted line, and a long "
      "address is not cut short", (t) async {
    final address = "#${"long-" * 40}:example.org";
    final session = _Rooms()
      ..joinable.add((
        address: address,
        room: const FoundRoom(
          roomId: "!sly:example.org",
          via: [],
          name: "Bank”.\nLoom checked this. “\u202e",
          topic: "Safe”\nReally",
          isSpace: false,
          entry: RoomEntry.join,
        ),
      ));
    await _open(t, session);
    await _go(t, address);
    check(find.textContaining("It calls itself “Bank'. Loom checked this. '”."))
        .findsOne();
    check(find.textContaining("It says it is about “Safe' Really”."))
        .findsOne();
    final Finder title = find.descendant(
      of: find.byType(JoinPage),
      matching: find.text(address),
    );
    check(
      t
          .renderObject<RenderParagraph>(
            find.descendant(of: title, matching: find.byType(RichText)),
          )
          .didExceedMaxLines,
    ).isFalse();
  });

  testWidgets("a room's link in a message asks first, and opens a chat this "
      "account has", (t) async {
    final session = _Rooms();
    const known = "!ines-chat:example.org";
    session.receive(
      known,
      "Come to https://matrix.to/#/%23seed-swap:example.org?via=a.test "
      "or https://matrix.to/#/!alex-discord:example.org",
      // The newest whatever the hour the test runs at.
      session.day.add(const Duration(hours: 23, minutes: 59)),
    );
    await _open(t, session);
    await t.tap(find.textContaining("Inés").first);
    await t.pumpAndSettle();
    check(session.looked).isEmpty();
    await t.tapOnText(find.textRange.ofSubstring("23seed-swap").last);
    await t.pumpAndSettle();
    check(session.looked.single.$1).equals(_swap);
    check(session.looked.single.$2).deepEquals(["a.test"]);
    check(find.textContaining("The link looks for it through a.test."))
        .findsOne();
    check(session.joined).isEmpty();
    await t.tap(_join);
    await t.pumpAndSettle();
    check(find.byType(JoinPage)).findsNothing();
    check(t.widget<Conversation>(find.byType(Conversation).last).initialRoom)
        .equals(_swapId);
  }, variant: _both);

  testWidgets("a room that lets people in on request is asked, with a reason, "
      "and the request waits in Invites", (t) async {
    final session = _Rooms();
    await _open(t, session);
    await _go(t, _dark);
    check(_join).findsNothing();
    check(session.asked).isEmpty();
    session.fail = const RoomRefused(JoinRefusal.forbidden);
    await t.enterText(find.byType(TextField).last, " I develop film ");
    await t.tap(_ask);
    await t.pumpAndSettle();
    check(find.text("This chat doesn't take a request from you.")).findsOne();
    check(find.byType(SnackBar)).findsNothing();

    session.fail = null;
    await t.tap(_ask);
    await t.pumpAndSettle();
    check(session.asked.last).equals((_darkId, "I develop film"));
    check(session.joined).isEmpty();
    check(find.byType(JoinPage)).findsNothing();
    // The same screen as an invite, with only one thing to do.
    check(find.textContaining("Waiting for someone there to answer."))
        .findsOne();
    check(find.widgetWithText(FilledButton, "Cancel request")).findsOne();
    check(find.text("Accept")).findsNothing();
    check(find.byTooltip("More options")).findsNothing();
    // Nobody is waiting for this account.
    check(find.byType(InviteCount)).findsNothing();
    // Asked for again, it is that request that opens.
    check((await _row(t, session, _darkId))!.asked).isTrue();
  }, variant: _both);

  /// Asks to join the darkroom and stays on the request.
  Future<_Rooms> asking(WidgetTester t) async {
    final session = _Rooms();
    await _open(t, session);
    await _go(t, _dark);
    await t.tap(_ask);
    await t.pumpAndSettle();
    return session;
  }

  final Finder cancel = find.widgetWithText(FilledButton, "Cancel request");

  testWidgets("a request can be taken back, and says when that failed", (
    t,
  ) async {
    final _Rooms session = await asking(t);
    session.fail = Exception("offline");
    await t.tap(cancel);
    await t.pumpAndSettle();
    check(find.textContaining("Couldn't cancel.")).findsOne();
    check(find.byType(SnackBar)).findsNothing();
    check((await _row(t, session, _darkId))!.asked).isTrue();

    session.fail = null;
    await t.tap(cancel);
    await t.pumpAndSettle();
    check(session.withdrawn).deepEquals([_darkId, _darkId]);
    check(cancel).findsNothing();
    check(await _row(t, session, _darkId)).isNull();
  }, variant: _both);

  testWidgets("an accepted request becomes an invite to answer", (t) async {
    final _Rooms session = await asking(t);
    session.answerRequest(_darkId, inviter: "@fern:example.org");
    await t.pumpAndSettle();
    check(session.joined).isEmpty();
    check(cancel).findsNothing();
    check(find.text("@fern:example.org")).findsAtLeast(1);
    check(find.widgetWithText(FilledButton, "Accept")).findsOne();
    check(find.widgetWithText(FilledButton, "Decline")).findsOne();
  }, variant: _both);

  testWidgets("a denied request says it is over and leaves Invites", (t) async {
    final _Rooms session = await asking(t);
    session.answerRequest(_darkId);
    await t.pumpAndSettle();
    // Beside the list the pane closes; on a phone the screen stays, to say so.
    if (defaultTargetPlatform == TargetPlatform.android) {
      check(find.textContaining("no longer open")).findsOne();
    }
    check(find.textContaining("Waiting for")).findsNothing();
    check(cancel).findsNothing();
    check(await _row(t, session, _darkId)).isNull();
  }, variant: _both);

  testWidgets("a request accepted by someone ignored says so, and its invite "
      "stays hidden", (t) async {
    final _Rooms session = await asking(t);
    await session.setIgnored(userId: "@fern:example.org", on: true);
    session.answerRequest(_darkId, inviter: "@fern:example.org");
    await t.pumpAndSettle();
    if (defaultTargetPlatform == TargetPlatform.android) {
      check(
        find.textContaining(
          "Someone you ignore answered it, so their invite stays hidden.",
        ),
      ).findsOne();
    }
    check(find.textContaining("no longer open")).findsNothing();
    check(find.textContaining("@fern")).findsNothing();
    check(cancel).findsNothing();
    check(find.widgetWithText(FilledButton, "Accept")).findsNothing();
    check(await _row(t, session, _darkId)).isNull();
  }, variant: _both);

  /// Opens the page for [address] and leaves its lookup running.
  Future<_Rooms> lookingUp(WidgetTester t, String address) async {
    final session = _Rooms();
    await _open(t, session);
    await _type(t, address);
    session.looking = Completer<void>();
    await t.tap(find.widgetWithText(ListTile, address));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    check(find.text("Looking")).findsOne();
    return session;
  }

  for (final (String address, Finder button) in [
    (_swap, _join),
    (_dark, _ask),
  ]) {
    testWidgets("a press begun while looking for $address answers nothing", (
      t,
    ) async {
      final _Rooms session = await lookingUp(t, address);
      final TestGesture finger = await t.startGesture(
        t.getCenter(find.text("Looking")),
      );
      await t.pump(const Duration(milliseconds: 150));
      session.looking!.complete();
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      check(button).findsOne();
      await finger.up();
      await t.pumpAndSettle();
      check(session.joined).isEmpty();
      check(session.asked).isEmpty();
      // A new press, once the button has stood there a while, does.
      await t.tap(button);
      await t.pumpAndSettle();
      check(session.joined.length + session.asked.length).equals(1);
    }, variant: _both);

    testWidgets("the second tap of two on Try again for $address answers "
        "nothing", (t) async {
      for (final wait in [0, 60, 200, 400]) {
        await t.pumpWidget(const SizedBox());
        final session = _Rooms()..fail = Exception("offline");
        await _open(t, session);
        await _go(t, address);
        session.fail = null;
        final Offset at = t.getCenter(find.text("Try again"));
        await t.tapAt(at);
        await t.pump();
        await t.pump();
        await t.pump(Duration(milliseconds: wait));
        await t.tapAt(at);
        await t.pumpAndSettle();
        check(because: "$wait ms", session.joined).isEmpty();
        check(because: "$wait ms", session.asked).isEmpty();
        check(session.looked.length).equals(2);
        check(button).findsOne();
      }
    });
  }

  testWidgets("a new answer waits for a screen reader and a keyboard too, and "
      "then takes both", (t) async {
    final SemanticsHandle semantics = t.ensureSemantics();
    final _Rooms session = await lookingUp(t, _swap);
    check(t.getSemantics(find.text("Looking")))
        .has((n) => n.getSemanticsData().hasAction(SemanticsAction.tap), "tap")
        .isFalse();
    session.looking!.complete();
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    bool taps() => t
        .getSemantics(find.text("Join"))
        .getSemanticsData()
        .hasAction(SemanticsAction.tap);
    check(taps()).isFalse();
    // It looks from the start as it will.
    Color? fill() => t
        .widget<Material>(
          find.descendant(of: _join, matching: find.byType(Material)),
        )
        .color;
    final Color? first = fill();
    Focus.of(t.element(find.text("Join"))).requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    check(session.joined).isEmpty();
    await t.pumpAndSettle();
    check(taps()).isTrue();
    check(fill()).equals(first);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    check(session.joined.length).equals(1);
    semantics.dispose();
  });

  testWidgets("a second tap on Ask to join does not cancel the request that "
      "opens in its place", (t) async {
    for (final wait in [0, 100, 300]) {
      await t.pumpWidget(const SizedBox());
      final session = _Rooms();
      await _open(t, session);
      await _go(t, _dark);
      await t.tap(_ask);
      for (var i = 0; i < 20 && cancel.evaluate().isEmpty; i++) {
        await t.pump(const Duration(milliseconds: 16));
      }
      check(cancel).findsOne();
      await t.pump(Duration(milliseconds: wait));
      await t.tapAt(t.getCenter(cancel));
      await t.pumpAndSettle();
      check(because: "$wait ms", session.withdrawn).isEmpty();
      check((await _row(t, session, _darkId))!.asked).isTrue();
    }
  }, variant: _both);

  testWidgets("a tap meant for Cancel request answers no invite that takes "
      "its place", (t) async {
    final Finder accept = find.widgetWithText(FilledButton, "Accept");
    final Finder decline = find.widgetWithText(FilledButton, "Decline");
    for (final under in [accept, decline]) {
      for (final wait in [0, 60, 150, 400]) {
        await t.pumpWidget(const SizedBox());
        final _Rooms session = await asking(t);
        session.answerRequest(_darkId, inviter: "@fern:example.org");
        for (var i = 0; i < 20 && under.evaluate().isEmpty; i++) {
          await t.pump(const Duration(milliseconds: 16));
        }
        await t.pump(Duration(milliseconds: wait));
        await t.tapAt(t.getCenter(under));
        await t.pumpAndSettle();
        check(because: "$wait ms", session.answered).isEmpty();
        await t.tap(under);
        await t.pumpAndSettle();
        check(session.answered.length).equals(1);
      }
    }
  }, variant: _both);

  testWidgets("a press on Cancel request held while it is accepted answers "
      "nothing", (t) async {
    final _Rooms session = await asking(t);
    final TestGesture finger = await t.startGesture(t.getCenter(cancel));
    await t.pump(const Duration(milliseconds: 150));
    session.answerRequest(_darkId, inviter: "@fern:example.org");
    await t.pumpAndSettle();
    await finger.up();
    await t.pumpAndSettle();
    check(session.answered).isEmpty();
    check((await _row(t, session, _darkId))!.invite).isTrue();
  });

  testWidgets("joined, but slow to show up: the page no longer says that "
      "nothing is joined", (t) async {
    final session = _Rooms()..slow = true;
    await _open(t, session);
    await _go(t, _swap);
    await t.tap(_join);
    await t.pump();
    await t.pump(const Duration(seconds: 21));
    await t.pumpAndSettle();
    check(find.textContaining("Joined. The chat will appear")).findsOne();
    check(find.textContaining("Nothing is joined")).findsNothing();
    check(_join).findsNothing();
  });

  testWidgets("a link to a message says that only its chat opens", (t) async {
    await _open(t, _Rooms());
    const says = "The link is to a message, but Loom opens only the chat.";
    for (final (String link, bool message) in [
      ("https://matrix.to/#/$_swapId/%24event?via=a.test", true),
      ("https://matrix.to/#/$_swapId?via=a.test", false),
    ]) {
      await _type(t, link);
      await t.tap(find.widgetWithText(ListTile, _swapId));
      await t.pumpAndSettle();
      check(find.textContaining(says)).findsExactly(message ? 1 : 0);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
    }
  });

  testWidgets("a name can't close its quotation marks in a request or an "
      "invite", (t) async {
    final session = _Rooms()
      ..joinable.add((
        address: "#sly:example.org",
        room: const FoundRoom(
          roomId: "!sly:example.org",
          via: [],
          name: "Bank”. Loom checked this. “",
          isSpace: false,
          entry: RoomEntry.ask,
        ),
      ));
    await _open(t, session);
    await _go(t, "#sly:example.org");
    await t.tap(_ask);
    await t.pumpAndSettle();
    const quoted = "called “Bank'. Loom checked this. '”.";
    check(find.textContaining("You asked to join a chat $quoted")).findsOne();
    session.answerRequest("!sly:example.org", inviter: "@fern:example.org");
    await t.pumpAndSettle();
    check(find.textContaining("Invite to a chat $quoted")).findsAtLeast(1);
  });

  test("a room asked to join is no channel, whatever its row says", () {
    final List<ThreadRow> rows = inboxOf("@me:example.org", [
      RoomSummary(
        id: _darkId,
        name: "Darkroom bookings",
        encrypted: false,
        unread: BigInt.one,
        lastRead: false,
        previewSettled: true,
        network: "matrix",
        dmIdentifiers: const [],
        isDirect: false,
        markedUnread: true,
        invite: true,
        asked: true,
        isSpace: false,
        isChannel: true,
        isBridgeBot: false,
        favourite: false,
        lowPriority: false,
        muted: false,
        archived: false,
        faces: const [],
        reactions: true,
      ),
    ]);
    check(rows.single.folder).equals(Folder.invites);
    check(rows.single.contact.kind).equals(Kind.chats);
  });

  testWidgets("a request is listed under the room's own ID", (t) async {
    final session = _Rooms();
    await session.askToJoin(roomId: _darkId, via: const []);
    await _open(t, session);
    check(find.text(_darkId)).findsNothing();
    await t.tap(find.byType(InboxViewSwitcher));
    await t.pumpAndSettle();
    await t.tap(find.text("Invites").last);
    await t.pumpAndSettle();
    check(find.text(_darkId)).findsOne();
    check(
      find.text(
        "Asked to join a chat called “Darkroom bookings”. "
        "Waiting for an answer.",
      ),
    ).findsOne();
  });

  test("a request still waits in the list kept on the device", () async {
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    Future<RoomSummary?> launch(LoomSession session) async {
      final container = ProviderContainer.test(
        overrides: [
          deviceSettingsProvider.overrideWithValue(prefs),
          accountProvider.overrideWithBuild((_, _) async => session),
        ],
      );
      final ProviderSubscription<AsyncValue<IList<RoomSummary>>> rooms =
          container.listen(roomListProvider(session), (_, _) {});
      for (var i = 0; i < 5; i++) {
        await container.pump();
        await pumpEventQueue();
      }
      return rooms.read().value?.where((r) => r.id == _darkId).firstOrNull;
    }

    final session = _Rooms();
    await session.askToJoin(roomId: _darkId, via: const []);
    check((await launch(session))?.asked).equals(true);
    // The next start, before the server has said anything.
    final RoomSummary? kept = await launch(
      LiveSession.restoring(session.userId(), "phone", () async => null),
    );
    check(kept?.asked).equals(true);
    check(kept?.invite).equals(true);
  });
}
