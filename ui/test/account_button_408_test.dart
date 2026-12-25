import "dart:async";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/photo.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/pin_drag.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/view_switcher.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/features/settings/presentation/settings_page.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

/// An account whose chats are not here yet.
class _Loading extends MockLoom {
  final _rooms = StreamController<List<RoomSummary>>.broadcast();

  @override
  Stream<List<RoomSummary>> rooms() => _rooms.stream;
}

/// An account with no chats.
class _Empty extends MockLoom {
  @override
  Stream<List<RoomSummary>> rooms() => Stream.value(const []);
}

void main() {
  final Finder button = find.byTooltip("Account and Settings");

  Future<void> inbox(
    WidgetTester t, {
    MockLoom? session,
    Size size = const Size(384, 832),
    double text = 1,
    bool settle = true,
  }) async {
    SharedPreferences.setMockInitialValues({});
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session ?? MockLoom())],
        child: const MaterialApp(home: Inbox()),
      ),
    );
    await (settle ? t.pumpAndSettle() : t.pump(const Duration(seconds: 1)));
  }

  // Settings from Chats and Channels, without going to Search first (#54).
  testWidgets("Chats and Channels have it in one place, a tap from Settings", (
    t,
  ) async {
    await inbox(t);
    check(find.byType(AccountButton)).findsOne();
    final Rect place = t.getRect(button);
    check(place.width).isGreaterOrEqual(48);
    check(place.height).isGreaterOrEqual(48);
    check(place.right).equals(384 - 12);
    for (final tab in ["Channels", "Chats"]) {
      await t.tap(find.byTooltip(tab));
      await t.pumpAndSettle();
      check(find.byType(AccountButton)).findsOne();
      check(t.getRect(button)).equals(place);
      await t.tap(button);
      await t.pumpAndSettle();
      check(find.byType(SettingsPage)).findsOne();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      check(find.byType(SettingsPage)).findsNothing();
    }
    // Search has it in the same place, in its bar, and no other.
    await t.tap(find.byTooltip("Search"));
    await t.pumpAndSettle();
    check(find.byType(AccountButton)).findsOne();
    check(t.getRect(button)).equals(place);
  });

  testWidgets("it covers none of the pins, and scrolls away with them", (
    t,
  ) async {
    final session = MockLoom();
    for (final Contact p
        in session.book.contacts
            .where(
              (p) => p.kind == Kind.chats && !session.book.pins.contains(p.id),
            )
            .take(6)
            .toList()) {
      await session.setFavourite(roomId: p.routes.first.roomId, on: true);
    }
    // Short enough for the list to scroll.
    await inbox(t, session: session, size: const Size(384, 500));
    await ProviderScope.containerOf(t.element(find.byType(Inbox)))
        .read(controlProvider(session))
        .set("pins.expanded", true);
    await t.pumpAndSettle();
    check(find.byType(PinDrag).evaluate().length).isGreaterThan(6);
    final Rect place = t.getRect(button);
    check(button.hitTestable()).findsOne();
    check(place.bottom)
        .isLessOrEqual(t.getRect(find.byType(PinDrag).first).top);
    await t.drag(find.byType(CustomScrollView), const Offset(0, -400));
    await t.pumpAndSettle();
    check(button.hitTestable()).findsNothing();
    // The tab you are on brings it back.
    await t.tap(find.byTooltip("Chats"));
    await t.pumpAndSettle();
    check(t.getRect(button)).equals(place);
  });

  testWidgets("it is there with no chats, and while they load", (t) async {
    await inbox(t, session: _Empty());
    check(find.text("No chats yet")).findsOne();
    check(button.hitTestable()).findsOne();
    await t.pumpWidget(const SizedBox());
    await inbox(t, session: _Loading(), settle: false);
    check(find.byType(InboxViewSwitcher)).findsNothing();
    check(button.hitTestable()).findsOne();
  });

  testWidgets("it keeps clear of the heading on a narrow phone, large text", (
    t,
  ) async {
    // The real face: a test's own is far wider.
    await t.runAsync(
      () =>
          (FontLoader("Schibsted Grotesk")..addFont(
                rootBundle.load("assets/SchibstedGrotesk-Regular.ttf"),
              ))
              .load(),
    );
    await inbox(
      t,
      session: MockLoom(
        invites: const [
          (
            roomId: "!rota:else.example",
            name: "Allotment rota",
            inviter: "@juno:else.example",
            space: false,
          ),
        ],
      ),
      size: const Size(320, 700),
      text: 2,
    );
    final Rect place = t.getRect(button);
    check(place.size).equals(const Size(48, 48));
    for (final Finder other in [
      find.byType(InboxViewSwitcher),
      find.byType(InviteCount),
      find.byType(PinDrag).first,
    ]) {
      await t.scrollUntilVisible(
        other,
        100,
        scrollable: find
            .descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      check(t.getRect(other).overlaps(place)).isFalse();
    }
    check(t.takeException()).isNull();
  });

  testWidgets("a pull that opens or closes Search never shows two", (t) async {
    await inbox(t);
    for (final searching in [true, false]) {
      final TestGesture g = await t.startGesture(const Offset(200, 300));
      for (var i = 1; i <= 25; i++) {
        await g.moveBy(
          const Offset(0, 8),
          timeStamp: const Duration(milliseconds: 16) * i,
        );
        await t.pump(const Duration(milliseconds: 16));
        check(find.byType(AccountButton)).findsOne();
      }
      await g.up(timeStamp: const Duration(milliseconds: 400));
      for (var i = 0; i < 50; i++) {
        await t.pump(const Duration(milliseconds: 16));
        check(find.byType(AccountButton)).findsOne();
      }
      await t.pumpAndSettle();
      check(find.byType(TextField)).findsExactly(searching ? 1 : 0);
    }
  });

  testWidgets("The profile picture beside search has a ring and opens "
      "Settings", (t) async {
    final session = MockLoom();
    await t.pumpWidget(
      ProviderScope(
        overrides: [...previewOverrides(session)],
        child: const MaterialApp(home: Inbox(search: true)),
      ),
    );
    await t.pumpAndSettle();

    final Finder button = find.byType(AccountButton);
    check(button.evaluate()).length.equals(1);
    check(find.byTooltip("Account and Settings").evaluate()).length.equals(1);

    // A full circle in the theme's primary colour, clear of the photo.
    final Finder ring = find
        .descendant(of: button, matching: find.byType(Container))
        .first;
    final box = t.widget<Container>(ring).decoration! as BoxDecoration;
    final ThemeData theme = Theme.of(t.element(button));
    check(box.shape).equals(BoxShape.circle);
    check((box.border! as Border).top.color).equals(theme.colorScheme.primary);
    check((box.border! as Border).top.width).equals(2);
    final Rect outer = t.getRect(ring);
    final Rect photo = t.getRect(
      find.descendant(of: button, matching: find.byType(AccountPhoto)),
    );
    check(outer.size).equals(const Size.square(AccountButton.extent));
    check(photo.center).equals(outer.center);
    check(outer.width - photo.width).equals(8);
    // The tap target stays a full 48 dp.
    check(t.getSize(find.byType(IconButton).last).height).isGreaterOrEqual(48);

    await t.tap(button);
    await t.pumpAndSettle();
    check(find.byType(SettingsPage).evaluate()).isNotEmpty();
    // Inside Settings the photo is not a button, so it has no ring.
    check(
      find
          .descendant(
            of: find.byType(SettingsPage),
            matching: find.byType(AccountButton),
          )
          .evaluate(),
    ).isEmpty();
  });
}
