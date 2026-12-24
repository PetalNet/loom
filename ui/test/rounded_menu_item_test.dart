import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/app/theme.dart";
import "package:loom_ui_shell/src/components/rounded_menu_item.dart";
import "package:material_ui/material_ui.dart";

void main() {
  testWidgets("a menu item clips its pressed highlight to rounded corners", (
    t,
  ) async {
    String? picked;
    await t.pumpWidget(
      MaterialApp(
        theme: theme(night: true),
        home: Scaffold(
          body: PopupMenuButton<String>(
            tooltip: "More options",
            onSelected: (v) => picked = v,
            itemBuilder: (_) => const [
              RoundedMenuItem(
                value: "media",
                first: true,
                child: Text("Shared media"),
              ),
            ],
          ),
        ),
      ),
    );
    await t.tap(find.byTooltip("More options"));
    await t.pumpAndSettle();

    // The item's ink lands on the nearest Material above its InkWell.
    final Material ink = t.widget<Material>(
      find
          .ancestor(
            of: find.text("Shared media"),
            matching: find.byType(Material),
          )
          .first,
    );
    check(ink.type).equals(MaterialType.transparency);
    check(ink.borderRadius).equals(menuItemRadius(first: true));
    check(ink.clipBehavior).equals(Clip.antiAlias);

    await t.tap(find.text("Shared media"));
    await t.pumpAndSettle();
    check(picked).equals("media");
  });
}
