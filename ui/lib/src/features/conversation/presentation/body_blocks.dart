import "dart:math" as math;

import "package:flutter/foundation.dart";
import "package:flutter/rendering.dart";
import "package:material_ui/material_ui.dart";

/// A quote or list item around part of a message. Blocks inside the same one
/// hold the same instance, so its bar runs unbroken down all of them and its
/// marker is drawn once.
sealed class BodyFrame {
  const new();

  /// The width it takes from its text, where one em is [em] pixels.
  double inset(double em);
}

final class QuoteFrame extends BodyFrame {
  const new(this.bar);
  final Color bar;

  @override
  double inset(double em) => 13;
}

final class ListItemFrame extends BodyFrame {
  const new(this.marker, this.style, {required this.chars});
  final String marker;
  final TextStyle style;

  /// The length of the list's longest marker, so its items line up.
  final int chars;

  @override
  double inset(double em) => em * (chars * .6 + .4);
}

/// Text that wraps at one indent: a whole plain message, or one stretch of a
/// formatted message inside the same quotes and list items.
@immutable
class BodyBlock {
  const new(this.span, {this.frames = const [], this.gap = 0});
  final TextSpan span;

  /// Outermost first.
  final List<BodyFrame> frames;

  /// Blank lines above it.
  final int gap;

  double _em(TextScaler scaler) => scaler.scale(span.style?.fontSize ?? 14);

  double inset(TextScaler scaler) =>
      frames.fold(0, (sum, f) => sum + f.inset(_em(scaler)));
}

/// Draws a message's blocks, stopping after [maxLines] lines (blank ones
/// count). [lines] is how many each block takes, needed only to stop.
class BodyBlocks extends StatelessWidget {
  const new(this.blocks, {this.maxLines, this.lines = const [], super.key});
  final List<BodyBlock> blocks;
  final int? maxLines;
  final List<int> lines;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IterableProperty<BodyBlock>("blocks", blocks))
      ..add(IntProperty("maxLines", maxLines))
      ..add(IterableProperty<int>("lines", lines));
  }

  @override
  Widget build(BuildContext c) {
    if (blocks.length == 1 && blocks.single.frames.isEmpty) {
      return Text.rich(blocks.single.span, maxLines: maxLines);
    }
    final TextScaler scaler = MediaQuery.textScalerOf(c);
    final children = <Widget>[];
    var above = const <BodyFrame>[];
    int? left = maxLines;
    for (final (i, block) in blocks.indexed) {
      if (left != null && (left -= block.gap) <= 0) break;
      children.add(_block(block, above, scaler, left));
      above = block.frames;
      if (left != null) left -= math.min(left, lines[i]);
    }
    return _Joined(
      separator: "\n",
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }

  Widget _block(
    BodyBlock block,
    List<BodyFrame> above,
    TextScaler scaler,
    int? maxLines,
  ) {
    final List<BodyFrame> frames = block.frames;
    final double em = block._em(scaler);
    var shared = 0;
    while (shared < math.min(above.length, frames.length) &&
        identical(above[shared], frames[shared])) {
      shared++;
    }
    Widget child = Text.rich(block.span, maxLines: maxLines);
    for (int i = frames.length - 1; i >= shared; i--) {
      child = _frame(frames[i], em, child, first: true);
    }
    if (block.gap > 0) {
      child = Padding(
        padding: EdgeInsets.only(
          top: block.gap * em * (block.span.style?.height ?? 1.2),
        ),
        child: child,
      );
    }
    for (int i = shared - 1; i >= 0; i--) {
      child = _frame(frames[i], em, child, first: false);
    }
    return child;
  }

  Widget _frame(
    BodyFrame frame,
    double em,
    Widget child, {
    required bool first,
  }) => switch (frame) {
    QuoteFrame(:final bar) => Container(
      padding: const EdgeInsetsDirectional.only(start: 10),
      decoration: BoxDecoration(
        border: BorderDirectional(start: BorderSide(color: bar, width: 3)),
      ),
      child: child,
    ),
    ListItemFrame() when !first => Padding(
      padding: EdgeInsetsDirectional.only(start: frame.inset(em)),
      child: child,
    ),
    ListItemFrame(:final marker, :final style) => _Joined(
      separator: " ",
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: frame.inset(em),
            padding: EdgeInsetsDirectional.only(end: em * .4),
            child: Text(
              marker,
              style: style,
              textAlign: TextAlign.end,
              softWrap: false,
              overflow: TextOverflow.visible,
            ),
          ),
          Flexible(child: child),
        ],
      ),
    ),
  };
}

/// Puts [separator] between the texts under it when a selection is copied;
/// a selection area alone runs separate texts together.
class _Joined extends StatefulWidget {
  const new({required this.separator, required this.child});
  final String separator;
  final Widget child;

  @override
  State<_Joined> createState() => _JoinedState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("separator", separator));
  }
}

class _JoinedState extends State<_Joined> {
  late final _delegate = _JoinDelegate(widget.separator);

  @override
  void dispose() {
    _delegate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => SelectionContainer.maybeOf(c) == null
      ? widget.child
      : SelectionContainer(delegate: _delegate, child: widget.child);
}

class _JoinDelegate extends StaticSelectionContainerDelegate {
  new(this.separator);
  final String separator;

  @override
  SelectedContent? getSelectedContent() {
    final List<String> parts = [
      for (final s in selectables) ?s.getSelectedContent()?.plainText,
    ];
    return parts.isEmpty
        ? null
        : SelectedContent(plainText: parts.join(separator));
  }
}
