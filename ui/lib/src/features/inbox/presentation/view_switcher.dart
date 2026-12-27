import "package:flutter/foundation.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/hold_picker.dart";
import "../application/inbox_view.dart";

/// The Chats list's heading: the view's name with a small chevron. It picks
/// with the composer's Send via mechanic ([HoldPicker]): a tap opens the
/// list, and press, hold and slide chooses in one move.
class InboxViewSwitcher extends StatelessWidget {
  const new({
    required this.view,
    required this.invites,
    required this.onPick,
    this.painted,
    super.key,
  });
  final ChatsView view;

  /// Invites waiting for an answer, counted on the Invites row.
  final int invites;
  final ValueChanged<ChatsView> onPick;

  /// The name as its open list shows it, when something else paints it on the
  /// page.
  final Widget? painted;

  @override
  Widget build(BuildContext c) {
    final Widget label =
        painted ??
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(view.label, style: type(14, FontWeight.w500, c.muted)),
            const SizedBox(width: 2),
            Icon(Symbols.keyboard_arrow_down_rounded, size: 18, color: c.muted),
          ],
        );
    final ColorScheme colors = Theme.of(c).colorScheme;
    return HoldPicker(
      tooltip: "Change view",
      label: label,
      items: [
        for (final v in ChatsView.values)
          (
            onPick: () => onPick(v),
            row: (state) => HoldPickerTile(
              leading: Icon(
                v.icon,
                size: 22,
                color: state.lit
                    ? colors.onSecondaryContainer
                    : colors.onSurfaceVariant,
              ),
              title: v.label,
              current: v == view,
              state: state,
              trailing: v == ChatsView.invites && invites > 0
                  ? _ThemedPill(invites)
                  : null,
            ),
          ),
      ],
      child: Semantics(
        button: true,
        label: "View: ${view.label}",
        excludeSemantics: true,
        child: SizedBox(
          height: HoldPicker.labelHeight,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            widthFactor: 1,
            child: painted == null
                ? label
                : Visibility.maintain(visible: false, child: label),
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(EnumProperty<ChatsView>("view", view))
      ..add(IntProperty("invites", invites))
      ..add(ObjectFlagProperty<ValueChanged<ChatsView>>.has("onPick", onPick));
  }
}

/// Subtle theme-colored count pill attached as a superscript badge on
/// `Recent ⌄` when invites are waiting. Tapping it opens the Invites view.
class InviteCount extends StatelessWidget {
  const new({
    required this.count,
    required this.onTap,
    this.compact = false,
    super.key,
  });
  final int count;
  final VoidCallback onTap;

  /// Compact superscript styling used when attached directly onto `Recent ⌄`.
  final bool compact;

  @override
  Widget build(BuildContext c) => Tooltip(
    message: count == 1 ? "1 invite" : "$count invites",
    child: Semantics(
      button: true,
      label: count == 1 ? "1 invite" : "$count invites",
      child: InkResponse(
        onTap: onTap,
        radius: compact ? 14 : 18,
        child: Padding(
          padding: compact
              ? const EdgeInsets.all(2)
              : const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: _ThemedPill(count, compact: compact),
        ),
      ),
    ),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IntProperty("count", count))
      ..add(FlagProperty("compact", value: compact, ifTrue: "compact"))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap));
  }
}

class _ThemedPill extends StatelessWidget {
  const new(this.count, {this.compact = false});
  final int count;
  final bool compact;

  @override
  Widget build(BuildContext c) {
    final ColorScheme cs = Theme.of(c).colorScheme;
    final size = compact ? 14.0 : 18.0;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: cs.primary,
        shape: const StadiumBorder(),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: size, minHeight: size),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: compact ? 3.5 : 5),
            child: Text(
              "$count",
              style: figures.copyWith(
                fontSize: compact ? 9.5 : 11,
                fontWeight: FontWeight.w700,
                color: cs.onPrimary,
                height: 1.05,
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
      ..add(IntProperty("count", count))
      ..add(FlagProperty("compact", value: compact, ifTrue: "compact"));
  }
}
