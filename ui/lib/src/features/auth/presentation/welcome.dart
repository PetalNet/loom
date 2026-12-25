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
    // Fills the screen, and scrolls once large text no longer fits it.
    return CustomScrollView(
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Spacer(flex: 2),
                    const _Formation(),
                    const SizedBox(height: 32),
                    Semantics(
                      header: true,
                      child: Text(
                        "Loom",
                        textAlign: TextAlign.center,
                        style: type(
                          48,
                          FontWeight.w700,
                        ).copyWith(letterSpacing: -1),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      "All your chats, in one place.",
                      textAlign: TextAlign.center,
                      style: type(18, FontWeight.w400, c.muted),
                    ),
                    const Spacer(flex: 3),
                    const SizedBox(height: 32),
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
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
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
      // The height follows from the width, so the page can measure it.
      child: AspectRatio(
        aspectRatio: 16 / 9,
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
