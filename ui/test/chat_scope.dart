import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";

/// The open chat's own providers, for tests that drive it without its buttons.
ProviderContainer chatContainer(WidgetTester t) => t
    .widget<UncontrolledProviderScope>(
      find
          .descendant(
            of: find.byType(Conversation),
            matching: find.byType(UncontrolledProviderScope),
          )
          .first,
    )
    .container;
