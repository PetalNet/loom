import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/presentation/chat_accounts.dart";
import "package:material_ui/material_ui.dart";

/// A fixture account with a dozen Discord chats no login has claimed.
class _Harbour extends MockLoom {
  @override
  Stream<List<RoomSummary>> rooms() => Stream.value([
    for (var i = 1; i <= 12; i++)
      RoomSummary(
        id: "!harbour$i:example.test",
        name: "Harbour chat $i",
        lastMessage: "Tide table",
        unread: BigInt.zero,
        faces: const [],
        reactions: true,
        previewSettled: true,
        lastRead: false,
        encrypted: true,
        network: "discord",
        dmIdentifiers: const [],
        isDirect: true,
        markedUnread: false,
        invite: false,
        isSpace: false,
        isChannel: false,
        isBridgeBot: false,
        favourite: false,
        lowPriority: false,
        muted: false,
        archived: false,
      ),
  ]);
}

void main() {
  // #56: the missing-name error replaced a snackbar, so it has to be as
  // visible as one, wherever the chat list has scrolled to.
  testWidgets("a missing account name shows with the chat list scrolled down", (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(400, 560);
    addTearDown(t.view.reset);
    final session = _Harbour();
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(home: AssignChats(session, Network.discord)),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text("Assign to"));
    await t.pumpAndSettle();
    await t.tap(find.text("New local account label").last);
    await t.pumpAndSettle();
    final list = find.byType(Scrollable).last;
    // Enough chats that the first ones leave the screen.
    check(find.text("Harbour chat 1").evaluate()).isNotEmpty();
    await t.drag(find.byType(ListView), const Offset(0, -2000));
    await t.pumpAndSettle();
    check(t.state<ScrollableState>(list).position.pixels).isGreaterThan(0);
    check(find.text("Harbour chat 1").evaluate()).isEmpty();
    await t.tap(find.text("Harbour chat 12"));
    await t.pump();
    await t.tap(find.text("Review 1 chat"));
    await t.pump();
    final error = find.text("Enter an account name first.");
    check(error.hitTestable().evaluate()).isNotEmpty();
    check(find.byType(AlertDialog).evaluate()).isEmpty();
    // The cursor is in the field that needs the name.
    final field = find.widgetWithText(TextField, "Account name");
    check(t.widget<TextField>(field).focusNode!.hasFocus).isTrue();
    // Typing a name clears it.
    await t.enterText(field, "Second line");
    await t.pump();
    check(error.evaluate()).isEmpty();
  });
}
