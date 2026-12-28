import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/components/jpeg_scale.dart";
import "package:loom_ui_shell/src/components/photo.dart";
import "package:loom_ui_shell/src/components/small_image.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/message_parts.dart";
import "package:loom_ui_shell/src/features/media/application/media.dart";
import "package:loom_ui_shell/src/features/media/presentation/lightbox.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

import "black_png.dart";
import "grey_jpeg.dart";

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

  // A phone's 108 and 200 megapixels, which the decoder makes smaller as it
  // reads them.
  testWidgets("a photo larger than that is decoded at a reduced size", (
    t,
  ) async {
    final Uint8List photo = greyJpeg(12000, 9000);
    check(await resolve(t, tileImage(photo))).equals((1600, 1200));
    check(await resolve(t, SmallImage(photo, side: 256))).equals((341, 256));
    // However large the tile, no more is decoded than it may have.
    check(await resolve(t, SmallImage(photo, side: 9000, most: tilePixels)))
        .equals((4500, 3375));
    check(await t.runAsync(() => fullViewEighths(photo))).equals(4);
    check(await resolve(t, fullImage(photo, 4))).equals((6000, 4500));
    check(await t.runAsync(() => fullViewEighths(greyJpeg(16320, 12240))))
        .equals(3);
    // One the full view may have whole is not reduced.
    check(await t.runAsync(() => fullViewEighths(greyJpeg(8000, 6000))))
        .equals(8);
    for (final Uint8List refused in [
      greyJpeg(12000, 9000, progressive: true),
      greyJpeg(20000, 20000),
      blackPng(12000, 9000),
    ]) {
      final Object? said = await t.runAsync(() async {
        try {
          return await fullViewEighths(refused);
        } on PictureTooLarge catch (e) {
          return e;
        }
      });
      check(said).isA<PictureTooLarge>();
      check(await resolve(t, tileImage(refused))).isA<PictureTooLarge>();
    }
  });

  test("only a JPEG with one plain scan is decoded at a reduced size", () {
    final Uint8List plain = greyJpeg(64, 64);
    check(decodesReduced(plain)).isTrue();
    check(decodesReduced(greyJpeg(64, 64, progressive: true))).isFalse();
    check(decodesReduced(blackPng(64, 64))).isFalse();
    check(decodesReduced(Uint8List(0))).isFalse();
    for (var end = 0; end < plain.length - 300; end++) {
      // Cut off anywhere: no error, whatever the answer.
      decodesReduced(Uint8List.sublistView(plain, 0, end));
    }
    // A scan with fewer colours than the frame: the rest come in others.
    final int frame = _find(plain, 0xc0);
    final colours = Uint8List.fromList(plain)..[frame + 9] = 3;
    check(decodesReduced(colours)).isFalse();
    // Two frames, of which a decoder could take either.
    final int length = plain[frame + 3] + 2;
    check(
      decodesReduced(
        Uint8List.fromList([
          ...plain.sublist(0, frame + length),
          ...plain.sublist(frame),
        ]),
      ),
    ).isFalse();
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

  /// A picture that has been decoded.
  final Finder decoded = find.byWidgetPredicate(
    (w) => w is RawImage && w.image != null,
  );

  /// Lets a page open, then waits for all of [shown]: a decode takes as long
  /// as the machine is busy.
  Future<void> settle(WidgetTester t, [List<Finder> shown = const []]) async {
    bool waiting() => shown.any((f) => f.evaluate().isEmpty);
    for (var i = 0; i < 10 || (i < 1000 && waiting()); i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Event photo(String name, int width, int height, {String? thumbnail}) => Event(
    id: "p",
    roomId: "!r:example.org",
    eventId: "p",
    body: name,
    time: DateTime(2026),
    delivery: Delivery.received,
    media: MediaInfo(
      source: "whole",
      filename: name,
      mimetype: name.endsWith("png") ? "image/png" : "image/jpeg",
      width: width,
      height: height,
      thumbnail: thumbnail,
    ),
    sender: "@quill:example.org",
  );

  /// Opens [photo] in the lightbox, by itself and by a tap on its tile, and
  /// has [see] look at each once it has [shown].
  Future<void> inBothViews(
    WidgetTester t,
    MockLoom session,
    Event photo,
    List<Finder> shown,
    void Function() see,
  ) async {
    final lightbox = Lightbox(
      items: [photo],
      initial: 0,
      sender: (_) => "Quill",
      avatar: (_) => const SizedBox(),
      arrival: (_) => (through: "Matrix", how: "Sent directly"),
      reacts: (_) => true,
      replies: (_) => true,
      onReply: (_) {},
      onReact: (_) {},
    );
    for (final Widget view in [
      lightbox,
      Scaffold(
        body: SizedBox(
          width: 240,
          height: 240,
          child: Builder(
            builder: (c) => MediaView(
              media: photo.media!,
              onOpen: () =>
                  Navigator.of(c)
                      .push(MaterialPageRoute<void>(builder: (_) => lightbox)),
            ),
          ),
        ),
      ),
    ]) {
      await t.pumpWidget(
        ProviderScope(
          overrides: [accountProvider.overrideWithBuild((_, _) => session)],
          key: UniqueKey(),
          child: MaterialApp(home: view),
        ),
      );
      await settle(t, view is Scaffold ? const [] : shown);
      if (view is Scaffold) {
        await t.tap(find.byType(MediaView));
        await settle(t, shown);
        check(find.byType(MediaView).evaluate()).isEmpty();
      }
      see();
    }
  }

  // The tile refuses such a picture and can still be tapped. What opens
  // decodes the picture whole, so it asks first as well.
  testWidgets("a full-size view says so instead of decoding a huge picture", (
    t,
  ) async {
    final Finder refusal = find.text(
      "Too large to show in full. Save it to open it.",
    );
    await inBothViews(
      t,
      _Sends(blackPng(30000, 30000), thumbnail: blackPng(80, 80)),
      photo("huge.png", 30000, 30000, thumbnail: "small"),
      [refusal, decoded],
      () {
        check(refusal.evaluate()).isNotEmpty();
        check(
          find.text("Save").evaluate().length +
              find.byTooltip("Save").evaluate().length,
        ).equals(1);
        // Its thumbnail, and nothing else, is decoded.
        check(
          t
              .widgetList<RawImage>(find.byType(RawImage))
              .map((i) => i.image?.width)
              .nonNulls
              .toSet(),
        ).deepEquals({80});
        check(t.widgetList<Image>(find.byType(Image)).map((i) => i.image))
            .every((image) => image.isA<SmallImage>());
      },
    );
  });

  // No thumbnail either: the server made none, and the original is more than
  // the core takes in its place.
  testWidgets("a tap opens a phone's largest photo, whose tile has none", (
    t,
  ) async {
    await inBothViews(
      t,
      _Sends(greyJpeg(12000, 9000)),
      photo("phone.jpg", 12000, 9000),
      [decoded],
      () {
        check(find.textContaining("Too large").evaluate()).isEmpty();
        check(
          t
              .widgetList<RawImage>(find.byType(RawImage))
              .map((i) => i.image?.width),
        ).contains(6000);
      },
    );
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
        overrides: [
          accountProvider.overrideWithBuild(
            (_, _) => _Sends(blackPng(5000, 5000)),
          ),
        ],
        child: const MaterialApp(
          home: MatrixPhoto(source: "a", size: 28, fallback: Text("Q")),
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

/// Where the segment [marker] starts.
int _find(Uint8List jpeg, int marker) {
  var i = 2;
  while (jpeg[i + 1] != marker) {
    i += 2 + (jpeg[i + 2] << 8 | jpeg[i + 3]);
  }
  return i;
}

/// A server that scales nothing: a tile gets what the core says then, unless
/// the sender made a [thumbnail] or [bytes] are a face's.
class _Sends extends MockLoom {
  new(this.bytes, {this.thumbnail});
  final Uint8List bytes;
  final Uint8List? thumbnail;
  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) async {
    if (source == "small") return thumbnail!;
    if (source == "whole" && width != null) {
      throw Exception(
        "media: too large, with nothing to load in place of a thumbnail",
      );
    }
    return bytes;
  }
}
