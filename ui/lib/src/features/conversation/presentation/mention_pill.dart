// The one mention pill (#140, #239): an M3 input chip with a face and a
// short name. The composer draws a picked mention with it, and a message
// draws each person it mentions with it, so both read as the same thing.
import "package:flutter/foundation.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/photo.dart";
import "message_parts.dart";

/// The widest a name gets inside a message before it is cut short, at text
/// scale 1: a pill never wraps, so it must fit the narrowest bubble.
const _widestName = 180.0;

/// How much thinner than the text's line a pill is drawn, so that pills on
/// lines one after the other don't touch.
const _gap = 2.0;

/// The height of the composer's lines at text scale 1.
const _composerLine = 18.0;

/// How far below the middle of the line a pill is drawn. The name stays on the
/// text's baseline, and this leaves its descenders room inside the pill.
const _drop = 1.0;

/// The name is as large as the text around it; the chip is drawn around that.
TextStyle _nameStyle(double size, Color? ink) => type(
  size,
  FontWeight.w500,
  ink,
  // No taller than the pill, which would clip it.
).copyWith(height: 1, leadingDistribution: TextLeadingDistribution.even);

/// A mention as a chip: [label] beside the person's face, or a megaphone
/// for the whole [room]. [me] marks a mention of this account, filled in
/// the primary colour so it stands out from the others.
///
/// It is a little thinner than the line it sits in. In the composer it is as
/// wide as its name. In a message it takes [line], the height of the text's
/// lines at text scale 1, and the width [sizeIn] gives, which is known before
/// it is drawn: that of [reserve] while the name to come is being asked, so it
/// arrives in its own space.
class MentionPill extends StatelessWidget {
  const new({
    required this.label,
    this.userId,
    this.avatar,
    this.room = false,
    this.me = false,
    this.line,
    this.reserve,
    this.fontSize,
    super.key,
  });

  final String? userId;
  final String label;
  final String? avatar;
  final bool room;
  final bool me;
  final double? line;

  /// The size of the text around it; the ambient text's where not given.
  final double? fontSize;

  /// Measured in place of [label], and never drawn.
  final String? reserve;

  /// The space a pill named [label] takes in text with lines [line] high,
  /// scaled by [scaler], where the text around it is in [around].
  static Size sizeIn(
    String label,
    double line,
    TextScaler scaler,
    TextStyle around, {
    double? fontSize,
  }) {
    final double k = scaler.scale(line) / line;
    final double height = line * k;
    final name = TextPainter(
      text: TextSpan(
        text: label,
        style: around.merge(
          _nameStyle(fontSize ?? around.fontSize ?? 14, null),
        ),
      ),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout(maxWidth: _widestName * k);
    final double width = name.width.ceilToDouble();
    name.dispose();
    // Margin, padding, the face, its gap, the name, and the end padding.
    return Size(2 + 1 + (height - _gap - 2) + 4 + width + 8, height);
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
        fontSize: fontSize,
      ),
    };
    // The space in a message is the line's full height, so a line with only a
    // mention is as high as any other. The pill is drawn thinner inside it.
    final double height = (size?.height ?? _composerLine) - _gap;
    final double face = height - 2;
    final Widget name = Transform.translate(
      // Keyed, so that a name that arrives fades in over the one before it.
      key: ValueKey(label),
      offset: const Offset(0, -_drop),
      child: Text(
        label,
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
        style: _nameStyle(
          fontSize ?? DefaultTextStyle.of(c).style.fontSize ?? 14,
          ink,
        ),
      ),
    );
    return Transform.translate(
      offset: const Offset(0, _drop),
      child: Container(
        width: size == null ? null : size.width - 2,
        height: height,
        margin: EdgeInsets.symmetric(
          horizontal: 1,
          vertical: size == null ? 0 : _gap / 2,
        ),
        padding: const EdgeInsetsDirectional.fromSTEB(1, 0, 8, 0),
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
                      child: MatrixPhoto(
                        source: avatar,
                        size: face,
                        fallback: Face(label, userId: userId, size: face),
                      ),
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
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("label", label))
      ..add(StringProperty("avatar", avatar))
      ..add(StringProperty("userId", userId))
      ..add(FlagProperty("room", value: room, ifTrue: "room"))
      ..add(FlagProperty("me", value: me, ifTrue: "me"))
      ..add(DoubleProperty("line", line))
      ..add(DoubleProperty("fontSize", fontSize))
      ..add(StringProperty("reserve", reserve));
  }
}

/// A mention in a message's text: a [MentionPill] that sits in the line like
/// a word, at a size known before it is drawn, so the text never moves.
///
/// A [WidgetSpan] is already scaled with the text around it, so the pill
/// inside takes no text scale of its own.
class MentionSpan extends WidgetSpan {
  new({
    required this.label,
    required this.line,
    required this.userId,
    String? avatar,
    this.me = false,
    this.reserve,
    this.fontSize,
  }) : super(
         alignment: PlaceholderAlignment.middle,
         child: MediaQuery.withNoTextScaling(
           child: MentionPill(
             userId: userId,
             label: label,
             avatar: avatar,
             me: me,
             line: line,
             reserve: reserve,
             fontSize: fontSize,
           ),
         ),
       );

  final String label;
  final String userId;
  final bool me;

  /// The height of the lines around it at text scale 1.
  final double line;

  /// See [MentionPill.reserve].
  final String? reserve;

  /// The size of the text around it.
  final double? fontSize;

  /// Its space in text drawn with [scaler] inside [around], for measuring
  /// without a widget.
  PlaceholderDimensions dimensions(TextScaler scaler, TextStyle around) {
    final double size = fontSize ?? around.fontSize ?? 14;
    return PlaceholderDimensions(
      size:
          MentionPill.sizeIn(
            reserve ?? label,
            line,
            TextScaler.noScaling,
            around,
            fontSize: fontSize,
          ) *
          (scaler.scale(size) / size),
      alignment: alignment,
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("label", label))
      ..add(StringProperty("userId", userId))
      ..add(FlagProperty("me", value: me, ifTrue: "me"))
      ..add(DoubleProperty("fontSize", fontSize))
      ..add(DoubleProperty("line", line))
      ..add(StringProperty("reserve", reserve));
  }
}
