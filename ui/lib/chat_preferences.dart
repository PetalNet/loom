import "dart:convert";

import "package:hooks_riverpod/hooks_riverpod.dart";

import "control.dart";
import "emoji_panel.dart";
import "message_menu.dart";
import "src/features/openbubbles/application/network.dart" show tapbacks;
import "style.dart";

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

class SwipeSettings extends ConsumerWidget {
  const new({required this.session, super.key});
  final LoomSession session;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final prefs = ref.watch(controlProvider(session));
    Widget direction(String side, IconData arrow) {
      final key = "swipe.$side";
      final choice = swipeChoice(prefs.value<String>(key, ""));
      return ListTile(
        leading: Icon(arrow),
        title: Text("Swipe $side"),
        subtitle: Text(choice.label),
        trailing: choice == SwipeChoice.setup
            ? const Icon(Symbols.chevron_right)
            : IconButton(
                tooltip: "Reset swipe $side",
                icon: const Icon(Symbols.restore),
                onPressed: () => prefs.set(key, null),
              ),
        onTap: () async {
          final result = await showDialog<SwipeChoice>(
            context: c,
            builder: (context) => SimpleDialog(
              title: Text("Swipe $side"),
              children: [
                for (final action in SwipeChoice.values.skip(1))
                  ListTile(
                    selected: choice == action,
                    leading: Icon(action.icon),
                    title: Text(action.label),
                    trailing: choice == action
                        ? const Icon(Symbols.check)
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
      body: ListView(
        children: [
          const ListTile(
            title: Text("On this device"),
            subtitle: Text(
              "Unassigned swipes reveal a settings gear. Choose None to disable a direction. With a row focused, use Alt and the left or right arrow.",
            ),
          ),
          direction("left", Symbols.arrow_back_rounded),
          direction("right", Symbols.arrow_forward_rounded),
          const ListTile(
            subtitle: Text(
              "Ghost Mode protects the current routes until you turn it off. Swipe again to remove this row’s rule. Other actions can change chats on your other devices.",
            ),
          ),
        ],
      ),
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

List<String> decodeShortcuts(String value, {required bool local}) {
  final defaults = local ? tapbacks.values.toList() : quickReactions;
  try {
    final result = (jsonDecode(value) as List<Object?>)
        .whereType<String>()
        .toSet();
    if (result.length == 6 &&
        result.every((s) => s.isNotEmpty && (!local || defaults.contains(s)))) {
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
      local: scope == localApple,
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
    final local = scope == localApple;
    final values = reactionsFor(ref, session, scope);
    final quick = values.quick;
    final favorite = values.favorite;
    Future<void> save(List<String> items) async {
      await prefs.set(_quick, jsonEncode(items), scope: scope);
    }

    Widget? reset(String key, String label) => prefs.local(key, scope) == null
        ? null
        : IconButton(
            tooltip: "Reset $label",
            icon: const Icon(Symbols.restore),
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
      if (local && key == _quick) {
        final inherited = prefs.local(key, null);
        if (inherited is! String ||
            !tapbacks.values.every(inherited.contains)) {
          return "iMessage defaults";
        }
      }
      return "Inherited from app default";
    }

    Future<String?> pick() => showModalBottomSheet<String>(
      context: c,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: local
              ? Wrap(
                  children: [
                    for (final emoji in tapbacks.values)
                      IconButton(
                        icon: Text(emoji),
                        onPressed: () => Navigator.pop(context, emoji),
                      ),
                  ],
                )
              : SizedBox(
                  height: panelHeight,
                  child: EmojiPanel(
                    onPick: (emoji) => Navigator.pop(context, emoji),
                  ),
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

    return Scaffold(
      appBar: AppBar(title: const Text("Reactions")),
      body: ListView(
        children: [
          const ListTile(
            title: Text("On this device"),
            subtitle: Text(
              "Double-tap a message to add your favorite. Tap an existing reaction to toggle it or hold it to see who reacted.",
            ),
          ),
          SwitchListTile(
            title: const Text("Double-tap to react"),
            value: favorite.isNotEmpty,
            onChanged: (value) =>
                prefs.set(_favorite, value ? "❤️" : "", scope: scope),
          ),
          ListTile(
            title: Text(favorite.isEmpty ? "Disabled" : "Favorite  $favorite"),
            subtitle: Text(
              local && favorite.isNotEmpty && !tapbacks.containsValue(favorite)
                  ? "Unsupported by iMessage. Double-tap opens the picker."
                  : source(_favorite),
            ),
            trailing: reset(_favorite, "favorite"),
            onTap: () => choose(null),
          ),
          const Divider(),
          ListTile(
            title: const Text("Quick reactions"),
            subtitle: Text(
              "${source(_quick)} · Tap to replace or use the arrows to reorder.",
            ),
            trailing: reset(_quick, "quick reactions"),
          ),
          for (final (index, emoji) in quick.indexed)
            ListTile(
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
                      icon: Icon(
                        delta < 0
                            ? Symbols.arrow_upward
                            : Symbols.arrow_downward,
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
        ],
      ),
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
