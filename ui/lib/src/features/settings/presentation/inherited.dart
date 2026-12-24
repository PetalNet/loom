import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/settings_rows.dart";
import "../application/control.dart";

/// The Settings page that holds the app-wide value of each setting a chat
/// account or chat can override.
const _home = {
  "typing": "Privacy & security",
  "privateReceipts": "Privacy & security",
  "notifications": "Notifications",
  "notificationPreview": "Notifications",
  "reaction.favorite": "Reactions",
  "reaction.quick": "Reactions",
};

/// How every settings page says where a value comes from: `label` names the
/// place it follows, or says it is `own` to this account or chat, and `reset`
/// names what giving up an own value goes back to. There is no `label` when
/// nothing above sets the value, so there is nothing to follow.
typedef Inherited = ({String? label, bool own, String reset});

/// Where [key] comes from for a chat account or chat [scope].
Inherited inherited(Control prefs, String key, String scope) {
  final bool chat = scope.startsWith("room:");
  final String? owner = chat ? prefs.account(scope.substring(5)) : null;
  final String? name = owner == null
      ? null
      : prefs.value(
          "name",
          prefs.scopeNetwork(owner)?.label ?? "chat",
          scope: owner,
        );
  final bool account = owner != null && prefs.local(key, owner) != null;
  final String? home = _home[key];
  return (
    label: switch (prefs.source(key, scope)) {
      SettingSource.here => chat ? "Only this chat" : "Only this account",
      SettingSource.account => "Follows the $name account",
      SettingSource.app => home == null ? null : "Follows Settings › $home",
    },
    own: prefs.source(key, scope) == SettingSource.here,
    reset: account ? "Use the $name account setting" : "Use the app setting",
  );
}

/// The row that opens under a setting with its own value and gives it up.
/// Give it to a [SettingsGroup] straight after the setting.
SettingsReveal followRow(Inherited from, VoidCallback? onTap) => SettingsReveal(
  show: from.own,
  child: SettingsRow(
    from.reset,
    leading: const Icon(Symbols.restore_rounded),
    onTap: onTap,
  ),
);

/// Says once per page what changing a followed setting does.
SettingsNote followNote(String scope) => SettingsNote(
  Symbols.subdirectory_arrow_right_rounded,
  scope.startsWith("room:")
      ? "These follow the chat account or the app until you change them here. A change here applies to this chat only."
      : "These follow the app until you change them here. A change here applies to this account only.",
);
