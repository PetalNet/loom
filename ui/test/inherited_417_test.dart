import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/settings_rows.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/push/presentation/notification_settings.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/features/settings/presentation/chat_accounts.dart";
import "package:loom_ui_shell/src/features/settings/presentation/inherited.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

class _Logins extends MockLoom {
  @override
  Stream<List<RoomSummary>> rooms() => Stream.value([
    RoomSummary(
      id: "!garden:server",
      name: "Garden club",
      lastMessage: "Tomatoes are in",
      unread: BigInt.zero,
      faces: const [],
      reactions: true,
      previewSettled: true,
      lastRead: false,
      encrypted: true,
      network: "discord",
      bridgeAccount: '["bridge","garden"]',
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
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    "a setting names what it follows and what resetting goes back to",
    () async {
      SharedPreferences.setMockInitialValues({});
      final session = _Logins();
      final Control p = await Control.load(session.userId());
      addTearDown(p.dispose);
      final List<RoomSummary> rooms = await session.rooms().first;
      p.updateRooms(rooms);
      final String chat = roomScope(rooms.single.id);
      final String account = p.account(rooms.single.id)!;
      await p.set("name", "Allotment", scope: account);

      // Nothing set: both follow the Settings page that holds the value.
      check(inherited(p, "typing", account)).equals((
        label: "Follows Settings › Privacy & security",
        own: false,
        reset: "Use the app setting",
      ));
      check(inherited(p, "notifications", chat).label)
          .equals("Follows Settings › Notifications");

      // The account takes its own value; the chat now follows the account.
      await p.set("typing", false, scope: account);
      check(inherited(p, "typing", account).label).equals("Only this account");
      check(inherited(p, "typing", account).own).isTrue();
      check(inherited(p, "typing", chat).label)
          .equals("Follows the Allotment account");

      // The chat takes its own; giving it up goes back to the account.
      await p.set("typing", true, scope: chat);
      check(inherited(p, "typing", chat)).equals((
        label: "Only this chat",
        own: true,
        reset: "Use the Allotment account setting",
      ));

      // A setting with no app-wide value has nothing to follow.
      check(inherited(p, "inAll", account).label).isNull();
    },
  );

  testWidgets("a chat account says where each privacy value comes from", (
    t,
  ) async {
    final session = MockLoom();
    final container = ProviderContainer.test(
      overrides: previewOverrides(session),
    );
    final Control prefs = container.read(controlProvider(session));
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: ChatAccounts(session: session)),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.textContaining("Matrix · Main login").first);
    await t.pumpAndSettle();
    const scope = "account:matrix:home";
    final Finder typing = find.widgetWithText(
      SettingsRow,
      "Share typing activity",
    );
    await t.scrollUntilVisible(typing, 175);
    await t.ensureVisible(typing);
    await t.pumpAndSettle();
    check(find.text("Inherited")).findsNothing();
    check(find.text("Use the app setting")).findsNothing();
    check(
      find.descendant(
        of: typing,
        matching: find.text("Follows Settings › Privacy & security"),
      ),
    ).findsOne();

    await t.tap(typing);
    await t.pumpAndSettle();
    check(prefs.local("typing", scope)).equals(false);
    check(prefs.local("typing", null)).isNull();
    check(find.descendant(of: typing, matching: find.text("Only this account")))
        .findsOne();

    await t.tap(find.text("Use the app setting"));
    await t.pumpAndSettle();
    check(prefs.local("typing", scope)).isNull();
    check(find.text("Only this account")).findsNothing();
    check(find.text("Use the app setting")).findsNothing();

    // One line under the group says what changing a followed setting does.
    await t.scrollUntilVisible(
      find.textContaining("A change here applies to this account only."),
      175,
    );

    // Inbox appearance exists per account only: no marking, no reset.
    final Finder all = find.widgetWithText(SettingsRow, "Show in All Chats");
    await t.scrollUntilVisible(all, 175);
    check(t.widget<SettingsRow>(all).source).isNull();
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets("account notifications use the same marking and way back", (
    t,
  ) async {
    final session = MockLoom();
    final container = ProviderContainer.test(
      overrides: previewOverrides(session),
    );
    final Control prefs = container.read(controlProvider(session));
    const scope = "account:discord:work";
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: NotificationSettings(session: session, scope: scope),
        ),
      ),
    );
    await t.pumpAndSettle();
    // Alerts and the selected preview both follow the app.
    check(find.text("Follows Settings › Notifications")).findsExactly(2);
    await t.tap(find.text("Message alerts"));
    await t.pumpAndSettle();
    check(prefs.local("notifications", scope)).equals(false);
    check(find.text("Only this account")).findsOne();
    await t.tap(find.text("Use the app setting"));
    await t.pumpAndSettle();
    check(prefs.local("notifications", scope)).isNull();
    check(find.text("Only this account")).findsNothing();
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets("a way back that is the last row of its group opens and shuts "
      "without the rounded end jumping", (t) async {
    final ValueNotifier<bool> show = ValueNotifier(false);
    addTearDown(show.dispose);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: show,
            builder: (_, on, _) => ListView(
              children: [
                SettingsGroup(null, [
                  const SettingsRow("Quiet hours"),
                  SettingsRow("Lamp sounds", value: on, onChanged: (_) {}),
                  SettingsReveal(
                    show: on,
                    child: SettingsRow("Use the app setting", onTap: () {}),
                  ),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
    BorderRadius ends(String row) =>
        ((t
                        .widget<Material>(
                          find
                              .ancestor(
                                of: find.text(row),
                                matching: find.byType(Material),
                              )
                              .first,
                        )
                        .shape!)
                    as RoundedRectangleBorder)
                .borderRadius
            as BorderRadius;
    const reset = "Use the app setting";
    check(ends("Lamp sounds").bottomLeft.x).equals(22);
    for (final open in [true, false]) {
      show.value = open;
      await t.pump();
      // The first frame is where it was: nothing has jumped yet.
      check(ends("Lamp sounds").bottomLeft.x).equals(open ? 22 : 5);
      await t.pump(const Duration(milliseconds: 100));
      // Part way, the row above is part way between its two shapes and the
      // sliding row carries the group's rounded end at its bottom edge.
      check(ends("Lamp sounds").bottomLeft.x)
        ..isGreaterThan(5)
        ..isLessThan(22);
      check(ends(reset).bottomLeft.x).equals(22);
      check(ends(reset).topLeft.x).equals(5);
      final Finder clip = find.ancestor(
        of: find.text(reset),
        matching: find.byType(ClipRect),
      );
      check(t.getRect(clip.first).bottom).isCloseTo(
        t.getRect(find.widgetWithText(SettingsRow, reset)).bottom,
        0.01,
      );
      // The rows that do not change keep their shape.
      check(ends("Quiet hours").topLeft.x).equals(22);
      check(ends("Quiet hours").bottomLeft.x).equals(5);
      await t.pumpAndSettle();
      check(ends("Lamp sounds").bottomLeft.x).equals(open ? 5 : 22);
      check(find.text(reset).evaluate().length).equals(open ? 1 : 0);
    }
  });
}
