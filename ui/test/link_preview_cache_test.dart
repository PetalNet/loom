import "dart:async";
import "dart:typed_data";

import "package:checks/checks.dart";
import "package:clock/clock.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:http/http.dart" as http;
import "package:loom_ui_shell/src/features/media/application/media.dart";
import "package:loom_ui_shell/src/features/media/data/link_preview_cache.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/shared/storage.dart";
import "package:shared_preferences/shared_preferences.dart";

import "black_png.dart";

LinkPreview _preview(
  String url, {
  String? title = "A title",
  String? lookalike,
  Uint8List? image,
  Uint8List? icon,
}) => LinkPreview(
  url: Uri.parse(url),
  removed: const ["utm_source"],
  lookalike: lookalike,
  title: title,
  siteName: "A site",
  image: image,
  icon: icon,
);

class _Service extends MockLoom {
  LinkPreview? preview;
  bool offline = false;
  int asked = 0;

  @override
  Future<LinkPreview?> linkPreview({
    required http.Client client,
    required String url,
    String? shown,
  }) async {
    asked++;
    if (offline) throw http.ClientException("offline");
    return preview;
  }
}

/// #463: a preview shown once is there without a connection.
void main() {
  const link = "https://example.org/secret-path";
  late SharedPreferences prefs;
  final service = _Service();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    service
      ..offline = false
      ..asked = 0;
  });

  /// What a freshly started app shows for [link].
  Future<LinkPreview?> show() async {
    final container = ProviderContainer(
      overrides: [cacheStorageProvider.overrideWithValue(PrefsStorage(prefs))],
    );
    try {
      final LinkPreview? found = await container.read(
        linkPreviewProvider(service, link).future,
      );
      // It is kept after it is shown.
      await pumpEventQueue();
      return found;
    } finally {
      container.dispose();
    }
  }

  test("it comes back whole after a restart offline", () async {
    service.preview = _preview(
      "https://example.org/end",
      image: Uint8List.fromList([1, 2, 3]),
      icon: Uint8List.fromList([4, 5]),
    );
    await show();
    service.offline = true;
    for (final days in [0, 2]) {
      final LinkPreview? found = await withClock(
        Clock(() => DateTime.now().add(Duration(days: days))),
        show,
      );
      check(found).isNotNull()
        ..has((p) => "${p.url}", "url").equals("https://example.org/end")
        ..has((p) => p.removed, "removed").deepEquals(["utm_source"])
        ..has((p) => p.title, "title").equals("A title")
        ..has((p) => p.siteName, "site").equals("A site")
        ..has((p) => p.image, "image").isNotNull().deepEquals([1, 2, 3])
        ..has((p) => p.icon, "icon").isNotNull().deepEquals([4, 5]);
    }
    // Past the caches' two weeks it is gone.
    await check(
      withClock(
        Clock(() => DateTime.now().add(const Duration(days: 15))),
        show,
      ),
    ).throws<http.ClientException>();
  });

  test("after a day it asks again, and a new warning replaces it", () async {
    service.preview = _preview(link);
    await show();
    await show();
    check(service.asked).equals(1);
    service.preview = _preview(link, title: null, lookalike: "example.com");
    final later = Clock(() => DateTime.now().add(const Duration(hours: 25)));
    check((await withClock(later, show))?.lookalike).equals("example.com");
    service.offline = true;
    final LinkPreview? kept = await show();
    check(kept?.lookalike).equals("example.com");
    check(kept?.title).isNull();
    service
      ..offline = false
      ..preview = null;
    check(
      await withClock(
        Clock(() => DateTime.now().add(const Duration(days: 3))),
        show,
      ),
    ).isNull();
    check(prefs.getKeys()).length.equals(1);
  });

  test(
    "the oldest go when they no longer fit, and keys name no link",
    () async {
      final storage = PrefsStorage(prefs);
      LinkPreviewCache open() => LinkPreviewCache(storage, "@a:x", limit: 2500);
      final LinkPreviewCache cache = open();
      Future<void> keep(int n) => cache.write(
        "https://site$n.example",
        null,
        _preview("https://site$n.example", title: "t" * 700),
      );
      // At once, as in a chat full of links.
      await [for (var n = 0; n < 5; n++) keep(n)].wait;
      Future<List<int>> kept() async {
        final LinkPreviewCache again = open();
        return [
          for (var n = 0; n < 5; n++)
            if (await again.read("https://site$n.example", null) != null) n,
        ];
      }

      check(await kept()).deepEquals([3, 4]);
      // Two previews and their list.
      check(prefs.getKeys()).length.equals(3);
      check(prefs.getKeys().where((k) => k.contains("example"))).isEmpty();
      // Renewed, 3 outlives 4.
      await keep(3);
      await keep(0);
      check(await kept()).deepEquals([0, 3]);
    },
  );

  test("a large picture is scaled, or left out", () async {
    final storage = PrefsStorage(prefs);
    final large = Uint8List(1 << 20);
    for (final (scaled, expected) in [(500, 500), (null, null)]) {
      final cache = LinkPreviewCache(
        storage,
        "@a:x",
        render: (
          bytes,
          mime,
          name, {
          required video,
          required output,
          required maxWidth,
          required maxHeight,
        }) async => scaled == null ? null : (Uint8List(scaled), 688, 360),
      );
      await cache.write(link, null, _preview(link, image: large));
      final LinkPreview kept = (await cache.read(link, null))!.preview;
      check(kept.image?.length).equals(expected);
      check(kept.title).equals("A title");
    }
  });

  // Scaling decodes the picture first, and any site can link to one.
  test("a picture too large to decode is left out unscaled", () async {
    var scaled = 0;
    final cache = LinkPreviewCache(
      PrefsStorage(prefs),
      "@a:x",
      render:
          (
            bytes,
            mime,
            name, {
            required video,
            required output,
            required maxWidth,
            required maxHeight,
          }) async {
            scaled++;
            return (Uint8List(500), 688, 360);
          },
    );
    final huge = Uint8List.fromList([
      ...blackPng(30000, 30000),
      ...Uint8List(64 << 10),
    ]);
    await cache.write(link, null, _preview(link, image: huge));
    final LinkPreview kept = (await cache.read(link, null))!.preview;
    check(kept.image).isNull();
    check(kept.title).equals("A title");
    check(scaled).equals(0);
  });
}
