import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        IntProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/timeline_view.dart";

class JumpControls extends ConsumerWidget {
  const new({
    required this.personId,
    required this.onTap,
    this.thread,
    super.key,
  });
  final String personId;
  final ThreadRef? thread;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final ({int count, bool up}) jump = ref.watch(
      timelineViewProvider(
        session,
        personId,
        thread: thread,
      ).select((v) => v.jump),
    );
    return IgnorePointer(
      ignoring: !jump.up,
      child: ExcludeSemantics(
        excluding: !jump.up,
        child: AnimatedOpacity(
          opacity: jump.up ? 1 : 0,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 150),
          curve: Curves.easeOut,
          child: JumpDown(count: _forceDot ? 3 : jump.count, onTap: onTap),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("personId", personId))
      ..add(DiagnosticsProperty<ThreadRef?>("thread", thread))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap));
  }
}

/// Review switch: `?debug=j2dot` puts a count of 3 on the jump-down button
/// whenever it shows, so it can be captured without sending a message.
final bool _forceDot = Uri.base.queryParameters["debug"] == "j2dot";

/// The jump-down button: a small round tonal button with stock2b's double
/// chevron, as Beeper sizes it (Eli 12-08 23:45), and a small badge on its
/// corner counting what came in below.
class JumpDown extends StatelessWidget {
  const new({required this.count, required this.onTap, super.key});
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    return Tooltip(
      message: "Jump to latest",
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Material(
            color: s.secondaryContainer,
            shape: const CircleBorder(),
            // Level 2 (3 dp): enough to float over history, no FAB bulk.
            elevation: 3,
            shadowColor: Colors.black,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: SizedBox.square(
                dimension: 40,
                child: Icon(
                  Symbols.keyboard_double_arrow_down_rounded,
                  size: 20,
                  color: s.onSecondaryContainer,
                ),
              ),
            ),
          ),
          if (count > 0)
            Positioned(
              top: -4,
              right: -4,
              child: Container(
                constraints: const BoxConstraints(minWidth: 16),
                height: 16,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: s.primary,
                  borderRadius: const BorderRadius.all(Radius.circular(8)),
                ),
                child: Text(
                  count > 99 ? "99+" : "$count",
                  style: type(10, FontWeight.w600, s.onPrimary),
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
      ..add(IntProperty("count", count))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap));
  }
}

/// The pill that jumps to the first unread message (jumpdown2, P2), or opens
/// a thread with a new reply (#236).
class JumpPill extends StatelessWidget {
  const new(
    this.label, {
    super.key,
    required this.onTap,
    this.down = false,
    this.icon,
  });
  final String label;
  final VoidCallback onTap;

  /// In place of the arrow, for what is not up or down from here.
  final IconData? icon;

  /// The unread is below the view, not up in history.
  final bool down;

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    return Material(
      color: s.surfaceContainerHigh,
      shape: const StadiumBorder(),
      elevation: 1,
      shadowColor: Colors.black,
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 16, 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              Icon(
                icon ??
                    (down
                        ? Symbols.arrow_downward_rounded
                        : Symbols.arrow_upward_rounded),
                size: 18,
                color: s.onSurface,
              ),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: type(13, FontWeight.w500, s.onSurface),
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
      ..add(StringProperty("label", label))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap))
      ..add(DiagnosticsProperty<IconData?>("icon", icon))
      ..add(FlagProperty("down", value: down, ifTrue: "down"));
  }
}
