import "package:flutter/foundation.dart";
import "package:flutter_svg/flutter_svg.dart";
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";
import "../features/session/domain/session.dart";

/// A network badge: the real app icon in Beeper's rounded-square style
/// (locked 12-02 18:52 to 18:57; icons from the design lab set).
/// Only unrecognized protocols use the generic bridge mark.
class Mark extends StatelessWidget {
  const new(this.net, {this.size = 20, this.element = false, super.key});
  final Network net;
  final double size;
  final bool element;
  @override
  Widget build(BuildContext c) {
    final badge = c.dark ? net.darkBadge ?? net.badge : net.badge;
    return Semantics(
      label: element ? "Element" : net.label,
      image: true,
      child: element
          ? SvgPicture.asset("assets/element.svg", width: size, height: size)
          : badge.endsWith(".png")
          ? Image.asset("assets/badges/$badge", width: size, height: size)
          : SvgPicture.asset("assets/badges/$badge", width: size, height: size),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(EnumProperty<Network>("net", net))
      ..add(DoubleProperty("size", size))
      ..add(DiagnosticsProperty<bool>("element", element));
  }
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
    final glyph = size * .6 - 2 * ring;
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
