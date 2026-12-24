import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";
import "../features/session/application/sync.dart";
import "../features/session/domain/session.dart";

/// Reports explicit history recovery; opening the inbox never paginates rooms.
class HistoryProgress extends ConsumerWidget {
  const new(this.session, {super.key});
  final LoomSession session;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final List<int>? history = ref
        .watch(historyProgressProvider(session))
        .value;
    if (history == null || history.length != 2) return const SizedBox.shrink();
    final int done = history[0];
    final int total = history[1];
    final label = "Decrypting history… $done of $total chats";
    if (total == 0 || done >= total) return const SizedBox.shrink();
    final ColorScheme cs = Theme.of(c).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Text(label, style: type(12, FontWeight.w500, cs.onSurfaceVariant)),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: done / total,
              minHeight: 3,
              backgroundColor: cs.surfaceContainerHigh,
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
