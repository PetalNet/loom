import "package:flutter/foundation.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/identity.dart";
import "../../session/domain/session.dart";
import "../../settings/application/preferences.dart";

/// How long a chip takes to change colour, from the design spec's chip preset
/// (`background .22s var(--ease-swift)`).
const _fill = Duration(milliseconds: 220);

/// How long a chip takes to sink under a press, from the same preset
/// (`transform .18s var(--ease-swift)`, to `scale(.96)`).
const _press = Duration(milliseconds: 180);
const _sunk = .96;

/// How far above or below the row a held finger may stray and still aim at a
/// chip; past it, letting go changes nothing.
const _reach = 48.0;

/// How close to either end of the row a held finger keeps it scrolling, and
/// how fast (px/s).
const _edge = 40.0;
const _glide = 400.0;

/// How far a held finger must slide before the ends scroll the row, so
/// holding a chip that sits there does not send it away.
const _slide = 8.0;

/// D4 network chip row: shown only with more than one network, in the bottom
/// bar's pill style; the selected chip is where sends go. No "All".
///
/// A tap picks a chip and a plain swipe scrolls the row. Press, hold and slide
/// is a third, separate gesture: once the hold lands the highlight follows the
/// finger from chip to chip, and letting go switches to the chip it is on.
/// Held near either end, the row keeps scrolling that way under the finger.
/// Sliding well off the row and letting go keeps the current network.
class NetworkChips extends HookConsumerWidget {
  const new({
    required this.names,
    required this.routes,
    required this.current,
    required this.typing,
    required this.unread,
    required this.onPick,
    this.compact = false,
    this.icons = false,
    super.key,
  });
  final Map<String, String> names;
  final List<Endpoint> routes;
  final Endpoint current;
  final List<Endpoint> typing;
  final Set<String> unread;
  final ValueChanged<Endpoint> onPick;

  /// 36 dp in all, to sit in a header.
  final bool compact;

  /// Only the networks' marks, with their names in tooltips.
  final bool icons;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final ScrollController scroll = useScrollController();
    final GlobalKey<State<StatefulWidget>> viewport = useMemoized(
      GlobalKey.new,
    );
    // One key per room for as long as the row lives. The chat hands over a
    // new list of the same networks every time it builds, and a chip that
    // got a new key then would be mounted afresh, its fade and its press
    // jumping to their ends.
    final Map<String, GlobalKey<State<StatefulWidget>>> keys = useRef(
      <String, GlobalKey>{},
    ).value..removeWhere((room, _) => routes.every((r) => r.roomId != room));
    for (final Endpoint r in routes) {
      keys.putIfAbsent(r.roomId, GlobalKey.new);
    }
    final ValueNotifier<(Endpoint, bool)?> peek = useState<(Endpoint, bool)?>(
      null,
    );
    // A hold is in progress, and the room of the chip under the finger (null
    // once the finger has strayed off the row).
    final ValueNotifier<bool> holding = useState(false);
    final ValueNotifier<String?> aimed = useState<String?>(null);
    // Where the held finger is, whether it has slid yet, and which way the
    // row is scrolling under it (-1 left, 1 right, 0 not).
    final ObjectRef<Offset> finger = useRef(Offset.zero);
    final ObjectRef<bool> slid = useRef(false);
    final ObjectRef<int> gliding = useRef(0);
    void measure() {
      if (!c.mounted) return;
      final box = viewport.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      for (final Endpoint r in typing) {
        final chip =
            keys[r.roomId]?.currentContext?.findRenderObject() as RenderBox?;
        if (chip == null || !chip.hasSize) continue;
        final double x = chip.localToGlobal(Offset.zero, ancestor: box).dx;
        if (x < -1 || x + chip.size.width > box.size.width + 1) {
          peek.value = (r, x < 0);
          return;
        }
      }
      peek.value = null;
    }

    useEffect(() {
      scroll.addListener(measure);
      return () => scroll.removeListener(measure);
    });

    // The chip nearest the finger along the row, so a slide past either end
    // stays on the last chip; null when the finger is off the row.
    Endpoint? under(Offset global) {
      final box = viewport.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return null;
      final Offset at = box.globalToLocal(global);
      if (at.dy < -_reach || at.dy > box.size.height + _reach) return null;
      Endpoint? best;
      double gap = double.infinity;
      for (final Endpoint r in routes) {
        final chip =
            keys[r.roomId]?.currentContext?.findRenderObject() as RenderBox?;
        if (chip == null || !chip.hasSize) continue;
        final double left = chip.localToGlobal(Offset.zero, ancestor: box).dx;
        final double right = left + chip.size.width;
        final double away = at.dx < left
            ? left - at.dx
            : at.dx > right
            ? at.dx - right
            : 0.0;
        if (away < gap) {
          gap = away;
          best = r;
        }
      }
      return best;
    }

