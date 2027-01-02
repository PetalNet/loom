import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DoubleProperty, IterableProperty;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";

import "../../people/application/address_book.dart";
import "../../people/domain/app_profile.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/timeline.dart";
import "bubble_style.dart";
import "sender_face.dart";

/// "Ava is typing…", "Ava and Eli are typing…", "3 people are typing…".
String typingLine(List<String> names) => switch (names) {
  [final a] => "$a is typing…",
  [final a, final b] => "$a and $b are typing…",
  _ => "${names.length} people are typing…",
};

/// Who is typing in the person's rooms: the chips (in [chips] order) with
/// someone typing, and the typers in the shown room, or in all of them when
/// [shown] is null. Each caller watches typing itself (the header line, the
/// chips, the typing bubble), so a typing notice rebuilds only those.
({List<Endpoint> routes, List<Typer> typers}) watchTyping(
  WidgetRef ref,
  List<Endpoint> personRoutes,
  List<Endpoint> chips,
  ISet<String>? shown,
) {
  final LoomSession session = ref.watch(currentSessionProvider);
  final Profiles profiles = ref.watch(profilesProvider(session));
  final Map<String, List<Typer>?> byRoom = {
    for (final r in personRoutes)
      r.roomId: ref.watch(typingProvider(session, r.roomId)).value,
  };
  final List<Endpoint> routes = chips
      .where((r) => byRoom[r.roomId]?.isNotEmpty ?? false)
      .toList();
  return (
    routes: routes,
    typers: {
      for (final r in routes)
        if (shown?.contains(r.roomId) ?? true)
          ...?byRoom[r.roomId]?.map(profiles.typer),
    }.toList(),
  );
}

/// stock2, 7: three dots in a received bubble, where their message lands.
/// The dots pulse in turn; with reduced motion they stay still.
class TypingBubble extends HookWidget {
  const new({super.key, this.face});

  /// The typer's face in groups (stock2, 7); DMs have none.
  final Widget? face;

  @override
  Widget build(BuildContext c) {
    final bool still = MediaQuery.disableAnimationsOf(c);
    final AnimationController t = useAnimationController(
      duration: const Duration(milliseconds: 1200),
    );
    useEffect(() {
      if (!still) t.repeat();
      return null;
    }, [still]);
    final double v = useAnimation(t);
    final Color dot = Theme.of(c).colorScheme.onSurfaceVariant;
    return Semantics(
      label: "Typing",
      child: Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: faceRow(
            face,
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              decoration: BoxDecoration(
                color: receivedFill(c),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 5,
                children: [
                  for (var i = 0; i < 3; i++)
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: dot.withValues(
                          alpha: still
                              ? .7
                              : .35 + .65 * _pulse((v - i / 6) % 1),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Who is typing in a group: up to three faces, the first in front and
/// each next one tucked 12 dp behind it, each ringed in the background so
/// they read apart. An initial stands in for a missing photo.
class TypingFaces extends StatelessWidget {
  const new({super.key, required this.typers, this.size = 28, this.ring});
  final List<Typer> typers;
  final double size;

  /// The colour behind them, when that is not the page's.
  final Color? ring;

  @override
  Widget build(BuildContext c) {
    final List<Typer> shown = typers.take(3).toList();
    final Color ring = this.ring ?? Theme.of(c).scaffoldBackgroundColor;
    final double step = size * 4 / 7;
    return SizedBox(
      width: size + step * (shown.length - 1),
      height: size,
      child: Stack(
        children: [
          for (final (i, t) in shown.indexed.toList().reversed)
            Positioned(
              left: step * i,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: shown.length > 1
                      ? Border.all(color: ring, width: 1.5)
                      : null,
                ),
                child: Tooltip(
                  message: t.name,
                  child: SenderFace(
                    userId: t.userId,
                    name: t.name,
                    avatar: t.avatar,
                    size: size,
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
      ..add(IterableProperty<Typer>("typers", typers))
      ..add(DoubleProperty("size", size))
      ..add(ColorProperty("ring", ring));
  }
}

/// 0 to 1 and back over the first half of the cycle, then rest.
double _pulse(double x) => x < .5 ? 1 - (x * 4 - 1).abs() : 0;
