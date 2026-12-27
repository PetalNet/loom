import "dart:convert";

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, FlagProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/loom_dialog.dart";
import "../../../components/settings_rows.dart";
import "../../composer/presentation/emoji_panel.dart";
import "../../conversation/presentation/message_menu.dart";
import "../../networks/reaction_catalog.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/control.dart";
import "inherited.dart";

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

  /// What the action does to a chat, which Archive takes back out of the
  /// archive when it is [archived].
  (String, IconData) on({required bool archived}) => archived && this == archive
      ? ("Unarchive", Symbols.unarchive_rounded)
      : (label, icon);
}

/// The choice saved as [value] for the [side], left or right. Unassigned, a
/// swipe shows how to set it up; a computer has buttons in place of swipes,
/// which start as Archive and Read.
SwipeChoice swipeChoice(BuildContext c, String side, String value) =>
    SwipeChoice.values.asNameMap()[value] ??
    (!c.canHover
        ? SwipeChoice.setup
        : side == "left"
        ? SwipeChoice.archive
        : SwipeChoice.read);

extension PickSwipe on BuildContext {
  /// Asks what the swipe called [name] does, now [choice].
  Future<SwipeChoice?> pickSwipe(String name, SwipeChoice choice) =>
      showDialog<SwipeChoice>(
        context: this,
        builder: (c) {
          final ColorScheme colors = Theme.of(c).colorScheme;
          return SimpleDialog(
            title: Text(name),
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
                  onTap: () => Navigator.pop(c, action),
                ),
            ],
          );
        },
      );
}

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

Widget _note(BuildContext context, IconData icon, String text) =>
    SettingsNote(icon, text);

/// What [SwipeSettings] is called here.
String swipeTitle(BuildContext c) =>
    c.canHover ? "Quick actions" : "Swipe actions";

class SwipeSettings extends ConsumerWidget {
  const new({super.key});
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final Control prefs = ref.watch(controlProvider(session));
    final ColorScheme colors = Theme.of(c).colorScheme;
    final bool mouse = c.canHover;
    Widget direction(String side, IconData arrow) {
      final key = "swipe.$side";
      final String saved = prefs.value<String>(key, "");
      final SwipeChoice choice = swipeChoice(c, side, saved);
      // The buttons sit in this order on a row.
      final name = !mouse
          ? "Swipe $side"
          : side == "right"
          ? "First button"
          : "Second button";
      return SettingsRow(
        name,
        detail: choice.label,
        leading: CircleAvatar(
          radius: 19,
          backgroundColor: colors.secondaryContainer,
          foregroundColor: colors.onSecondaryContainer,
          child: Icon(arrow, size: 21),
        ),
        trailing: saved.isEmpty
            ? null
            : IconButton.filledTonal(
                tooltip: "Reset ${name.toLowerCase()}",
                icon: const Icon(Symbols.restore_rounded),
                onPressed: () => prefs.set(key, null),
              ),
        onTap: () async {
          final SwipeChoice? result = await c.pickSwipe(name, choice);
          if (result != null && c.mounted) await prefs.set(key, result.name);
        },
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(swipeTitle(c))),
      body: _settingsList([
        SettingsGroup(null, [
          if (mouse) direction("right", Symbols.arrow_forward_rounded),
          direction("left", Symbols.arrow_back_rounded),
          if (!mouse) direction("right", Symbols.arrow_forward_rounded),
        ]),
        _note(
          c,
          Symbols.settings_rounded,
          mouse
              ? "Point at a chat in the list to see its buttons. Choose None to leave one out. On a touchscreen, swiping a chat does the same."
              : "Unassigned swipes show a gear. Choose None to disable a direction.",
        ),
        if ([
          "left",
          "right",
        ].any((side) => prefs.value<String>("swipe.$side", "") == "ghost"))
          _note(
            c,
            Symbols.visibility_off_rounded,
            "Ghost Mode covers a chat on every linked network. Do it again to turn it off.",
          ),
        _note(
          c,
          Symbols.sync_rounded,
          "Read, archive, pin, mute and priority changes can sync across devices.",
        ),
        if (mouse)
          _note(
            c,
            Symbols.keyboard_rounded,
            "With a chat focused, Alt + → is the first button and Alt + ← the second.",
          ),
      ]),
    );
  }
}

const _favorite = "reaction.favorite";
const String _quick = quickKey;

List<String> decodeShortcuts(String value, {Network? service}) =>
    savedShortcuts(value, service: service) ??
    reactionCatalog(service)?.values.toList() ??
    quickReactions;

({String favorite, List<String> quick}) reactionsFor(
  Control prefs,
  String? scope,
) => (
  favorite: prefs.value<String>(_favorite, "❤️", scope: scope),
  quick: decodeShortcuts(
    prefs.value<String>(_quick, "[]", scope: scope),
    service: prefs.scopeNetwork(scope),
  ),
);

