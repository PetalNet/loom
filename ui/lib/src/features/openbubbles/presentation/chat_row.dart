import "package:flutter_hooks/flutter_hooks.dart";

import "../../../../ago.dart";
import "../../../../body_text.dart";
import "../../../../expandable_body.dart";
import "../../../../message_parts.dart";
import "../../../../style.dart";
import "../../../../tapback.dart";
import "../../conversation/presentation/chat_visuals.dart";

/// Live and imported rows reuse Loom's surfaces without opening a Matrix
/// session or writing a second copy of local history to its timeline cache.
Widget localMessage(
  BuildContext c, {
  required String id,
  required bool mine,
  required DateTime time,
  required DateTime? previous,
  required bool joinsPrevious,
  required bool joinsNext,
  required String body,
  required String status,
  String? author,
  String? quote,
  String? notice,
  bool attachment = false,
  bool edited = false,
  bool highlighted = false,
  bool selectable = false,
  VoidCallback? onReply,
  VoidCallback? onDoubleTap,
  VoidCallback? onMenu,
  List<TapbackEntry> reactions = const [],
  ValueChanged<String>? onInspect,
  ValueChanged<String>? onToggle,
}) => HookBuilder(
  key: ValueKey(id),
  builder: (c) {
    final expanded = useState(false);
    final colors = Theme.of(c).colorScheme;
    final ink = mine ? colors.onPrimaryContainer : colors.onSurface;
    final link = mine ? ink : colors.primary;
    final text = bubbleText(ink);
    final corners = bubbleCorners(
      own: mine,
      first: !joinsPrevious || reactions.isNotEmpty || quote != null,
      last: !joinsNext || expanded.value || notice != null || edited,
    );
    Widget content = GestureDetector(
      onTap: () => expanded.value = !expanded.value,
      onDoubleTap: onDoubleTap,
      onLongPress: onMenu,
      onSecondaryTap: onMenu,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Padding(
            padding: reactions.isEmpty
                ? EdgeInsets.zero
                : EdgeInsets.only(
                    top: 29,
                    left: mine ? 10 : 0,
                    right: mine ? 0 : 10,
                  ),
            child: messageBubble(
              c,
              own: mine,
              corners: corners,
              maxWidth: bubbleMax(c, 0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (body.isNotEmpty)
                    if (selectable)
                      SelectableText(
                        body,
                        style: text,
                        onTap: () => expanded.value = !expanded.value,
                      )
                    else
                      HookBuilder(
                        builder: (_) => ExpandableBody(
                          useLinkedBodySpan(body, text, link: link),
                          actionColor: link,
                        ),
                      ),
                  if (attachment)
                    Text(
                      "Attachment unavailable",
                      style: type(13, FontWeight.w500, ink),
                    ),
                ],
              ),
            ),
          ),
          if (reactions.isNotEmpty)
            Positioned(
              top: 0,
              left: mine ? 0 : null,
              right: mine ? null : 0,
              child: Tapbacks(
                entries: reactions,
                own: mine,
                label: (key) => key,
                onInspect: onInspect!,
                onToggle: onToggle!,
              ),
            ),
        ],
      ),
    );
    if (onReply != null) {
      content = SwipeToReply(own: mine, onReply: onReply, child: content);
    }
    return Container(
      decoration: BoxDecoration(
        color: highlighted ? colors.primary.withValues(alpha: .16) : null,
        borderRadius: BorderRadius.circular(12),
      ),
      padding: EdgeInsets.only(
        top: previous == null
            ? 0
            : joinsPrevious
            ? 2
            : 8,
      ),
      child: Column(
        crossAxisAlignment: mine
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          if (!DateUtils.isSameDay(previous, time))
            DayDivider(dayLabel(time, DateTime.now())),
          if (author != null && !joinsPrevious)
            Padding(
              padding: const EdgeInsets.only(left: 14, bottom: 4),
              child: Text(
                author,
                style: type(13, FontWeight.w600, nameHue(author)),
              ),
            ),
          if (quote != null)
            Container(
              constraints: BoxConstraints(maxWidth: bubbleMax(c, 0)),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              margin: const EdgeInsets.only(bottom: 2),
              decoration: BoxDecoration(
                color: colors.surfaceContainer,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                "↪ $quote",
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: type(13, FontWeight.w500, c.muted),
              ),
            ),
          content,
          if (edited || notice != null || expanded.value)
            Padding(
              padding: const EdgeInsets.fromLTRB(15, 3, 15, 0),
              child: Column(
                crossAxisAlignment: mine
                    ? CrossAxisAlignment.end
                    : CrossAxisAlignment.start,
                children: [
                  if (edited)
                    Text("Edited", style: type(12, FontWeight.w500, c.muted)),
                  if (notice != null)
                    Text(notice, style: type(12, FontWeight.w500, c.muted)),
                  if (expanded.value)
                    messageStamp(c, status, clock(time), "iMessage"),
                ],
              ),
            ),
        ],
      ),
    );
  },
);
