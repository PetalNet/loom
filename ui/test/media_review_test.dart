import "dart:convert";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:image_picker/image_picker.dart" show XFile;
import "package:loom_ui_shell/src/features/media/data/staged_drafts.dart";
import "package:loom_ui_shell/src/features/media/presentation/review.dart";
import "package:material_ui/material_ui.dart";

void main() {
  final photo = XFile.fromData(
    base64Decode(
      "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==",
    ),
    mimeType: "image/png",
  );
  final video = XFile.fromData(Uint8List(1), mimeType: "video/mp4");
  final pdf = XFile("plan.pdf");
  final List<ReviewPick> picks = [
    newPick(photo, caption: "One"),
    newPick(video, caption: "Two"),
    newPick(pdf),
  ];

  testWidgets("dragging the handle moves the file together with its caption", (
    t,
  ) async {
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
    final Future<List<ReviewPick>?> result = reviewMedia(
      t.element(find.byType(Scaffold)),
      picks,
    );
    await t.pumpAndSettle();
    final Finder handles = find.byType(ReorderableDragStartListener);
    final Offset start = t.getCenter(handles.first);
    final Offset end = t.getCenter(handles.last);
    final TestGesture drag = await t.startGesture(start);
    await t.pump();
    for (var step = 1; step <= 16; step++) {
      await drag.moveTo(Offset.lerp(start, end, step / 16)!);
      await t.pump(const Duration(milliseconds: 32));
    }
    await t.pump(const Duration(milliseconds: 500));
    await drag.up();
    await t.pumpAndSettle();
    await t.tap(find.text("Done"));
    await t.pumpAndSettle();
    final List<ReviewPick> changed = (await result)!;
    check(changed.map((x) => x.caption)).deepEquals(["Two", "", "One"]);
    check(changed.last).equals(picks.first);
  });

  testWidgets("narrow split-screen still allows reordering", (t) async {
    t.view.physicalSize = const Size(220, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
    final Future<List<ReviewPick>?> result = reviewMedia(
      t.element(find.byType(Scaffold)),
      picks,
    );
    await t.pumpAndSettle();
    check(t.takeException()).isNull();
    await t.tap(find.byTooltip("Move Photo down"));
    await t.pumpAndSettle();
    await t.tap(find.text("Done"));
    await t.pumpAndSettle();
    check((await result)!.map((x) => x.file)).deepEquals([video, photo, pdf]);
  });

  for (final cancel in [false, true]) {
    testWidgets("order, captions and in-memory previews, cancel=$cancel", (
      t,
    ) async {
      t.view.physicalSize = const Size(320, 720);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
      final Future<List<ReviewPick>?> result = reviewMedia(
        t.element(find.byType(Scaffold)),
        picks,
      );
      await t.pumpAndSettle();
      check(find.byType(Image).evaluate().length).equals(1);
      await t.enterText(find.byType(TextField).first, "Edited");
      await t.tap(find.byTooltip("Move Photo down"));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip("Move plan.pdf up"));
      await t.pumpAndSettle();
      await t.tap(find.text(cancel ? "Cancel" : "Done"));
      await t.pumpAndSettle();
      final List<ReviewPick>? changed = await result;
      if (cancel) {
        check(changed).isNull();
      } else {
        check(changed!.map((x) => x.caption)).deepEquals(["Two", "", "Edited"]);
        check(changed.map((x) => x.file)).deepEquals([video, pdf, photo]);
      }
      check(picks.first.caption).equals("One");
    });
  }
}
