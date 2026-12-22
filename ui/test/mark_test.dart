import "package:checks/checks.dart";
import "package:flutter_svg/flutter_svg.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/app/theme.dart";
import "package:loom_ui_shell/src/components/network_mark.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

void main() {
  Future<String?> badge(WidgetTester t, {required bool night}) async {
    await t.pumpWidget(
      MaterialApp(
        theme: theme(night: night),
        home: const Mark(Network.matrix),
      ),
    );
    // MaterialApp animates between themes.
    await t.pumpAndSettle();
    final loader = t.widget<SvgPicture>(find.byType(SvgPicture)).bytesLoader;
    return (loader as SvgAssetLoader).assetName;
  }

  testWidgets("the Matrix badge follows the theme", (t) async {
    check(await badge(t, night: false)).equals("assets/badges/matrix.svg");
    check(await badge(t, night: true)).equals("assets/badges/matrix-dark.svg");
  });
}