    final bool still = MediaQuery.disableAnimationsOf(c);
    // A chip cut off by either end of the row slides fully into view.
    void reveal(String? room) {
      final BuildContext? chip = keys[room]?.currentContext;
      if (chip == null) return;
      for (final ScrollPositionAlignmentPolicy edge in const [
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ]) {
        Scrollable.ensureVisible(
          chip,
          duration: still ? Duration.zero : _fill,
          curve: swift,
          alignmentPolicy: edge,
        ).ignore();
      }
    }

    void aim() {
      final Endpoint? next = under(finger.value);
      if (next?.roomId == aimed.value) return;
      aimed.value = next?.roomId;
      if (next == null) return;
      ref.read(preferencesProvider.notifier).tick();
      if (gliding.value == 0) reveal(next.roomId);
    }

    // The chips pass under a finger that holds still.
    useEffect(() {
      void passed() {
        if (gliding.value != 0) aim();
      }

      scroll.addListener(passed);
      return () => scroll.removeListener(passed);
    });

    /// Scrolls the row to its end on the [way] side at an even pace, or stops
    /// it where it is.
    void glide(int way) {
      final ScrollPosition at = scroll.position;
      final double end = (way > 0) == (at.axisDirection == AxisDirection.right)
          ? at.maxScrollExtent
          : at.minScrollExtent;
      final double left = (end - at.pixels).abs();
      final next = left < 1 ? 0 : way;
      if (next == gliding.value) return;
      gliding.value = next;
      if (next == 0) {
        at.jumpTo(at.pixels);
        reveal(aimed.value);
      } else {
        at
            .animateTo(
              end,
              duration: Duration(milliseconds: (left / _glide * 1000).ceil()),
              curve: Curves.linear,
            )
            .ignore();
      }
    }

    void follow(LongPressMoveUpdateDetails d) {
      finger.value = d.globalPosition;
      slid.value |= d.offsetFromOrigin.dx.abs() > _slide;
      final box = viewport.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      final double x = box.globalToLocal(d.globalPosition).dx;
      glide(
        !slid.value || under(d.globalPosition) == null
            ? 0
            : x < _edge
            ? -1
            : x > box.size.width - _edge
            ? 1
            : 0,
      );
      aim();
    }

    void release({required bool pick}) {
      glide(0);
      final String? chosen = aimed.value;
      holding.value = false;
      aimed.value = null;
      if (!pick || chosen == null || chosen == current.roomId) return;
      final Endpoint? route = routes
          .where((r) => r.roomId == chosen)
          .firstOrNull;
      if (route != null) onPick(route);
    }