class ReactionSettings extends ConsumerWidget {
  const new({this.scope, super.key});
  final String? scope;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final Control prefs = ref.watch(controlProvider(session));
    final Network? service = prefs.scopeNetwork(scope);
    final Map<String, String>? choices = reactionCatalog(service);
    final ({String favorite, List<String> quick}) values = reactionsFor(
      prefs,
      scope,
    );
    final List<String> quick = values.quick;
    final String favorite = values.favorite;
    Future<void> save(List<String> items) async {
      await prefs.set(_quick, jsonEncode(items), scope: scope);
    }

    // The way back from an own value opens under the setting: to Loom's
    // set for the whole app, to what it follows for an account or chat.
    SettingsReveal reset(String key, String label) => SettingsReveal(
      show: prefs.local(key, scope) != null,
      child: SettingsRow(
        switch (scope) {
          null => "Reset $label",
          final String target => inherited(prefs, key, target).reset,
        },
        leading: const Icon(Symbols.restore_rounded),
        onTap: () => prefs.set(key, null, scope: scope),
      ),
    );
    // For an account or chat, where the value comes from; the app's own page
    // only says whether it was changed.
    ({String? detail, String? source, bool own}) told(String key) {
      final String? target = scope;
      if (target == null) {
        return (
          detail: prefs.local(key, null) == null ? "Default" : "App default",
          source: null,
          own: false,
        );
      }
      final Inherited from = inherited(prefs, key, target);
      return (detail: null, source: from.label, own: from.own);
    }

    // A limited set is a short centered list, and so is the full picker on a
    // computer. On a phone that rises from the bottom edge with square
    // corners, like the keyboard it stands in for.
    Future<String?> pick() => choices == null && c.canHover
        ? showLoomDialog<String>(
            context: c,
            backgroundColor: Theme.of(c).colorScheme.surfaceContainerLow,
            constraints: BoxConstraints.tightFor(width: emojiPopoverSize.width),
            builder: (context) => EmojiPanel(
              popover: true,
              onPick: (emoji) => Navigator.pop(context, emoji),
            ),
          )
        : choices != null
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
      final String? emoji = await pick();
      if (emoji == null || !c.mounted) return;
      if (index == null) {
        await prefs.set(_favorite, emoji, scope: scope);
      } else {
        final result = [...quick];
        final int existing = result.indexOf(emoji);
        if (existing >= 0) result[existing] = result[index];
        result[index] = emoji;
        await save(result);
      }
    }

    final ColorScheme colors = Theme.of(c).colorScheme;
    final ({String? detail, bool own, String? source}) favoriteFrom = told(
      _favorite,
    );
    final ({String? detail, bool own, String? source}) quickFrom = told(_quick);
    final bool unsupported =
        choices != null &&
        favorite.isNotEmpty &&
        !choices.containsValue(favorite);
    return Scaffold(
      appBar: AppBar(title: const Text("Reactions")),
      body: _settingsList([
        SettingsGroup(null, [
          SettingsRow(
            "Double-${c.tap.toLowerCase()} to react",
            leading: Icon(Symbols.touch_app_rounded, color: colors.primary),
            value: favorite.isNotEmpty,
            onChanged: (value) =>
                prefs.set(_favorite, value ? "❤️" : "", scope: scope),
          ),
          SettingsRow(
            favorite.isEmpty ? "Disabled" : "Favorite  $favorite",
            leading: Icon(Symbols.favorite_rounded, color: colors.primary),
            detail: unsupported
                ? "Unsupported by ${service!.label}. A double-${c.tap.toLowerCase()} opens the picker."
                : favoriteFrom.detail,
            failed: unsupported,
            source: favoriteFrom.source,
            own: favoriteFrom.own,
            onTap: () => choose(null),
          ),
          reset(_favorite, "favorite"),
        ]),
        SettingsGroup("Quick reactions", [
          SettingsRow(
            "${c.tap} to replace. Use the arrows to reorder.",
            detail: quickFrom.detail,
            source: quickFrom.source,
            own: quickFrom.own,
          ),
          reset(_quick, "quick reactions"),
          for (final (index, emoji) in quick.indexed)
            SettingsRow(
              "${index + 1}",
              leading: Text(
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
        ?switch (scope) {
          null => null,
          final String target => followNote(target),
        },
        _note(
          c,
          Symbols.group_rounded,
          "${c.tap} a reaction to add or remove yours. ${c.hold} it to see who reacted.",
        ),
      ]),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(
      FlagProperty("hasScope", value: scope != null, ifTrue: "scoped"),
    );
  }
}
