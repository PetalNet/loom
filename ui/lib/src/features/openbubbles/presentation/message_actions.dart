import "package:flutter_hooks/flutter_hooks.dart";

import "../../../../style.dart";
import "../application/network.dart";

Future<bool> confirmDeletion(
  BuildContext context, {
  required bool history,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(
          history ? "Clear connection history?" : "Unsend this message?",
        ),
        content: Text(
          history
              ? "Remove live messages and imported iCloud messages for this connection from this phone. File backups, iCloud previews and other devices are unaffected."
              : "The recipient may have already seen it. Older devices may still show the original message.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text("Cancel"),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(c).colorScheme.error,
              foregroundColor: Theme.of(c).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(c, true),
            child: Text(history ? "Clear history" : "Unsend"),
          ),
        ],
      ),
    ) ??
    false;

Future<String?> messageMenu(
  BuildContext context,
  Wire row,
  String sender, {
  List<String>? shortcuts,
}) {
  final ordered = tapbacks.entries.toList();
  if (shortcuts != null) {
    ordered.sort(
      (a, b) =>
          shortcuts.indexOf(a.value).compareTo(shortcuts.indexOf(b.value)),
    );
  }
  final selected = (row["reactions"] as Wire?)?[sender];
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              alignment: WrapAlignment.center,
              children: [
                for (final entry in ordered)
                  IconButton(
                    isSelected: selected == entry.key,
                    tooltip: selected == entry.key
                        ? "Remove ${entry.key}"
                        : "React with ${entry.key}",
                    style: selected == entry.key
                        ? IconButton.styleFrom(
                            backgroundColor: Theme.of(c)
                                .colorScheme
                                .primaryContainer,
                          )
                        : null,
                    icon: Text(
                      entry.value,
                      style: const TextStyle(fontSize: 23),
                    ),
                    onPressed: () => Navigator.pop(c, entry.key),
                  ),
              ],
            ),
            ListTile(
              leading: const Icon(Symbols.reply_rounded),
              title: const Text("Reply"),
              onTap: () => Navigator.pop(c, "reply"),
            ),
            if (canChange(row, unsend: false))
              ListTile(
                leading: const Icon(Symbols.edit_rounded),
                title: const Text("Edit"),
                onTap: () => Navigator.pop(c, "edit"),
              ),
            if (canChange(row, unsend: true))
              ListTile(
                leading: const Icon(Symbols.undo_rounded),
                title: const Text("Undo send"),
                onTap: () => Navigator.pop(c, "unsend"),
              ),
          ],
        ),
      ),
    ),
  );
}

Future<String?> editMessage(BuildContext context, String original) =>
    showDialog<String>(
      context: context,
      builder: (c) => HookBuilder(
        builder: (c) {
          final text = useTextEditingController(text: original);
          final next = useValueListenable(text).text;
          return AlertDialog(
            title: const Text("Edit message"),
            content: TextField(
              controller: text,
              autofocus: true,
              minLines: 1,
              maxLines: 5,
              maxLength: 16384,
              decoration: const InputDecoration(labelText: "Message"),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: const Text("Cancel"),
              ),
              FilledButton(
                onPressed:
                    next.trim().isEmpty ||
                        next == original ||
                        next.length > 16384
                    ? null
                    : () => Navigator.pop(c, next),
                child: const Text("Save edit"),
              ),
            ],
          );
        },
      ),
    );

String quoteText(Wire? row) => switch (row) {
  null => "Original message unavailable",
  {"unsent": true} => "Message unsent",
  {"text": final String text} => text,
  _ => "Original message unavailable",
};
