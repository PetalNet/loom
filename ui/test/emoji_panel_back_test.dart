import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/features/composer/presentation/attach_panel.dart";
import "package:loom_ui_shell/src/features/composer/presentation/emoji_panel.dart";
import "package:loom_ui_shell/src/features/conversation/application/composer.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/open_chat.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:riverpod_annotation/experimental/scope.dart";
import "package:shared_preferences/shared_preferences.dart";

import "chat_scope.dart";

@Dependencies([Composer])
void main() {
  Future<(MockLoom, Contact)> open(
    WidgetTester t, {
    String id = "ines",
    String tab = "Chats",
    Size size = const Size(384, 832),
  }) async {
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.llfbandit.record/messages"),
      (_) async => null,
    );
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel("com.fluttercandies/photo_manager"),
      (_) async => 0,
    );
    SharedPreferences.setMockInitialValues({});
    final SharedPreferences store = await SharedPreferences.getInstance();
    final session = MockLoom();
    final Contact person = session.book.contacts.firstWhere((p) => p.id == id);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          deviceSettingsProvider.overrideWithValue(store),
          ...previewOverrides(session),
        ],
        child: const LoomApp(),
      ),
    );
    await t.pump(const Duration(milliseconds: 300));
    await t.pumpAndSettle();
    if (size.width < 840 && tab != "Chats") {
      await t.tap(find.byTooltip(tab));
      await t.pumpAndSettle();
    }
    openChat(t.element(find.byType(Inbox)), person);
    await t.pumpAndSettle();
    check(find.byType(Conversation)).findsOne();
    return (session, person);
  }

  testWidgets("Android Back closes the emoji picker and stays in the chat", (
    t,
  ) async {
    await open(t);
    chatContainer(t)
        .read(composerProvider.notifier)
        .openEmoji(null, popover: false);
    await t.pumpAndSettle();
    check(find.byType(EmojiPanel).hitTestable()).findsOne();

    // First Back (Android left-edge right-swipe) closes only the emoji picker.
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    check(find.byType(EmojiPanel)).findsNothing();
    check(find.byType(Conversation)).findsOne();
    final ComposerState state = chatContainer(t).read(composerProvider);
    check(state.panel).isFalse();
    check(state.reactTo).isNull();

    // Second Back leaves the chat for the inbox.
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    check(find.byType(Conversation)).findsNothing();
    check(find.byType(Inbox)).findsOne();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets("Android Back closes the attach panel and stays in the chat", (
    t,
  ) async {
    await open(t);
    chatContainer(t).read(composerProvider.notifier).attach();
    await t.pumpAndSettle();
    check(find.byType(AttachPanel).hitTestable()).findsOne();

    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    check(find.byType(AttachPanel)).findsNothing();
    check(find.byType(Conversation)).findsOne();

    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    check(find.byType(Conversation)).findsNothing();
    check(find.byType(Inbox)).findsOne();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
    "in a channel, the emoji picker blocks leave-swipe and closes on Back",
    (t) async {
      await open(t, id: "darkroom", tab: "Channels");
      chatContainer(t)
          .read(composerProvider.notifier)
          .openEmoji(null, popover: false);
      await t.pumpAndSettle();
      check(find.byType(EmojiPanel).hitTestable()).findsOne();

      // A mid-screen drag does not slide the channel away while the picker is up.
      final TestGesture drag = await t.startGesture(const Offset(100, 300));
      for (var i = 0; i < 8; i++) {
        await drag.moveBy(const Offset(20, 0));
        await t.pump(const Duration(milliseconds: 16));
      }
      check(t.getTopLeft(find.byType(Conversation)).dx).equals(0);
      await drag.up();
      await t.pumpAndSettle();
      check(find.byType(EmojiPanel).hitTestable()).findsOne();

      // System Back closes the emoji picker and leaves the channel open.
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      check(find.byType(EmojiPanel)).findsNothing();
      check(find.byType(Conversation)).findsOne();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    "wide Android: Back closes the emoji picker without closing chat",
    (t) async {
      await open(t, size: const Size(1200, 800));
      chatContainer(t)
          .read(composerProvider.notifier)
          .openEmoji(null, popover: false);
      await t.pumpAndSettle();
      check(find.byType(EmojiPanel).hitTestable()).findsOne();

      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      check(find.byType(EmojiPanel)).findsNothing();
      check(find.byType(Conversation)).findsOne();

      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      check(find.byType(Conversation)).findsNothing();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
