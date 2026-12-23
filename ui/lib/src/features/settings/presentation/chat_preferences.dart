import "dart:convert";

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty, FlagProperty, kIsWeb;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/loom_dialog.dart";
import "../../../components/settings_rows.dart";
import "../../composer/presentation/emoji_panel.dart";
import "../../conversation/presentation/message_menu.dart";
import "../../networks/reaction_catalog.dart";
import "../../session/domain/session.dart";
import "../application/control.dart";

enum SwipeChoice {
  setup("Set up", Symbols.settings_rounded),
  read("Read / Unread", Symbols.mark_chat_read_rounded),
  archive("Archive", Symbols.archive_rounded),
  ghost("Ghost Mode", Symbols.visibility_off_rounded),
  pin("Pin", Symbols.keep_rounded),
  mute("Mute", Symbols.notifications_off_rounded),
  low("Low priority", Symbols.low_priority_rounded),
  none("None", Symbols.block_rounded);

  new(this.label, this.icon);
  final String label;
  final IconData icon;
}

SwipeChoice swipeChoice(String value) =>
    SwipeChoice.values.asNameMap()[value] ?? SwipeChoice.setup;

Widget _settingsList(List<Widget> children) => SafeArea(
  top: false,
  child: Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 660),
      child: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: children,
      ),
    ),
  ),
);

Widget _note(BuildContext context, IconData icon, String text) {
  final theme = Theme.of(context);
  return Padding(
    padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 19, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    ),
  );
}

class SwipeSettings extends ConsumerWidget {
  const new({required this.session, super.key});
  final LoomSession session;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final prefs = ref.watch(controlProvider(session));
    final theme = Theme.of(c);
    final colors = theme.colorScheme;
    Widget direction(String side, IconData arrow) {
      final key = "swipe.$side";
      final choice = swipeChoice(prefs.value<String>(key, ""));
      return ListTile(
        leading: CircleAvatar(
          radius: 19,
          backgroundColor: colors.secondaryContainer,
          foregroundColor: colors.onSecondaryContainer,
          child: Icon(arrow, size: 21),
        ),
        title: Text("Swipe $side", style: theme.textTheme.titleSmall),
        subtitle: Text(
          choice.label,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: choice == SwipeChoice.none
                ? colors.onSurfaceVariant
                : colors.primary,
          ),
        ),
        trailing: choice == SwipeChoice.setup
            ? Icon(
                Symbols.chevron_right_rounded,
                color: colors.onSurfaceVariant,
              )
            : IconButton.filledTonal(
                tooltip: "Reset swipe $side",
                icon: const Icon(Symbols.restore_rounded),
                onPressed: () => prefs.set(key, null),
              ),
        onTap: () async {
          final result = await showDialog<SwipeChoice>(
            context: c,
            builder: (context) => SimpleDialog(
              title: Text("Swipe $side"),
              contentPadding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
              children: [
                for (final action in SwipeChoice.values.skip(1))
                  ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    selectedTileColor: colors.secondaryContainer,
                    selectedColor: colors.onSecondaryContainer,
                    selected: choice == action,
                    leading: Icon(action.icon),
                    title: Text(action.label),
                    trailing: choice == action
                        ? const Icon(Symbols.check_rounded)
                        : null,
                    onTap: () => Navigator.pop(context, action),
                  ),
              ],
            ),
          );
          if (result != null && c.mounted) await prefs.set(key, result.name);
        },
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text("Swipe actions")),
      body: _settingsList([
        SettingsGroup(null, [
          direction("left", Symbols.arrow_back_rounded),
          direction("right", Symbols.arrow_forward_rounded),
        ]),
        _note(
          c,
          Symbols.settings_rounded,
          "Unassigned swipes show a gear. Choose None to disable a direction.",
        ),
        if ([
          "left",
          "right",
        ].any((side) => prefs.value<String>("swipe.$side", "") == "ghost"))
          _note(
            c,
            Symbols.visibility_off_rounded,
            "Swipe to ghost a chat on every linked network. Swipe again to turn it off.",
          ),
        _note(
          c,
          Symbols.sync_rounded,
          "Read, archive, pin, mute and priority changes can sync across devices.",
        ),
        if (kIsWeb || MediaQuery.sizeOf(c).width >= 600)
          _note(
            c,
            Symbols.keyboard_rounded,
            "Focus a chat and press Alt + ← or Alt + →.",
          ),
      ]),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<LoomSession>("session", session));
  }
}

const _favorite = "reaction.favorite";
const _quick = "reaction.quick";

List<String> decodeShortcuts(String value, {Network? service}) {
  final supported = reactionCatalog(service);
  final defaults = supported?.values.toList() ?? quickReactions;
  try {
    final result = (jsonDecode(value) as List<Object?>)
        .whereType<String>()
        .toSet();
    if (result.length == 6 &&
        result.every(
          (s) => s.isNotEmpty && (supported == null || defaults.contains(s)),
        )) {
      return result.toList();
    }
  } on Object {
    // Ignore damaged or older settings.
  }
  return defaults;
}

({String favorite, List<String> quick}) reactionsFor(
  WidgetRef ref,
  LoomSession? session,
  String? scope,
) {
  final prefs = session == null ? null : ref.read(controlProvider(session));
  return (
    favorite: prefs?.value<String>(_favorite, "❤️", scope: scope) ?? "❤️",
    quick: decodeShortcuts(
      prefs?.value<String>(_quick, "[]", scope: scope) ?? "[]",
      service: prefs?.scopeNetwork(scope),
    ),
  );
}

