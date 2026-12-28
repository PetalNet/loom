import "dart:async";
import "dart:math" as math;

import "package:flutter/foundation.dart";
import "package:flutter/physics.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/identity.dart";
import "../../../shared/haptics.dart";
import "../../session/domain/session.dart";
import "../../settings/application/preferences.dart";

/// Home once let go: a touch past its place, then still.
final SpringDescription _snap = SpringDescription.withDampingRatio(
  mass: 1,
  stiffness: 640,
  ratio: .54,
);

/// Taking the switcher up, and putting it down.
final SpringDescription _grip = SpringDescription.withDampingRatio(
  mass: 1,
  stiffness: 520,
  ratio: .78,
);

/// Across to the next network in one leap.
final SpringDescription _leap = SpringDescription.withDampingRatio(
  mass: 1,
  stiffness: 1100,
  ratio: .62,
);

/// How far a finger pulls, of the way to the next network, before the marker
/// lets go, and how far the marker gives until then.
const _letGo = .64;
const _give = .3;

/// How far a finger travels from one network to the next.
const _stride = 54.0;

/// How far each mark of a group's chip is from the one before: clear of it,
/// as some marks are unreadable in part.
const _step = 22.0;

/// How long it stays open after a finger leaves it.
const _linger = Duration(milliseconds: 420);

/// The networks of a chat with more than one: their marks in a pill, and a
/// marker with the name of the one that sends go to.
///
/// A tap picks a network. A sideways pull takes the marker along: it holds on
/// to its network, leaps to the next one past two thirds of the way, and
/// springs into place once let go. Past the last network it only stretches.
class NetworkChips extends HookConsumerWidget {
  const new({
    required this.names,
    required this.routes,
    required this.current,
    required this.typing,
    required this.unread,
    required this.onPick,
    this.members = const {},
    this.merged = const {},
    this.compact = false,
    this.floating = false,
    super.key,
  });
  final Map<String, String> names;

  /// One for each chip.
  final List<Endpoint> routes;

  /// The networks a chip stands for when it is a group, by the room of its
  /// entry in [routes]. [typing] and [unread] may name any of them.
  final Map<String, List<Endpoint>> members;

  /// The chips that are a merge of networks, by the same rooms: its name shows
  /// in place of theirs, and its icon when one was chosen.
  final Map<String, ({String name, String icon})> merged;
  final Endpoint current;
  final List<Endpoint> typing;
  final Set<String> unread;
  final ValueChanged<Endpoint> onPick;

  /// 36 dp in all, to sit in a header.
  final bool compact;

  /// Over the messages, with a shadow under it.
  final bool floating;

  /// What it takes at the top of the messages it floats over, with the space
  /// around it.
  static const double room = 60;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final bool none = routes.isEmpty;
    final int last = math.max(0, routes.length - 1);
    final int now = math.max(
      0,
      routes.indexWhere((r) => r.roomId == current.roomId),
    );
    // Where the marker is, in networks from the first, and how far the
    // switcher is taken up: 0 at rest, 1 in hand.
    final AnimationController pos = useAnimationController(
      lowerBound: double.negativeInfinity,
      upperBound: double.infinity,
      initialValue: now.toDouble(),
    );
    final AnimationController hold = useAnimationController(
      lowerBound: double.negativeInfinity,
      upperBound: double.infinity,
      initialValue: 0,
    );
    // What is left of a leap: the marker is this far from where it is held.
    final AnimationController slack = useAnimationController(
      lowerBound: double.negativeInfinity,
      upperBound: double.infinity,
      initialValue: 0,
    );
    // Where the finger is and where that holds the marker.
    final ObjectRef<double> raw = useRef(now.toDouble());
    final ObjectRef<double> aim = useRef(now.toDouble());
    // The network it holds on to, and whether a finger has it.
    final ObjectRef<int> near = useRef(now);
    final ObjectRef<bool> held = useRef(false);
    final ObjectRef<bool> ended = useRef(false);
    // Between where and where the marker travels home.
    final ObjectRef<(double, double)?> home = useRef(null);
    final ObjectRef<Timer?> closing = useRef(null);
    // The network in use, for what runs after this build.
    final ObjectRef<int> used = useRef(now)..value = now;
    final bool still = MediaQuery.disableAnimationsOf(c);

    void feel(Feel what, [double strength = 1]) {
      if (ref.read(preferencesProvider).haptics) play(what, strength);
    }

    void go(
      AnimationController a,
      double to,
      SpringDescription how, [
      double speed = 0,
    ]) {
      if (still) {
        a.value = to;
      } else {
        a
            .animateWith(
              SpringSimulation(how, a.value, to, speed, snapToEnd: true),
            )
            .ignore();
      }
    }