    final String lit = holding.value
        ? aimed.value ?? current.roomId
        : current.roomId;
    final ColorScheme colors = Theme.of(c).colorScheme;
    final Color tint = colors.surfaceContainerHigh;
    return Padding(
      padding: compact
          ? const EdgeInsets.symmetric(horizontal: 4)
          : const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Material(
        color: tint,
        shape: const StadiumBorder(),
        // Clipped as one layer: clipped one by one, a chip under the typing
        // peek shows through it along the rounded ends.
        clipBehavior: Clip.antiAliasWithSaveLayer,
        child: LayoutBuilder(
          builder: (context, constraints) {
            WidgetsBinding.instance.addPostFrameCallback((_) => measure());
            return Stack(
              key: viewport,
              children: [
                GestureDetector(
                  onLongPressStart: (d) {
                    holding.value = true;
                    slid.value = false;
                    finger.value = d.globalPosition;
                    aim();
                  },
                  onLongPressMoveUpdate: follow,
                  onLongPressEnd: (_) => release(pick: true),
                  onLongPressCancel: () => release(pick: false),
                  child: SingleChildScrollView(
                    controller: scroll,
                    scrollDirection: Axis.horizontal,
                    padding: EdgeInsets.all(compact ? 2 : 4),
                    child: Row(
                      children: [
                        for (final r in routes)
                          _Chip(
                            key: keys[r.roomId],
                            route: r,
                            name: names[r.roomId] ?? routeName(c, r),
                            lit: lit == r.roomId,
                            held: holding.value && aimed.value == r.roomId,
                            unread: unread.contains(r.roomId),
                            typing: typing.contains(r),
                            maxLabel: icons ? 0 : constraints.maxWidth * .55,
                            height: compact ? 32 : 40,
                            onTap: () => onPick(r),
                          ),
                      ],
                    ),
                  ),
                ),
                if (peek.value case (final r, final left)
                    when typing.contains(r))
                  Positioned(
                    top: 0,
                    bottom: 0,
                    // Past the edge, which can fall partway through a pixel
                    // that the row under it still fills.
                    left: left ? -1 : null,
                    right: left ? null : -1,
                    child: IgnorePointer(
                      child: Container(
                        width: 53,
                        padding: EdgeInsets.only(
                          left: left ? 1 : 0,
                          right: left ? 0 : 1,
                        ),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: left
                                ? Alignment.centerLeft
                                : Alignment.centerRight,
                            end: left
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            colors: [tint, tint, tint.withValues(alpha: 0)],
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Badge(
                          label: const Text("•••"),
                          backgroundColor: colors.surfaceContainerHighest,
                          textColor: colors.onSurface,
                          alignment: Alignment.bottomRight,
                          child: routeMark(c, r, 18),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Map<String, String>>("names", names))
      ..add(IterableProperty<Endpoint>("routes", routes))
      ..add(IterableProperty<String>("unread", unread))
      ..add(IterableProperty<Endpoint>("typing", typing))
      ..add(DiagnosticsProperty<Endpoint>("current", current))
      ..add(ObjectFlagProperty<ValueChanged<Endpoint>>.has("onPick", onPick))
      ..add(FlagProperty("compact", value: compact, ifTrue: "compact"))
      ..add(FlagProperty("icons", value: icons, ifTrue: "icons"));
  }
}

/// One network in the row. Its fill and its label colour ride one animation,
/// so they change together; it sinks a little while pressed or held.
class _Chip extends HookWidget {
  const new({
    required this.route,
    required this.name,
    required this.lit,
    required this.held,
    required this.unread,
    required this.typing,
    required this.maxLabel,
    required this.height,
    required this.onTap,
    super.key,
  });
  final Endpoint route;
  final String name;

  /// Drawn as the selected chip: the current network, or the one a held
  /// finger is on.
  final bool lit;
  final bool held;
  final bool unread;
  final bool typing;

  /// The most room for the name; with none, a tooltip says it.
  final double maxLabel;
  final double height;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext c) {
    final ValueNotifier<bool> pressed = useState(false);
    final bool still = MediaQuery.disableAnimationsOf(c);
    final ColorScheme colors = Theme.of(c).colorScheme;
    final Widget chip = Semantics(
      button: true,
      selected: lit,
      label: name,
      value: unread ? "Unread" : null,
      excludeSemantics: true,
      onTap: onTap,
      child: AnimatedScale(
        scale: held || pressed.value ? _sunk : 1,
        duration: still ? Duration.zero : _press,
        curve: swift,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: lit ? 1 : 0),
          duration: still ? Duration.zero : _fill,
          curve: swift,
          builder: (c, t, _) => Material(
            color: Color.lerp(
              colors.surfaceContainerHigh,
              colors.secondaryContainer,
              t,
            ),
            shape: const StadiumBorder(),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: onTap,
              onHighlightChanged: (down) => pressed.value = down,
              child: Container(
                constraints: BoxConstraints(minHeight: height),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    routeMark(c, route, 20),
                    if (maxLabel > 0) ...[
                      const SizedBox(width: 6),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: maxLabel),
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: type(
                            14,
                            FontWeight.w600,
                            Color.lerp(
                              colors.onSurfaceVariant,
                              colors.onSecondaryContainer,
                              t,
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (unread)
                      const Padding(
                        padding: EdgeInsetsDirectional.only(start: 6),
                        child: Badge(),
                      ),
                    if (typing) const Text(" •••"),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return maxLabel > 0
        ? chip
        // For a mouse only: held by a finger, the row slides from chip to chip.
        : Tooltip(
            message: name,
            triggerMode: TooltipTriggerMode.manual,
            child: chip,
          );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Endpoint>("route", route))
      ..add(StringProperty("name", name))
      ..add(FlagProperty("lit", value: lit, ifTrue: "lit"))
      ..add(FlagProperty("held", value: held, ifTrue: "held"))
      ..add(FlagProperty("unread", value: unread, ifTrue: "unread"))
      ..add(FlagProperty("typing", value: typing, ifTrue: "typing"))
      ..add(DoubleProperty("maxLabel", maxLabel))
      ..add(DoubleProperty("height", height))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap));
  }
}
