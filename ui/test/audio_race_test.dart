import "dart:async";
import "dart:typed_data";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/media/presentation/audio_player.dart";
import "package:material_ui/material_ui.dart";

void main() {
  testWidgets("an older audio download cannot take over a newer tap", (
    t,
  ) async {
    final first = Completer<Uint8List>();
    final second = Completer<Uint8List>();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              AudioPlayerTile(mime: "audio/mp4", load: () => first.future),
              AudioPlayerTile(mime: "audio/mp4", load: () => second.future),
            ],
          ),
        ),
      ),
    );
    await t.tap(find.byTooltip("Play audio").first);
    await t.pump();
    await t.tap(find.byTooltip("Play audio").last);
    await t.pump();

    // A stale empty result must be discarded before validation or decoding.
    first.complete(Uint8List(0));
    await t.pump();
    check(find.byTooltip("Retry audio").evaluate().length).equals(0);
    check(find.byType(CircularProgressIndicator).evaluate().length).equals(1);

    second.complete(Uint8List(0));
    await t.pumpAndSettle();
    check(find.byTooltip("Retry audio").evaluate().length).equals(1);
    check(find.byTooltip("Play audio").evaluate().length).equals(1);
  });
}