    useEffect(
      () =>
          () => closing.value?.cancel(),
      const [],
    );
    useEffect(() {
      void look() {
        final (double, double)? way = home.value;
        if (way == null) return;
        final (double from, double to) = way;
        // Felt as the marker gets there, not as the finger lets go.
        if (from < to ? pos.value >= to : pos.value <= to) {
          home.value = null;
          feel(Feel.land);
        }
      }

      void follow() {
        if (held.value) pos.value = aim.value + slack.value;
      }

      pos.addListener(look);
      slack.addListener(follow);
      return () {
        pos.removeListener(look);
        slack.removeListener(follow);
      };
      // ignore_keys: feel
    }, const []);

    // Picked elsewhere, or in another order: the marker goes there. The
    // networks may come a moment after the chat: it is simply there then.
    final ObjectRef<bool> shown = useRef(false);
    useEffect(() {
      if (!shown.value) {
        shown.value = !none;
        near.value = now;
        pos.value = now.toDouble();
        return null;
      }
      near.value = math.min(near.value, last);
      if (held.value) return null;
      near.value = now;
      if ((pos.value - now).abs() > .001 && !pos.isAnimating) {
        // Not on the build that moved it.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (c.mounted && !held.value) go(pos, now.toDouble(), _snap);
        });
      } else if (pos.isAnimating) {
        go(pos, now.toDouble(), _snap, pos.velocity);
      }
      return null;
      // ignore_keys: go
    }, [now, last, none]);

    void take() {
      closing.value?.cancel();
      held.value = true;
      ended.value = false;
      home.value = null;
      pos.stop();
      raw.value = aim.value = near.value.toDouble();
      slack.value = pos.value - aim.value;
      go(slack, 0, _leap);
      go(hold, 1, _grip);
      feel(Feel.take);
    }

    void drop() {
      held.value = false;
      slack.stop();
      closing.value?.cancel();
      closing.value = Timer(_linger, () => go(hold, 0, _grip));
    }

    void pick(int to, {double speed = 0}) {
      if (to != near.value) feel(Feel.cross);
      near.value = to;
      home.value = (pos.value - to).abs() > .06
          ? (pos.value, to.toDouble())
          : null;
      go(pos, to.toDouble(), _snap, speed);
      if (to == now) return;
      onPick(routes[to]);
      // The chat keeps its network while a message is edited or sent.
      WidgetsBinding.instance
        ..addPostFrameCallback((_) {
          if (!c.mounted || held.value || used.value == near.value) return;
          near.value = used.value;
          home.value = null;
          go(pos, used.value.toDouble(), _snap);
        })
        ..scheduleFrame();
    }

    void pull(double dx) {
      double tension(double at) =>
          math.min(1, (at - near.value).abs() / _letGo);
      final double before = tension(raw.value);
      raw.value += dx / _stride;
      final double inside = raw.value.clamp(0, last.toDouble());
      final double over = raw.value - inside;
      if (over.abs() > .3 && !ended.value) {
        ended.value = true;
        feel(Feel.end);
      }
      if (over == 0) ended.value = false;
      int at = near.value;
      while ((inside - at).abs() >= _letGo) {
        at += (inside - at).sign.toInt();
      }
      final leaps = at != near.value;
      near.value = at;
      // It holds on, giving less than the finger asks for, until it lets go.
      final double way = inside - at;
      final double gives =
          way.sign * _give * math.pow(way.abs() / _letGo, 1.5).toDouble();
      // Past the end it stretches, less the further it is pulled.
      aim.value = at + gives + over.sign * .5 * (1 - math.exp(-over.abs()));
      if (leaps) {
        slack.value = pos.value - aim.value;
        go(slack, 0, _leap);
        feel(Feel.cross);
        return;
      }
      pos.value = aim.value + slack.value;
      final double after = tension(raw.value);
      if (over == 0 && (after * 4).floor() > (before * 4).floor()) {
        feel(Feel.strain, after);
      }
    }

    if (none) return const SizedBox.shrink();
    final ColorScheme colors = Theme.of(c).colorScheme;
    final double tall = compact ? 32 : 40;
    final TextStyle style = type(14, FontWeight.w600);
    final TextStyle measured = DefaultTextStyle.of(c).style.merge(style);
    final TextScaler scaler = MediaQuery.textScalerOf(c);
    final List<String> called = [
      for (final r in routes)
        merged[r.roomId]?.name ?? names[r.roomId] ?? routeName(c, r),
    ];
    final List<String> icons = [
      for (final r in routes) merged[r.roomId]?.icon ?? "",
    ];
    final List<double> full = [
      for (final name in called) _wide(name, measured, scaler),
    ];
    final List<List<Endpoint>> groups = [
      for (final r in routes) members[r.roomId] ?? [r],
    ];
    // A network a group has twice is drawn once. Bridges Loom doesn't know
    // may be different networks, so each of those is its own.
    final List<List<Endpoint>> marks = [
      for (final group in groups)
        {
          for (final m in group)
            m.network == Network.bridge ? m.roomId : m.network: m,
        }.values.toList(),
    ];
    final List<double> extra = [
      for (final (i, m) in marks.indexed)
        if (icons[i].isEmpty) _step * (m.length - 1) else 0,
    ];
    final double wider = extra.fold(0, (a, b) => a + b);
    return Padding(
      padding: compact
          ? const EdgeInsets.symmetric(horizontal: 4)
          : const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: LayoutBuilder(
        builder: (c, box) {
          // Never wider than the chat. A long name is cut first, then the
          // marks move closer.
          final double free = box.maxWidth - 28;
          final double most = (free - 30 * routes.length - wider).clamp(0, 150);
          final List<double> words = [for (final w in full) math.min(w, most)];
          final double slot =
              ((free - wider - words.reduce(math.max)) / routes.length).clamp(
                20,
                compact ? 36 : 42,
              );
          return Center(
            widthFactor: 1,
            heightFactor: 1,
            child: GestureDetector(
              onHorizontalDragStart: (_) => take(),
              onHorizontalDragUpdate: (d) => pull(d.delta.dx),
              onHorizontalDragEnd: (d) {
                final double speed = (d.primaryVelocity ?? 0) / _stride;
                // A flick goes one further than the finger did.
                final int to = (pos.value + speed * .08).round().clamp(
                  math.max(0, near.value - 1),
                  math.min(last, near.value + 1),
                );
                drop();
                pick(to, speed: speed.clamp(-14, 14));
              },
              onHorizontalDragCancel: () {
                if (!held.value) return;
                drop();
                go(pos, near.value.toDouble(), _snap);
              },
              // Its places are counted from the left.
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: AnimatedBuilder(
                  animation: Listenable.merge([pos, hold]),
                  builder: (c, _) => _pill(
                    c,
                    p: pos.value,
                    h: hold.value,
                    slot: slot,
                    tall: tall,
                    words: words,
                    called: called,
                    groups: groups,
                    marks: marks,
                    icons: icons,
                    extra: extra,
                    style: style,
                    colors: colors,
                    selected: now,
                    onTap: (i) {
                      closing.value?.cancel();
                      pick(i);
                    },
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  static double _wide(String name, TextStyle style, TextScaler scaler) {
    final text = TextPainter(
      text: TextSpan(text: name, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final double width = text.width.ceilToDouble() + 1;
    text.dispose();
    return width;
  }

  /// The whole pill with the marker at [p], taken up by [h].
  Widget _pill(
    BuildContext c, {
    required double p,
    required double h,
    required double slot,
    required double tall,
    required List<double> words,
    required List<String> called,
    required List<List<Endpoint>> groups,
    required List<List<Endpoint>> marks,
    required List<String> icons,
    required List<double> extra,
    required TextStyle style,
    required ColorScheme colors,
    required int selected,
    required ValueChanged<int> onTap,
  }) {
    final int last = routes.length - 1;
    final double at = p.clamp(0, last.toDouble());
    // How open a name is: all of it under the marker, none a place away.
    double open(int i) => math.max(0, 1 - (i - at).abs());
    // Marks grow a little under the finger.
    double swell(int i) => .5 * h * math.exp(-math.pow(i - p, 2) / .7);
    final lefts = <double>[];
    final widths = <double>[];
    double x = 2;
    for (var i = 0; i <= last; i++) {
      final double w =
          slot + extra[i] + 12 * swell(i) + (words[i] + 10) * open(i);
      lefts.add(x);
      widths.add(w);
      x += w;
    }
    final int a = math.min(at.floor(), last);
    final int b = math.min(a + 1, last);
    double mix(List<double> v) => v[a] + (v[b] - v[a]) * (at - a);
    // Past the end the marker squeezes against it, and the pill leans along.
    final double over = p - at;
    final double squeeze = over.abs() * 26;
    final double lift = 1.5 * h;
    return Transform.translate(
      offset: Offset(over * 22, 0),
      child: Material(
        color: colors.surfaceContainerHigh,
        elevation: floating ? 3 : 0,
        shape: const StadiumBorder(),
        child: SizedBox(
          width: x + 2,
          height: tall + 4,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: mix(lefts) + (over > 0 ? squeeze : 0),
                width: math.max(0, mix(widths) - squeeze),
                top: 2 - lift,
                bottom: 2 - lift,
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: colors.secondaryContainer,
                    shape: const StadiumBorder(),
                  ),
                ),
              ),
              for (var i = 0; i <= last; i++)
                Positioned(
                  left: lefts[i],
                  width: widths[i],
                  top: 2,
                  bottom: 2,
                  child: _Network(
                    key: ValueKey(groups[i].first.roomId),
                    marks: marks[i],
                    icon: icons[i],
                    label:
                        groups[i].length == 1 ||
                            merged.containsKey(routes[i].roomId)
                        ? called[i]
                        : [
                            for (final m in groups[i])
                              names[m.roomId] ?? routeName(c, m),
                          ].join(" + "),
                    name: called[i],
                    selected: i == selected,
                    unread: groups[i].any((m) => unread.contains(m.roomId)),
                    typing: groups[i].any(typing.contains),
                    open: open(i),
                    slot: slot - 8 + extra[i] + 12 * swell(i),
                    word: words[i],
                    scale: 1 + .45 * swell(i),
                    style: style.copyWith(color: colors.onSecondaryContainer),
                    onTap: () => onTap(i),
                  ),
                ),
            ],
          ),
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
      ..add(
        DiagnosticsProperty<Map<String, List<Endpoint>>>("members", members),
      )
      ..add(
        DiagnosticsProperty<Map<String, ({String name, String icon})>>(
          "merged",
          merged,
        ),
      )
      ..add(ObjectFlagProperty<ValueChanged<Endpoint>>.has("onPick", onPick))
      ..add(FlagProperty("compact", value: compact, ifTrue: "compact"))
      ..add(FlagProperty("floating", value: floating, ifTrue: "floating"));
  }
}

/// One chip of the switcher: the mark of its network, or those of a group, and
/// the name of the one sends go to as far as it is [open].
class _Network extends StatelessWidget {
  const new({
    required this.marks,
    required this.icon,
    required this.label,
    required this.name,
    required this.selected,
    required this.unread,
    required this.typing,
    required this.open,
    required this.slot,
    required this.word,
    required this.scale,
    required this.style,
    required this.onTap,
    super.key,
  });
  final List<Endpoint> marks;

  /// A merge's own icon, drawn in place of [marks] when not empty.
  final String icon;

  /// What the chip stands for.
  final String label;

  /// The network sends go to.
  final String name;
  final bool selected;
  final bool unread;
  final bool typing;
  final double open;

  /// The room for the mark, and for the whole name.
  final double slot;
  final double word;
  final double scale;
  final TextStyle style;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext c) {
    final ColorScheme colors = Theme.of(c).colorScheme;
    return Tooltip(
      message: selected ? "" : label,
      // For a mouse only: a finger that holds it is about to pull.
      triggerMode: TooltipTriggerMode.manual,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        value: typing
            ? "Typing"
            : unread
            ? "Unread"
            : null,
        excludeSemantics: true,
        onTap: onTap,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onTap,
            child: OverflowBox(
              minWidth: 0,
              maxWidth: double.infinity,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: slot,
                    child: Center(
                      child: Transform.scale(
                        scale: scale,
                        child: Badge(
                          isLabelVisible: typing || unread,
                          label: typing ? const Text("•••") : null,
                          smallSize: 8,
                          backgroundColor: typing
                              ? colors.surfaceContainerHighest
                              : null,
                          textColor: typing ? colors.onSurface : null,
                          alignment: typing ? Alignment.bottomRight : null,
                          child: icon.isNotEmpty
                              ? customMark(icon, marks.first.network, 20)
                              : Row(
                                  mainAxisSize: MainAxisSize.min,
                                  spacing: _step - 20,
                                  children: [
                                    for (final m in marks) routeMark(c, m, 20),
                                  ],
                                ),
                        ),
                      ),
                    ),
                  ),
                  if (open > 0)
                    ClipRect(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        widthFactor: open,
                        child: Opacity(
                          opacity: open,
                          child: Padding(
                            padding: const EdgeInsets.only(right: 10),
                            child: SizedBox(
                              width: word,
                              child: Text(
                                name,
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.ellipsis,
                                style: style,
                              ),
                            ),
                          ),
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

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IterableProperty<Endpoint>("marks", marks))
      ..add(StringProperty("icon", icon))
      ..add(StringProperty("label", label))
      ..add(StringProperty("name", name))
      ..add(FlagProperty("selected", value: selected, ifTrue: "selected"))
      ..add(FlagProperty("unread", value: unread, ifTrue: "unread"))
      ..add(FlagProperty("typing", value: typing, ifTrue: "typing"))
      ..add(DoubleProperty("open", open))
      ..add(DoubleProperty("slot", slot))
      ..add(DoubleProperty("word", word))
      ..add(DoubleProperty("scale", scale))
      ..add(DiagnosticsProperty<TextStyle>("style", style))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap));
  }
}