class ReactionSettings extends ConsumerWidget {
  const new({required this.session, this.scope, super.key});
  final LoomSession session;
  final String? scope;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final prefs = ref.watch(controlProvider(session));
    final service = prefs.scopeNetwork(scope);
    final choices = reactionCatalog(service);
    final values = reactionsFor(ref, session, scope);
    final quick = values.quick;
    final favorite = values.favorite;
    Future<void> save(List<String> items) async {
      await prefs.set(_quick, jsonEncode(items), scope: scope);
    }

    Widget? reset(String key, String label) => prefs.local(key, scope) == null
        ? null
        : IconButton.filledTonal(
            tooltip: "Reset $label",
            icon: const Icon(Symbols.restore_rounded),
            onPressed: () => prefs.set(key, null, scope: scope),
          );
    String source(String key) {
      final target = scope;
      if (target == null) {
        return prefs.local(key, null) == null ? "Default" : "App default";
      }
      if (target.startsWith("room:")) {
        if (prefs.local(key, target) != null) return "This chat";
        final owner = prefs.account(target.substring(5));
        if (owner != null && prefs.local(key, owner) != null) {
          return "Inherited from chat account";
        }
      } else if (prefs.local(key, target) != null) {
        return "This chat account";
      }
      if (choices != null && key == _quick) {
        final inherited = prefs.local(key, null);
        if (inherited is! String || !choices.values.every(inherited.contains)) {
          return "${service!.label} defaults";
        }
      }
      return "Inherited from app default";
    }

    // A limited set is a short centered list. The full picker rises from the
    // bottom edge with square corners, like the keyboard it stands in for.
    Future<String?> pick() => choices != null
        ? showLoomDialog<String>(
            context: c,
            builder: (context) => SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in choices.entries)
                      IconButton.filledTonal(
                        tooltip: entry.key,
                        icon: Text(
                          entry.value,
                          style: const TextStyle(
                            fontFamily: emojiFamily,
                            fontSize: 24,
                          ),
                        ),
                        onPressed: () => Navigator.pop(context, entry.value),
                      ),
                  ],
                ),
              ),
            ),
          )
        : showModalBottomSheet<String>(
            context: c,
            isScrollControlled: true,
            shape: const RoundedRectangleBorder(),
            backgroundColor: Theme.of(c).colorScheme.surfaceContainerLow,
            builder: (context) => SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.viewInsetsOf(context).bottom,
                ),
                child: EmojiPanel(
                  onPick: (emoji) => Navigator.pop(context, emoji),
                ),
              ),
            ),
          );
    Future<void> choose(int? index) async {
      final emoji = await pick();
      if (emoji == null || !c.mounted) return;
      if (index == null) {
        await prefs.set(_favorite, emoji, scope: scope);
      } else {
        final result = [...quick];
        final existing = result.indexOf(emoji);
        if (existing >= 0) result[existing] = result[index];
        result[index] = emoji;
        await save(result);
      }
    }

    final theme = Theme.of(c);
    final colors = theme.colorScheme;
    final unsupported =
        choices != null &&
        favorite.isNotEmpty &&
        !choices.containsValue(favorite);
    return Scaffold(
      appBar: AppBar(title: const Text("Reactions")),
      body: _settingsList([
        SettingsGroup(null, [
          SettingsRow(
            "Double-tap to react",
            leading: Icon(Symbols.touch_app_rounded, color: colors.primary),
            value: favorite.isNotEmpty,
            onChanged: (value) =>
                prefs.set(_favorite, value ? "❤️" : "", scope: scope),
          ),
          ListTile(
            leading: Icon(Symbols.favorite_rounded, color: colors.primary),
            title: Text(
              favorite.isEmpty ? "Disabled" : "Favorite  $favorite",
              style: theme.textTheme.titleSmall,
            ),
            subtitle: Text(
              unsupported
                  ? "Unsupported by ${service!.label}. Double-tap opens the picker."
                  : source(_favorite),
              style: theme.textTheme.bodySmall?.copyWith(
                color: unsupported ? colors.error : colors.onSurfaceVariant,
              ),
            ),
            trailing:
                reset(_favorite, "favorite") ??
                Icon(
                  Symbols.chevron_right_rounded,
                  color: colors.onSurfaceVariant,
                ),
            onTap: () => choose(null),
          ),
        ]),
        SettingsGroup("Quick reactions", [
          ListTile(
            title: Text(source(_quick), style: theme.textTheme.titleSmall),
            subtitle: Text(
              "Tap to replace. Use the arrows to reorder.",
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            trailing: reset(_quick, "quick reactions"),
          ),
          for (final (index, emoji) in quick.indexed)
            ListTile(
              contentPadding: const EdgeInsetsDirectional.only(
                start: 16,
                end: 8,
              ),
              leading: Text(
                "${index + 1}",
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              minLeadingWidth: 16,
              title: Text(
                emoji,
                style: const TextStyle(fontSize: 24, fontFamily: emojiFamily),
              ),
              onTap: () => choose(index),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final delta in [-1, 1])
                    IconButton(
                      tooltip: "Move $emoji ${delta < 0 ? "up" : "down"}",
                      color: colors.primary,
                      icon: Icon(
                        delta < 0
                            ? Symbols.arrow_upward_rounded
                            : Symbols.arrow_downward_rounded,
                      ),
                      onPressed:
                          index + delta < 0 || index + delta >= quick.length
                          ? null
                          : () => save(
                              [...quick]
                                ..removeAt(index)
                                ..insert(index + delta, emoji),
                            ),
                    ),
                ],
              ),
            ),
        ]),
        _note(
          c,
          Symbols.group_rounded,
          "Tap a reaction to add or remove yours. Hold it to see who reacted.",
        ),
      ]),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(FlagProperty("hasScope", value: scope != null, ifTrue: "scoped"));
  }
}
