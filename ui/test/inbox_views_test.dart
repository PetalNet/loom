import "package:checks/checks.dart";
import "package:flutter/gestures.dart" show kLongPressTimeout;
import "package:flutter/rendering.dart" show RenderParagraph;
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_contacts/loom_contacts.dart";
import "package:loom_ui_shell/src/app/shell.dart" show Shell;
import "package:loom_ui_shell/src/components/avatar.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart"
    show Conversation;
import "package:loom_ui_shell/src/features/conversation/presentation/invite_view.dart"
    show InviteMark;
import "package:loom_ui_shell/src/features/conversation/presentation/trust_lock.dart"
    show TrustLock;
import "package:loom_ui_shell/src/features/inbox/application/inbox_rows.dart"
    show selectedChatProvider;
import "package:loom_ui_shell/src/features/inbox/application/inbox_view.dart"
    show ChatsView;
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/pin_drag.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/swipe_row.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/view_switcher.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/people/domain/people_book.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

import "people_book.dart";

// #242: the inbox's heading is a view switcher, and an invite is answered on
// the chat's own screen. The people, rooms and servers here are made up.
const MockInvite _invite = (
  roomId: "!rota:else.example",
  name: "Allotment rota",
  inviter: "@juno:else.example",
  space: false,
);

void main() {
  Future<MockLoom> open(
    WidgetTester t, {
    List<MockInvite> invites = const [],
    bool search = false,
  }) async {
    t.view.physicalSize = const Size(420, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final session = MockLoom(invites: invites);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: MaterialApp(home: Inbox(search: search)),
      ),
    );
    await t.pumpAndSettle();
    return session;
  }

  final Finder switcher = find.byType(InboxViewSwitcher);
  ChatsView shown(WidgetTester t) => t.widget<InboxViewSwitcher>(switcher).view;

  testWidgets("the heading is above the pins and stays as they scroll away", (
    t,
  ) async {
    await open(t);
    // Short enough for the list to scroll.
    t.view.physicalSize = const Size(420, 500);
    await t.pumpAndSettle();
    final Rect place = t.getRect(switcher);
    check(place.bottom).isLessThan(t.getRect(find.byType(PinDrag).first).top);
    final Rect pin = t.getRect(find.byType(PinDrag).first);
    t
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!
        .jumpTo(30);
    await t.pumpAndSettle();
    check(t.getRect(switcher)).equals(place);
    check(t.getRect(find.byType(PinDrag).first)).equals(pin.translate(0, -30));
    check(switcher.hitTestable()).findsOne();
  });

  testWidgets("a tap on the heading lists the views, and a tap picks one", (
    t,
  ) async {
    await open(t);
    check(shown(t)).equals(ChatsView.recent);
    check(find.text("Alex Bell")).findsNothing();

    await t.tap(switcher);
    await t.pumpAndSettle();
    for (final ChatsView v in ChatsView.values) {
      check(find.text(v.label)).findsAtLeast(1);
    }
    await t.tap(find.text("Archive"));
    await t.pumpAndSettle();
    check(shown(t)).equals(ChatsView.archive);
    // The sample account has one archived chat and one in Low priority.
    check(find.text("Alex Bell")).findsOne();
    check(find.text("Rowan Chen")).findsNothing();

    await t.tap(switcher);
    await t.pumpAndSettle();
    await t.tap(find.text("Low priority").last);
    await t.pumpAndSettle();
    check(find.text("Rowan Chen")).findsOne();
    check(find.text("Alex Bell")).findsNothing();
  });

  testWidgets("press, hold and slide picks a view in one move", (t) async {
    await open(t);
    final TestGesture hold = await t.startGesture(t.getCenter(switcher));
    await t.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await t.pump(const Duration(milliseconds: 300));
    // Onto the fourth row of the list that opened under the heading.
    final Offset archive = t.getCenter(find.text("Archive"));
    await hold.moveTo(archive);
    await t.pump();
    await hold.up();
    await t.pumpAndSettle();
    check(shown(t)).equals(ChatsView.archive);
    check(find.text("Alex Bell")).findsOne();
  });

  testWidgets("letting go off the list keeps the view", (t) async {
    await open(t);
    final TestGesture hold = await t.startGesture(t.getCenter(switcher));
    await t.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await hold.moveBy(const Offset(300, 0));
    await t.pump();
    await hold.up();
    await t.pumpAndSettle();
    check(shown(t)).equals(ChatsView.recent);
    check(find.text("Archive")).findsNothing();
  });

  testWidgets("back from a view is Recent", (t) async {
    await open(t);
    await t.tap(switcher);
    await t.pumpAndSettle();
    await t.tap(find.text("Unread"));
    await t.pumpAndSettle();
    check(shown(t)).equals(ChatsView.unread);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    check(shown(t)).equals(ChatsView.recent);
  });

  testWidgets("Search has no second way in to Archive or Low priority", (
    t,
  ) async {
    await open(t, search: true);
    check(find.byType(InboxViewSwitcher)).findsNothing();
    check(find.widgetWithText(ChoiceChip, "Archive")).findsNothing();
    check(find.widgetWithText(ChoiceChip, "Low")).findsNothing();
    check(find.widgetWithText(ChoiceChip, "Bridges")).findsOne();
    // A search still covers what those views hold.
    await t.enterText(find.byType(TextField), "Alex");
    await t.pumpAndSettle();
    check(find.text("Alex Bell")).findsAtLeast(1);
  });

  testWidgets("no envelope without an invite", (t) async {
    await open(t);
    check(find.byType(InviteCount)).findsNothing();
  });

  testWidgets(
    "a waiting invite shows an envelope that jumps to Invites, where its "
    "row names the sender in full and has nothing to swipe or hold",
    (t) async {
      await open(t, invites: [_invite]);
      // Not a chat yet: Recent does not list it.
      check(find.text("@juno:else.example")).findsNothing();
      check(find.byTooltip("1 invite")).findsOne();
      // The count badge attaches to the upper-right of Recent ⌄ without
      // pushing into the thread's horizontal space.
      final Rect switcher = t.getRect(find.byType(InboxViewSwitcher));
      final Rect badge = t.getRect(find.byType(InviteCount));
      check(badge.right).isLessOrEqual(switcher.right + 8);
      check(badge.top).isLessThan(switcher.center.dy);

      await t.tap(find.byType(InviteCount));
      await t.pumpAndSettle();
      check(shown(t)).equals(ChatsView.invites);
      check(find.byType(InviteCount)).findsNothing();
      check(find.text("@juno:else.example")).findsOne();
      check(find.text("Invite to a chat called “Allotment rota”")).findsOne();
      check(find.byType(SwipeRow)).findsNothing();

      await t.longPress(find.text("@juno:else.example"));
      await t.pumpAndSettle();
      check(find.text("Archive")).findsNothing();
      check(find.text("Mute")).findsNothing();
    },
  );

  testWidgets("an invite opens the chat screen with Accept and Decline in "
      "place of the message bar, and accepting makes it the chat", (t) async {
    await open(t, invites: [_invite]);
    await t.tap(find.byType(InviteCount));
    await t.pumpAndSettle();
    await t.tap(find.text("@juno:else.example"));
    await t.pumpAndSettle();

    check(find.text("@juno:else.example")).findsOne();
    check(find.textContaining("called “Allotment rota”.")).findsOne();
    check(find.widgetWithText(FilledButton, "Accept")).findsOne();
    check(find.widgetWithText(FilledButton, "Decline")).findsOne();
    check(find.byType(TextField)).findsNothing();
    // All there is of the room is the inviter's word, so no lock (#414).
    check(find.byType(TrustLock)).findsNothing();
    // Only Ignore is offered for an invite.
    await t.tap(find.byTooltip("More options"));
    await t.pumpAndSettle();
    check(find.text("Ignore sender")).findsOne();
    check(find.text("Chat settings")).findsNothing();
    check(find.text("Shared media")).findsNothing();
    await t.tapAt(const Offset(10, 400));
    await t.pumpAndSettle();

    await t.tap(find.text("Accept"));
    await t.pumpAndSettle();
    check(find.text("Accept")).findsNothing();
    check(find.byType(TextField)).findsOne();
    check(find.byType(TrustLock)).findsOne();
    // Now it is the room's own name.
    check(find.text("Allotment rota")).findsAtLeast(1);
  });

  testWidgets("in two panes, an accepted invite that turns out to be a saved "
      "person's room stays open as their chat", (t) async {
    t.view.physicalSize = const Size(1220, 850);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final session = MockLoom(invites: [_invite]);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: const MaterialApp(home: Shell()),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byType(InviteCount));
    await t.pumpAndSettle();
    await t.tap(find.text("@juno:else.example"));
    await t.pumpAndSettle();
    check(find.widgetWithText(FilledButton, "Accept")).findsOne();

    // The room is one of a saved person's: the contacts say so only once
    // it is no longer an invite.
    final ProviderContainer scope = ProviderScope.containerOf(
      t.element(find.byType(Shell)),
    );
    final Contact friend = session.book.contacts.firstWhere(
      (p) => p.name == "Milo Reyes",
    );
    check(scope.read(selectedChatProvider))
        .isNotNull()
        .has((s) => s.personId, "personId")
        .not((id) => id.equals(friend.id));
    scope
        .read(addressBookProvider(session))
        .store
        .link(friend.id, ContactStore.key(session.userId(), _invite.roomId));

    await t.tap(find.text("Accept"));
    await t.pumpAndSettle();
    check(find.text("Accept")).findsNothing();
    check(find.byType(Conversation)).findsOne();
    check(find.byType(TextField)).findsOne();
    check(t.widget<Conversation>(find.byType(Conversation)).person.routes)
        .any((r) => r.has((r) => r.roomId, "roomId").equals(_invite.roomId));
    // The selection names who the room belongs to now.
    check(scope.read(selectedChatProvider)).isNotNull()
      ..has((s) => s.personId, "personId").equals(friend.id)
      ..has((s) => s.roomId, "roomId").equals(_invite.roomId);
  });

  testWidgets("a long sender ID is never cut short, in the list or on the "
      "screen", (t) async {
    const id =
        "@customer-support-and-account-services-team:accounts.else.example";
    await open(
      t,
      invites: [
        (roomId: "!x:else.example", name: "Help", inviter: id, space: false),
      ],
    );
    await t.tap(find.byType(InviteCount));
    await t.pumpAndSettle();
    void whole() {
      final RenderParagraph text = t.renderObject<RenderParagraph>(
        find.text(id),
      );
      check(text.didExceedMaxLines).isFalse();
      check(text.maxLines).isNull();
    }

    whole();
    await t.tap(find.text(id));
    await t.pumpAndSettle();
    check(find.widgetWithText(FilledButton, "Accept")).findsOne();
    whole();
  });

  testWidgets("an invite cannot pass for somebody already here", (t) async {
    await open(
      t,
      invites: [
        (
          roomId: "!x:else.example",
          name: "\u202EMilo\u200B Reyes",
          inviter: "@juno\u200B:else.example",
          space: false,
        ),
      ],
    );
    await t.tap(find.byType(InviteCount));
    await t.pumpAndSettle();
    // Named by who sent it, with what the ID hides made visible; the name
    // it gives itself is only quoted, and there is no photo or mark.
    check(find.text(r"@juno\u{200b}:else.example")).findsOne();
    check(find.text("Milo Reyes")).findsNothing();
    check(find.text("Invite to a chat called “Milo Reyes”")).findsOne();
    check(find.byType(InviteMark)).findsOne();
    check(find.byType(Avatar)).findsNothing();
  });

  testWidgets("a space's invite is listed too, and accepting it leaves no "
      "chat open", (t) async {
    final MockLoom session = await open(
      t,
      invites: [
        (
          roomId: "!s:else.example",
          name: "Allotments",
          inviter: "@juno:else.example",
          space: true,
        ),
      ],
    );
    await t.tap(find.byType(InviteCount));
    await t.pumpAndSettle();
    check(find.text("Invite to a space called “Allotments”")).findsOne();
    await t.tap(find.text("@juno:else.example"));
    await t.pumpAndSettle();
    check(find.text("Space invite")).findsOne();
    await t.tap(find.text("Accept"));
    await t.pumpAndSettle();
    check(find.byType(TextField)).findsNothing();
    check(find.text("No invites")).findsOne();
    final List<RoomSummary>? rooms = await t.runAsync(
      () => session.rooms().first,
    );
    check(rooms!.singleWhere((r) => r.id == "!s:else.example").invite)
        .isFalse();
  });

  testWidgets("on a phone, an accepted invite turns into the chat of the "
      "person it belongs to", (t) async {
    final MockLoom session = await open(t, invites: [_invite]);
    await t.tap(find.byType(InviteCount));
    await t.pumpAndSettle();
    await t.tap(find.text("@juno:else.example"));
    await t.pumpAndSettle();
    ProviderScope.containerOf(
          t.element(find.byType(Inbox, skipOffstage: false)),
        )
        .read(addressBookProvider(session))
        .store
        .link("milo", ContactStore.key(session.userId(), _invite.roomId));
    await t.tap(find.text("Accept"));
    await t.pumpAndSettle();
    check(find.byType(TextField)).findsOne();
    check(find.text("Milo Reyes")).findsAtLeast(1);
    check(find.text("@juno:else.example")).findsNothing();
  });

  testWidgets("an invite that does not say who sent it can only be "
      "declined", (t) async {
    final MockLoom session = await open(
      t,
      invites: [
        (
          roomId: "!x:else.example",
          name: "Allotment rota",
          inviter: null,
          space: false,
        ),
      ],
    );
    // It waits for an answer like any other, and says what is missing.
    check(find.byTooltip("1 invite")).findsOne();
    await t.tap(find.byType(InviteCount));
    await t.pumpAndSettle();
    await t.tap(find.text("Unknown sender"));
    await t.pumpAndSettle();
    check(find.text("Unknown sender")).findsOne();
    check(find.textContaining("can only be declined")).findsOne();
    check(find.text("Accept")).findsNothing();
    check(find.byTooltip("More options")).findsNothing();
    await t.tap(find.text("Decline"));
    await t.pumpAndSettle();
    check(find.text("No invites")).findsOne();
    final List<RoomSummary>? rooms = await t.runAsync(
      () => session.rooms().first,
    );
    check(rooms!.where((r) => r.id == "!x:else.example")).isEmpty();
  });

  testWidgets("declining leaves the screen and the invite is gone", (t) async {
    final MockLoom session = await open(t, invites: [_invite]);
    await t.tap(find.byType(InviteCount));
    await t.pumpAndSettle();
    await t.tap(find.text("@juno:else.example"));
    await t.pumpAndSettle();
    await t.tap(find.text("Decline"));
    await t.pumpAndSettle();

    check(find.text("Decline")).findsNothing();
    check(find.text("@juno:else.example")).findsNothing();
    check(find.text("No invites")).findsOne();
    final List<RoomSummary>? rooms = await t.runAsync(
      () => session.rooms().first,
    );
    check(rooms!.where((r) => r.id == _invite.roomId)).isEmpty();
  });

  testWidgets("Ignore asks first, then ignores the sender and declines", (
    t,
  ) async {
    final MockLoom session = await open(t, invites: [_invite]);
    await t.tap(find.byType(InviteCount));
    await t.pumpAndSettle();
    await t.tap(find.text("@juno:else.example"));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip("More options"));
    await t.pumpAndSettle();
    await t.tap(find.text("Ignore sender"));
    await t.pumpAndSettle();
    check(find.text("Ignore @juno:else.example?")).findsOne();
    check(await t.runAsync(() => session.ignoredUsers().first))
        .isNotNull()
        .isEmpty();
    await t.tap(find.text("Ignore"));
    await t.pumpAndSettle();

    check(await t.runAsync(() => session.ignoredUsers().first))
        .isNotNull()
        .deepEquals(["@juno:else.example"]);
    check(find.text("@juno:else.example")).findsNothing();
  });

  RoomSummary room(String id, {bool invite = false}) => RoomSummary(
    id: id,
    name: invite ? "Mira Okafor" : "Mira",
    previewSettled: true,
    lastRead: false,
    unread: BigInt.zero,
    encrypted: false,
    network: "matrix",
    // The same number as the chat already there.
    dmIdentifiers: const ["tel:+15550100"],
    isDirect: true,
    markedUnread: false,
    invite: invite,
    inviter: invite ? "@someone:else.example" : null,
    isSpace: false,
    isChannel: false,
    isBridgeBot: false,
    favourite: false,
    lowPriority: false,
    muted: false,
    archived: false,
    faces: const [],
    reactions: true,
  );

  test("an invite is its own row, whatever handles it claims", () {
    final List<ThreadRow> rows = inboxOf("@me:example", [
      room("!known:example"),
      room("!claims:else.example", invite: true),
    ]);
    check(rows.length).equals(2);
    check({for (final r in rows) r.latest.roomId: r.folder}).deepEquals({
      "!known:example": Folder.inbox,
      "!claims:else.example": Folder.invites,
    });
  });

  test("the contacts neither merge an invite nor write down what it says", () {
    final book = AddressBook(MockLoom(), null, noLinks)
      ..update([room("!known:example")]);
    addTearDown(book.dispose);
    final int before = book.store.revision;
    book.update([
      room("!known:example"),
      room("!claims:else.example", invite: true),
    ]);
    check(book.store.revision).equals(before);
    check([
      for (final card in book.cards) [for (final r in card.routes) r.roomId],
    ]).deepEquals([
      ["!claims:else.example"],
      ["!known:example"],
    ]);
  });

  test("an invite back to a saved person's room is not their card", () {
    final book = AddressBook(MockLoom(), null, noLinks)
      ..update([room("!known:example")]);
    addTearDown(book.dispose);
    final String saved = book.cards.single.id;
    book.store
      ..save(saved)
      ..put("name/$saved", "Mira");
    book.update([room("!known:example", invite: true)]);
    final Contact invite = book.cards.singleWhere((c) => c.routes.isNotEmpty);
    check(invite.id).not((id) => id.equals(saved));
    check(invite.name).equals("@someone:else.example");
    check(book.names["!known:example"]).equals("@someone:else.example");
    check(book.cards.singleWhere((c) => c.id == saved))
        .has((c) => c.routes, "routes")
        .isEmpty();
  });
}
