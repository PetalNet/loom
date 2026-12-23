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
    for (final id in ["work", "personal", "unknown"])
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
        bridgeAccount: id == "unknown" ? null : '["bridge","$id"]',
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
      child: MaterialApp(home: SettingsPage(session: session)),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.tap(find.text(text).first);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets("Search opens Background delivery on Android", (t) async {
    const channel = MethodChannel("dev.petalnet.loom/matrix_delivery");
    const system = MethodChannel("dev.petalnet.loom/alerts");
    final messenger = t.binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(system, (call) async => {"permission": true})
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
    await t.enterText(find.byType(TextField).first, "battery");
    await t.pumpAndSettle();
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
  });

  testWidgets(
    "Settings search uses feature aliases and services, never messages",
    (t) async {
      await _settings(t);
      for (final entry in {
        "invisible": "Privacy & security",
        "read receipts": "Privacy & security",
        "Tapback": "Reactions",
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
      check(find.text("Read behavior").evaluate()).isNotEmpty();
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
      check(find.text("Unassigned chats").evaluate()).isNotEmpty();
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
                  left: SwipeChoice.setup,
                  right: SwipeChoice.setup,
                  run: (action) async {
                    actions.add(action);
                    await c.openPage<void>(
                      SettingsPage(session: session, initialPage: "swipes"),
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
    await _tap(t, "Chats");
    await _tap(t, "Read receipts");
    check(find.text("Private Matrix receipts").evaluate()).isNotEmpty();
    await t.tap(find.byTooltip("Back"));
    // Part-way through, Chats is what sits behind, never the Settings menu.
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    check(find.text("Combine networks").evaluate()).isNotEmpty();
    check(find.text("Search settings").evaluate()).isEmpty();
    await t.pumpAndSettle();
    check(find.text("Combine networks").evaluate()).isNotEmpty();
    check(find.text("Private Matrix receipts").evaluate()).isEmpty();
    await t.pageBack();
    await t.pumpAndSettle();
    check(find.text("Search settings").evaluate()).isNotEmpty();
  });

  testWidgets("The system back step leaves a linked page the same way", (
    t,
  ) async {
    await _settings(t);
    await _tap(t, "Chats");
    await _tap(t, "Read receipts");
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    check(find.text("Combine networks").evaluate()).isNotEmpty();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    check(find.text("Search settings").evaluate()).isNotEmpty();
    check(find.text("Combine networks").evaluate()).isEmpty();
  });

  testWidgets("A linked page slides in over the page the link was on", (
    t,
  ) async {
    await _settings(t);
    await _tap(t, "Chats");
    await t.tap(find.text("Read receipts"));
    await t.pump();
    await t.pump(const Duration(milliseconds: 60));
    check(find.text("Combine networks").evaluate()).isNotEmpty();
    check(find.text("Private Matrix receipts").evaluate()).isNotEmpty();
    await t.pumpAndSettle();
    check(find.text("Combine networks").evaluate()).isEmpty();
  });

  testWidgets("On a wide window a linked page has a way back", (t) async {
    await _settings(t, width: 1100);
    // Pages picked from the list have nothing to go back to.
    check(find.byTooltip("Back").evaluate()).isEmpty();
    await _tap(t, "Chats");
    check(find.byTooltip("Back").evaluate()).isEmpty();
    await _tap(t, "Read receipts");
    check(find.text("Private Matrix receipts").evaluate()).isNotEmpty();
    check(find.byTooltip("Back").evaluate()).length.equals(1);
    await t.tap(find.byTooltip("Back"));
    await t.pumpAndSettle();
    check(find.text("Combine networks").evaluate()).isNotEmpty();
    check(find.text("Private Matrix receipts").evaluate()).isEmpty();
    check(find.byTooltip("Back").evaluate()).isEmpty();
    // Picking from the list starts over: no trail left behind.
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
                onPressed: () =>
                    c.openPage<void>(SettingsPage(session: session)),
                child: const Text("Open settings"),
              ),
            ),
          ),
        ),
      ),
    );
    await _tap(t, "Open settings");
    check(find.byTooltip("Back").evaluate()).length.equals(1);
    await _tap(t, "Chats");
    await _tap(t, "Read receipts");
    for (final shown in ["Combine networks", "Search settings"]) {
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
    await _tap(t, "Privacy & security");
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

  testWidgets("Device verification is only under Account & devices", (t) async {
    await _settings(t);
    await _tap(t, "Privacy & security");
    check(find.text("Private Matrix receipts").evaluate()).isNotEmpty();
    check(find.text("Device verification").evaluate()).isEmpty();
    await t.pageBack();
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, "verification");
    await t.pumpAndSettle();
    check(find.text("Device verification").evaluate()).isNotEmpty();
  });

  testWidgets("Privacy & security opens the Ghost Mode timers", (t) async {
    await _settings(t);
    await _tap(t, "Privacy & security");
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

  testWidgets("Settings pages have no On this device heading", (t) async {
    await _settings(t);
    for (final page in ["Chats", "Privacy & security", "Appearance"]) {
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
    final dark = find.descendant(
      of: find.widgetWithText(SettingsRow, "Dark appearance"),
      matching: find.byType(Switch),
    );
    check(t.widget<Switch>(dark).onChanged).isNotNull();
    t.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
    await _tap(t, "Use system setting");
    final prefs = ProviderScope.containerOf(
      t.element(find.byType(SettingsPage)),
    ).read(preferencesProvider);
    check(prefs.system).isTrue();
    check(prefs.night).isTrue();
    // The switch shows the system's choice and can't be changed.
    check(t.widget<Switch>(dark).value).isFalse();
    check(t.widget<Switch>(dark).onChanged).isNull();
    await t.pageBack();
    await t.pumpAndSettle();
    check(find.textContaining("System · Haptics").evaluate()).isNotEmpty();
  });
}
