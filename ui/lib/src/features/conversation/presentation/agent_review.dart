import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty;
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "package:riverpod_annotation/experimental/scope.dart";

import "../../people/application/address_book.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/chat.dart";
import "../application/derived.dart";
import "../domain/agent_diff.dart";

typedef _Target = ({String room, String event, String file});
final _active = Expando<_Target>();

/// Keep one live conversation subtree as the review pane opens and closes.
@Dependencies([currentChat])
class ReviewHost extends HookConsumerWidget {
  const new({required this.child, super.key});
  final Widget child;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final ChatEntry chat = ref.watch(currentChatProvider);
    final ValueNotifier<_Target?> selected = useState<_Target?>(
      _active[session],
    );
    useEffect(() {
      void remember() => _active[session] = selected.value;
      selected.addListener(remember);
      return () => selected.removeListener(remember);
    }, [session, selected]);
    final _Target? target = selected.value;
    AgentDiff? showing;
    if (target != null &&
        chat.person.routes.any((r) => r.roomId == target.room)) {
      final AddressBook book = ref.watch(addressBookProvider(session));
      final Event? event = ref
          .watch(
            timelineListProvider(session, chat.person.id, thread: chat.thread),
          )
          .where((e) => e.roomId == target.room && e.eventId == target.event)
          .firstOrNull;
      if (event != null &&
          event.sender != null &&
          book.isAgentUser(event.sender!)) {
        showing = diffFiles(event)
            .where((f) => f.file == target.file)
            .firstOrNull;
      }
    }
    return _Selection(
      selection: selected,
      child: LayoutBuilder(
        builder: (context, size) {
          final diff = showing;
          final bool split =
              MediaQuery.sizeOf(context).width >= 840 && size.maxWidth >= 680;
          return PopScope(
            canPop: diff == null,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) selected.value = null;
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                Positioned.fill(
                  right: diff != null && split ? size.maxWidth / 2 : 0,
                  child: Offstage(
                    offstage: diff != null && !split,
                    child: child,
                  ),
                ),
                if (diff != null)
                  Positioned.fill(
                    left: split ? size.maxWidth / 2 : 0,
                    child: _Review(
                      diff,
                      () => selected.value = null,
                      key: ValueKey(diff),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Selection extends InheritedWidget {
  const new({required this.selection, required super.child});
  final ValueNotifier<_Target?> selection;
  @override
  bool updateShouldNotify(_Selection old) => old.selection != selection;
  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(
      DiagnosticsProperty<ValueNotifier<_Target?>>("selection", selection),
    );
  }
}

Widget diffCard(BuildContext context, Event event, AgentDiff diff) {
  final ColorScheme cs = Theme.of(context).colorScheme;
  final List<String> lines = diff.patch.split("\n");
  final int added = lines
      .where((line) => line.startsWith("+") && !line.startsWith("+++ "))
      .length;
  final int removed = lines
      .where((line) => line.startsWith("-") && !line.startsWith("--- "))
      .length;
  return Card.outlined(
    color: cs.surfaceContainerLow,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(color: cs.outlineVariant),
    ),
    child: ListTile(
      leading: CircleAvatar(
        radius: 18,
        child: Icon(
          Symbols.difference_rounded,
          size: 20,
          color: cs.onPrimaryContainer,
        ),
      ),
      title: Text(diff.file, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text("Review changes · +$added / −$removed"),
      trailing: const Icon(Symbols.chevron_right_rounded),
      onTap: () {
        FocusScope.of(context).unfocus();
        context.getInheritedWidgetOfExactType<_Selection>()?.selection.value = (
          room: event.roomId,
          event: event.eventId!,
          file: diff.file,
        );
      },
    ),
  );
}

class _Review extends HookWidget {
  const new(this.diff, this.close, {super.key});
  final AgentDiff diff;
  final VoidCallback close;
  @override
  Widget build(BuildContext c) {
    final ValueNotifier<bool> copied = useState(false);
    final ColorScheme cs = Theme.of(c).colorScheme;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text("Review changes"),
        actions: [
          IconButton(
            tooltip: "Copy patch",
            icon: Icon(
              copied.value
                  ? Symbols.check_rounded
                  : Symbols.content_copy_rounded,
            ),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: diff.patch));
              if (c.mounted) copied.value = true;
            },
          ),
          IconButton(
            tooltip: "Close review",
            icon: const Icon(Symbols.close_rounded),
            onPressed: close,
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, bounds) {
            final List<String> lines = diffLines(
              diff.patch,
              compact: bounds.maxWidth < 600,
            );
            return Column(
              children: [
                ListTile(
                  title: Text(
                    diff.file,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(diff.status.toUpperCase()),
                ),
                const Divider(height: 1),
                Expanded(
                  child: SelectionArea(
                    child: ListView.builder(
                      itemCount: lines.length,
                      itemBuilder: (c, i) {
                        final String text = lines[i];
                        final Color color = text.startsWith("+")
                            ? cs.primaryContainer
                            : text.startsWith("-")
                            ? cs.errorContainer
                            : text.startsWith("@@")
                            ? cs.surfaceContainerHigh
                            : cs.surface;
                        final Color ink = text.startsWith("+")
                            ? cs.onPrimaryContainer
                            : text.startsWith("-")
                            ? cs.onErrorContainer
                            : cs.onSurface;
                        return Container(
                          color: color,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 3,
                          ),
                          child: Text(
                            text,
                            textDirection: TextDirection.ltr,
                            style: TextStyle(
                              fontFamily: "IBM Plex Mono",
                              fontSize: 13,
                              color: ink,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<AgentDiff>("diff", diff))
      ..add(DiagnosticsProperty<VoidCallback>("close", close));
  }
}
