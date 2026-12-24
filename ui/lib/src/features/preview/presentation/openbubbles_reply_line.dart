// A direct port of how OpenBubbles draws reply lines and places the small
// copy of the message being answered (#350). It is here to be compared with
// Loom's own thread line, not to replace it: only the reply-line comparison
// in the offline preview shows it.
//
// Ported from OpenBubbles (github.com/OpenBubbles/openbubbles-app, eed1b63),
// iOS skin, default settings ("replies to previous" off):
//   lib/app/layouts/conversation_view/widgets/message/reply/
//     reply_line_painter.dart 48-91      the line's geometry
//     reply_bubble.dart 95-113, 166-177  the small copy's size
//   lib/app/layouts/conversation_view/widgets/message/message_holder.dart
//     64-79                              what a reply answers, sender, avatar
//     208-213                            the gap where the sender changes
//     272-297                            the small copy above a reply
//     299-309                            the sender's name
//     333-362                            the avatar, the bubble and its line
//   lib/app/layouts/conversation_view/widgets/message/text/text_bubble.dart
//     114-122                            the bubble's size
//   lib/database/io/message.dart 1397-1406, 1458-1483
//                                        tails and which rows a line joins
//   lib/services/ui/message/message_widget_controller.dart 37
//                                        maxBubbleSizeFactor
// Loom's messages have one part each, so the part checks there fall away.
import "dart:math";

import "package:flutter/foundation.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../conversation/presentation/message_parts.dart" show Face;
import "../../session/domain/session.dart";

/// MessageWidgetController.maxBubbleSizeFactor.
const openBubblesBubbleFactor = 0.75;

/// One message as OpenBubbles lays it out.
typedef OpenBubblesRow = ({
  Event event,
  bool fromMe,

  /// The message being answered, when it is loaded and the row above is not
  /// already it or another reply in the same thread: drawn small above.
  Event? quote,

  /// Whether the small copy carries a line down to this reply: only when
  /// both are on the same side.
  bool quoteLine,

  /// Whether the bubble's own row draws a line at all.
  bool line,
  bool connectUpper,
  bool connectLower,
  bool showSender,
  bool showTail,

  /// Whether the row above, and the row below, is from someone else: each
  /// such side gets 5 more of space, outside the box the line is drawn in.
  bool gapAbove,
  bool gapBelow,
});

String _guid(Event e) => e.eventId ?? e.id;

bool _fromMe(Event e) => e.delivery != Delivery.received;

// Message.sameSender.
bool _sameSender(Event a, Event? b) =>
    b != null &&
    (_fromMe(a) ? _fromMe(b) : !_fromMe(b) && a.sender == b.sender);

/// OpenBubbles' reply rules over [events], oldest first. A thread is every
/// reply that leads back to one first message, as iMessage threads are; a
/// reply whose target is not among [events] starts at that target.
List<OpenBubblesRow> openBubblesRows(List<Event> events) {
  final Map<String, Event> byGuid = {for (final e in events) _guid(e): e};
  String? originator(Event e) {
    String? at = e.reply?.eventId;
    final seen = <String>{};
    while (at != null && seen.add(at)) {
      final String? up = byGuid[at]?.reply?.eventId;
      if (up == null) break;
      at = up;
    }
    return at;
  }

  final List<String?> origin = [for (final e in events) originator(e)];
  final Set<String> started = {...origin.nonNulls};
  return [
    for (final (i, e) in events.indexed)
      () {
        final Event? older = i == 0 ? null : events[i - 1];
        final Event? newer = i + 1 == events.length ? null : events[i + 1];
        final String? thread = origin[i];
        final Event? replyTo = thread == null ? null : byGuid[thread];
        // Message.showUpperMessage, for one-part messages.
        final bool upper =
            older != null &&
            thread != null &&
            _guid(older) != thread &&
            origin[i - 1] != thread;
        // Message.connectToLower.
        final bool lower =
            newer != null &&
            _fromMe(newer) == _fromMe(e) &&
            origin[i + 1] == (thread ?? _guid(e));
        return (
          event: e,
          fromMe: _fromMe(e),
          quote: upper ? replyTo : null,
          quoteLine: replyTo != null && _fromMe(replyTo) == _fromMe(e),
          line:
              thread != null && older != null ||
              started.contains(_guid(e)) && newer != null,
          // Message.connectToUpper.
          connectUpper: thread != null,
          connectLower: lower,
          showSender:
              !_sameSender(e, older) ||
              e.time.difference(older!.time).inMinutes.abs() >= 30,
          // Message.showTail.
          showTail:
              !_sameSender(e, newer) ||
              newer!.time.difference(e.time).inMinutes.abs() > 1,
          gapAbove: older != null && !_sameSender(e, older),
          gapBelow: newer != null && !_sameSender(e, newer),
        );
      }(),
  ];
}

