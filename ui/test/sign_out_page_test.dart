import "dart:async";

import "package:checks/checks.dart";
import "package:flutter/widgets.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/app.dart";
import "package:loom_ui_shell/src/app/theme.dart";
import "package:loom_ui_shell/src/features/auth/presentation/login_page.dart";
import "package:loom_ui_shell/src/features/inbox/presentation/inbox_page.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/settings/presentation/ignored_people.dart";

void main() {
  testWidgets("signing out under a page that shows the account", (t) async {
    final session = MockLoom();
    await t.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: const LoomApp(),
      ),
    );
    await t.pumpAndSettle();
    final BuildContext c = t.element(find.byType(Inbox));
    final ProviderContainer container = ProviderScope.containerOf(
      t.element(find.byType(LoomApp)),
    );
    final NavigatorState nav = Navigator.of(c);
    unawaited(c.openPage<void>(const IgnoredPeople()));
    await t.pumpAndSettle();
    check(find.byType(IgnoredPeople).evaluate()).isNotEmpty();
    container.read(accountProvider.notifier).signedOut(session);
    await t.pump();
    nav.popUntil((r) => r.isFirst);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 40));
      check(t.takeException()).isNull();
    }
    await t.pumpAndSettle();
    check(find.byType(LoginPage).evaluate()).isNotEmpty();
    check(find.byType(IgnoredPeople).evaluate()).isEmpty();
  });
}
