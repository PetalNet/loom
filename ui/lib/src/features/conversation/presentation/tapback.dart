import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        IterableProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/touch_hold.dart";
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
      final unique = value.where((s) => s.trim().isNotEmpty).toSet().toIList();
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
              "failed" || "failed_permanent" => const Tapback(
                step: "failed",
                retry: false,
              ),
              final s => Tapback(step: s, retry: false),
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
  final failed = t.step?.step == "failed" && !(t.step?.retry ?? false);
  return failed ? cs.errorContainer : cs.primaryContainer;
}

/// Compact M3 tonal reaction pills tucked under a bubble: emoji, overlapping
/// circular avatars of up to three reactors, and count when > 1.
///
/// Tap opens the full Reactions dialog; long-press / secondary-click toggles
/// your own reaction.
class Tapbacks extends StatelessWidget {
  const new({
    required this.entries,
    required this.own,
    required this.label,
    required this.onToggle,
    required this.onInspect,
    this.avatar,
    super.key,
  });
  final List<TapbackEntry> entries;

  /// On your message: right-aligned under the bubble.
  final bool own;
  final String Function(String key) label;
  final ValueChanged<String> onToggle;
  final ValueChanged<String> onInspect;
  final Widget Function(String userId, double size)? avatar;

  @override
  Widget build(BuildContext c) => Wrap(
    alignment: own ? WrapAlignment.end : WrapAlignment.start,
    spacing: 6,
    runSpacing: 4,
    children: [
      for (final t in entries)
        _ReactionPill(
          entry: t,
          label: label(t.key),
          avatar: avatar,
          onInspect: () => onInspect(t.key),
          onToggle: () => onToggle(t.key),
        ),
    ],
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IterableProperty<TapbackEntry>("entries", entries))
      ..add(DiagnosticsProperty<bool>("own", own))
      ..add(ObjectFlagProperty<String Function(String)>.has("label", label))
      ..add(
        ObjectFlagProperty<ValueChanged<String>>.has("onInspect", onInspect),
      )
      ..add(ObjectFlagProperty<ValueChanged<String>>.has("onToggle", onToggle))
      ..add(
        ObjectFlagProperty<Widget Function(String, double)?>.has(
          "avatar",
          avatar,
        ),
      );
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
  final VoidCallback onToggle;
  final Widget Function(String userId, double size)? avatar;

  static const _faceSize = 18.0;
  static const _faceStep = 13.0;

  @override
  Widget build(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    final s = entry.step?.step;
    final mine = entry.mine;
    final failed = mine && s == "failed" && !(entry.step?.retry ?? false);
    final sending = mine && s == "sending";
    final fill = tapbackFill(cs, entry);
    final faces = entry.senders.take(3).toList();
    final ink = failed
        ? cs.onErrorContainer
        : mine
        ? cs.onPrimaryContainer
        : cs.onSurfaceVariant;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: TouchHold(
        onHold: onInspect,
        child: GestureDetector(
          onTap: onInspect,
          onSecondaryTap: onInspect,
          child: Semantics(
            button: true,
            onTapHint: "Show who reacted",
            onLongPressHint: "Show who reacted",
            label:
                "$label ${entry.count}${mine ? ", yours, ${s ?? "sent"}" : ""}",
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              height: 28,
              padding: EdgeInsets.only(
                left: 8,
                right: faces.isEmpty && entry.count <= 1 ? 8 : 7,
              ),
              decoration: BoxDecoration(
                color: fill,
                borderRadius: BorderRadius.circular(14),
                border: mine
                    ? Border.all(
                        color: (failed ? cs.error : cs.primary).withValues(
                          alpha: 0.45,
                        ),
                      )
                    : null,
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
      ..add(ObjectFlagProperty<VoidCallback>.has("onToggle", onToggle))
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
    final clean = id.replaceFirst("@", "");
    final letter = clean.characters.firstOrNull?.toUpperCase() ?? "?";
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
    final cs = Theme.of(c).colorScheme;
    final retry = bad.step?.retry ?? false;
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
                retry ? "Retry" : "Tap to retry",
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
