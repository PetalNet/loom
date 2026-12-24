import "dart:typed_data";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart" hide expect;
import "package:loom_spike/src/rust/api/loom.dart";
import "package:loom_ui_shell/src/features/media/data/media_thumbnail.dart";

typedef _Call = ({String mime, bool video, String output, int w, int h});

void main() {
  final file = Uint8List(4000);
  final calls = <_Call>[];
  ThumbnailRenderer renders((Uint8List, int, int)? made) =>
      (
        bytes,
        mimetype,
        name, {
        required video,
        required output,
        required maxWidth,
        required maxHeight,
      }) async {
        calls.add((
          mime: mimetype,
          video: video,
          output: output,
          w: maxWidth,
          h: maxHeight,
        ));
        return made;
      };
  setUp(calls.clear);

  // #258: a sent video had no poster, so other clients drew a black tile.
  test("a video gets a JPEG poster inside the preview box", () async {
    final MediaThumbnail? poster = await mediaThumbnail(
      file,
      "video/mp4",
      "clip.mp4",
      width: 1920,
      height: 1080,
      render: renders((Uint8List(90), 800, 450)),
    );
    check(calls).single.equals((
      mime: "video/mp4",
      video: true,
      output: "image/jpeg",
      w: 800,
      h: 600,
    ));
    check(poster).isNotNull()
      ..has((t) => t.mimetype, "mimetype").equals("image/jpeg")
      ..has((t) => t.width, "width").equals(800)
      ..has((t) => t.height, "height").equals(450)
      ..has((t) => t.bytes.length, "bytes").equals(90);
  });

  test("a video keeps its poster even when the clip is tiny", () async {
    final MediaThumbnail? poster = await mediaThumbnail(
      Uint8List(10),
      "video/webm",
      "blink.webm",
      width: 64,
      height: 64,
      render: renders((Uint8List(90), 64, 64)),
    );
    check(poster).isNotNull();
  });

  test("a large photo gets a small copy, a small one does not", () async {
    final MediaThumbnail? large = await mediaThumbnail(
      file,
      "image/jpeg",
      "beach.jpg",
      width: 4000,
      height: 3000,
      render: renders((Uint8List(90), 800, 600)),
    );
    check(large).isNotNull().has((t) => t.width, "width").equals(800);
    final MediaThumbnail? small = await mediaThumbnail(
      file,
      "image/jpeg",
      "icon.jpg",
      width: 800,
      height: 600,
      render: renders((Uint8List(90), 800, 600)),
    );
    check(small).isNull();
    check(calls).length.equals(1);
  });

  test("formats that can be see-through keep a PNG preview", () {
    check(thumbnailMime("image/png")).equals("image/png");
    check(thumbnailMime("image/webp")).equals("image/png");
    check(thumbnailMime("image/gif")).equals("image/png");
    check(thumbnailMime("image/heic")).equals("image/jpeg");
    check(thumbnailMime("video/quicktime")).equals("image/jpeg");
  });

  test("files that are not pictures get no preview", () async {
    for (final mime in ["audio/mp4", "application/pdf", "image/svg+xml"]) {
      check(wantsThumbnail(mime, null, null)).isFalse();
    }
    check(wantsThumbnail("image/jpeg", null, null)).isTrue();
    check(
      await mediaThumbnail(
        file,
        "application/pdf",
        "notes.pdf",
        render: renders((Uint8List(90), 800, 600)),
      ),
    ).isNull();
    check(calls).isEmpty();
  });

  test("a preview that helps nobody is dropped", () async {
    Future<Object?> photo((Uint8List, int, int)? made) => mediaThumbnail(
      file,
      "image/jpeg",
      "beach.jpg",
      width: 4000,
      height: 3000,
      render: renders(made),
    );
    check(await photo(null)).isNull();
    check(await photo((Uint8List(0), 800, 600))).isNull();
    check(await photo((Uint8List(90), 0, 600))).isNull();
    // No smaller than the photo itself.
    check(await photo((Uint8List(4000), 800, 600))).isNull();
  });

  test("a failed or stuck render never blocks the send", () async {
    check(
      await mediaThumbnail(
        file,
        "video/mp4",
        "clip.mp4",
        render: (
          bytes,
          mimetype,
          name, {
          required video,
          required output,
          required maxWidth,
          required maxHeight,
        }) => throw StateError("decoder refused"),
      ),
    ).isNull();
    check(
      await mediaThumbnail(
        file,
        "video/mp4",
        "clip.mp4",
        limit: const Duration(milliseconds: 10),
        render: (
          bytes,
          mimetype,
          name, {
          required video,
          required output,
          required maxWidth,
          required maxHeight,
        }) => Future.delayed(const Duration(seconds: 2), () => null),
      ),
    ).isNull();
  });

  // No Android handler in tests: the send goes on without a preview.
  test("a platform without a renderer makes no preview", () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    check(
      await mediaThumbnail(file, "video/mp4", "clip.mp4", width: 4, height: 4),
    ).isNull();
  });
}
