import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/photo.dart";
import "package:loom_ui_shell/src/components/small_image.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/media/application/media.dart";
import "package:loom_ui_shell/src/features/media/presentation/lightbox.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

import "black_png.dart";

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
    check(await resolve(t, SmallImage(blackPng(1000, 500), side: 100)))
        .equals((200, 100));
    check(await resolve(t, SmallImage(blackPng(500, 1000), side: 100)))
        .equals((100, 200));
    // Never made larger.
    check(await resolve(t, SmallImage(blackPng(40, 60), side: 100)))
        .equals((40, 60));
  });

  testWidgets("one with too many pixels is refused before it is decoded", (
    t,
  ) async {
    check(await resolve(t, SmallImage(blackPng(30000, 30000), side: 96)))
        .isA<PictureTooLarge>();
    check(await resolve(t, SmallImage(blackPng(5000, 5000), side: 96)))
        .isA<PictureTooLarge>();
    // A chat's tile may have more, a phone's 24 megapixels, and not what
    // the full view of one may: several tiles are decoded at once.
    check(await resolve(t, tileImage(blackPng(5712, 4284))))
        .equals((1600, 1200));
    check(await resolve(t, tileImage(blackPng(6200, 4200))))
        .isA<PictureTooLarge>();
  });

  test(
    "a picture's size is read as it is drawn, without decoding it",
    () async {
      check(await pictureSize(blackPng(30000, 30000))).equals((30000, 30000));
      // Stored 3 x 2 and marked as turned a quarter.
      final Uint8List turned = base64Decode(
        "/9j/4AAQSkZJRgABAQAAAQABAAD/4QAiRXhpZgAATU0AKgAAAAgAAQESAAMAAAABAAYA"
        "AAAAAAD/2wBDACgcHiMeGSgjISMtKygwPGRBPDc3PHtYXUlkkYCZlo+AjIqgtObDoKra"
        "rYqMyP/L2u71////m8H////6/+b9//j/wAALCAACAAMBAREA/8QAFAABAAAAAAAAAAAA"
        "AAAAAAAABf/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AFf/Z",
      );
      check(await pictureSize(turned)).equals((2, 3));
    },
  );

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  // The tile refuses such a picture and can still be tapped. What opens
  // decodes the picture whole, so it asks first as well.
  testWidgets("a full-size view says so instead of decoding a huge picture", (
    t,
  ) async {
    final session = _Sends(blackPng(30000, 30000));
    final photo = Event(
      id: "p",
      roomId: "!r:example.org",
      eventId: "p",
      body: "huge.png",
      time: DateTime(2026),
      delivery: Delivery.received,
      media: const MediaInfo(
        source: "huge",
        filename: "huge.png",
        mimetype: "image/png",
        width: 30000,
        height: 30000,
      ),
      sender: "@quill:example.org",
    );
    for (final Widget view in [
      Lightbox(
        session: session,
        items: [photo],
        initial: 0,
        sender: (_) => "Quill",
        avatar: (_) => const SizedBox(),
        network: (_) => Network.matrix,
        reacts: (_) => true,
        replies: (_) => true,
        onReply: (_) {},
        onReact: (_) {},
      ),
      Scaffold(
        body: SizedBox(
          width: 240,
          height: 240,
          child: MediaView(session: session, media: photo.media!),
        ),
      ),
    ]) {
      await t.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          child: MaterialApp(home: view),
        ),
      );
      await settle(t);
      if (view is Scaffold) {
        await t.tap(find.byType(MediaView));
        await settle(t);
      }
      check(find.text("This photo is too large to show.").evaluate())
          .isNotEmpty();
      check(
        find.byType(RawImage).evaluate().where((e) {
          return (e.widget as RawImage).image != null;
        }),
      ).isEmpty();
      check(t.widgetList<Image>(find.byType(Image)).map((i) => i.image))
          .every((image) => image.isA<SmallImage>());
    }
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
            session: _Sends(blackPng(5000, 5000)),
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
