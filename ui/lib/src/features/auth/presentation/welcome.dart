import "dart:math" as math;

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, ObjectFlagProperty;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:flutter_svg/flutter_svg.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/knot/formation.dart";
import "../../../components/network_mark.dart";
import "../../../components/setup_page.dart";
import "../../session/domain/session.dart";

/// The first screen of a signed-out Loom: what it is, and the two kinds of
/// account it signs in with, side by side so neither has to be guessed at.
class Welcome extends StatelessWidget {
  const new({
    required this.onBeeper,
    required this.onMatrix,
    this.notes = const [],
    super.key,
  });
  final VoidCallback onBeeper;
  final VoidCallback onMatrix;

  /// Under the buttons: what went wrong before this screen, if anything did.
  final List<Widget> notes;

  @override
  Widget build(BuildContext c) {
    Widget label(Widget mark, String text) => Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        ExcludeSemantics(child: mark),
        const SizedBox(width: 12),
        Flexible(child: Text(text)),
      ],
    );
    final bool beside = c.setupBeside;
    final name = <Widget>[
      const _Formation(),
      SizedBox(height: beside ? 16 : 32),
      Semantics(
        header: true,
        child: Text(
          "Loom",
          textAlign: TextAlign.center,
          style: type(48, FontWeight.w700).copyWith(letterSpacing: -1),
        ),
      ),
      const SizedBox(height: 8),
      Text(
        "All your chats, in one place.",
        textAlign: TextAlign.center,
        style: type(18, FontWeight.w400, c.muted),
      ),
    ];
    final ways = <Widget>[
      FilledButton(
        onPressed: onBeeper,
        style: setupButton,
        child: label(
          SvgPicture.asset("assets/badges/beeper.svg", width: 24),
          "Continue with Beeper",
        ),
      ),
      const SizedBox(height: 12),
      FilledButton.tonal(
        onPressed: onMatrix,
        style: setupButton,
        child: label(
          const Mark(Network.matrix, size: 24),
          "Continue with Matrix",
        ),
      ),
      ...notes,
    ];
    Widget half(List<Widget> children) => Expanded(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
    // Fills the screen, and scrolls once large text no longer fits it.
    return LayoutBuilder(
      builder: (c, box) => CustomScrollView(
        slivers: [
          SliverPadding(
            // The page is measured at the width it is drawn at. Narrowed
            // inside the sliver instead, it would be as tall as its picture
            // is at the screen's full width, with the buttons out of sight.
            padding: EdgeInsets.symmetric(
              horizontal: math.max(
                24,
                (box.maxWidth - (beside ? 840 : 392)) / 2,
              ),
            ),
            sliver: SliverFillRemaining(
              hasScrollBody: false,
              // Inside the fill, not around it: the fill doesn't count the
              // padding after it, so the page would scroll by that much.
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: beside
                    ? Row(
                        children: [
                          half(name),
                          const SizedBox(width: 48),
                          half(ways),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Spacer(flex: 2),
                          ...name,
                          const Spacer(flex: 3),
                          const SizedBox(height: 32),
                          ...ways,
                        ],
                      ),
              ),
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
      ..add(ObjectFlagProperty<VoidCallback>.has("onBeeper", onBeeper))
      ..add(ObjectFlagProperty<VoidCallback>.has("onMatrix", onMatrix));
  }
}

/// Loose threads drawn together into the knot, once; then it rests. Under
/// reduced motion the knot is simply there.
class _Formation extends HookWidget {
  const new();

  /// Where the splash's timeline is joined: the threads are already waving.
  static const _from = 1.4;

  @override
  Widget build(BuildContext c) {
    final Color ground = Theme.of(c).colorScheme.surface;
    final bool still = MediaQuery.disableAnimationsOf(c);
    final AnimationController run = useAnimationController(
      duration: Duration(milliseconds: ((formationEnd - _from) * 1000).round()),
    );
    useEffect(() {
      if (!still) run.forward();
      return null;
    }, [still]);
    return ExcludeSemantics(
      // A height of its own, so the page can measure it, and no more of a
      // short screen than leaves room for the buttons.
      child: SizedBox(
        height: math.min(220, MediaQuery.sizeOf(c).height * .28),
        child: FittedBox(
          child: SizedBox.fromSize(
            size: formationSize,
            child: ClipRect(
              child: RepaintBoundary(
                child: AnimatedBuilder(
                  animation: run,
                  builder: (_, _) => CustomPaint(
                    painter: still
                        ? formedKnot(ground)
                        : formationAt(
                            _from + (formationEnd - _from) * run.value,
                            ground,
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
