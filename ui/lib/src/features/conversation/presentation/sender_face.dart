import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DoubleProperty, StringProperty;
import "package:flutter/services.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/photo.dart";
import "../../people/presentation/account_agent_badge.dart";
import "../../session/domain/session.dart";
import "../domain/sender_label.dart";
import "message_parts.dart";
import "time_reveal.dart";

/// A received group bubble with its 28 dp face slot; only the last bubble
/// of a run shows the face, the rest keep the slot so the run lines up.
/// Every bubble, with a face or not, gets its [TimeSlot] here.
Widget withFace({
  required bool face,
  required bool shown,
  required Event e,
  required String time,
  required bool own,
  required Widget child,
  Key? faceKey,
  String? status,
}) => TimeSlot(
  time: time,
  status: status,
  own: own,
  child: face
      ? faceRow(shown ? _face(e, faceKey) : const SizedBox(width: 28), child)
      : child,
);

Widget _face(Event e, Key? faceKey) => SizedBox(
  key: faceKey,
  child: _agentFace(
    e.sender,
    SenderFace(
      userId: e.sender,
      name: eventSenderLabel(e),
      avatar: e.senderAvatar,
    ),
  ),
);

/// Unboxed replies start at the byline. Keep the face on the same line
/// as its name even when later replies in the run include attachments.
Widget agentByline(Event e, Key? faceKey) => Padding(
  padding: const EdgeInsets.only(top: 6, bottom: 3),
  child: Row(
    spacing: 8,
    children: [
      _face(e, faceKey),
      Flexible(child: SenderName.text(e)),
    ],
  ),
);

Widget _agentFace(String? sender, Widget face) => sender == null
    ? face
    : AccountAgentBadged(userId: sender, size: 28, child: face);

/// [child] with the 28 dp [face] at its start, bottom aligned.
Widget faceRow(Widget? face, Widget child) => face == null
    ? child
    : Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        spacing: 8,
        children: [
          face,
          Flexible(child: child),
        ],
      );

/// Sender names take one of a few stable hues, as in the mocks (Eli blue,
/// Ava orange), picked from the user ID so a person keeps theirs.
class SenderName extends StatelessWidget {
  const new(this.e, {super.key});
  final Event e;

  /// The name alone, for a row that places it.
  static Widget text(Event e) => Text(
    eventSenderLabel(e),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: type(
      12.5,
      FontWeight.w500,
      nameHue(e.sender ?? eventSenderLabel(e)),
    ),
  );

  @override
  Widget build(BuildContext c) => Padding(
    padding: const EdgeInsets.fromLTRB(36 + 13, 6, 0, 3),
    child: text(e),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("sender", e.sender));
  }
}

/// A 28 dp face: their Matrix avatar when they have one, else an initial.
class SenderFace extends StatelessWidget {
  const new({
    required this.name,
    this.userId,
    this.avatar,
    this.size = 28,
    super.key,
  });
  final String? userId;
  final String name;
  final String? avatar;
  final double size;

  @override
  Widget build(BuildContext c) => SizedBox.square(
    dimension: size,
    child: ClipOval(
      child: MatrixPhoto(
        source: avatar,
        size: size,
        fallback: Face(name, userId: userId, size: size),
      ),
    ),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("name", name))
      ..add(StringProperty("userId", userId))
      ..add(StringProperty("avatar", avatar))
      ..add(DoubleProperty("size", size));
  }
}
