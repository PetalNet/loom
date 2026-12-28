import "dart:async";

import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/settings_rows.dart";
import "package:loom_ui_shell/src/features/people/application/address_book.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/push/presentation/notification_settings.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/features/settings/presentation/route_settings_page.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

/// The account's own notification rules on the Notifications page and the
/// chat's settings (#253).
void main() {
  Future<MockLoom> open(WidgetTester t, {String? scope}) async {
    final session = MockLoom();
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(home: NotificationSettings(scope: scope)),
      ),
    );
    await t.pumpAndSettle();
    return session;
  }

  Future<void> press(WidgetTester t, Finder target) async {
    await t.scrollUntilVisible(
      target,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
  }

  Finder segment(String kind, String label) => find.descendant(
    of: find.bySemanticsLabel(kind),
    matching: find.text(label),
  );

  testWidgets("a kind of chat is set to all, mentions or off on the account", (
    t,
  ) async {
    final MockLoom session = await open(t);
    // The account's rules have their own group, after this device's.
    check(find.text("On this device")).findsOne();
    await t.scrollUntilVisible(
      find.textContaining("Saved to your Matrix account"),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    check(find.text("Matrix account")).findsOne();
    check(t.getTopLeft(find.text("Matrix account")).dy)
        .isGreaterThan(t.getTopLeft(find.text("Notification previews")).dy);
    SegmentedButton<AlertLevel> picker(String kind) => t.widget(
      find.descendant(
        of: find.bySemanticsLabel(kind),
        matching: find.byType(SegmentedButton<AlertLevel>),
      ),
    );
    check(picker("Group chats").selected).single.equals(AlertLevel.all);

    await press(t, segment("Group chats", "Mentions"));
    await t.pumpAndSettle();
    check(picker("Group chats").selected).single.equals(AlertLevel.mentions);
    check(picker("Direct chats").selected).single.equals(AlertLevel.all);
    AlertRules rules = await session.alertRules();
    check(rules.groups).equals(AlertLevel.mentions);
    check(rules.direct).equals(AlertLevel.all);

    await press(t, segment("Direct chats", "Off"));
    await t.pumpAndSettle();
    rules = await session.alertRules();
    check(rules.direct).equals(AlertLevel.off);
    check(rules.groups).equals(AlertLevel.mentions);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets("keywords are added and removed as chips", (t) async {
    final MockLoom session = await open(t);
    final Finder field = find.widgetWithText(TextField, "Add a keyword");
    await t.scrollUntilVisible(
      field,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await t.enterText(field, "  kiln ");
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    check(find.widgetWithText(InputChip, "kiln")).findsOne();
    check((await session.alertRules()).keywords).deepEquals(["kiln"]);
    // The field is ready for the next word.
    check(t.widget<TextField>(field).controller!.text).isEmpty();

    await t.enterText(field, "glaze");
    await press(t, find.byTooltip("Add keyword"));
    await t.pumpAndSettle();
    check((await session.alertRules()).keywords).deepEquals(["glaze", "kiln"]);

    // Nor a word the account's rules cannot hold as it reads. It stays in
    // the field to be put right.
    for (final String word in ["*", "what?", "a/b", ".kiln", "k" * 101]) {
      await t.enterText(field, word);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      check(find.textContaining("A keyword can’t start with a dot")).findsOne();
      check(t.widget<TextField>(field).controller!.text).equals(word);
    }
    check((await session.alertRules()).keywords).deepEquals(["glaze", "kiln"]);

    // An empty word is never sent.
    await t.enterText(field, "   ");
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    check(find.byType(InputChip)).findsExactly(2);

    await press(t, find.byTooltip("Remove kiln"));
    // The chip closes in place before it leaves.
    await t.pump(const Duration(milliseconds: 60));
    check(find.widgetWithText(InputChip, "kiln")).findsOne();
    await t.pumpAndSettle();
    check(find.widgetWithText(InputChip, "kiln")).findsNothing();
    check((await session.alertRules()).keywords).deepEquals(["glaze"]);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets("a change the account refuses goes back and says so", (t) async {
    final session = _Refusing();
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: const MaterialApp(home: NotificationSettings()),
      ),
    );
    await t.pumpAndSettle();
    await press(t, segment("Group chats", "Off"));
    await t.pumpAndSettle();
    check(
      t
          .widget<SegmentedButton<AlertLevel>>(
            find.descendant(
              of: find.bySemanticsLabel("Group chats"),
              matching: find.byType(SegmentedButton<AlertLevel>),
            ),
          )
          .selected,
    ).single.equals(AlertLevel.all);
    check(find.textContaining("Couldn’t save to your Matrix account"))
        .findsOne();
    check(find.byType(SnackBar)).findsNothing();
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets("two refused changes go back to what the account holds", (
    t,
  ) async {
    final session = _Refusing()..gate = Completer<void>();
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: const MaterialApp(home: NotificationSettings()),
      ),
    );
    await t.pumpAndSettle();
    SegmentedButton<AlertLevel> picker(String kind) => t.widget(
      find.descendant(
        of: find.bySemanticsLabel(kind),
        matching: find.byType(SegmentedButton<AlertLevel>),
      ),
    );
    // The second change starts while the first is still on its way.
    await press(t, segment("Direct chats", "Mentions"));
    await press(t, segment("Group chats", "Off"));
    await t.pump();
    check(picker("Direct chats").selected).single.equals(AlertLevel.mentions);
    check(picker("Group chats").selected).single.equals(AlertLevel.off);
    session.gate!.complete();
    await t.pumpAndSettle();
    // Neither saved, so neither is shown: not the first one's hope either.
    check(picker("Direct chats").selected).single.equals(AlertLevel.all);
    check(picker("Group chats").selected).single.equals(AlertLevel.all);
    check(find.textContaining("Couldn’t save to your Matrix account"))
        .findsOne();
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets("a change that was half saved shows what the account holds", (
    t,
  ) async {
    final session = _HalfSaved();
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: const MaterialApp(home: NotificationSettings()),
      ),
    );
    await t.pumpAndSettle();
    await press(t, segment("Group chats", "Off"));
    await t.pumpAndSettle();
    check(
      t
          .widget<SegmentedButton<AlertLevel>>(
            find.descendant(
              of: find.bySemanticsLabel("Group chats"),
              matching: find.byType(SegmentedButton<AlertLevel>),
            ),
          )
          .selected,
    ).single.equals(AlertLevel.mentions);
    check(find.textContaining("Couldn’t save to your Matrix account"))
        .findsOne();
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets("with motion off a removed keyword goes at once", (t) async {
    final session = MockLoom();
    await session.addAlertKeyword("kiln");
    await session.addAlertKeyword("glaze");
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: const MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: NotificationSettings(),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await press(t, find.byTooltip("Remove kiln"));
    await t.pump();
    check(find.widgetWithText(InputChip, "kiln")).findsNothing();
    check(find.widgetWithText(InputChip, "glaze")).findsOne();
    await t.pumpAndSettle();
    check(t.takeException()).isNull();
    check((await session.alertRules()).keywords).deepEquals(["glaze"]);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets("an account on another network has no Matrix account rules", (
    t,
  ) async {
    for (final String scope in ["account:discord:work", localApple]) {
      await open(t, scope: scope);
      check(find.text("Matrix account")).findsNothing();
      check(find.text("Add a keyword")).findsNothing();
      check(find.text("Group chats")).findsNothing();
      await t.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets("a chat can alert for mentions and keywords only, unless muted", (
    t,
  ) async {
    // Muting clears the chat's notification, which reads the device's store.
    SharedPreferences.setMockInitialValues({});
    final session = MockLoom();
    final Contact person = session.book.contacts.first;
    final String id = person.routes.first.roomId;
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(
          home: RouteSettingsPage(person: person, selected: id),
        ),
      ),
    );
    await t.pumpAndSettle();
    final Finder row = find.widgetWithText(
      SettingsRow,
      "Mentions and keywords only",
    );
    await t.scrollUntilVisible(
      row,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await t.pumpAndSettle();
    check(t.widget<SettingsRow>(row).value).equals(false);
    await press(t, row);
    await t.pumpAndSettle();
    check(await session.mentionsOnly(roomId: id)).equals(true);
    check(t.widget<SettingsRow>(row).value).equals(true);

    // Mute leaves nothing to narrow: the row shuts.
    await press(t, find.widgetWithText(SettingsRow, "Mute chat"));
    await t.pumpAndSettle();
    check(row).findsNothing();

    // Muting took the chat's own rule with it, on the account too. Back
    // from mute the row says so, and turns it on again in one go.
    await press(t, find.widgetWithText(SettingsRow, "Mute chat"));
    await t.pumpAndSettle();
    check(await session.mentionsOnly(roomId: id)).isNull();
    check(t.widget<SettingsRow>(row).value).equals(false);
    await press(t, row);
    await t.pumpAndSettle();
    check(await session.mentionsOnly(roomId: id)).equals(true);
    check(t.widget<SettingsRow>(row).value).equals(true);
    await t.pumpWidget(const SizedBox.shrink());
  });

  const ada = "@ada-agent:agents.example.org";
  const rule = "@*-agent:agents.example.org";
  final Finder agents = find.widgetWithText(SettingsRow, "Agents: mentions only");

  /// A preview whose first person's chat is with an account a rule may take.
  (MockLoom, Contact, String) withAgent([MockLoom Function(String)? make]) {
    final Contact person = MockLoom().book.contacts.first;
    final String id = person.routes.first.roomId;
    return ((make ?? _agentIn)(id), person, id);
  }

  Future<AddressBook> pumpWith(
    WidgetTester t,
    MockLoom session,
    Widget page, {
    bool addRule = true,
  }) async {
    SharedPreferences.setMockInitialValues({});
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(home: page),
      ),
    );
    final ProviderContainer scope = ProviderScope.containerOf(
      t.element(find.byWidget(page)),
    );
    final ProviderSubscription<AddressBook> held = scope.listen(
      addressBookProvider(session),
      (_, _) {},
    );
    await t.pumpAndSettle();
    final AddressBook book = held.read();
    if (addRule) await book.addAgentRule(rule);
    await t.pumpAndSettle();
    return book;
  }

  testWidgets("one switch keeps every agent to mentions", (t) async {
    final (MockLoom session, _, _) = withAgent();
    await pumpWith(t, session, const NotificationSettings());
    await press(t, agents);
    await t.pumpAndSettle();
    check(t.widget<SettingsRow>(agents).value).equals(true);
    check(session.quietSenders).deepEquals([rule]);
    await press(t, agents);
    await t.pumpAndSettle();
    check(session.quietSenders).isEmpty();
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets("with no agents there is no agents switch", (t) async {
    await pumpWith(
      t,
      MockLoom(),
      const NotificationSettings(),
      addRule: false,
    );
    await t.scrollUntilVisible(
      find.text("Add a keyword"),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    check(find.text("Group chats")).findsOne();
    check(agents).findsNothing();
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets("a refused agents switch goes back and says so", (t) async {
    final (MockLoom session, _, _) = withAgent(
      (id) => _RefusingAgents(dmUsers: {id: ada}),
    );
    await pumpWith(t, session, const NotificationSettings());
    await press(t, agents);
    await t.pumpAndSettle();
    check(t.widget<SettingsRow>(agents).value).equals(false);
    check(t.widget<SettingsRow>(agents).failed).isTrue();
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets("a quiet agent's chat can be told to alert for everything", (
    t,
  ) async {
    final (MockLoom session, Contact person, String id) = withAgent();
    final AddressBook book = await pumpWith(
      t,
      session,
      RouteSettingsPage(person: person, selected: id),
    );
    await book.setAgentQuiet(on: true);
    await t.pumpAndSettle();
    final Finder row = find.widgetWithText(
      SettingsRow,
      "Mentions and keywords only",
    );
    await t.scrollUntilVisible(
      row,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await t.pumpAndSettle();
    check(t.widget<SettingsRow>(row).value).equals(true);
    await press(t, row);
    await t.pumpAndSettle();
    check(await session.mentionsOnly(roomId: id)).equals(false);
    check(t.widget<SettingsRow>(row).value).equals(false);
    // Back on, the chat follows the agents' switch again.
    await press(t, row);
    await t.pumpAndSettle();
    check(await session.mentionsOnly(roomId: id)).isNull();
    check(t.widget<SettingsRow>(row).value).equals(true);
    await t.pumpWidget(const SizedBox.shrink());
  });
}

/// Takes part of a change and refuses the rest.
class _HalfSaved extends MockLoom {
  @override
  Future<AlertRules> setDefaultAlerts({
    required bool direct,
    required AlertLevel level,
  }) async {
    await super.setDefaultAlerts(direct: direct, level: AlertLevel.mentions);
    throw StateError("offline");
  }
}

class _Refusing extends MockLoom {
  /// Holds every refusal back until it completes.
  Completer<void>? gate;

  @override
  Future<AlertRules> setDefaultAlerts({
    required bool direct,
    required AlertLevel level,
  }) async {
    await gate?.future;
    throw StateError("offline");
  }
}

MockLoom _agentIn(String room) =>
    MockLoom(dmUsers: {room: "@ada-agent:agents.example.org"});

class _RefusingAgents extends MockLoom {
  new({super.dmUsers});

  @override
  Future<void> setQuietSenders(List<String> senders) async =>
      throw StateError("offline");
}
