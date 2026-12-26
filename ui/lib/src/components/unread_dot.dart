import "package:material_ui/material_ui.dart";

/// Something here is unread, where there is no room or need for a number.
class UnreadDot extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext c) => Semantics(
    label: "Unread",
    child: Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(
        color: Theme.of(c).colorScheme.primary,
        shape: BoxShape.circle,
      ),
    ),
  );
}
