// The one mention pill (#140, #239): an M3 input chip with a face and a
// short name. The composer draws a picked mention with it, and a message
// draws each person it mentions with it, so both read as the same thing.
import "package:flutter/foundation.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/photo.dart";
import "../../session/domain/session.dart";
import "message_parts.dart";

/// The widest a name gets inside a message before it is cut short, at text
/// scale 1: a pill never wraps, so it must fit the narrowest bubble.
const _widestName = 180.0;

TextStyle _nameStyle(Color? ink) => type(14, FontWeight.w500, ink);

/// A mention as a chip: [label] beside the person's face, or a megaphone
/// for the whole [room]. [me] marks a mention of this account, filled in
/// the primary colour so it stands out from the others.
///
/// In the composer it is 24 high and as wide as its name. In a message it
/// takes [line], the height of the text's lines at text scale 1, and the
/// width [sizeIn] gives, which is known before it is drawn: that of [reserve]
/// while the name to come is being asked, so it arrives in its own space.
class MentionPill extends StatelessWidget {
  const new({
    required this.label,
    this.session,
    this.avatar,
    this.room = false,
    this.me = false,
    this.line,
    this.reserve,
    super.key,
  });

  /// Whose media the face comes from; without it the initial shows.
  final LoomSession? session;
  final String label;
  final String? avatar;
  final bool room;
  final bool me;
  final double? line;

  /// Measured in place of [label], and never drawn.
  final String? reserve;

  /// The space a pill named [label] takes in text with lines [line] high,
  /// scaled by [scaler], where the text around it is in [around].
  static Size sizeIn(
    String label,
    double line,
    TextScaler scaler,
    TextStyle around,
  ) {
    final double k = scaler.scale(line) / line;
    final double height = line * k;
    final name = TextPainter(
      text: TextSpan(text: label, style: around.merge(_nameStyle(null))),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout(maxWidth: _widestName * k);
    final double width = name.width.ceilToDouble();
    name.dispose();
    // Margin, padding, the face, its gap, the name, and the end padding.
    return Size(2 + 2 + (height - 4) + 4 + width + 8, height);
  }

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    final (Color fill, Color ink) = me
        ? (s.primary, s.onPrimary)
        : (s.secondaryContainer, s.onSecondaryContainer);
    final Size? size = switch (line) {
      null => null,
      final double line => sizeIn(
        reserve ?? label,
        line,
        MediaQuery.textScalerOf(c),
        DefaultTextStyle.of(c).style,
      ),
    };
    final double height = size?.height ?? 24;
    final double face = height - 4;
    final name = Text(
      label,
      key: ValueKey(label),
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      style: _nameStyle(ink),
    );
    return Container(
      width: size == null ? null : size.width - 2,
      height: height,
      margin: const EdgeInsets.symmetric(horizontal: 1),
      padding: const EdgeInsetsDirectional.fromSTEB(2, 2, 8, 2),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.all(Radius.circular(height / 2)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          SizedBox.square(
            dimension: face,
            child: room
                ? Icon(Symbols.campaign_rounded, size: face * .8, color: ink)
                : ClipOval(
                    child: switch (session) {
                      null => Face(label, size: face),
                      final LoomSession session => MatrixPhoto(
                        session: session,
                        source: avatar,
                        size: face,
                        fallback: Face(label, size: face),
                      ),
                    },
                  ),
          ),
          if (size == null)
            name
          else
            Expanded(
              child: AnimatedSwitcher(
                duration: MediaQuery.disableAnimationsOf(c)
                    ? Duration.zero
                    : const Duration(milliseconds: 150),
                layoutBuilder: (now, before) => Stack(
                  alignment: AlignmentDirectional.centerStart,
                  children: [...before, ?now],
                ),
                child: name,
              ),
            ),
        ],
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession?>("session", session))
      ..add(StringProperty("label", label))
      ..add(StringProperty("avatar", avatar))
      ..add(FlagProperty("room", value: room, ifTrue: "room"))
      ..add(FlagProperty("me", value: me, ifTrue: "me"))
      ..add(DoubleProperty("line", line))
      ..add(StringProperty("reserve", reserve));
  }
}

/// A mention in a message's text: a [MentionPill] that sits in the line like
/// a word, at a size known before it is drawn, so the text never moves.
class MentionSpan extends WidgetSpan {
  new({
    required this.label,
    required this.line,
    this.userId,
    LoomSession? session,
    String? avatar,
    this.me = false,
    this.reserve,
  }) : super(
         alignment: PlaceholderAlignment.middle,
         child: MentionPill(
           session: session,
           label: label,
           avatar: avatar,
           me: me,
           line: line,
           reserve: reserve,
         ),
       );

  final String label;
  final String? userId;
  final bool me;

  /// The height of the lines around it at text scale 1.
  final double line;

  /// See [MentionPill.reserve].
  final String? reserve;

  /// Its space in text drawn with [scaler] inside [around], for measuring
  /// without a widget.
  PlaceholderDimensions dimensions(TextScaler scaler, TextStyle around) =>
      PlaceholderDimensions(
        size: MentionPill.sizeIn(reserve ?? label, line, scaler, around),
        alignment: alignment,
      );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("label", label))
      ..add(StringProperty("userId", userId))
      ..add(FlagProperty("me", value: me, ifTrue: "me"))
      ..add(DoubleProperty("line", line))
      ..add(StringProperty("reserve", reserve));
  }
}
