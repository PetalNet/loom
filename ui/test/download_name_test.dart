import "dart:async";
import "dart:convert";
import "dart:io";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/media/data/download_name.dart";
import "package:loom_ui_shell/src/features/media/data/save_photo.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:path_provider_platform_interface/path_provider_platform_interface.dart";

/// Answers each photo with its source's own bytes.
class _Photos extends MockLoom {
  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) async => utf8.encode(source);
}

class _Downloads extends PathProviderPlatform {
  new(this.path);
  final String path;

  @override
  Future<String?> getDownloadsPath() async => path;
}

void main() {
  test("attachment save names preserve extensions at the UTF-8 byte limit", () {
    final fit = "${"a" * 251}.pdf";
    check(downloadName(fit)).equals(fit);
    final String long = downloadName("${"📷" * 100}.jpeg");
    check(long).equals("${"📷" * 62}.jpeg");
    check(utf8.encode(long).length <= 255).isTrue();
    check(downloadName("a" * 260)).equals("a" * 255);
    check(downloadName(fit, copy: 12)).equals("${"a" * 246} (12).pdf");
  });

  testWidgets("photos of one name are saved side by side", (t) async {
    await t.runAsync(() async {
      final Directory dir = await Directory.systemTemp.createTemp();
      addTearDown(() => dir.deleteSync(recursive: true));
      final PathProviderPlatform real = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _Downloads(dir.path);
      addTearDown(() => PathProviderPlatform.instance = real);
      final session = _Photos();
      final List<String> said = [
        for (final source in ["one", "two", "three"])
          await savePhoto(
            session,
            MediaInfo(source: source, filename: "image.jpg"),
          ),
      ];
      check(said).deepEquals([
        "Saved image.jpg",
        "Saved image (1).jpg",
        "Saved image (2).jpg",
      ]);
      check([
        for (final name in ["image.jpg", "image (1).jpg", "image (2).jpg"])
          File("${dir.path}/$name").readAsStringSync(),
      ]).deepEquals(["one", "two", "three"]);
    });
  });
}
