import "dart:async";
import "dart:math" as math;

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        IterableProperty,
        ObjectFlagProperty,
        StringProperty,
        clampDouble;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/touch_hold.dart";
import "../../../shared/shown_id.dart";
import "../../session/domain/session.dart";

/// One emoji's reactions on a bubble: everyone who reacted, who reacted first,
/// and your delivery step when one of them is yours.
typedef TapbackEntry = ({
  String key,
  int count,
  String first,
  IList<String> senders,
  bool mine,
  Tapback? step,
});

/// The reactions on [e], oldest first.
List<TapbackEntry> tapbacksOf(Event e) => [
  for (final MapEntry(:key, :value) in e.reactions.entries)
    () {
      final IList<String> unique = value
          .where((s) => s.trim().isNotEmpty)
          .toSet()
          .toIList();
      return (
        key: key,
        count: unique.isEmpty ? value.length : unique.length,
        first: unique.firstOrNull ?? "",
        senders: unique,
        mine: e.myReactions.containsKey(key) || e.tapbacks.containsKey(key),
        step:
            e.tapbacks[key] ??
            switch (e.myReactions[key]) {
              null => null,
              "failed" ||
              "failed_permanent" => const Tapback(step: "failed", retry: false),
              final String s => Tapback(step: s, retry: false),
            },
      );
    }(),
];

/// A reaction pill's surface fill: neutral tonal for others' reactions so they
/// never look like yours, tinted `primaryContainer` only when you reacted, and
/// `errorContainer` when yours permanently failed.
Color tapbackFill(ColorScheme cs, TapbackEntry t) {
  if (!t.mine) return cs.surfaceContainerHigh;
  // Retriable bridge failures stay at Sent until the explicit Retry.
  final bool failed = t.step?.step == "failed" && !(t.step?.retry ?? false);
  return failed ? cs.errorContainer : cs.primaryContainer;
}

/// Compact M3 tonal reaction pills tucked under a bubble: emoji, overlapping
/// circular avatars of up to three reactors, and count when > 1.
///
/// A tap toggles your own reaction and nothing else; a long press or a
/// secondary click lists who reacted (#401). Without [onToggle] (a chat you
/// cannot react in) a tap does nothing.
///
/// A pill that comes later grows in, and one that goes shrinks out. Its line
/// and the pills beside it move on the same value (#390).
class Tapbacks extends StatefulWidget {
  const new({
    required this.entries,
    required this.own,
    required this.label,
    required this.onToggle,
    required this.onInspect,
    this.avatar,
    this.arriving = false,
    this.onGone,
    super.key,
  });
  final List<TapbackEntry> entries;

  /// On your message: right-aligned under the bubble.
  final bool own;
  final String Function(String key) label;
  final ValueChanged<String>? onToggle;
  final ValueChanged<String> onInspect;
  final Widget Function(String userId, double size)? avatar;

  /// The first [entries] come in too, rather than being there already.
  final bool arriving;

  /// Called when the last pill has left.
  final VoidCallback? onGone;

  /// The gap above each line, and after each pill (before it on your own
  /// message). A pill brings its own, so that it opens with it.
  static const above = 4.0;
  static const beside = 6.0;

  @override
  State<Tapbacks> createState() => _TapbacksState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IterableProperty<TapbackEntry>("entries", entries))
      ..add(FlagProperty("own", value: own, ifTrue: "own"))
      ..add(ObjectFlagProperty<String Function(String)>.has("label", label))
      ..add(
        ObjectFlagProperty<ValueChanged<String>>.has("onInspect", onInspect),
      )
      ..add(ObjectFlagProperty<ValueChanged<String>?>.has("onToggle", onToggle))
      ..add(
        ObjectFlagProperty<Widget Function(String, double)?>.has(
          "avatar",
          avatar,
        ),
      )
      ..add(FlagProperty("arriving", value: arriving, ifTrue: "arriving"))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onGone", onGone));
  }
}

