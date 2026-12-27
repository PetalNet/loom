import "package:checks/checks.dart";
import "package:clock/clock.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart" hide test, testWidgets;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/openbubbles/application/network.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:material_ui/material_ui.dart";

import "fixed_clock.dart";
import "imessage_fake.dart";

void main() {
  testWidgets(
    "local and imported iMessages use the normal inbox preview in date order",
    (t) async {
      final DateTime time = clock.now();
      final session = DeviceLoom()
        ..list = [
          // Each network's chats are in order, as the core has them.
          appleRoom(robin, last: "Alpha live", time: time),
          archiveRoom(
            "!${"c" * 64}:imessage.loom.localhost",
            "Test archive",
            last: "Alpha older",
            time: time.subtract(const Duration(days: 2)),
          ),
          appleRoom(
            lena,
            id: "!garden:example.org",
            last: "Alpha between",
            time: time.subtract(const Duration(days: 1)),
          ),
        ];
      final network = OpenBubblesNetwork();
      addTearDown(network.dispose);
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            accountProvider.overrideWithBuild((_, _) => session),
            cacheStorageProvider.overrideWithValue(null),
            openBubblesProvider.overrideWithValue(network),
          ],
          child: const MaterialApp(home: Inbox(search: true)),
        ),
      );
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), "Alpha");
      await t.pumpAndSettle();
      final Finder live = find.text("Alpha live", findRichText: true);
      final Finder saved = find.text("Alpha older", findRichText: true);
      final Finder between = find.text("Alpha between", findRichText: true);
      check(live).findsOne();
      check(between).findsOne();
      check(saved).findsOne();
      check(t.getTopLeft(live).dy).isLessThan(t.getTopLeft(between).dy);
      check(t.getTopLeft(between).dy).isLessThan(t.getTopLeft(saved).dy);
      check(find.textContaining("iMessage ·")).findsNothing();
    },
  );
}
