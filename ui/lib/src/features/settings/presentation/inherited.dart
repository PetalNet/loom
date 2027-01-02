import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/settings_rows.dart";
import "../../networks/reaction_catalog.dart";
import "../../session/domain/session.dart" show Network;
import "../application/control.dart";
import "../application/sender_labels.dart";

/// The six quick reactions of the app, an account or a chat.
const String quickKey = "reaction.quick";

/// The Settings page that holds the app-wide value of each setting a chat
/// account or chat can override.
const Map<String, String> _home = {
  combinedKey: "Chats",
  "typing": "Privacy & security",
  "privateReceipts": "Privacy & security",
  "notifications": "Notifications",
  "notificationPreview": "Notifications",
  "reaction.favorite": "Reactions",
  quickKey: "Reactions",
};

/// How every settings page says where a value comes from: `label` names the
/// place it follows, or says it is `own` to this account or chat, and `reset`
/// names what giving up an own value goes back to. There is no `label` when
/// nothing above sets the value, so there is nothing to follow.
typedef Inherited = ({String? label, bool own, String reset});

/// Where [key] comes from for a chat account or chat [scope], for every page
/// that shows it.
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
  final Network? network = prefs.scopeNetwork(scope);
  final String? home = _home[key];
  // A network with its own fixed set can't follow a list it can't send.
  bool unsendable(SettingSource from) =>
      key == quickKey &&
      reactionCatalog(network) != null &&
      savedShortcuts(
            prefs.local(key, from == SettingSource.account ? owner : null),
            service: network,
          ) ==
          null;
  final SettingSource from = prefs.source(key, scope);
  final SettingSource above = prefs.sourceAbove(key, scope);
  return (
    label: switch (from) {
      SettingSource.here => chat ? "Only this chat" : "Only this account",
      _ when unsendable(from) => "${network!.label} defaults",
      SettingSource.account => "Follows the $name account",
      SettingSource.network when home != null =>
        "Follows an older ${network!.label} setting",
      SettingSource.app when home != null => "Follows Settings › $home",
      _ => null,
    },
    own: from == SettingSource.here,
    reset: switch (above) {
      _ when unsendable(above) => "Use the ${network!.label} defaults",
      SettingSource.account => "Use the $name account setting",
      SettingSource.network => "Use the older ${network!.label} setting",
      _ => "Use the app setting",
    },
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
