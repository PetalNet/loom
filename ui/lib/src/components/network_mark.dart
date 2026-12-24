import "package:flutter/foundation.dart";
import "package:flutter_svg/flutter_svg.dart";
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";
import "../features/session/domain/session.dart";

/// Every mark's corner radius: one rounded square, whatever shape the art
/// file itself has (#99).
double markRadius(double size) => size * .35;

/// A network badge: the network's own mark in one rounded-square treatment
/// (#99). Art that is only a glyph sits on the network's [Network.tile]; all
/// of it is clipped to [markRadius] and takes a hairline edge, so a dark mark
/// on a dark surface or a white one on a light surface keeps its outline
/// (#396). A mark black on white has a dark variant. It lifts a little under
/// a pointer, and a change of art (the theme, another network) cross-fades in
/// place. Only unrecognized protocols use the generic bridge mark.
class Mark extends StatefulWidget {
  const new(this.net, {this.size = 20, this.app, super.key});
  final Network net;
  final double size;

  /// The Matrix app this person uses, drawn in place of [net]'s mark.
  final MatrixApp? app;

  @override
  State<Mark> createState() => _MarkState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(EnumProperty<Network>("net", net))
      ..add(DoubleProperty("size", size))
      ..add(EnumProperty<MatrixApp?>("app", app, defaultValue: null));
  }
}

class _MarkState extends State<Mark> {
  var _hover = false;

  @override
  Widget build(BuildContext c) {
    final Mark(:Network net, :double size, :MatrixApp? app) = widget;
    final bool dark = c.dark;
    final String asset =
        app?.asset ??
        "assets/badges/${dark ? net.darkBadge ?? net.badge : net.badge}";
    final int? tile = app != null ? null : net.tile;
    final double inner = tile == null ? size : size * (1 - 2 * net.inset);
    Widget art = asset.endsWith(".png")
        ? Image.asset(asset, width: inner, height: inner)
        : SvgPicture.asset(asset, width: inner, height: inner);
    if (tile != null) {
      art = ColoredBox(
        color: Color(tile),
        child: Center(child: art),
      );
    } else if (net.bleed != 1) {
      art = Transform.scale(scale: net.bleed, child: art);
    }
    final radius = BorderRadius.circular(markRadius(size));
    final bool still = MediaQuery.disableAnimationsOf(c);
    return Semantics(
      label: app?.label ?? net.label,
      image: true,
      child: MouseRegion(
        // The chip or row under the mark keeps its own hover.
        opaque: false,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(end: _hover ? 1.1 : 1),
          duration: still ? Duration.zero : const Duration(milliseconds: 150),
          curve: swift,
          builder: (_, scale, child) =>
              Transform.scale(scale: scale, child: child),
          child: SizedBox.square(
            dimension: size,
            child: AnimatedSwitcher(
              duration: still
                  ? Duration.zero
                  : const Duration(milliseconds: 200),
              switchInCurve: swift,
              switchOutCurve: swift,
              child: DecoratedBox(
                key: ValueKey(asset),
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  borderRadius: radius,
                  border: Border.all(
                    color: dark
                        ? const Color(0x29ffffff)
                        : const Color(0x14000000),
                    width: size < 24 ? .5 : 1,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: radius,
                  child: SizedBox.square(dimension: size, child: art),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The soft cut-out a mark sits in on a photo (#396): the page's own colour
/// right around the mark, fading out over [ring] instead of ending in a hard
/// ring, so the photo seems to wrap it. Takes [ring] of room on every side.
class MarkWrap extends StatelessWidget {
  const new({
    required this.size,
    required this.ring,
    required this.child,
    super.key,
  });
  final double size;
  final double ring;
  final Widget child;
  @override
  Widget build(BuildContext c) => Padding(
    padding: EdgeInsets.all(ring),
    child: DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(markRadius(size)),
        boxShadow: [
          BoxShadow(
            color: Theme.of(c).scaffoldBackgroundColor,
            blurRadius: ring,
            spreadRadius: ring * .75,
          ),
        ],
      ),
      child: child,
    ),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DoubleProperty("size", size))
      ..add(DoubleProperty("ring", ring));
  }
}

/// Bumps [child], a chat's marks, once each time [count] goes up: a new
/// unread message makes its network's mark swell and settle (#99). Nothing
/// moves under reduced motion, or when the count falls.
class MarkBump extends StatefulWidget {
  const new({required this.count, required this.child, super.key});
  final int count;
  final Widget child;

  @override
  State<MarkBump> createState() => _MarkBumpState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(IntProperty("count", count));
  }
}

class _MarkBumpState extends State<MarkBump>
    with SingleTickerProviderStateMixin {
  late final _run = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );
  late final Animation<double> _scale = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween<double>(begin: 1, end: 1.2).chain(CurveTween(curve: swift)),
      weight: 35,
    ),
    TweenSequenceItem(
      tween: Tween<double>(begin: 1.2, end: 1).chain(CurveTween(curve: swift)),
      weight: 65,
    ),
  ]).animate(_run);

  /// The marks have been on screen: one added from here on is new to the
  /// chat, not part of a row that is only now being built.
  var _shown = false;

  @override
  void didUpdateWidget(MarkBump old) {
    super.didUpdateWidget(old);
    _shown = true;
    if (widget.count > old.count && !MediaQuery.disableAnimationsOf(context)) {
      _run.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _run.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) =>
      ScaleTransition(scale: _scale, child: widget.child);
}

/// Grows [child], one of a chat's marks, out of nothing when it joins marks
/// already on screen inside a [MarkBump]: a network the chat has just gained
/// (#99). A mark that comes with its row, as a list scrolls or first loads,
/// is simply there, and so is every mark under reduced motion.
class MarkAppear extends StatefulWidget {
  const new({required this.child, super.key});
  final Widget child;

  @override
  State<MarkAppear> createState() => _MarkAppearState();
}

class _MarkAppearState extends State<MarkAppear>
    with SingleTickerProviderStateMixin {
  late final _grow = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    value: 1,
  );
  late final _scale = CurvedAnimation(parent: _grow, curve: swift);
  var _placed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_placed) return;
    _placed = true;
    final bool joins =
        context.findAncestorStateOfType<_MarkBumpState>()?._shown ?? false;
    if (joins && !MediaQuery.disableAnimationsOf(context)) {
      _grow.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _scale.dispose();
    _grow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) =>
      ScaleTransition(scale: _scale, child: widget.child);
}

