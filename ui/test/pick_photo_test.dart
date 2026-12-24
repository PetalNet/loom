import "dart:convert";
import "dart:io";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/components/pick_photo.dart";
import "package:material_ui/material_ui.dart";

/// A 1 by 1 PNG.
final Uint8List _png = base64Decode(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwAD"
  "hgGAWjR9awAAAABJRU5ErkJggg==",
);

void main() {
  const channel = MethodChannel("plugins.flutter.io/image_picker");

  /// Picks a file holding [bytes]; answers the dialog, if one opens, with
  /// [answer]. Also gives what the picker was asked for.
  Future<({Uint8List? bytes, String? wrong, Map<Object?, Object?> asked})> pick(
    WidgetTester t,
    Uint8List bytes, {
    String? answer,
  }) async {
    final Directory folder = Directory.systemTemp.createTempSync("loom-photo");
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File("${folder.path}/picked")..writeAsBytesSync(bytes);
    Map<Object?, Object?>? asked;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      asked = call.arguments as Map<Object?, Object?>;
      return file.path;
    });
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await t.pumpWidget(const MaterialApp(home: Scaffold()));
    ({Uint8List? bytes, String? wrong})? got;
    await t.runAsync(() async {
      final Future<({Uint8List? bytes, String? wrong})> done = t
          .element(find.byType(Scaffold))
          .pickPhoto(note: "Everyone in the chat sees it.")
          .then((r) => got = r);
      for (var i = 0; i < 100 && got == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await t.pump(const Duration(milliseconds: 100));
        if (answer != null && find.text(answer).evaluate().isNotEmpty) {
          await t.tap(find.text(answer));
          await t.pump(const Duration(milliseconds: 100));
        }
      }
      await done;
    });
    await t.pumpAndSettle();
    return (bytes: got!.bytes, wrong: got!.wrong, asked: asked!);
  }

  testWidgets("a photo is shown for a yes, and its metadata is not asked for", (
    t,
  ) async {
    final ({Map<Object?, Object?> asked, Uint8List? bytes, String? wrong}) got =
        await pick(t, _png, answer: "Use photo");
    check(got.wrong).isNull();
    check(got.bytes).isNotNull().deepEquals(_png);
    check(got.asked["requestFullMetadata"]).equals(false);
  });

  testWidgets("backing out uses nothing and says nothing", (t) async {
    final ({Map<Object?, Object?> asked, Uint8List? bytes, String? wrong}) got =
        await pick(t, _png, answer: "Cancel");
    check(got.bytes).isNull();
    check(got.wrong).isNull();
  });

  testWidgets("a file that is not a small JPEG or PNG says why", (t) async {
    check(
      (await pick(t, Uint8List.fromList(utf8.encode("GIF89a made-up")))).wrong,
    ).equals("Choose a JPEG or PNG image.");
    check((await pick(t, Uint8List(5 * 1024 * 1024 + 1))).wrong)
        .equals("Choose a JPEG or PNG up to 5 MiB.");
  });
}
