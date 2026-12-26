import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/settings_rows.dart";
import "package:loom_ui_shell/src/features/networks/reaction_catalog.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/features/settings/presentation/chat_preferences.dart";
import "package:loom_ui_shell/src/features/settings/presentation/inherited.dart";
import "package:loom_ui_shell/src/features/settings/presentation/route_settings_page.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

const _room = "!garden:server";
const _account = 'account:imessage:["bridge","garden"]';
final String _chat = roomScope(_room);
const _person = Contact(
  id: "garden",
  name: "Garden club",
  kind: Kind.chats,
  routes: [
    Endpoint(roomId: _room, network: Network.imessage, handle: "garden"),
  ],
);

/// One iMessage chat, whose network takes only its own six reactions.
class _Garden extends MockLoom {
  @override
  Stream<List<RoomSummary>> rooms() => Stream.value([
    RoomSummary(
      id: _room,
      name: "Garden club",
      unread: BigInt.zero,
      faces: const [],
      reactions: true,
      previewSettled: true,
      lastRead: false,
      encrypted: true,
      network: "imessage",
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

Future<Control> _open(WidgetTester t) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(420, 2600);
  addTearDown(t.view.reset);
  final session = _Garden();
  final container = ProviderContainer.test(
    overrides: previewOverrides(session),
  );
  final Control prefs = container.read(controlProvider(session));
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        initialRoute: "chat",
        routes: {
          "swipe": (_) => const SwipeSettings(),
          "app": (_) => const ReactionSettings(),
          "chat": (_) =>
              const RouteSettingsPage(person: _person, selected: _room),
          "reactions": (_) => ReactionSettings(scope: _chat),
          "account": (_) => const ReactionSettings(scope: _account),
        },
      ),
    ),
  );
  await t.pumpAndSettle();
  check(prefs.account(_room)).equals(_account);
  return prefs;
}

Future<void> _go(WidgetTester t, String page) async {
  t
      .state<NavigatorState>(find.byType(Navigator))
      .pushNamedAndRemoveUntil(page, (_) => false);
  await t.pumpAndSettle();
}

Finder _row(String title) => find.widgetWithText(SettingsRow, title);

/// What the marks of [row] say, each checked to look as it should.
List<String> _marks(WidgetTester t, Finder row) => [
  for (final Element e
      in find
          .descendant(of: row, matching: find.byType(SettingsMark))
          .evaluate())
    () {
      final mark = e.widget as SettingsMark;
      final Icon icon = t.widget<Icon>(
        find.descendant(of: find.byWidget(mark), matching: find.byType(Icon)),
      );
      final ColorScheme colors = Theme.of(e).colorScheme;
      check(mark.own).equals(mark.label.startsWith("Only this"));
      check(icon.icon).equals(
        mark.own
            ? Symbols.tune_rounded
            : Symbols.subdirectory_arrow_right_rounded,
      );
      check(icon.color)
          .equals(mark.own ? colors.primary : colors.onSurfaceVariant);
      return mark.label;
    }(),
];