/// A network's [mark] with Beeper's own on its lower left corner, for a
/// bridge Beeper hosts when another bridge reaches the same network (#427):
/// the two chats' marks are otherwise the same picture. The corner is the
/// one a neighbouring mark never covers where an avatar fans several out.
/// The small mark grows out of that corner and shrinks back into it, so a
/// bridge that is added or removed never pops it in.
class HostedMark extends StatelessWidget {
  const new(this.mark, {required this.size, required this.beeper, super.key});
  final Widget mark;
  final double size;
  final bool beeper;
  @override
  Widget build(BuildContext c) {
    final ring = size < 20 ? 1.0 : 1.5;
    final double glyph = size * .6 - 2 * ring;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        children: [
          mark,
          Positioned(
            left: 0,
            bottom: 0,
            child: AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(c)
                  ? Duration.zero
                  : const Duration(milliseconds: 200),
              switchInCurve: swift,
              switchOutCurve: swift,
              transitionBuilder: (child, grow) => AnimatedBuilder(
                animation: grow,
                builder: (_, child) => Transform.scale(
                  scale: grow.value,
                  alignment: Alignment.bottomLeft,
                  child: child,
                ),
                child: child,
              ),
              child: beeper
                  ? Semantics(
                      key: const ValueKey("beeper"),
                      label: "Hosted by Beeper",
                      image: true,
                      child: Container(
                        padding: EdgeInsets.all(ring),
                        decoration: BoxDecoration(
                          color: Theme.of(c).colorScheme.surface,
                          borderRadius: BorderRadius.circular(
                            glyph * .35 + ring,
                          ),
                        ),
                        child: SvgPicture.asset(
                          "assets/badges/beeper.svg",
                          width: glyph,
                          height: glyph,
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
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
      ..add(DoubleProperty("size", size))
      ..add(DiagnosticsProperty<bool>("beeper", beeper));
  }
}
