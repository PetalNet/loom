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
                  ? Badge(label: Text("$invites"))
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

/// Invites are waiting: an envelope with their count, beside the switcher
/// while it shows Recent. It jumps to the Invites view.
class InviteCount extends StatelessWidget {
  const new({required this.count, required this.onTap, super.key});
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext c) => IconButton(
    tooltip: count == 1 ? "1 invite" : "$count invites",
    onPressed: onTap,
    constraints: const BoxConstraints.tightFor(width: 40, height: 40),
    padding: EdgeInsets.zero,
    style: IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    icon: Badge(
      label: Text("$count"),
      child: Icon(Symbols.mail_rounded, size: 20, color: c.muted),
    ),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IntProperty("count", count))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap));
  }
}
