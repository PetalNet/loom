import "dart:async";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:go_router/go_router.dart";
import "package:loom_ui_shell/src/app/channel_history.dart";
import "package:loom_ui_shell/src/app/leave_swipe.dart";
import "package:material_ui/material_ui.dart";

/// #466: on an iPhone the steps between the inbox and a channel leave no
/// browser history for Safari's edge swipe to go back through. Chats keep
/// every entry they had, and so does every other platform.
void main() {
  /// What the browser's history would hold: each entry's address.
  late List<String> history;
  late GoRouter router;

  Future<void> open(
    WidgetTester t, {
    required bool iPhone,
    bool wide = false,
    String at = "/",
  }) async {
    history = [];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.navigation,
      (call) async {
        if (call.method != "routeInformationUpdated") return null;
        final args = call.arguments as Map<Object?, Object?>;
        if (args["replace"]! as bool && history.isNotEmpty) {
          history.removeLast();
        }
        history.add(args["uri"]! as String);
        return null;
      },
    );
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.navigation,
        null,
      ),
    );
    router = GoRouter(
      initialLocation: at,
      routes: [
        GoRoute(
          path: "/",
          builder: (_, _) => const Text("inbox"),
          routes: [
            GoRoute(
              path: "room/:id",
              pageBuilder: (_, state) => LeaveSwipePage(
                key: state.pageKey,
                child: Text(state.pathParameters["id"]!),
              ),
            ),
            GoRoute(path: "settings", builder: (_, _) => const Text("set")),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await t.pumpWidget(
      MaterialApp.router(
        routerConfig: iPhone
            ? withoutChannelHistory(
                router,
                isChannel: (room) => room.startsWith("channel"),
                when: () => !wide,
              )
            : router,
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> go(WidgetTester t, String to) async {
    router.go(to);
    await t.pumpAndSettle();
  }

  Future<void> back(WidgetTester t) async {
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
  }

  testWidgets("iPhone: a channel takes the inbox's entry and gives it back", (
    t,
  ) async {
    await open(t, iPhone: true);
    check(history).deepEquals(["/"]);
    await go(t, "/room/channel-a");
    // The address is the channel's, so it can be shared and reloaded.
    check(history).deepEquals(["/room/channel-a"]);
    await go(t, "/room/channel-b");
    check(history).deepEquals(["/room/channel-b"]);
    await back(t);
    check(find.text("inbox").evaluate()).isNotEmpty();
    check(history).deepEquals(["/"]);
  });

  testWidgets("iPhone: a link to a channel opens in it, with one entry", (
    t,
  ) async {
    await open(t, iPhone: true, at: "/room/channel-a");
    check(find.text("channel-a").evaluate()).isNotEmpty();
    check(history).deepEquals(["/room/channel-a"]);
    await back(t);
    check(history).deepEquals(["/"]);
  });

  /// Steps with a chat or Settings in them, and one that opens a chat over a
  /// channel without changing the address.
  Future<void> chats(WidgetTester t) async {
    await go(t, "/room/chat-a");
    await back(t);
    await go(t, "/room/chat-a");
    await go(t, "/room/channel-a");
    await go(t, "/room/chat-b");
    await go(t, "/settings");
    await go(t, "/");
    await go(t, "/room/chat-a");
    unawaited(router.push<void>("/room/channel-b"));
    await t.pumpAndSettle();
    await back(t);
  }

  testWidgets("iPhone: every step with a chat in it is as before", (t) async {
    await open(t, iPhone: false);
    await chats(t);
    final before = history;
    check(before.length).isGreaterThan(8);
    await t.pumpWidget(const SizedBox());
    await open(t, iPhone: true);
    await chats(t);
    check(history).deepEquals(before);
  });

  testWidgets("iPhone: a chat opened over a channel keeps its entry", (
    t,
  ) async {
    await open(t, iPhone: true);
    await go(t, "/room/channel-a");
    unawaited(router.push<void>("/room/chat-a"));
    await t.pumpAndSettle();
    check(history.length).equals(2);
  });

  testWidgets("iPhone: going back in the browser still works", (t) async {
    await open(t, iPhone: true);
    await go(t, "/room/chat-a");
    await back(t);
    await go(t, "/room/channel-a");
    check(history).deepEquals(["/", "/room/chat-a", "/room/channel-a"]);
    // Safari shows the entry before: the chat, not a dead end.
    await t.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.navigation.name,
      SystemChannels.navigation.codec.encodeMethodCall(
        const MethodCall("pushRouteInformation", {
          "location": "/room/chat-a",
          "state": null,
        }),
      ),
      (_) {},
    );
    await t.pumpAndSettle();
    check(find.text("chat-a").evaluate()).isNotEmpty();
  });

  for (final (name, iPhone, wide) in [
    ("Android and computers", false, false),
    ("a two-pane window on an iPad", true, true),
  ]) {
    testWidgets("$name: channels keep their entries", (t) async {
      await open(t, iPhone: iPhone, wide: wide);
      await go(t, "/room/channel-a");
      await back(t);
      check(history).deepEquals(["/", "/room/channel-a", "/"]);
    });
  }
}
