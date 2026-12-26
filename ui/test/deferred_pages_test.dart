// The pages opened from a chat and from a person that the web app downloads
// after its first screen (#73): where each opens from, before it is in.
import "dart:async";

import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart" show LoomApp;
import "package:loom_ui_shell/src/app/screens.dart";
import "package:loom_ui_shell/src/app/theme.dart";
import "package:loom_ui_shell/src/components/deferred.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/people/presentation/contact_edit_page.dart";
import "package:loom_ui_shell/src/features/people/presentation/contact_link_page.dart";
import "package:loom_ui_shell/src/features/people/presentation/contact_media_viewer.dart";
import "package:loom_ui_shell/src/features/people/presentation/contact_profile.dart";
import "package:loom_ui_shell/src/features/people/presentation/new_group_page.dart";
import "package:loom_ui_shell/src/features/people/presentation/room_settings_page.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/presentation/route_settings_page.dart";
import "package:material_ui/material_ui.dart";

void main() {
  testWidgets("a link to Settings that never downloads has a way back", (
    t,
  ) async {
    final void Function() restore = settingsLibrary.replace(
      () => Completer<void>().future,
    );
    addTearDown(restore);
    t.platformDispatcher.defaultRouteNameTestValue = "/settings";
    addTearDown(t.platformDispatcher.clearDefaultRouteNameTestValue);
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => MockLoom())],
        child: const LoomApp(),
      ),
    );
    await t.pump(const Duration(seconds: 30));
    check(find.byType(CircularProgressIndicator)).findsOne();
    await t.tap(find.byType(BackButton).hitTestable());
    await t.pumpAndSettle();
    check(find.byType(Deferred)).findsNothing();
    check(find.byType(Inbox).hitTestable()).findsOne();
  });

  /// Opens a chat with Ines.
  Future<Contact> chat(WidgetTester t) async {
    final session = MockLoom();
    final Contact ines = session.book.contacts.firstWhere(
      (p) => p.id == "ines",
    );
    t.platformDispatcher.defaultRouteNameTestValue =
        "/room/${ines.routes.first.roomId}";
    addTearDown(t.platformDispatcher.clearDefaultRouteNameTestValue);
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => session)],
        child: const LoomApp(),
      ),
    );
    await t.pump(const Duration(milliseconds: 300));
    await t.pumpAndSettle();
    return ines;
  }

  /// Taps through [open] to the page of [library] three times: with a
  /// download that never ends, one that fails and is tried again, and with
  /// the page in. [page] is there only for the last two, and Back leaves
  /// each for [from].
  Future<void> waits(
    WidgetTester t, {
    required DeferredLibrary library,
    required Future<void> Function() open,
    required Type page,
    required Finder from,
  }) async {
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> back() async {
      await t.tap(find.byType(BackButton).hitTestable());
      await settle();
      check(find.byType(Deferred)).findsNothing();
      check(from.hitTestable()).findsOne();
    }

    final void Function() restoreNever = library.replace(
      () => Completer<void>().future,
    );
    await open();
    await settle();
    check(find.byType(CircularProgressIndicator)).findsOne();
    check(find.byType(page)).findsNothing();
    await back();
    restoreNever();

    final void Function() restore = library.replace(
      () async => throw StateError("offline"),
    );
    await open();
    await settle();
    check(find.text("Couldn't load this screen")).findsOne();
    check(find.byType(page)).findsNothing();
    restore();
    await t.tap(find.text("Try again"));
    await settle();
    check(find.byType(page)).findsOne();
    // The contact pages close with buttons of their own.
    await t.binding.handlePopRoute();
    await settle();
    check(find.byType(page)).findsNothing();

    await open();
    // In already, it is there from the page's first frame.
    for (var i = 0; i < 40 && find.byType(Deferred).evaluate().isEmpty; i++) {
      await t.pump(const Duration(milliseconds: 10));
    }
    check(find.byType(page)).findsOne();
    await t.pumpAndSettle();
  }

  testWidgets("Chat settings from the chat's menu", (t) async {
    await chat(t);
    await waits(
      t,
      library: chatSettingsLibrary,
      open: () async {
        await t.tap(find.byTooltip("More options"));
        await t.pumpAndSettle();
        await t.tap(find.text("Chat settings"));
      },
      page: RouteSettingsPage,
      from: find.byType(Conversation),
    );
  });

  testWidgets("Chat settings from the person's page", (t) async {
    final Contact ines = await chat(t);
    unawaited(openContactProfile(t.element(find.byType(Conversation)), ines));
    await t.pumpAndSettle();
    await waits(
      t,
      library: chatSettingsLibrary,
      open: () => t.tap(find.byTooltip("Chat settings")),
      page: RouteSettingsPage,
      from: find.byTooltip("Chat settings"),
    );
  });

  for (final (String item, Type page) in [
    ("Edit details", ContactEditPage),
    ("Add banner", ContactMediaViewer),
    ("Manage networks", ContactLinkPage),
  ]) {
    testWidgets("$item from the person's page", (t) async {
      final Contact ines = await chat(t);
      unawaited(openContactProfile(t.element(find.byType(Conversation)), ines));
      await t.pumpAndSettle();
      await waits(
        t,
        library: peopleLibrary,
        open: () async {
          await t.tap(find.byTooltip("More options").hitTestable());
          await t.pumpAndSettle();
          await t.tap(find.text(item));
        },
        page: page,
        from: find.byTooltip("Chat settings"),
      );
    });
  }

  // The other two open from a room only its owner has settings for and from
  // New chat, so here from a page of their own.
  for (final (String name, Widget Function() make, Type page) in [
    ("New group", newGroupPage, NewGroupPage),
    (
      "Room settings",
      () => roomSettingsPage(room: "!allotment:loom.test", name: "Allotment"),
      RoomSettingsPage,
    ),
  ]) {
    testWidgets(name, (t) async {
      await t.pumpWidget(
        ProviderScope(
          overrides: [accountProvider.overrideWithBuild((_, _) => MockLoom())],
          child: MaterialApp(
            home: Builder(
              builder: (c) => TextButton(
                onPressed: () => c.openPage<void>(make()),
                child: const Text("open"),
              ),
            ),
          ),
        ),
      );
      await waits(
        t,
        library: peopleLibrary,
        open: () => t.tap(find.text("open")),
        page: page,
        from: find.text("open"),
      );
    });
  }
}
