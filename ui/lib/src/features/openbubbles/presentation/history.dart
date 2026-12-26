import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, IntProperty;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/empty_state.dart";
import "../../../components/network_mark.dart";
import "../../conversation/presentation/conversation_page.dart";
import "../../people/application/people.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/contacts.dart";
import "../data/backup.dart";

/// Search only the local backup. Results open in the same timeline as live rooms.
class BackupHistory extends HookConsumerWidget {
  const new({required this.backup, super.key});
  final Backup backup;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession? session = ref.watch(accountProvider).value;
    if (session == null) return const SizedBox.shrink();
    final IList<Contact> people =
        ref.watch(contactsProvider(session)).value ??
        const IListConst<Contact>([]);
    final TextEditingController field = useTextEditingController();
    final ValueNotifier<String> query = useState("");
    final String? delayed = useDebounced(
      query.value,
      const Duration(milliseconds: 180),
    );
    final String term = query.value.isEmpty ? "" : delayed ?? "";
    final List<(BackupChat, List<int>)> results = useMemoized(
      () => _search(backup, term).toList(),
      [backup, term],
    );
    final MaterialLocalizations dates = MaterialLocalizations.of(c);
    final int skipped = backup.skipped;
    return Scaffold(
      appBar: AppBar(title: const Text("iMessage history"), centerTitle: true),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              children: [
                if (backup.chats.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: TextField(
                      controller: field,
                      enableSuggestions: false,
                      autocorrect: false,
                      textInputAction: TextInputAction.search,
                      onChanged: (v) => query.value = v.trim().toLowerCase(),
                      decoration: InputDecoration(
                        hintText: "Search chats and messages",
                        prefixIcon: const Icon(Symbols.search_rounded),
                        suffixIcon: query.value.isEmpty
                            ? null
                            : IconButton(
                                tooltip: "Clear search",
                                onPressed: () {
                                  field.clear();
                                  query.value = "";
                                },
                                icon: const Icon(Symbols.close_rounded),
                              ),
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                  child: Row(
                    children: [
                      const Mark(Network.imessage, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          [
                            "Read-only",
                            "${results.length} ${results.length == 1 ? 'chat' : 'chats'}",
                            if (skipped > 0)
                              "$skipped ${skipped == 1 ? 'message' : 'messages'} skipped",
                          ].join("  ·  "),
                          style: type(13, FontWeight.w500, c.muted),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: results.isEmpty
                      ? SingleChildScrollView(
                          child: term.isEmpty
                              ? const EmptyState(
                                  Symbols.chat_bubble_outline_rounded,
                                  "No iMessage chats",
                                  "Try another OpenBubbles chat backup.",
                                )
                              : const EmptyState(
                                  Symbols.search_off_rounded,
                                  "No matches",
                                  "Try another name or phrase.",
                                ),
                        )
                      : ListView.builder(
                          key: ValueKey(term),
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          itemCount: results.length,
                          itemBuilder: (context, index) {
                            final (BackupChat chat, List<int> hits) =
                                results[index];
                            final BackupMessage? preview = hits.isEmpty
                                ? chat.messages.lastOrNull
                                : chat.messages[hits.first];
                            final String title = chat.title;
                            final String room = archiveRoomId(chat);
                            final Contact? person = people
                                .where(
                                  (p) => p.routes.any((r) => r.roomId == room),
                                )
                                .firstOrNull;
                            return ListTile(
                              leading: CircleAvatar(
                                backgroundColor: nameHue(chat.id),
                                foregroundColor: chipInk,
                                child: Text(
                                  title.characters
                                      .take(1)
                                      .toString()
                                      .toUpperCase(),
                                ),
                              ),
                              title: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: preview == null
                                  ? const Text(
                                      "No messages",
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    )
                                  : Row(
                                      spacing: 4,
                                      children: [
                                        if (preview.hasAttachments)
                                          Icon(
                                            Symbols.attach_file_rounded,
                                            size: 15,
                                            color: c.muted,
                                          ),
                                        Expanded(
                                          child: Text(
                                            [
                                              if (preview.mine) "You:",
                                              if (preview.hasAttachments &&
                                                  preview.text.isEmpty)
                                                "Attachment",
                                              if (preview.text.isNotEmpty)
                                                preview.text,
                                            ].join(" "),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ],
                                    ),
                              trailing: preview == null
                                  ? null
                                  : Text(
                                      hits.isEmpty
                                          ? dates.formatShortDate(
                                              preview.time.toLocal(),
                                            )
                                          : "${hits.length} ${hits.length == 1 ? 'match' : 'matches'}",
                                      style: type(
                                        12,
                                        FontWeight.w500,
                                        hits.isEmpty
                                            ? c.muted
                                            : Theme.of(c).colorScheme.primary,
                                      ),
                                    ),
                              onTap: person == null
                                  ? null
                                  : () {
                                      FocusScope.of(c).unfocus();
                                      unawaited(
                                        c.openPage<void>(
                                          Conversation(
                                            person: person,
                                            initialRoom: room,
                                            matches: [
                                              for (final hit in hits)
                                                (
                                                  room,
                                                  archiveEventId(
                                                    room,
                                                    chat.messages[hit].id,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(IntProperty("chatCount", backup.chats.length));
  }
}

// Newest hit first. Store only positions, keeping message text in one place.
Iterable<(BackupChat, List<int>)> _search(Backup backup, String term) sync* {
  for (final BackupChat chat in backup.chats) {
    if (term.isEmpty) {
      yield (chat, const <int>[]);
      continue;
    }
    final hits = <int>[];
    for (int i = chat.messages.length - 1; i >= 0; i--) {
      final BackupMessage m = chat.messages[i];
      if (m.sender.toLowerCase().contains(term) ||
          m.text.toLowerCase().contains(term)) {
        hits.add(i);
      }
    }
    if (hits.isNotEmpty || chat.title.toLowerCase().contains(term)) {
      yield (chat, hits);
    }
  }
}
