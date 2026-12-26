import "dart:convert";
import "dart:typed_data";
import "dart:ui" as ui;

import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/mark_color.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:material_ui/material_ui.dart";

/// A white picture with a square of [color] in the middle, as many logos are.
Future<String> _logo(Color color) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    ..drawColor(const Color(0xffffffff), BlendMode.src)
    ..drawRect(const Rect.fromLTWH(24, 24, 48, 48), Paint()..color = color);
  final ui.Image image = await recorder.endRecording().toImage(96, 96);
  final ByteData? png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return "image:${base64Encode(png!.buffer.asUint8List())}";
}

void main() {
  testWidgets("a chosen mark's own colour is the one that stands out", (
    t,
  ) async {
    await t.runAsync(() async {
      final session = MockLoom();
      final scope = ProviderContainer();
      addTearDown(scope.dispose);
      Future<Color?> of(String data) {
        final FutureProvider<Color?> provider = markColorProvider((
          session: session,
          data: data,
        ));
        scope.listen(provider, (_, _) {});
        return scope.read(provider.future);
      }

      expect(await of("symbol:57895:${0xffad325a}"), const Color(0xffad325a));
      const orange = Color(0xffff7a00);
      final Color found = (await of(await _logo(orange)))!;
      expect(
        HSVColor.fromColor(found).hue,
        closeTo(HSVColor.fromColor(orange).hue, 6),
      );
      // Nothing stands out in black on white, so the network's own is used.
      expect(await of(await _logo(const Color(0xff000000))), isNull);
      expect(await of("app:element"), isNull);
      await expectLater(of("image:%%%"), throwsFormatException);
    });
  });
}
