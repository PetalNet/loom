import "package:hooks_riverpod/hooks_riverpod.dart"
    show ProviderListenableSelect;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";

part "web_notifications.g.dart";

/// Browser notifications for new messages while the tab is in the
/// background (#95). Off until the user turns them on in Settings, which
/// asks the browser; saved on this device.
@Riverpod(keepAlive: true)
class WebNotifications extends _$WebNotifications {
  @override
  bool build() {
    final LoomSession? session = ref.watch(accountProvider).value;
    if (session == null) return false;
    return ref.watch(
      controlProvider(session)
          .select((prefs) => prefs.value("notify.web", false)),
    );
  }

  Future<void> change({required bool enabled}) async {
    final LoomSession? session = ref.read(accountProvider).value;
    if (session != null) {
      await ref.read(controlProvider(session)).set("notify.web", enabled);
    }
  }
}
