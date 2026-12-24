import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/outgoing_typing.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/push/application/web_notifications.dart";
import "package:loom_ui_shell/src/features/settings/application/control.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:shared_preferences/shared_preferences.dart";

class _Login extends MockLoom {
  new(this.id);
  final String id;
  @override
  String userId() => id;
}

void main() {
  test(
    "typing and web alerts migrate once and stay with their login",
    () async {
      SharedPreferences.setMockInitialValues({
        "privacy.sendTyping": false,
        "notify.web": true,
      });
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      ProviderContainer open(String user) => ProviderContainer.test(
        overrides: [
          deviceSettingsProvider.overrideWithValue(prefs),
          ...previewOverrides(_Login(user)),
        ],
      );
      final ProviderContainer a = open("@a:test");
      check(a.read(typingPreferenceProvider)).isFalse();
      check(a.read(webNotificationsProvider)).isTrue();
      await pumpEventQueue();
      check(prefs.containsKey("notify.web")).isFalse();
      check(prefs.containsKey("privacy.sendTyping")).isFalse();
      final ProviderContainer b = open("@b:test");
      check(b.read(typingPreferenceProvider)).isTrue();
      check(b.read(webNotificationsProvider)).isFalse();
      await b.read(typingPreferenceProvider.notifier).change(enabled: false);
      await b.read(webNotificationsProvider.notifier).change(enabled: true);
      await purgeSettings("@a:test");
      final ProviderContainer reopened = open("@a:test");
      check(reopened.read(typingPreferenceProvider)).isTrue();
      check(reopened.read(webNotificationsProvider)).isFalse();
      final ProviderContainer other = open("@b:test");
      check(other.read(typingPreferenceProvider)).isFalse();
      check(other.read(webNotificationsProvider)).isTrue();
    },
  );
  test("legacy network defaults yield to scoped settings and resets", () async {
    SharedPreferences.setMockInitialValues({
      "network.@a:test.discord.icon": false,
      "network.@a:test.discord.notifications": false,
    });
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final control = Control("@a:test", prefs);
    const scope = "account:discord:work";
    check(control.value("icon", true, scope: scope)).isFalse();
    check(control.value("notifications", true, scope: scope)).isFalse();
    await control.set("icon", true, scope: scope);
    check(control.value("icon", false, scope: scope)).isTrue();
    await control.set("icon", null, scope: scope);
    check(control.value("icon", true, scope: scope)).isFalse();
    check(control.savedAccounts).isEmpty();
    check(Control("@b:test", prefs).value("icon", true, scope: scope)).isTrue();
  });
}
