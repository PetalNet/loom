import "dart:convert";
import "dart:typed_data";

import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:image_picker/image_picker.dart" show XFile;
import "package:loom_ui_shell/src/components/small_image.dart";
import "package:loom_ui_shell/src/features/composer/presentation/attach_panel.dart";
import "package:loom_ui_shell/src/features/media/data/staged_drafts.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

void main() {
  testWidgets(
    "restored memory picks preview their own bytes and review independently of remove",
    (t) async {
      final Uint8List png = base64Decode(
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==",
      );
      final restored = XFile.fromData(
        png,
        path: "restored.png",
        mimeType: "image/png",
      );
      final document = XFile.fromData(
        Uint8List(4),
        path: "notes.pdf",
        mimeType: "application/pdf",
      );
      final video = XFile.fromData(Uint8List(4), path: "clip.mp4");
      final removed = <DraftPick>[];
      var reviews = 0;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StagedPicks(
              picks: [restored, document, video].map(newPick).toList(),
              onRemove: removed.add,
              onReview: () => reviews++,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final thumb = t.widget<Image>(find.byType(Image)).image as SmallImage;
      check(thumb.bytes).deepEquals(png);
      check(find.byIcon(Symbols.description_rounded)).findsOne();
      check(find.byIcon(Symbols.play_circle_rounded)).findsOne();
      await t.tap(find.byTooltip("Review attachments"));
      check(reviews).equals(1);
      check(removed).isEmpty();
      await t.tap(find.byTooltip("Remove notes.pdf"));
      check(removed.single.file).equals(document);
      check(reviews).equals(1);
    },
  );

  testWidgets("review control is optional", (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StagedPicks(
            picks: [newPick(XFile.fromData(Uint8List(1), path: "other.bin"))],
            onRemove: (_) {},
          ),
        ),
      ),
    );
    check(find.byTooltip("Review attachments")).findsNothing();
    check(find.byIcon(Symbols.description_rounded)).findsOne();
  });
}
