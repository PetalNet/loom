import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty, ObjectFlagProperty;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/unfold.dart";
import "../../session/domain/session.dart";
import "typing.dart";

/// "1 reply", "12 replies".
String repliesLabel(int count) => count == 1 ? "1 reply" : "$count replies";

/// What stands under a message with a thread (#236): who replied, how many
/// replies and the latest of them, on one line. It opens the thread.
///
/// It opens under the message with the first reply and closes when the last
/// one is deleted.
class ThreadSummaryPill extends HookWidget {
  const new(
    this.thread, {
    required this.onTap,
    this.alignment = Alignment.center,
    super.key,
  });

  /// Null for a message with no thread.
  final ThreadSummary? thread;
  final VoidCallback onTap;

  /// Which side its message is on.
  final AlignmentGeometry alignment;

  /// Wide enough for a line of the latest reply, however wide the chat is.
  static const _width = 360.0;

  @override
  Widget build(BuildContext c) {
    // The last one drawn, while it closes.
    final ObjectRef<ThreadSummary?> last = useRef(null);
    if (thread != null) last.value = thread;
    final ThreadSummary? shown = last.value;
    return Unfold(
      open: thread != null,
      child: shown == null
          ? const SizedBox.shrink()
          : IgnorePointer(
              ignoring: thread == null,
              child: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Align(
                  alignment: alignment,
                  heightFactor: 1,
                  child: _Pill(shown, onTap: onTap),
                ),
              ),
            ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<ThreadSummary?>("thread", thread))
      ..add(DiagnosticsProperty<AlignmentGeometry>("alignment", alignment))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap));
  }
}

class _Pill extends StatelessWidget {
  const new(this.thread, {required this.onTap});
  final ThreadSummary thread;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext c) {
    final ColorScheme cs = Theme.of(c).colorScheme;
    final String count = repliesLabel(thread.count);
    final ThreadReply? latest = thread.latest;
    // One line, whatever the reply's own are.
    final String? said = latest?.body.trim().replaceAll(RegExp(r"\s+"), " ");
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: ThreadSummaryPill._width),
      child: Semantics(
        button: true,
        label: [
          "Thread, $count",
          if (said != null && said.isNotEmpty)
            "Latest${switch (latest?.senderName) {
              final String name => " from $name",
              null => "",
            }}: $said",
        ].join(". "),
        onTap: onTap,
        excludeSemantics: true,
        child: Material(
          color: cs.surfaceContainerHigh,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 40),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(10, 6, 8, 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (thread.people.isNotEmpty) ...[
                      TypingFaces(
                        typers: thread.people,
                        size: 22,
                        ring: cs.surfaceContainerHigh,
                      ),
                      const SizedBox(width: 8),
                    ],
                    Text(
                      count,
                      maxLines: 1,
                      style: type(13, FontWeight.w600, cs.primary),
                    ),
                    if (said != null && said.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          said,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: type(13, FontWeight.w400, c.muted),
                        ),
                      ),
                    ],
                    const SizedBox(width: 2),
                    Icon(
                      Symbols.chevron_right_rounded,
                      size: 18,
                      color: c.muted,
                    ),
                  ],
                ),
              ),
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
      ..add(DiagnosticsProperty<ThreadSummary>("thread", thread))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap));
  }
}
