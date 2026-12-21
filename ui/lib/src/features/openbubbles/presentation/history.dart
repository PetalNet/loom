import "dart:async";

import "package:flutter_hooks/flutter_hooks.dart";

import "../../../../style.dart";
import "../data/backup.dart";

/// Only the decoded archive is in scope. Nothing here opens a session, fetches
/// links or avatars, tracks read state, or writes messages into the live cache.
class BackupHistory extends HookWidget {
  const new({required this.backup, super.key});
  final Backup backup;

  @override
  Widget build(BuildContext c) {
    final field = useTextEditingController();
    final query = useState("");
    final delayed = useDebounced(
      query.value,
      const Duration(milliseconds: 180),
    );
    final term = query.value.isEmpty ? "" : delayed ?? "";
    final results = useMemoized(
      () => _search(backup, term).toList(),
      [backup, term],
    );
    final dates = MaterialLocalizations.of(c);
    final skipped = backup.skipped;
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
                            final (chat, hits) = results[index];
                            final preview = hits.isEmpty
                                ? chat.messages.lastOrNull
                                : chat.messages[hits.first];
                            final title = chat.title;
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
                              subtitle: Text(
                                preview == null
                                    ? "No messages"
                                    : [
                                        if (preview.mine) "You:",
                                        if (preview.hasAttachments)
                                          "Attachment",
                                        if (preview.text.isNotEmpty)
                                          preview.text,
                                      ].join(" "),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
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
                              onTap: () {
                                FocusScope.of(c).unfocus();
                                unawaited(
                                  c.openPage<void>(
                                    BackupConversation._matches(chat, hits),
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
  for (final chat in backup.chats) {
    if (term.isEmpty) {
      yield (chat, const <int>[]);
      continue;
    }
    final hits = <int>[];
    for (var i = chat.messages.length - 1; i >= 0; i--) {
      final m = chat.messages[i];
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

class BackupConversation extends HookWidget {
  const new({required this.chat, super.key}) : hits = const [];
  const new _matches(this.chat, this.hits);
  final BackupChat chat;
  final List<int> hits;

  @override
  Widget build(BuildContext c) {
    final cursor = useState(0);
    final anchor = hits.isEmpty ? null : hits[cursor.value];
    final messages = chat.messages;
    final dates = MaterialLocalizations.of(c);
    final colors = Theme.of(c).colorScheme;
    Widget row(int index) {
      final m = messages[index];
      final time = m.time.toLocal();
      final fg = m.mine ? colors.onPrimary : colors.onSurface;
      final bg = m.mine ? colors.primary : colors.surfaceContainerHigh;
      final side = m.mine ? CrossAxisAlignment.end : CrossAxisAlignment.start;
      return Column(
        crossAxisAlignment: side,
        children: [
          if (index == 0 ||
              !DateUtils.isSameDay(time, messages[index - 1].time.toLocal()))
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Text(
                  dates.formatMediumDate(time),
                  style: type(13, FontWeight.w500, c.muted),
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.only(
              left: m.mine ? 48 : 12,
              right: m.mine ? 12 : 48,
              bottom: 10,
            ),
            child: Column(
              crossAxisAlignment: side,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
                  child: Text(
                    "${m.sender}  ·  ${TimeOfDay.fromDateTime(time).format(c)}",
                    style: type(12, FontWeight.w500, c.muted),
                  ),
                ),
                Container(
                  constraints: const BoxConstraints(maxWidth: 480),
                  padding: bubblePadding,
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(20),
                    border: anchor == index
                        ? Border.all(color: colors.tertiary, width: 3)
                        : null,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (m.text.isNotEmpty)
                        SelectableText(m.text, style: bubbleText(fg)),
                      if (m.hasAttachments)
                        Text(
                          "Attachment unavailable",
                          style: type(13, FontWeight.w500, fg),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    const center = ValueKey("hit");
    return Scaffold(
      appBar: AppBar(
        title: Text(chat.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        centerTitle: true,
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              children: [
                Expanded(
                  child: messages.isEmpty
                      ? const SingleChildScrollView(
                          child: EmptyState(
                            Symbols.chat_bubble_outline_rounded,
                            "No messages",
                            "This chat is empty in the backup.",
                          ),
                        )
                      : anchor == null
                      ? ListView.builder(
                          reverse: true,
                          itemCount: messages.length,
                          itemBuilder: (_, i) => row(messages.length - i - 1),
                        )
                      // A center sliver starts directly at a hit without measuring
                      // every earlier bubble or dropping the surrounding context.
                      : CustomScrollView(
                          key: ValueKey(anchor),
                          center: center,
                          anchor: .25,
                          slivers: [
                            SliverList.builder(
                              itemCount: anchor,
                              itemBuilder: (_, i) => row(anchor - i - 1),
                            ),
                            SliverList.builder(
                              key: center,
                              itemCount: messages.length - anchor,
                              itemBuilder: (_, i) => row(anchor + i),
                            ),
                          ],
                        ),
                ),
                ColoredBox(
                  color: c.plate,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (anchor != null)
                        IconButton(
                          tooltip: "Older match",
                          onPressed: cursor.value + 1 < hits.length
                              ? () => cursor.value++
                              : null,
                          icon: const Icon(Symbols.keyboard_arrow_up_rounded),
                        ),
                      Flexible(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                            anchor == null
                                ? "Read-only iMessage history"
                                : "Read-only  ·  ${cursor.value + 1} of ${hits.length}",
                            style: type(13, FontWeight.w500, c.muted),
                          ),
                        ),
                      ),
                      if (anchor != null)
                        IconButton(
                          tooltip: "Newer match",
                          onPressed: cursor.value > 0
                              ? () => cursor.value--
                              : null,
                          icon: const Icon(Symbols.keyboard_arrow_down_rounded),
                        ),
                    ],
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
    properties
      ..add(
        DiagnosticsProperty<BackupChat>(
          "chat",
          chat,
          description: "Local chat",
        ),
      )
      ..add(IntProperty("matchCount", hits.length));
  }
}
