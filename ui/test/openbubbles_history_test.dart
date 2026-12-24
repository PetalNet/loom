import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/services.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/theme.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/networks/registry.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/unified_rooms.dart";
import "package:loom_ui_shell/src/features/openbubbles/data/backup.dart";
import "package:loom_ui_shell/src/features/openbubbles/presentation/history.dart";
import "package:loom_ui_shell/src/features/people/application/people.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:material_ui/material_ui.dart";

void main() {
  final backup = Backup(
    skipped: 2,
    chats: [
      BackupChat(
        id: "1",
        title: "Weekend",
        messages: [
          for (var i = 0; i < 100; i++)
            BackupMessage(
              id: "$i",
              sender: i.isEven ? "Sam" : "You",
              text: switch (i) {
                0 => "Early train",
                75 => "Late train",
                99 => "",
                _ => "Message $i",
              },
              mine: i.isOdd,
              time: DateTime(2026, 2, 1, 9, i),
              hasAttachments: i == 99,
            ),
        ],
      ),
      const BackupChat(id: "2", title: "Avery", messages: []),
    ],
  );
  Future<void> show(WidgetTester t, {bool night = false}) async {
    await t.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final session = MockLoom();
    final network = OpenBubblesNetwork()..backup = backup;
    addTearDown(network.dispose);
    const record = MethodChannel("com.llfbandit.record/messages");
    final TestDefaultBinaryMessenger messenger =
        t.binding.defaultBinaryMessenger
          ..setMockMethodCallHandler(record, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(record, null));
    final BackupChat chat = backup.chats.first;
    final person = Contact(
      id: chat.id,
      name: chat.title,
      kind: Kind.chats,
      routes: [
        Endpoint(
          roomId: archiveRoomId(chat),
          network: Network.imessage,
          handle: "",
        ),
      ],
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...previewOverrides(session),
          networkRegistryProvider(session).overrideWith((ref) {
            final Control prefs = ref.read(controlProvider(session));
            return NetworkRegistry([
              MatrixAdapter(session, prefs),
              OpenBubblesAdapter(session, prefs, network, readOnly: true),
            ]);
          }),
          openBubblesProvider.overrideWithValue(network),
          contactsProvider(session).overrideWithValue(AsyncData([person].lock)),
        ],
        child: MaterialApp(
          theme: theme(night: night),
          home: BackupHistory(backup: backup),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> search(WidgetTester t, String query) async {
    await t.enterText(find.byType(TextField), query);
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    await t.pumpAndSettle();
  }

  testWidgets("read-only history starts at the newest message", (t) async {
    await show(t);
    check(find.textContaining("2 messages skipped")).findsOne();
    await t.tap(find.text("Weekend"));
    await t.pumpAndSettle();
    check(find.byType(Conversation)).findsOne();
    check(find.text("Attachment unavailable")).findsOne();
    check(find.text("Message 98")).findsOne();
    check(find.text("Early train")).findsNothing();
    check(find.byType(TextField)).findsNothing();
    await t.pageBack();
    await t.pumpAndSettle();
    check(find.text("Avery")).findsOne();
  });
  testWidgets("matches open in context and can step to distant hits", (
    t,
  ) async {
    await show(t, night: true);
    await search(t, " TRAIN ");
    check(find.text("2 matches")).findsOne();
    check(find.text("Avery")).findsNothing();
    await t.tap(find.text("Weekend"));
    await t.pumpAndSettle();
    check(find.text("Late train")).findsOne();
    check(find.text("Message 76")).findsOne();
    await t.tap(find.byTooltip("Older match"));
    await t.pumpAndSettle();
    check(find.text("Early train")).findsOne();
    check(find.text("Message 1")).findsOne();
    await t.tap(find.byTooltip("Newer match"));
    await t.pumpAndSettle();
    check(find.text("Late train")).findsOne();
    await t.pageBack();
    await t.pumpAndSettle();
    check(find.text("2 matches")).findsOne();
  });
  testWidgets("search includes chat titles and can be cleared", (t) async {
    await show(t);
    await search(t, "nothing here");
    check(find.text("No matches")).findsOne();
    await t.tap(find.byTooltip("Clear search"));
    await t.pumpAndSettle();
    check(find.text("Weekend")).findsOne();
    await search(t, "ave");
    check(find.text("Weekend")).findsNothing();
    await t.tap(find.text("Avery"));
    await t.pumpAndSettle();
    check(find.text("No messages")).findsOne();
  });
}
