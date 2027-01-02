import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/settings/presentation/chat_accounts.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";

void main() {
  testWidgets(
    "iMessage account keeps alerts while background mode lives in Connectivity",
    (t) async {
      const gate = MethodChannel("dev.petalnet.loom/matrix_delivery");
      const local = MethodChannel("dev.petalnet.loom/local_imessage");
      const alerts = MethodChannel("dev.petalnet.loom/imessage_alerts");
      const file = MethodChannel("dev.petalnet.loom/engine_file");
      final TestDefaultBinaryMessenger messenger =
          t.binding.defaultBinaryMessenger
            ..setMockMethodCallHandler(
              gate,
              (call) async => call.method == "globalEnabled",
            )
            ..setMockMethodCallHandler(local, (_) async => true)
            ..setMockMethodCallHandler(file, (_) async => "ready")
            ..setMockMethodCallHandler(
              alerts,
              (_) async => {
                "background": true,
                "enabled": true,
                "permission": true,
                "preview": "private",
              },
            );
      final session = MockLoom();
      final network = OpenBubblesNetwork();
      addTearDown(() {
        for (final channel in [gate, local, file, alerts]) {
          messenger.setMockMethodCallHandler(channel, null);
        }
        network.dispose();
      });
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            accountProvider.overrideWithBuild((_, _) => session),
            cacheStorageProvider.overrideWithValue(null),
            openBubblesProvider.overrideWithValue(network),
          ],
          child: const MaterialApp(home: ChatAccounts()),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text("OpenBubbles · On this phone").first);
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.text("iMessage previews"), 175);
      expect(find.text("Receive in background"), findsNothing);
      expect(find.text("iMessage alerts"), findsOneWidget);
      expect(find.text("Allow direct connections"), findsNothing);
      expect(find.text("Keep Matrix connected"), findsNothing);
    },
  );
}