/// OpenBubbles' ReplyLineDecoration. [paneWidth] is its `ns.width(context)`,
/// the width of the conversation.
class OpenBubblesReplyLine extends Decoration {
  const new({
    required this.isFromMe,
    required this.connectUpper,
    required this.connectLower,
    required this.color,
    required this.paneWidth,
  });
  final bool isFromMe;
  final bool connectUpper;
  final bool connectLower;
  final Color color;
  final double paneWidth;

  /// The line through a box of [size] at [offset], exactly as OpenBubbles
  /// builds it.
  Path path(Offset offset, Size size) {
    final Offset o = offset + Offset(isFromMe ? 35 : 0, 0);
    final double radius = min(size.height / 2, 30);
    final double reach = paneWidth * openBubblesBubbleFactor;
    final double straight = (size.height / 2 - radius).clamp(
      0.0,
      double.infinity,
    );
    final double mid = o.dy + size.height / 2;
    final path = Path();
    if (connectUpper) {
      if (!isFromMe) {
        path
          ..moveTo(o.dx + size.width - 35, o.dy)
          ..lineTo(o.dx + size.width - 35, o.dy + straight);
        final double x = o.dx + size.width - 35 - radius;
        path
          ..arcToPoint(Offset(x, mid), radius: Radius.circular(radius))
          ..lineTo(min(x, o.dx + reach), mid);
      } else {
        path
          ..moveTo(o.dx, o.dy)
          ..lineTo(o.dx, o.dy + straight);
        final double x = o.dx + radius;
        path
          ..arcToPoint(
            Offset(x, mid),
            clockwise: false,
            radius: Radius.circular(radius),
          )
          ..lineTo(max(x, o.dx + size.width - reach - 30), mid);
      }
    }
    if (connectLower) {
      if (!isFromMe) {
        path
          ..moveTo(o.dx + size.width - 35, o.dy + size.height)
          ..lineTo(o.dx + size.width - 35, o.dy + size.height - straight);
        final double x = o.dx + size.width - 35 - radius;
        path
          ..arcToPoint(
            Offset(x, mid),
            clockwise: false,
            radius: Radius.circular(radius),
          )
          ..lineTo((o.dx + reach).clamp(0, x), mid);
      } else {
        path
          ..moveTo(o.dx, o.dy + size.height)
          ..lineTo(o.dx, o.dy + size.height - straight);
        final double x = o.dx + radius;
        path
          ..arcToPoint(Offset(x, mid), radius: Radius.circular(radius))
          ..lineTo(
            (o.dx + size.width - reach - 30).clamp(x, double.infinity),
            mid,
          );
      }
    }
    return path;
  }

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _LinePainter(this);

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<bool>("isFromMe", isFromMe))
      ..add(DiagnosticsProperty<bool>("connectUpper", connectUpper))
      ..add(DiagnosticsProperty<bool>("connectLower", connectLower))
      ..add(ColorProperty("color", color))
      ..add(DoubleProperty("paneWidth", paneWidth));
  }
}

class _LinePainter extends BoxPainter {
  const new(this.line);
  final OpenBubblesReplyLine line;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) =>
      canvas.drawPath(
        line.path(offset, configuration.size!),
        Paint()
          ..color = line.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
}

/// [events], oldest first, laid out and joined the way OpenBubbles does it.
/// Bubbles take Loom's colours and a plain shape; places, sizes and lines
/// are OpenBubbles'.
class OpenBubblesReplies extends StatelessWidget {
  const new({required this.events, required this.group, super.key});
  final List<Event> events;