class _TapbacksState extends State<Tapbacks> with TickerProviderStateMixin {
  /// The pills on screen in their order, with those still leaving.
  List<_Pill> _pills = [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_pills.isNotEmpty) return;
    _pills = [for (final e in widget.entries) _come(e, grow: widget.arriving)];
  }

  @override
  void didUpdateWidget(Tapbacks old) {
    super.didUpdateWidget(old);
    final Map<String, _Pill> before = {
      for (final _Pill p in _pills) p.entry.key: p,
    };
    final next = <_Pill>[
      for (final TapbackEntry e in widget.entries)
        switch (before[e.key]) {
          final _Pill p => _back(p, e),
          null => _come(e, grow: true),
        },
    ];
    final Set<String> here = {for (final e in widget.entries) e.key};
    // One that leaves stays behind the pill it was behind.
    for (final (int i, _Pill p) in _pills.indexed) {
      if (here.contains(p.entry.key)) continue;
      _leave(p);
      next.insert(i == 0 ? 0 : next.indexOf(_pills[i - 1]) + 1, p);
    }
    _pills = next;
  }

  _Pill _come(TapbackEntry e, {required bool grow}) {
    final p = _Pill(e, AnimationController.unbounded(vsync: this, value: 1));
    if (grow && context.motion != Duration.zero) {
      p.shown.value = 0;
      _grow(p);
    }
    return p;
  }

  _Pill _back(_Pill p, TapbackEntry e) {
    p.entry = e;
    if (p.leaving) {
      p.leaving = false;
      _grow(p);
    }
    return p;
  }

  void _grow(_Pill p) {
    if (context.motion == Duration.zero) {
      p.shown.value = 1;
    } else {
      p.shown.animateTo(1, duration: context.springMotion, curve: springy);
    }
  }

  void _leave(_Pill p) {
    if (p.leaving) return;
    p.leaving = true;
    unawaited(
      p.shown
          .animateTo(0, duration: context.leaveMotion, curve: easeLeave)
          .then((_) {
            if (!mounted || !p.leaving) return;
            setState(() => _pills = [..._pills]..remove(p));
            // Its ticker is done, but its listeners go with the next build.
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => p.shown.dispose(),
            );
            if (_pills.isEmpty) widget.onGone?.call();
          }),
    );
  }

  @override
  void dispose() {
    for (final _Pill p in _pills) {
      p.shown.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: widget.own ? WrapAlignment.end : WrapAlignment.start,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      for (final p in _pills)
        _Growing(
          key: ObjectKey(p),
          shown: p.shown,
          leaving: p.leaving,
          own: widget.own,
          child: _ReactionPill(
            entry: p.entry,
            label: widget.label(p.entry.key),
            avatar: widget.avatar,
            onInspect: () => widget.onInspect(p.entry.key),
            onToggle: widget.onToggle == null
                ? null
                : () => widget.onToggle!(p.entry.key),
          ),
        ),
    ],
  );
}

/// One pill of a [Tapbacks]: [shown] is 0 when it is not there, 1 when it is.
class _Pill {
  new(this.entry, this.shown);
  TapbackEntry entry;
  final AnimationController shown;
  bool leaving = false;
}

/// A pill, its size and the room it takes all on one value. Only the pill's
/// size goes past the end.
class _Growing extends StatelessWidget {
  const new({
    required this.shown,
    required this.leaving,
    required this.own,
    required this.child,
    super.key,
  });
  final Animation<double> shown;
  final bool leaving;
  final bool own;
  final Widget child;

  @override
  Widget build(BuildContext c) => IgnorePointer(
    ignoring: leaving,
    child: ExcludeSemantics(
      excluding: leaving,
      child: AnimatedBuilder(
        animation: shown,
        child: child,
        builder: (_, pill) {
          final double t = shown.value;
          final double room = clampDouble(t, 0, 1);
          return Align(
            widthFactor: room,
            heightFactor: room,
            child: Padding(
              padding: EdgeInsetsDirectional.only(
                top: Tapbacks.above,
                start: own ? Tapbacks.beside : 0,
                end: own ? 0 : Tapbacks.beside,
              ),
              child: Opacity(
                opacity: leaving ? room : math.min(1, room * 2),
                child: Transform.scale(scale: .6 + .4 * t, child: pill),
              ),
            ),
          );
        },
      ),
    ),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Animation<double>>("shown", shown))
      ..add(FlagProperty("leaving", value: leaving, ifTrue: "leaving"))
      ..add(FlagProperty("own", value: own, ifTrue: "own"));
  }
}

class _ReactionPill extends StatelessWidget {
  const new({
    required this.entry,
    required this.label,
    required this.onInspect,
    required this.onToggle,
    this.avatar,
  });

  final TapbackEntry entry;
  final String label;
  final VoidCallback onInspect;
  final VoidCallback? onToggle;
  final Widget Function(String userId, double size)? avatar;

  static const _faceSize = 18.0;
  static const _faceStep = 13.0;

