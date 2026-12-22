import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/loom_dialog.dart";
import "../../session/domain/session.dart";
import "../application/members.dart";

/// Show only the identities reported for this emoji in this room.
Future<void> showReactionPeople(
  BuildContext context, {
  required String emoji,
  required List<String> senders,
  required String self,
  Map<String, String> names = const {},
  ({LoomSession session, String room})? source,
}) async {
  final ids = senders.where((s) => s.trim().isNotEmpty).toSet().toList();
  await showLoomDialog<void>(
    context: context,
    builder: (c) => Consumer(
      builder: (c, ref, _) {
        final members = source == null
            ? null
            : ref.watch(roomMembersProvider(source.session, source.room)).value;
        final labels = {
          ...names,
          if (members != null)
            for (final m in members)
              if (m.name.trim().isNotEmpty) m.userId: m.name,
        };
        return SafeArea(
          top: false,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: ids.length + 1,
            itemBuilder: (c, i) {
              if (i == 0) {
                return ListTile(
                  leading: Text(
                    emoji,
                    style: const TextStyle(
                      fontFamily: emojiFamily,
                      fontSize: 26,
                    ),
                  ),
                  title: Text(switch (ids.length) {
                    0 => "No names available",
                    1 => "1 reaction",
                    final n => "$n reactions",
                  }, style: Theme.of(c).textTheme.titleMedium),
                  trailing: IconButton(
                    onPressed: () => Navigator.pop(c),
                    tooltip: "Close",
                    icon: const Icon(Symbols.close_rounded),
                  ),
                );
              }
              final id = ids[i - 1];
              final name = id == self ? "You" : labels[id];
              return ListTile(
                leading: CircleAvatar(
                  backgroundColor: nameHue(id),
                  child: const Icon(
                    Symbols.person_rounded,
                    color: Colors.white,
                  ),
                ),
                title: Text(name == null || name.trim().isEmpty ? id : name),
                subtitle:
                    id != self && name != null && name.isNotEmpty && name != id
                    ? Text(id)
                    : null,
              );
            },
          ),
        );
      },
    ),
  );
}
