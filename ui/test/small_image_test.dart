import "dart:async";
import "dart:convert";
import "dart:io";
import "dart:typed_data";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/photo.dart";
import "package:loom_ui_shell/src/components/small_image.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:material_ui/material_ui.dart";

// Anyone can set any file as their photo. A few kilobytes can hold a picture
// that takes gigabytes to decode, so its size is asked of the decoder itself
// before any pixel is decoded (#118).
void main() {
  /// The size [image] decodes to, or the error that kept it from decoding.
  Future<Object> resolve(WidgetTester t, ImageProvider image) async =>
      (await t.runAsync(() async {
        final done = Completer<Object>();
        image
            .resolve(ImageConfiguration.empty)
            .addListener(
              ImageStreamListener((info, _) {
                done.complete((info.image.width, info.image.height));
                info.dispose();
              }, onError: (e, _) => done.complete(e)),
            );
        return await done.future;
      }))!;

  testWidgets("a picture is decoded no larger than it is shown", (t) async {
    check(await resolve(t, SmallImage(_png(1000, 500), side: 100)))
        .equals((200, 100));
    check(await resolve(t, SmallImage(_png(500, 1000), side: 100)))
        .equals((100, 200));
    // Never made larger.
    check(await resolve(t, SmallImage(_png(40, 60), side: 100)))
        .equals((40, 60));
  });

  testWidgets("one with too many pixels is refused before it is decoded", (
    t,
  ) async {
    check(await resolve(t, SmallImage(_png(30000, 30000), side: 96)))
        .isA<PictureTooLarge>();
    // A chat's photo may have more, and still not any number.
    check(await resolve(t, SmallImage(_png(5000, 5000), side: 96)))
        .isA<PictureTooLarge>();
    check(
      await resolve(
        t,
        SmallImage(_png(5000, 5000), side: 96, most: photoPixels),
      ),
    ).equals((96, 96));
  });

  // Its header says 1x1; its one frame says 65535x65535.
  testWidgets("a GIF with a frame larger than its canvas stays small", (
    t,
  ) async {
    final gif = Uint8List.fromList([
      ...ascii.encode("GIF89a"),
      ...[1, 0, 1, 0, 0x80, 0, 0, 0, 0, 0, 255, 255, 255],
      ...[0x2c, 0, 0, 0, 0, 0xff, 0xff, 0xff, 0xff, 0],
      ...[2, 2, 0x44, 1, 0, 0x3b],
    ]);
    final Object got = await resolve(t, SmallImage(gif, side: 96));
    if (got case (final int width, final int height)) {
      check(width * height).isLessOrEqual(facePixels);
    } else {
      check(got).isA<Exception>();
    }
  });

  testWidgets("a face with too many pixels keeps its initial", (t) async {
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: MatrixPhoto(
            session: _Sends(_png(5000, 5000)),
            source: "a",
            size: 28,
            fallback: const Text("Q"),
          ),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump(const Duration(milliseconds: 300));
    }
    check(find.text("Q").evaluate()).isNotEmpty();
    check(find.byType(RawImage).evaluate()).isEmpty();
    check(t.widgetList<Image>(find.byType(Image)).map((i) => i.image))
        .every((image) => image.isA<SmallImage>());
  });
}

class _Sends extends MockLoom {
  new(this.bytes);
  final Uint8List bytes;
  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) async => bytes;
}

/// A black [width] by [height] PNG, one bit a pixel. A huge one ends early:
/// nothing may read that far.
Uint8List _png(int width, int height) {
  Uint8List be32(int n) => (ByteData(4)..setUint32(0, n)).buffer.asUint8List();
  int crc(List<int> data) {
    var c = 0xffffffff;
    for (final byte in data) {
      c ^= byte;
      for (var k = 0; k < 8; k++) {
        c = c.isOdd ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
      }
    }
    return c ^ 0xffffffff;
  }

  List<int> chunk(String kind, List<int> data) {
    final List<int> body = [...ascii.encode(kind), ...data];
    return [...be32(data.length), ...body, ...be32(crc(body))];
  }

  return Uint8List.fromList([
    ...[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a],
    ...chunk("IHDR", [...be32(width), ...be32(height), 1, 0, 0, 0, 0]),
    ...chunk(
      "IDAT",
      zlib.encode(
        Uint8List((1 + (width + 7) ~/ 8) * (height > 9000 ? 1 : height)),
      ),
    ),
    ...chunk("IEND", const []),
  ]);
}