  /// A group chat, where OpenBubbles shows avatars and names.
  final bool group;

  @override
  Widget build(BuildContext c) => LayoutBuilder(
    builder: (c, box) {
      final double width = box.maxWidth;
      final ColorScheme scheme = Theme.of(c).colorScheme;
      // OpenBubbles' properSurface: its received bubbles and its lines.
      final Color grey = scheme.surfaceContainerHigh;
      Decoration line(
        OpenBubblesRow r, {
        required bool upper,
        required bool lower,
      }) => OpenBubblesReplyLine(
        isFromMe: r.fromMe,
        connectUpper: upper,
        connectLower: lower,
        color: grey,
        paneWidth: width,
      );
      Widget bubble(Event e, {required double less}) {
        final bool own = _fromMe(e);
        return Container(
          constraints: BoxConstraints(
            maxWidth: width * openBubblesBubbleFactor - less,
            minHeight: less,
          ),
          padding: EdgeInsets.fromLTRB(own ? 15 : 25, 10, own ? 25 : 15, 10),
          decoration: BoxDecoration(
            color: own ? scheme.primaryContainer : grey,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            e.body,
            style: type(
              15,
              FontWeight.w400,
              own ? scheme.onPrimaryContainer : scheme.onSurface,
            ),
          ),
        );
      }

      Alignment side(Event e) =>
          _fromMe(e) ? Alignment.centerRight : Alignment.centerLeft;
      // Newest at the bottom and in view first, as in any chat.
      return ListView(
        reverse: true,
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          for (final r in openBubblesRows(events).reversed)
            Padding(
              key: ValueKey(r.event.id),
              // MessageHolder's 5 beside another sender's row, around the 2
              // every message part has.
              padding: EdgeInsets.only(
                top: r.gapAbove ? 7 : 2,
                bottom: r.gapBelow ? 7 : 2,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: r.fromMe
                    ? CrossAxisAlignment.end
                    : CrossAxisAlignment.start,
                children: [
                  if (r.quote case final quote?)
                    Padding(
                      padding: EdgeInsets.only(
                        left: group && _fromMe(quote) ? 35 : 0,
                      ),
                      child: DecoratedBox(
                        decoration: r.quoteLine
                            ? line(r, upper: false, lower: true)
                            : const BoxDecoration(),
                        child: Container(
                          width: double.infinity,
                          alignment: side(quote),
                          // ReplyBubble: the bubble at four fifths.
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            child: SizeTransition(
                              sizeFactor: const AlwaysStoppedAnimation(.8),
                              child: Align(
                                alignment: side(quote),
                                child: Transform.scale(
                                  scale: .8,
                                  alignment: side(quote),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      if (group && !_fromMe(quote))
                                        Face(
                                          quote.senderName ??
                                              quote.sender ??
                                              "?",
                                          size: 30,
                                        ),
                                      bubble(quote, less: 30),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (group && !r.fromMe && r.showSender)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(60, 0, 25, 3),
                      child: Text(
                        r.event.senderName ?? r.event.sender ?? "",
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: type(11, FontWeight.w400, scheme.outline),
                      ),
                    ),
                  Stack(
                    alignment: Alignment.bottomLeft,
                    children: [
                      if (group && !r.fromMe && r.showTail)
                        Padding(
                          padding: const EdgeInsets.only(left: 5),
                          child: Face(
                            r.event.senderName ?? r.event.sender ?? "?",
                            size: 30,
                          ),
                        ),
                      Padding(
                        padding: EdgeInsets.only(left: group ? 35 : 0),
                        child: DecoratedBox(
                          decoration: r.line
                              ? line(
                                  r,
                                  upper: r.connectUpper,
                                  lower: r.connectLower,
                                )
                              : const BoxDecoration(),
                          child: Container(
                            width: double.infinity,
                            alignment: side(r.event),
                            child: bubble(r.event, less: 40),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      );
    },
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IntProperty("events", events.length))
      ..add(DiagnosticsProperty<bool>("group", group));
  }
}
