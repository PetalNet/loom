import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/inbox.dart";
import "package:loom_ui_shell/mock.dart";
import "package:loom_ui_shell/providers.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/openbubbles/data/backup.dart";
import "package:loom_ui_shell/style.dart";

void main() {
  testWidgets(
    "local and imported iMessages use the normal inbox preview in date order",
    (t) async {
      final session = MockLoom();
      final network = OpenBubblesNetwork();
      addTearDown(network.dispose);
      const route = (peer: "tel:+14155550100", sender: "tel:+14155550200");
      final time = DateTime.now();
      network.chats[route] = {
        "test": {
          "text": "Alpha live",
          "time": time.millisecondsSinceEpoch,
          "mine": false,
        },
      };
      network.backup = Backup(
        skipped: 0,
        chats: [
          BackupChat(
            id: "opaque",
            title: "Test archive",
            messages: [
              BackupMessage(
                id: "saved",
                sender: "Another",
                text: "Alpha older",
                mine: false,
                time: time.subtract(const Duration(days: 1)),
                hasAttachments: false,
              ),
            ],
          ),
        ],
      );
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            accountProvider.overrideWithBuild((_, _) => session),
            cacheStorageProvider.overrideWithValue(null),
            peopleSourceProvider.overrideWith((_) => session.book),
            openBubblesProvider.overrideWithValue(network),
          ],
          child: MaterialApp(home: Inbox(session: session, search: true)),
        ),
      );
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), "Alpha");
      await t.pumpAndSettle();
      final live = find.text("Alpha live", findRichText: true);
      final saved = find.text("Alpha older", findRichText: true);
      check(live).findsOne();
      check(saved).findsOne();
      check(t.getTopLeft(live).dy).isLessThan(t.getTopLeft(saved).dy);
      check(find.textContaining("iMessage ·")).findsNothing();
    },
  );
}