void main() {
  testWidgets("Reactions and Chat settings mark each value with where it "
      "comes from", (t) async {
    final Control prefs = await _open(t);
    const follows = "Follows Settings › Reactions";
    final Finder intro = _row("Tap to replace. Use the arrows to reorder.");

    // Nothing of its own: iMessage can't follow the app's six.
    check(_marks(t, _row("Tapbacks")))
        .deepEquals([follows, "iMessage defaults"]);
    check(_marks(t, _row("Notifications"))).deepEquals([
      "Follows Settings › Notifications",
      "Follows Settings › Notifications",
    ]);
    for (final page in ["reactions", "account"]) {
      await _go(t, page);
      check(_marks(t, _row("Favorite  ❤️"))).deepEquals([follows]);
      check(_marks(t, intro)).deepEquals(["iMessage defaults"]);
      check(find.byIcon(Symbols.restore_rounded)).findsNothing();
    }

    // Two values of one row, each from its own place.
    await prefs.set("reaction.favorite", tapbacks.values.last, scope: _chat);
    await prefs.set("notificationPreview", "sender", scope: _account);
    await prefs.set("notifications", false, scope: _chat);
    await _go(t, "chat");
    check(_marks(t, _row("Tapbacks")))
        .deepEquals(["Only this chat", "iMessage defaults"]);
    final List<String> alerts = _marks(t, _row("Notifications"));
    check(alerts.first).equals("Only this chat");
    check(alerts.last).startsWith("Follows the ");
    check(alerts.last).endsWith(" account");
    await _go(t, "reactions");
    check(_marks(t, _row("Favorite  ${tapbacks.values.last}")))
        .deepEquals(["Only this chat"]);

    // One the network can't send is still an error, with its mark.
    await prefs.set("reaction.favorite", "🌱", scope: _account);
    await _go(t, "account");
    final Finder bad = _row("Favorite  🌱");
    check(_marks(t, bad)).deepEquals(["Only this account"]);
    final Text error = t.widget<Text>(
      find.descendant(
        of: bad,
        matching: find.textContaining("Unsupported by iMessage."),
      ),
    );
    check(error.style!.color)
        .equals(Theme.of(t.element(bad)).colorScheme.error);

    // The app's own page has nothing above it to follow.
    await _go(t, "app");
    check(find.byType(SettingsMark)).findsNothing();
    check(find.text("Default")).findsExactly(2);
    await prefs.set("reaction.favorite", "🌱");
    await t.pumpAndSettle();
    check(find.text("App default")).findsOne();
  });

  testWidgets("both pages give the quick reactions of a network with its own "
      "six the same source", (t) async {
    final Control prefs = await _open(t);
    final Finder intro = _row("Tap to replace. Use the arrows to reorder.");
    Future<void> both(String label) async {
      await _go(t, "chat");
      check(_marks(t, _row("Tapbacks")).last).equals(label);
      await _go(t, "reactions");
      check(_marks(t, intro)).deepEquals([label]);
    }

    final String sendable = jsonEncode(
      tapbacks.values.toList().reversed.toList(),
    );
    await both("iMessage defaults");
    // A list for the app that iMessage can't send is not what it uses, even
    // when each of its own six is somewhere in it.
    await prefs.set(quickKey, jsonEncode(["🌱", "🌻", "🥕", "🍅", "🌽", "🐝"]));
    await both("iMessage defaults");
    await prefs.set(quickKey, jsonEncode([...tapbacks.values, "🌱"]));
    await both("iMessage defaults");
    await prefs.set(quickKey, sendable);
    await both("Follows Settings › Reactions");

    // Giving up its own six names what comes back, and that is what comes.
    await prefs.set(quickKey, sendable, scope: _chat);
    await both("Only this chat");
    check(find.text("Use the app setting")).findsOne();
    await prefs.set(quickKey, null);
    await t.pumpAndSettle();
    await t.tap(find.text("Use the iMessage defaults"));
    await t.pumpAndSettle();
    check(prefs.local(quickKey, _chat)).isNull();
    check(_marks(t, intro)).deepEquals(["iMessage defaults"]);
    check(reactionsFor(prefs, _chat).quick).deepEquals(tapbacks.values);

    // An account's six reach its chats the same way.
    await prefs.set(quickKey, sendable, scope: _account);
    await _go(t, "reactions");
    check(_marks(t, intro).single).startsWith("Follows the ");
    await prefs.set(quickKey, sendable, scope: _chat);
    await t.pumpAndSettle();
    check(find.textContaining("account setting")).findsOne();
  });

  testWidgets("the titles of Swipe actions, Reactions and Chat settings share "
      "one style and one inset", (t) async {
    await _open(t);
    final styles = <TextStyle?>{};
    final insets = <double>{};
    for (final page in ["swipe", "reactions", "app", "chat"]) {
      await _go(t, page);
      final Finder group = find.byType(SettingsGroup);
      check(group.evaluate()).isNotEmpty();
      check(
        because: "$page has no tile of its own kind",
        find.descendant(of: group, matching: find.byType(ListTile)),
      ).findsNothing();
      for (final Element e in find.byType(SettingsRow).evaluate()) {
        final row = e.widget as SettingsRow;
        final Finder at = find.byWidget(row);
        final Finder title = find
            .descendant(of: at, matching: find.text(row.title))
            .first;
        styles.add(t.widget<Text>(title).style?.copyWith(color: Colors.black));
        final double start = t.getRect(at).left;
        // What comes first in the row, then the title after one space.
        if (row.leading case final Widget leading) {
          final Rect mark = t.getRect(find.byWidget(leading));
          insets.add(mark.left - start);
          check(t.getRect(title).left - mark.right).equals(14);
        } else {
          insets.add(t.getRect(title).left - start);
        }
      }
    }
    check(styles).length.equals(1);
    check(insets).deepEquals({16});
  });
}
