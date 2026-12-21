import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/account_devices.dart";
import "package:loom_ui_shell/mock.dart";
import "package:loom_ui_shell/preview.dart";
import "package:loom_ui_shell/style.dart";

void main() {
  test("Matrix cleanup selects only that login and leaves iMessage alone", () {
    const user = "@me:example.org";
    for (final key in [
      "cache.rooms.$user",
      "cache.people.$user",
      "cache.timeline.$user.!room:example.org",
      'draft.["$user","!room:example.org"]',
    ]) {
      check(isAccountCache(key, user)).isTrue();
      check(isAccountCache(key, "@me:example")).isFalse();
      check(isAccountCache(key, "@me:other.org")).isFalse();
    }
    for (final key in [
      "cache.rooms.$user.uk",
      "cache.timeline.$user.uk.!room:other.org",
      "openbubbles.engine",
      "imessage.history",
    ]) {
      check(isAccountCache(key, user)).isFalse();
    }
  });
  testWidgets("preview keeps verification and hides real session operations", (
    tester,
  ) async {
    final session = MockLoom();
    await tester.pumpWidget(
      ProviderScope(
        overrides: previewOverrides(session),
        child: MaterialApp(home: AccountDevices(session: session)),
      ),
    );
    await tester.pumpAndSettle();
    check(find.text(session.userId()).evaluate()).length.equals(1);
    await tester.scrollUntilVisible(find.text("Device verification"), 200);
    check(find.text("Sign out here").evaluate()).isEmpty();
    check(find.text("Revoke").evaluate()).isEmpty();
  });
}
