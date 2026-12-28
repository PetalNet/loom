import "package:checks/checks.dart";
import "package:clock/clock.dart";
import "package:flutter/widgets.dart";
import "package:flutter_test/flutter_test.dart" hide testWidgets;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/app/theme.dart" show theme;
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart"
    show Contact;
import "package:loom_ui_shell/src/shared/tab_icon.dart";
import "package:shared_preferences/shared_preferences.dart";

import "fixed_clock.dart" show testWidgets;

/// The unread dot on the web tab's icon, over the offline preview.
void main() {
  /// Starts the app and gives every word the tab's icon was told.
  Future<List<bool>> start(
    WidgetTester t,
    MockLoom session, {
    List<(Color, Color)>? colors,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final said = <bool>[];
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(session),
          tabIconProvider.overrideWithValue(({
            required unread,
            required light,
            required dark,
          }) {
            said.add(unread);
            colors?.add((light, dark));
          }),
        ],
        child: const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
    return said;
  }

  /// A session with nothing unread and no invites.
  Future<MockLoom> allRead() async {
    final session = MockLoom();
    for (final Contact p in session.book.contacts) {
      await session.markRead(roomId: p.routes.first.roomId);
    }
    return session;
  }

  String room(MockLoom session, String id) =>
      session.book.contacts.firstWhere((p) => p.id == id).routes.first.roomId;

  testWidgets("the dot comes with something unread and goes once it is read", (
    t,
  ) async {
    final MockLoom session = await allRead();
    final List<bool> said = await start(t, session);
    check(said.last).isFalse();

    await session.markUnread(roomId: room(session, "milo"));
    await t.pumpAndSettle();
    check(said.last).isTrue();

    await session.markRead(roomId: room(session, "milo"));
    await t.pumpAndSettle();
    check(said.last).isFalse();
  });

  testWidgets("the dot is Loom's blue, light and dark", (t) async {
    final colors = <(Color, Color)>[];
    final List<bool> said = await start(t, MockLoom(), colors: colors);
    check(said.last).isTrue();
    check(colors.last).equals((
      theme(night: false).colorScheme.primary,
      theme(night: true).colorScheme.primary,
    ));
  });

  testWidgets("a message in a hidden tab brings the dot", (t) async {
    final MockLoom session = await allRead();
    final List<bool> said = await start(t, session);
    addTearDown(
      () => t.binding
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed),
    );
    t.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden);

    session.receive(room(session, "milo"), "Are you there?", clock.now());
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 1));
    check(said.last).isTrue();
  });

  testWidgets("a muted, low priority or archived chat brings no dot", (
    t,
  ) async {
    final MockLoom session = await allRead();
    final List<bool> said = await start(t, session);
    final String milo = room(session, "milo");
    await session.markUnread(roomId: milo);
    await t.pumpAndSettle();

    for (final (String why, Future<void> Function({required bool on}) put) in [
      ("muted", ({required on}) => session.setMuted(roomId: milo, on: on)),
      (
        "low priority",
        ({required on}) => session.setLowPriority(roomId: milo, on: on),
      ),
      (
        "archived",
        ({required on}) => session.setArchived(roomId: milo, on: on),
      ),
    ]) {
      await put(on: true);
      await t.pumpAndSettle();
      check(because: why, said.last).isFalse();
      await put(on: false);
      await t.pumpAndSettle();
      check(because: why, said.last).isTrue();
    }
  });

  testWidgets("an unread channel brings the dot unless muted", (t) async {
    final MockLoom session = await allRead();
    final List<bool> said = await start(t, session);
    final String studio = room(session, "studio");

    await session.markUnread(roomId: studio);
    await t.pumpAndSettle();
    check(said.last).isTrue();

    await session.setMuted(roomId: studio, on: true);
    await t.pumpAndSettle();
    check(said.last).isFalse();
  });

  testWidgets("a sign-in code leaves the dot once it moves to Codes", (
    t,
  ) async {
    final MockLoom session = await allRead();
    final List<bool> said = await start(t, session);
    final String milo = room(session, "milo");

    session.receive(
      milo,
      "Your Fernbank verification code is 418220",
      clock.now().subtract(const Duration(days: 3)),
    );
    await t.pumpAndSettle();
    check(said.last).isFalse();

    session.receive(
      milo,
      "Your Fernbank verification code is 902114",
      clock.now(),
    );
    await t.pumpAndSettle();
    check(said.last).isTrue();
  });
}
