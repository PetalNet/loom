import "dart:math" as math;

import "package:flutter/foundation.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../conversation/application/derived.dart";
import "../../conversation/presentation/conversation_page.dart";
import "../../people/application/people.dart";
import "../../session/domain/session.dart";
import "../../settings/application/preferences.dart";
import "../data/mock_session.dart";
import "openbubbles_reply_line.dart";

/// The reply-line comparison (#350): one fixture group chat drawn twice at
/// phone width, by Loom's own chat window and by the direct OpenBubbles port.
/// Debug builds only, opened from sign-in beside the offline preview.
class ReplyLineLab extends ConsumerWidget {
  const new({required this.session, required this.onClose, super.key});
  final LoomSession session;
  final VoidCallback onClose;

  /// A phone's width, which each drawing gets.
  static const phone = 390.0;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final person = ref
        .watch(contactsProvider(session))
        .where((p) => p.id == MockLoom.replyLinesChat)
        .firstOrNull;
    final events = person == null
        ? const <Event>[]
        : ref
              .watch(timelineListProvider(session, person.id))
              .where((e) => e.delivery != Delivery.system)
              .toList();
    final scheme = Theme.of(c).colorScheme;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: "Close",
          icon: const Icon(Symbols.close_rounded),
          onPressed: onClose,
        ),
        title: const Text("Reply lines"),
      ),
      body: LayoutBuilder(
        builder: (c, box) {
          final height = math.min<double>(box.maxHeight - 56, 844);
          Widget panel(String label, Widget child) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 32,
                  child: Text(
                    label,
                    style: type(14, FontWeight.w600, scheme.onSurfaceVariant),
                  ),
                ),
                Container(
                  width: phone,
                  height: height,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  // Drawn over the edge, so the drawing keeps its full width.
                  foregroundDecoration: BoxDecoration(
                    border: Border.all(color: scheme.outlineVariant),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  // Each drawing lays itself out as on a phone this wide.
                  child: MediaQuery(
                    data: MediaQuery.of(
                      c,
                    ).copyWith(size: Size(phone, height)),
                    child: child,
                  ),
                ),
              ],
            ),
          );
          return Center(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.all(12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  panel(
                    "Loom now",
                    person == null
                        ? const SizedBox.expand()
                        : Conversation(
                            session: session,
                            person: person,
                            tick: ref.read(preferencesProvider.notifier).tick,
                          ),
                  ),
                  panel(
                    "OpenBubbles, ported",
                    OpenBubblesReplies(events: events, group: true),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(ObjectFlagProperty<VoidCallback>.has("onClose", onClose));
  }
}
