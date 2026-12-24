import "dart:io";

import "package:checks/checks.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart" hide expect;
import "package:loom_ui_shell/src/features/media/data/media_thumbnail_native.dart";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel("dev.petalnet.loom/media_thumbnail");
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  // #258: the whole file was written with one blocking call while the send
  // was on screen. It now goes out in pieces, and must still arrive whole.
  test("the platform reads the whole file, which is then removed", () async {
    // Longer than one piece and not a whole number of them.
    final bytes = Uint8List.fromList([
      for (var i = 0; i < (5 << 19) + 7; i++) i % 251,
    ]);
    String? path;
    List<Object?>? arguments;
    var intact = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      arguments = call.arguments as List<Object?>;
      path = arguments!.first! as String;
      final Uint8List written = await File(path!).readAsBytes();
      intact =
          written.length == bytes.length &&
          Iterable<int>.generate(bytes.length)
              .every((i) => written[i] == bytes[i]);
      return [Uint8List(3), 800, 450];
    });
    final (Uint8List, int, int)? made = await renderThumbnail(
      bytes,
      "video/mp4",
      "walk/clip.mp4",
      video: true,
      output: "image/jpeg",
      maxWidth: 800,
      maxHeight: 600,
    );
    check(made).isNotNull()
      ..has((m) => m.$1.length, "bytes").equals(3)
      ..has((m) => m.$2, "width").equals(800)
      ..has((m) => m.$3, "height").equals(450);
    check(intact).isTrue();
    check(arguments!.sublist(1)).deepEquals([true, "image/jpeg", 800, 600]);
    // A name cannot climb out of the temporary folder.
    check(path!).endsWith("walk_clip.mp4");
    for (var i = 0; i < 50 && File(path!).existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    check(File(path!).existsSync()).isFalse();
  });

  test("a platform that cannot read the file gives no preview", () async {
    messenger.setMockMethodCallHandler(channel, (call) async => null);
    check(
      await renderThumbnail(
        Uint8List(10),
        "image/jpeg",
        "photo.jpg",
        video: false,
        output: "image/jpeg",
        maxWidth: 800,
        maxHeight: 600,
      ),
    ).isNull();
  });
}
