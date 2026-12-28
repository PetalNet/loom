import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, FlagProperty, IterableProperty;
import "package:hooks_riverpod/hooks_riverpod.dart"
    show ConsumerWidget, ProviderListenableSelect, WidgetRef;
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";

import "../../../app/theme.dart";
import "../../../components/tick.dart";
import "../../session/domain/session.dart";
import "../application/message_selection.dart";

/// How far a row moves over, in select mode, for its tick.
const _room = 40.0;

/// Whether every one of [events] is ticked, and there are any.
@Dependencies([MessageSelection])
bool _ticked(WidgetRef ref, List<Event> events) => ref.watch(
  messageSelectionProvider.select(
    (s) => events.isNotEmpty && events.every((e) => s.contains(messageKey(e))),
  ),
);

/// A message row, which in select mode makes room at its start for a tick and
/// is ticked by a tap anywhere on it. Nothing in the row acts then: no link,
/// photo, reaction, swipe or menu.
@Dependencies([MessageSelection])
class SelectableRow extends ConsumerWidget {
  const new({required this.events, required this.child, super.key});

  /// The messages of the row that can be ticked; none, such as for a deleted
  /// one, leaves it without a tick.
  final List<Event> events;
  final Widget child;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final bool selecting = ref.watch(
      messageSelectionProvider.select((s) => s.isNotEmpty),
    );
    final bool ticked = _ticked(ref, events);
    final bool live = selecting && events.isNotEmpty;
    final MessageSelection selection = ref.watch(
      messageSelectionProvider.notifier,
    );
    // The same tree whether selecting or not, so the row keeps its state.
    return Semantics(
      container: live,
      checked: live ? ticked : null,
      label: live ? "Select message" : null,
      child: GestureDetector(
        behavior: selecting
            ? HitTestBehavior.opaque
            : HitTestBehavior.deferToChild,
        onTap: live ? () => selection.toggle(events) : null,
        // A row built while selecting starts where the others are.
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: selecting ? _room : 0),
          duration: c.motion,
          curve: Curves.easeOutCubic,
          child: IgnorePointer(ignoring: selecting, child: child),
          builder: (_, room, child) => Padding(
            padding: EdgeInsetsDirectional.only(start: room),
            child: child,
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(IterableProperty<Event>("events", events));
  }
}

/// The line of a [SelectableRow] its tick stands beside and its wash covers:
/// the bubble's, and not the divider above it or the reactions below.
@Dependencies([MessageSelection])
class TickedLine extends ConsumerWidget {
  const new({
    required this.events,
    required this.own,
    required this.child,
    super.key,
  });
  final List<Event> events;

  /// The bubble is at the line's end.
  final bool own;
  final Widget child;

  static const _tick = 24.0;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final bool selecting = ref.watch(
      messageSelectionProvider.select((s) => s.isNotEmpty),
    );
    final bool ticked = _ticked(ref, events);
    final ColorScheme cs = Theme.of(c).colorScheme;
    // Nothing of select mode is built in a row outside it. What is, comes and
    // goes with the room the row makes, on the same frames.
    return SizedBox(
      width: double.infinity,
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: selecting ? 1 : 0),
        duration: c.motion,
        curve: Curves.easeOutCubic,
        child: KeyedSubtree(key: const ValueKey("line"), child: child),
        builder: (_, shown, line) => Stack(
          clipBehavior: Clip.none,
          alignment: own
              ? AlignmentDirectional.centerEnd
              : AlignmentDirectional.centerStart,
          children: [
            if (shown > 0)
              PositionedDirectional(
                key: const ValueKey("wash"),
                start: -_room,
                end: 0,
                top: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: ticked ? 1 : 0,
                    duration: c.motion,
                    curve: Curves.easeOutCubic,
                    child: ColoredBox(
                      color: cs.primary.withValues(alpha: 0.12),
                    ),
                  ),
                ),
              ),
            line!,
            // In the room the row has made.
            if (shown > 0)
              PositionedDirectional(
                key: const ValueKey("tick"),
                start: (_room - _tick) / 2 + 4 - _room,
                top: 0,
                bottom: 0,
                child: Center(
                  child: Opacity(
                    opacity: shown,
                    child: Tick(
                      size: _tick,
                      ticked: ticked,
                      offered: selecting && events.isNotEmpty,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IterableProperty<Event>("events", events))
      ..add(FlagProperty("own", value: own, ifTrue: "own"));
  }
}