  @override
  Widget build(BuildContext c) {
    final ColorScheme cs = Theme.of(c).colorScheme;
    final String? s = entry.step?.step;
    final bool mine = entry.mine;
    final bool failed = mine && s == "failed" && !(entry.step?.retry ?? false);
    final bool sending = mine && s == "sending";
    final Color fill = tapbackFill(cs, entry);
    final List<String> faces = entry.senders.take(3).toList();
    final Color ink = failed
        ? cs.onErrorContainer
        : mine
        ? cs.onPrimaryContainer
        : cs.onSurfaceVariant;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      // A hold on touch only: a held mouse button is not a long press.
      child: TouchHold(
        onHold: onInspect,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onToggle,
          onSecondaryTap: onInspect,
          child: Semantics(
            button: true,
            onTapHint: onToggle == null
                ? null
                : mine
                ? "Remove your reaction"
                : "React",
            onLongPressHint: "Show who reacted",
            label:
                "$label ${entry.count}${mine ? ", yours, ${sending ? "not sent yet" : s ?? "sent"}" : ""}",
            child: AnimatedContainer(
              duration: c.withTheme(c.motion),
              // Taller only for large text.
              constraints: const BoxConstraints(minHeight: 28),
              // The emoji's glyph carries its own side bearing; a face is a
              // hard circle, so it sits concentric with the pill's round end,
              // and a trailing count gets the room a digit needs.
              padding: EdgeInsetsDirectional.fromSTEB(
                8,
                3,
                entry.count > 1
                    ? 9
                    : faces.isEmpty
                    ? 8
                    : 4,
                3,
              ),
              decoration: BoxDecoration(
                color: fill,
                borderRadius: BorderRadius.circular(999),
                // Always a 1 dp border, clear until the reaction is yours, so
                // toggling tints the pill without resizing or shifting it.
                border: Border.all(
                  color: mine
                      ? (failed ? cs.error : cs.primary).withValues(alpha: 0.45)
                      : cs.primary.withValues(alpha: 0),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 5,
                children: [
                  Opacity(
                    opacity: sending ? 0.5 : 1,
                    child: Text(
                      label,
                      style: const TextStyle(
                        fontFamily: emojiFamily,
                        fontSize: 15,
                        height: 1.05,
                      ),
                    ),
                  ),
                  if (faces.isNotEmpty)
                    SizedBox(
                      width: _faceSize + _faceStep * (faces.length - 1),
                      height: _faceSize,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          for (final (i, id) in faces.indexed)
                            Positioned(
                              left: i * _faceStep,
                              top: 0,
                              child: Container(
                                width: _faceSize,
                                height: _faceSize,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(color: fill, width: 1.5),
                                ),
                                child: ClipOval(
                                  child: avatar != null
                                      ? avatar!(id, _faceSize - 3)
                                      : _MiniInitial(id, size: _faceSize - 3),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  if (entry.count > 1)
                    Text(
                      "${entry.count}",
                      style: type(12, FontWeight.w600, ink).merge(figures),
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
      ..add(DiagnosticsProperty<TapbackEntry>("entry", entry))
      ..add(StringProperty("label", label))
      ..add(ObjectFlagProperty<VoidCallback>.has("onInspect", onInspect))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onToggle", onToggle))
      ..add(
        ObjectFlagProperty<Widget Function(String, double)?>.has(
          "avatar",
          avatar,
        ),
      );
  }
}

class _MiniInitial extends StatelessWidget {
  const new(this.id, {required this.size});
  final String id;
  final double size;

  @override
  Widget build(BuildContext c) {
    final String clean = shownHandle(id).replaceFirst("@", "");
    final String letter = clean.characters.firstOrNull?.toUpperCase() ?? "?";
    return Container(
      width: size,
      height: size,
      color: nameHue(id),
      alignment: Alignment.center,
      child: Text(
        letter,
        style: TextStyle(
          fontFamily: textFamily,
          fontSize: size * 0.58,
          fontWeight: FontWeight.w700,
          color: const Color(0xff111318),
          height: 1,
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("id", id))
      ..add(DiagnosticsProperty<double>("size", size));
  }
}

/// Under a bubble with one of your tapbacks failed: the composer-error red
/// line. Retriable bridge failures offer an explicit Retry instead.
class TapbackRetry extends StatelessWidget {
  const new({required this.bad, required this.onRetry, super.key});
  final TapbackEntry bad;
  final ValueChanged<String> onRetry;

  @override
  Widget build(BuildContext c) {
    final ColorScheme cs = Theme.of(c).colorScheme;
    final bool retry = bad.step?.retry ?? false;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => onRetry(bad.key),
        child: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              Icon(
                retry ? Symbols.refresh_rounded : Symbols.error_rounded,
                size: 14,
                color: cs.error,
                fill: 1,
              ),
              Text(
                retry ? "Retry" : "${c.tap} to retry",
                style: type(12, FontWeight.w500, cs.error),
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
      ..add(DiagnosticsProperty<TapbackEntry>("bad", bad))
      ..add(ObjectFlagProperty<ValueChanged<String>>.has("onRetry", onRetry));
  }
}
