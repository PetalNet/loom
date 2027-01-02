import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/theme.dart";
import "package:loom_ui_shell/src/components/photo.dart";
import "package:loom_ui_shell/src/components/settings_rows.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/swipe_row.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/preferences.dart";
import "package:loom_ui_shell/src/features/settings/presentation/account_devices.dart";
import "package:loom_ui_shell/src/features/settings/presentation/chat_preferences.dart";
import "package:loom_ui_shell/src/features/settings/presentation/settings_page.dart";
import "package:material_ui/material_ui.dart";

class _Logins extends MockLoom {
  @override
  Stream<List<RoomSummary>> rooms() => Stream.value([
    for (final id in ["work", "personal", "unknown", "local1", "local2"])
      RoomSummary(
        id: "!$id:server",
        name: "Secret room $id",
        lastMessage: "Secret preview",
        unread: BigInt.zero,
        faces: const [],
        reactions: true,
        previewSettled: true,
        lastRead: false,
        encrypted: true,
        network: id == "unknown" ? "snapchat" : "discord",
        localBridge: id.startsWith("local"),
        bridgeAccount: id == "unknown" || id.startsWith("local")
            ? null
            : '["bridge","$id"]',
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

Future<void> _settings(WidgetTester tester, {double width = 390}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 844);
  addTearDown(tester.view.reset);
  final session = _Logins();
  await tester.pumpWidget(
    ProviderScope(
      overrides: previewOverrides(session),
      child: const MaterialApp(home: SettingsPage()),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _reveal(WidgetTester tester, String text) async {
  // The test font is wide enough to wrap the menu's details, which can put
  // its last rows below the fold.
  if (find.text(text).evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      find.text(text),
      200,
      scrollable: find.byType(Scrollable).first,
    );
  }
  // Built, but its title is under the fold.
  if (find.text(text).hitTestable().evaluate().isEmpty) {
    final double under =
        tester.getCenter(find.text(text).first).dy -
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    await tester.drag(find.byType(Scrollable).first, Offset(0, -under - 48));
    await tester.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester tester, String text) async {
  await _reveal(tester, text);
  await tester.tap(find.text(text).first);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets("local bridge history stays separate from missing logins", (
    t,
  ) async {
    await _settings(t);
    await _tap(t, "Chat accounts");
    check(find.text("2 chats · On other devices").evaluate()).isNotEmpty();
    check(find.text("2 chats · Choose an account").evaluate()).isEmpty();
    await _tap(t, "Local bridge history");
    check(find.text("Secret room local1").evaluate()).isNotEmpty();
    check(find.text("Secret room local2").evaluate()).isNotEmpty();
    check(find.text("Secret room unknown").evaluate()).isEmpty();
  });

  testWidgets("Search opens Background delivery on Android", (t) async {
    const channel = MethodChannel("dev.petalnet.loom/matrix_delivery");
    const system = MethodChannel("dev.petalnet.loom/alerts");
    final TestDefaultBinaryMessenger messenger =
        t.binding.defaultBinaryMessenger
          ..setMockMethodCallHandler(
            system,
            (call) async => {"permission": true},
          )
          ..setMockMethodCallHandler(
            channel,
            (call) async => call.method == "globalEnabled",
          );
    addTearDown(() {
      messenger
        ..setMockMethodCallHandler(system, null)
        ..setMockMethodCallHandler(channel, null);
    });
    await _settings(t);
    // One way in by browsing, on Notifications (#418), and it is searchable.
    check(find.text("Background delivery").evaluate()).isEmpty();
    await _tap(t, "Notifications");
    check(find.text("Background delivery").evaluate()).length.equals(1);
    await t.pageBack();
    await t.pumpAndSettle();
    for (final words in ["background", "battery"]) {
      await t.enterText(find.byType(TextField).first, words);
      await t.pumpAndSettle();
      check(
        because: words,
        find.text("Background delivery").evaluate(),
      ).length.equals(1);
    }
    await _tap(t, "Background delivery");
    check(find.text("Notification permission").evaluate()).length.equals(1);
    check(
      t
          .widget<SettingsRow>(
            find.widgetWithText(SettingsRow, "Keep accounts connected"),
          )
          .value,
    ).equals(true);
    check(find.byType(Switch).evaluate()).length.equals(1);
    check(find.text("Receive in background").evaluate()).isEmpty();
    check(find.text("Message alerts").evaluate()).isEmpty();
  });

  testWidgets("Global message alerts remain in Notifications", (t) async {
    await _settings(t);
    await _tap(t, "Notifications");
    check(
      t
          .widget<SettingsRow>(
            find.widgetWithText(SettingsRow, "Message alerts"),
          )
          .value,
    ).equals(true);
    // What mute does is said there, not in a row that does nothing.
    check(find.text("Chat mute").evaluate()).isEmpty();
    check(find.textContaining("Muted chats stay quiet").evaluate()).length
        .equals(1);
  });

  testWidgets(
    "Settings search uses feature aliases and services, never messages",
    (t) async {
      await _settings(t);
      for (final MapEntry<String, String> entry in {
        "invisible": "Privacy",
        "read receipts": "Privacy",
        "Tapback": "Reactions",
        "show room events": "Appearance",
        "show chat changes": "Appearance",
        "Snapchat": "Chat accounts",
        "swipe": "Swipe actions",
        "Secret preview": "No matching settings",
        "Secret room": "No matching settings",
      }.entries) {
        await t.enterText(find.byType(TextField).first, entry.key);
        await t.pumpAndSettle();
        check(find.text(entry.value).evaluate()).isNotEmpty();
      }
    },
  );

  testWidgets(
    "Wide settings keeps categories and highlights the selected one",
    (t) async {
      await _settings(t, width: 1150);
      await _tap(t, "Appearance");
      check(find.text("Dark appearance").evaluate()).isNotEmpty();
      check(find.text("Settings").evaluate()).isNotEmpty();
      check(
        t
            .widget<ListTile>(find.widgetWithText(ListTile, "Appearance"))
            .selected,
      ).isTrue();
      await _tap(t, "Chats");
      check(find.text("Swipe actions").evaluate()).isNotEmpty();
    },
  );

  testWidgets(
    "Phone navigation follows Chats and Swipe actions back to settings",
    (t) async {
      await _settings(t);
      await _tap(t, "Chats");
      await _tap(t, "Swipe actions");
      check(find.text("Swipe left").evaluate()).isNotEmpty();
      await t.pageBack();
      await t.pumpAndSettle();
      check(find.text("Show chat changes").evaluate()).isNotEmpty();
      await t.pageBack();
      await t.pumpAndSettle();
      check(find.text("Settings").evaluate()).isNotEmpty();
    },
  );

  testWidgets(
    "Separate account cards keep bridge identity and unresolved rooms",
    (t) async {
      await _settings(t);
      await _tap(t, "Chat accounts");
      check(find.text("Discord · work").evaluate()).isNotEmpty();
      check(find.text("Discord · personal").evaluate()).isNotEmpty();
      // Every entry on the page is the one shared tile (#416).
      check(find.widgetWithText(SettingsRow, "Discord · work").evaluate())
          .isNotEmpty();
      check(find.widgetWithText(SettingsRow, "Snapchat").evaluate())
          .isNotEmpty();
      check(
        find
            .ancestor(
              of: find.text("Discord · work"),
              matching: find.byType(SettingsGroup),
            )
            .evaluate(),
      ).isNotEmpty();
      // The leftover chats say what they are and what to do about them.
      check(find.text("Unassigned chats").evaluate()).isEmpty();
      check(find.text("Chats with no account").evaluate()).isNotEmpty();
      check(find.text("1 chat · Choose an account").evaluate()).isNotEmpty();
      check(find.textContaining("can’t tell which login").evaluate())
          .isNotEmpty();
      await _tap(t, "Discord · work");
      check(find.text("Edit name and icon").evaluate()).isNotEmpty();
      check(find.text("Discord · personal").evaluate()).isEmpty();
    },
  );

  testWidgets(
    "First swipe reveals a gear, tap opens real settings, Back returns to inbox",
    (t) async {
      final session = _Logins();
      final actions = <SwipeChoice>[];
      await t.pumpWidget(
        ProviderScope(
          overrides: previewOverrides(session),
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (c) => SwipeRow(
                  haptics: () => false,
                  left: SwipeChoice.setup,
                  right: SwipeChoice.setup,
                  run: (action) async {
                    actions.add(action);
                    await c.openPage<void>(
                      const SettingsPage(initialPage: "swipes"),
                    );
                  },
                  child: const ListTile(title: Text("Inbox row")),
                ),
              ),
            ),
          ),
        ),
      );
      await t.drag(find.text("Inbox row"), const Offset(-110, 0));
      await t.pumpAndSettle();
      check(actions).isEmpty();
      await t.tap(find.byTooltip("Set up swipe actions"));
      await t.pumpAndSettle();
      check(actions).deepEquals([SwipeChoice.setup]);
      await _tap(t, "Swipe left");
      await _tap(t, "Ghost Mode");
      check(find.byTooltip("Reset swipe left").evaluate()).isNotEmpty();
      check(find.text("Set up").evaluate()).length.equals(1);
      await t.pageBack();
      await t.pumpAndSettle();
      check(find.text("Inbox row").evaluate()).isNotEmpty();
    },
  );

  testWidgets("Back follows Account icons to Appearance", (t) async {
    await _settings(t);
    await _tap(t, "Appearance");
    await _tap(t, "Account icons");
    await t.pageBack();
    await t.pumpAndSettle();
    check(find.text("Dark appearance").evaluate()).isNotEmpty();
  });
  // #449: a link from one settings page into another.
  testWidgets("Back from a linked page returns to the page the link was on", (
    t,
  ) async {
    await _settings(t);
    await _tap(t, "Appearance");
    await _tap(t, "Combine networks");
    check(find.text("Show chat changes").evaluate()).isNotEmpty();
    await t.tap(find.byTooltip("Back"));
    // Part-way through, Appearance is what sits behind, never the Settings menu.
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    check(find.text("Haptic feedback").evaluate()).isNotEmpty();
    check(find.text("Search settings").evaluate()).isEmpty();
    await t.pumpAndSettle();
    check(find.text("Haptic feedback").evaluate()).isNotEmpty();
    check(find.text("Show chat changes").evaluate()).isEmpty();
    await t.pageBack();
    await t.pumpAndSettle();
    check(find.text("Search settings").evaluate()).isNotEmpty();
  });

  testWidgets("The system back step leaves a linked page the same way", (
    t,
  ) async {
    await _settings(t);
    await _tap(t, "Appearance");
    await _tap(t, "Combine networks");
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    check(find.text("Haptic feedback").evaluate()).isNotEmpty();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    check(find.text("Search settings").evaluate()).isNotEmpty();
    check(find.text("Haptic feedback").evaluate()).isEmpty();
  });

  // A page a settings page opens itself, such as one chat account.
  for (final width in [390.0, 1100.0]) {
    testWidgets("The system back step closes only the page a settings page "
        "opened, at $width wide", (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 844);
      addTearDown(t.view.reset);
      final session = _Logins();
      await t.pumpWidget(
        ProviderScope(
          overrides: previewOverrides(session),
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (c) => TextButton(
                  onPressed: () => c.openPage<void>(const SettingsPage()),
                  child: const Text("Open settings"),
                ),
              ),
            ),
          ),
        ),
      );
      await _tap(t, "Open settings");
      await _tap(t, "Chat accounts");
      final Finder accounts = find.widgetWithText(AppBar, "Chat accounts");
      check(accounts.evaluate()).isNotEmpty();
      await t.tap(find.byType(SettingsRow).first);
      await t.pumpAndSettle();
      check(accounts.evaluate()).isEmpty();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      // One step: back on Chat accounts, still in Settings.
      check(accounts.evaluate()).isNotEmpty();
      check(find.text("Open settings").evaluate()).isEmpty();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      if (width < 600) {
        check(find.text("Search settings").evaluate()).isNotEmpty();
        check(accounts.evaluate()).isEmpty();
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
      }
      check(find.text("Open settings").evaluate()).isNotEmpty();
      check(find.text("Search settings").evaluate()).isEmpty();
    });
  }

  testWidgets("A linked page slides in over the page the link was on", (
    t,
  ) async {
    await _settings(t);
    await _tap(t, "Appearance");
    await _reveal(t, "Combine networks");
    await t.tap(find.text("Combine networks"));
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    check(find.text("Haptic feedback").evaluate()).isNotEmpty();
    check(find.text("Show chat changes").evaluate()).isNotEmpty();
    await t.pumpAndSettle();
    check(find.text("Haptic feedback").evaluate()).isEmpty();
  });

  testWidgets("On a wide window a linked page has a way back", (t) async {
    await _settings(t, width: 1100);
    // Pages picked from the list have nothing to go back to.
    check(find.byTooltip("Back").evaluate()).isEmpty();
    await _tap(t, "Appearance");
    check(find.byTooltip("Back").evaluate()).isEmpty();
    await _tap(t, "Combine networks");
    check(find.text("Show chat changes").evaluate()).isNotEmpty();
    check(find.byTooltip("Back").evaluate()).length.equals(1);
    await t.tap(find.byTooltip("Back"));
    await t.pumpAndSettle();
    check(find.text("Haptic feedback").evaluate()).isNotEmpty();
    check(find.text("Show chat changes").evaluate()).isEmpty();
    check(find.byTooltip("Back").evaluate()).isEmpty();
    // Picking from the list starts over: no trail left behind.
    await _tap(t, "Chats");
    await _tap(t, "Swipe actions");
    check(find.byTooltip("Back").evaluate()).length.equals(1);
    await _tap(t, "Appearance");
    check(find.text("Dark appearance").evaluate()).isNotEmpty();
    check(find.byTooltip("Back").evaluate()).isEmpty();
  });

  testWidgets("Settings opened from the app keeps its own way out", (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    final session = _Logins();
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (c) => TextButton(
                onPressed: () => c.openPage<void>(const SettingsPage()),
                child: const Text("Open settings"),
              ),
            ),
          ),
        ),
      ),
    );
    await _tap(t, "Open settings");
    check(find.byTooltip("Back").evaluate()).length.equals(1);
    await _tap(t, "Appearance");
    await _tap(t, "Combine networks");
    for (final shown in ["Haptic feedback", "Search settings"]) {
      await t.pageBack();
      await t.pumpAndSettle();
      check(find.text(shown).evaluate()).isNotEmpty();
    }
    await t.pageBack();
    await t.pumpAndSettle();
    check(find.text("Open settings").evaluate()).isNotEmpty();
    check(find.text("Search settings").evaluate()).isEmpty();
  });

  testWidgets("Back restores Settings search", (t) async {
    await _settings(t);
    await t.enterText(find.byType(TextField).first, "invisible");
    await t.pumpAndSettle();
    await _tap(t, "Privacy");
    await t.pageBack();
    await t.pumpAndSettle();
    check(t.widget<TextField>(find.byType(TextField).first).controller?.text)
        .equals("invisible");
  });

  testWidgets("The photo on Settings is not a second way into Settings", (
    t,
  ) async {
    await _settings(t);
    check(find.byType(AccountPhoto).evaluate()).length.equals(1);
    check(find.byTooltip("My account").evaluate()).isEmpty();
    await t.tap(find.byType(AccountPhoto));
    await t.pumpAndSettle();
    check(find.text("Search settings").evaluate()).isNotEmpty();
    check(find.byType(AccountDevices).evaluate()).isEmpty();
  });

  testWidgets("Privacy opens the Ghost Mode timers", (t) async {
    await _settings(t);
    await _tap(t, "Privacy");
    await _tap(t, "Timer and ghosted chats");
    for (final label in ["15m", "1h", "Tomorrow", "∞"]) {
      check(find.text(label).evaluate()).length.equals(1);
    }
    check(find.text("Turn off").evaluate()).isEmpty();
    await _tap(t, "1h");
    check(find.text("Ghost Mode is on everywhere").evaluate()).length.equals(1);
    await _tap(t, "Turn off");
    check(find.text("Ghost Mode is on everywhere").evaluate()).isEmpty();
  });

  testWidgets(
    "Chats and About hold settings, not notes or a second sync status",
    (t) async {
      await _settings(t);
      await _tap(t, "Chats");
      check(find.text("Read behavior").evaluate()).isEmpty();
      // Read receipts are a Privacy setting; Chats does not link to it.
      check(find.text("Read receipts").evaluate()).isEmpty();
      // Every row on the page does something.
      for (final SettingsRow row in t.widgetList<SettingsRow>(
        find.byType(SettingsRow),
      )) {
        check(row.onTap != null || row.onChanged != null).isTrue();
      }
      await t.pageBack();
      await t.pumpAndSettle();
      check(find.text("Advanced & about").evaluate()).isEmpty();
      await _tap(t, "About");
      check(find.text("Version").evaluate()).isNotEmpty();
      check(find.text("Open-source licenses").evaluate()).isNotEmpty();
      check(find.text("Matrix sync").evaluate()).isEmpty();
    },
  );

  testWidgets("Settings pages have no On this device heading", (t) async {
    await _settings(t);
    for (final page in ["Chats", "Privacy", "Appearance"]) {
      await _tap(t, page);
      check(find.byType(SettingsGroup).evaluate()).isNotEmpty();
      check(find.text("On this device").evaluate()).isEmpty();
      await t.pageBack();
      await t.pumpAndSettle();
    }
  });

  testWidgets("Appearance can follow the system theme", (t) async {
    await _settings(t);
    await _tap(t, "Appearance");
    final Finder dark = find.widgetWithText(SettingsRow, "Dark appearance");
    check(dark.evaluate()).isNotEmpty();
    await _tap(t, "Use system setting");
    final ProviderContainer scope = ProviderScope.containerOf(
      t.element(find.byType(SettingsPage)),
    );
    check(scope.read(preferencesProvider).system).isTrue();
    check(scope.read(preferencesProvider).night).isTrue();
    // Nothing to choose while the system decides, so the row is gone, not
    // greyed out.
    check(dark.evaluate()).isEmpty();
    // System theme, haptics and room events remain available.
    check(find.byType(Switch).evaluate().length).equals(3);
    await t.pageBack();
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      find.textContaining("System · "),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    check(find.textContaining("System · ").evaluate()).isNotEmpty();
  });

  testWidgets("Dark appearance slides shut with the rows below it", (t) async {
    await _settings(t);
    await _tap(t, "Appearance");
    final Finder dark = find.widgetWithText(SettingsRow, "Dark appearance");
    final Finder haptics = find.widgetWithText(SettingsRow, "Haptic feedback");
    final double open = t.getTopLeft(haptics).dy;
    final double height = t.getSize(dark).height;
    await t.tap(find.text("Use system setting"));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    // Part way: still there, and the next row has moved up by less than the
    // whole row.
    check(dark.evaluate()).isNotEmpty();
    check(t.getTopLeft(haptics).dy).isLessThan(open);
    check(t.getTopLeft(haptics).dy).isGreaterThan(open - height - 2);
    await t.pumpAndSettle();
    check(dark.evaluate()).isEmpty();
    check(t.getTopLeft(haptics).dy).equals(open - height - 2);
    await _tap(t, "Use system setting");
    check(dark.evaluate()).isNotEmpty();
    check(t.getTopLeft(haptics).dy).equals(open);
  });

  testWidgets("Appearance links to the other settings that change how Loom "
      "looks, and Back returns to it", (t) async {
    await _settings(t);
    await _tap(t, "Appearance");
    check(find.widgetWithText(SettingsRow, "Account icons").evaluate())
        .isNotEmpty();
    check(find.text("Chats · Combined").evaluate()).isNotEmpty();
    check(find.text("Notifications · Full previews").evaluate()).isNotEmpty();
    for (final (link, page) in [
      ("Combine networks", "Chats"),
      ("Notification previews", "Notifications"),
      ("Account icons", "Chat accounts"),
    ]) {
      await _tap(t, link);
      check(find.widgetWithText(AppBar, page).evaluate()).isNotEmpty();
      await t.pageBack();
      await t.pumpAndSettle();
      check(find.widgetWithText(AppBar, "Appearance").evaluate()).isNotEmpty();
    }
  });

  // #421: a link to a setting points that setting out.
  Color surface(WidgetTester t, String row) => t
      .widget<Material>(
        find
            .ancestor(
              of: find.widgetWithText(SettingsRow, row),
              matching: find.byType(Material),
            )
            .first,
      )
      .color!;

  testWidgets("A link to a setting tints that row, then lets it go", (t) async {
    await _settings(t);
    final ColorScheme colors = Theme.of(t.element(find.byType(SettingsPage)))
        .colorScheme;
    await _tap(t, "Appearance");
    await _reveal(t, "Notification previews");
    await t.tap(find.text("Notification previews"));
    await t.pump();
    // It arrives tinted with the page: no fade in after the slide.
    await t.pump(const Duration(milliseconds: 60));
    check(surface(t, "Sender only")).equals(colors.secondaryContainer);
    check(surface(t, "Message alerts")).equals(colors.surfaceContainer);
    await t.pump(const Duration(milliseconds: 2000));
    check(surface(t, "Sender only")).equals(colors.secondaryContainer);
    // Then one fade, part-way between the two colours.
    await t.pump(const Duration(milliseconds: 640));
    final Color mid = surface(t, "Sender only");
    check(mid).not((c) => c.equals(colors.secondaryContainer));
    check(mid).not((c) => c.equals(colors.surfaceContainer));
    await t.pumpAndSettle();
    check(surface(t, "Sender only")).equals(colors.surfaceContainer);
    // Following the link again points it out again.
    await t.pageBack();
    await t.pumpAndSettle();
    await _reveal(t, "Notification previews");
    await t.tap(find.text("Notification previews"));
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    check(surface(t, "Sender only")).equals(colors.secondaryContainer);
    await t.pumpAndSettle();
  });

  testWidgets("A page picked from the Settings list tints nothing", (t) async {
    await _settings(t);
    final ColorScheme colors = Theme.of(t.element(find.byType(SettingsPage)))
        .colorScheme;
    // Its row starts under the fold on a phone this size.
    await t.drag(find.byType(Scrollable).first, const Offset(0, -80));
    await t.pumpAndSettle();
    await t.tap(find.text("Privacy"));
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    check(surface(t, "Private Matrix receipts"))
        .equals(colors.surfaceContainer);
    await t.pumpAndSettle();
  });

  testWidgets("The links on Appearance tint what they are about", (t) async {
    await _settings(t);
    final ColorScheme colors = Theme.of(t.element(find.byType(SettingsPage)))
        .colorScheme;
    await _tap(t, "Appearance");
    await _reveal(t, "Combine networks");
    await t.tap(find.text("Combine networks"));
    await t.pump();
    // Once the page is in: the link row on Appearance has the same title.
    await t.pump(const Duration(milliseconds: 700));
    check(surface(t, "Combine networks")).equals(colors.secondaryContainer);
    check(surface(t, "Swipe actions")).equals(colors.surfaceContainer);
    await t.pumpAndSettle();
    await t.pageBack();
    await t.pumpAndSettle();
    // A link about a choice between rows tints the whole group together.
    await _reveal(t, "Notification previews");
    await t.tap(find.text("Notification previews"));
    await t.pump();
    // Once the page is in: the link row on Appearance has the same title.
    await t.pump(const Duration(milliseconds: 700));
    for (final row in ["Full", "Sender only", "Private"]) {
      check(
        because: row,
        find.widgetWithText(SettingsRow, row).evaluate(),
      ).isNotEmpty();
      check(because: row, surface(t, row)).equals(colors.secondaryContainer);
    }
    check(surface(t, "Message alerts")).equals(colors.surfaceContainer);
    await t.pumpAndSettle();
    check(surface(t, "Sender only")).equals(colors.surfaceContainer);
  });

  testWidgets("With reduced motion the tint leaves in one step", (t) async {
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await _settings(t);
    final ColorScheme colors = Theme.of(t.element(find.byType(SettingsPage)))
        .colorScheme;
    await _tap(t, "Appearance");
    await _reveal(t, "Notification previews");
    await t.tap(find.text("Notification previews"));
    await t.pump();
    await t.pump(const Duration(milliseconds: 2900));
    check(surface(t, "Sender only")).equals(colors.secondaryContainer);
    await t.pump(const Duration(milliseconds: 200));
    check(surface(t, "Sender only")).equals(colors.surfaceContainer);
  });

  testWidgets("A linked setting below the fold is scrolled into view", (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 300);
    addTearDown(t.view.reset);
    Widget page(String? target) => MaterialApp(
      home: Scaffold(
        body: SettingsHighlight(
          target: target,
          child: ListView(
            children: const [
              SettingsGroup("Sounds", [
                SettingsRow("Chime", detail: "Plays for new messages"),
                SettingsRow("Buzz", detail: "Plays for mentions"),
                SettingsRow("Hum", detail: "Plays for calls"),
                SettingsRow("Whistle", detail: "Plays for reminders"),
              ]),
            ],
          ),
        ),
      ),
    );
    await t.pumpWidget(page(null));
    check(t.getRect(find.text("Whistle")).bottom).isGreaterThan(300);
    await t.pumpWidget(page("Whistle"));
    await t.pumpAndSettle();
    check(t.getRect(find.widgetWithText(SettingsRow, "Whistle")).bottom)
        .isLessOrEqual(300);
    // The rows above stay where they can still be seen: no jump to the top.
    check(t.getRect(find.text("Hum")).top).isGreaterOrEqual(0);
  });
}
