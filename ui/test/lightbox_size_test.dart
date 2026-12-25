import "dart:async";
import "dart:typed_data";
import "dart:ui" as ui;

import "package:checks/checks.dart";
import "package:flutter/foundation.dart";
import "package:flutter/gestures.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/media/presentation/lightbox.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/shared/page_swipe_stub.dart";
import "package:material_ui/material_ui.dart";

import "player_fake.dart";

/// A solid w×h PNG, with a pHYs chunk for [dpi] when given.
Future<Uint8List> _png(int w, int h, {int? dpi}) async {
  final rec = ui.PictureRecorder();
  ui.Canvas(rec).drawRect(
    Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    Paint()..color = const Color(0xff3366cc),
  );
  final ui.Image image = await rec.endRecording().toImage(w, h);
  final Uint8List png = (await image.toByteData(
    format: ui.ImageByteFormat.png,
  ))!.buffer.asUint8List();
  if (dpi == null) return png;
  final int perMetre = (dpi / .0254).round();
  final data = ByteData(9)
    ..setUint32(0, perMetre)
    ..setUint32(4, perMetre)
    ..setUint8(8, 1);
  final List<int> body = [...ascii("pHYs"), ...data.buffer.asUint8List()];
  final chunk = BytesBuilder()
    ..add((ByteData(4)..setUint32(0, 9)).buffer.asUint8List())
    ..add(body)
    ..add((ByteData(4)..setUint32(0, _crc(body))).buffer.asUint8List());
  // Right after IHDR (8-byte signature + 25-byte IHDR chunk).
  return Uint8List.fromList([
    ...png.sublist(0, 33),
    ...chunk.toBytes(),
    ...png.sublist(33),
  ]);
}

List<int> ascii(String s) => s.codeUnits;

int _crc(List<int> bytes) {
  var c = 0xffffffff;
  for (final b in bytes) {
    c ^= b;
    for (var k = 0; k < 8; k++) {
      c = c & 1 == 1 ? 0xedb88320 ^ (c >> 1) : c >> 1;
    }
  }
  return c ^ 0xffffffff;
}

class _Bytes extends MockLoom {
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

/// Opens [png], whose sender said it is [w] by [h], or nothing.
Future<Size> _shown(
  WidgetTester t,
  Uint8List png,
  int? w,
  int? h, {
  double dpr = 1,
  Size viewport = const Size(1200, 900),
  bool multiple = false,
  bool clip = false,
  String filename = "shot.png",
}) async {
  t.view.devicePixelRatio = dpr;
  t.view.physicalSize = viewport * dpr;
  addTearDown(t.view.reset);
  Event photo(String id, {String type = "image/png"}) => Event(
    id: id,
    roomId: "!r:x",
    eventId: id,
    body: "shot.png",
    time: DateTime(2026),
    delivery: Delivery.received,
    // The lightbox caches bytes by source, so each image needs its own.
    media: MediaInfo(
      source: "$id$w×$h@$dpr",
      filename: filename,
      mimetype: type,
      width: w,
      height: h,
    ),
    sender: "@a:x",
    readers: [],
    reactions: {},
    myReactions: {},
    tapbacks: {},
  );
  await t.runAsync(() async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => _Bytes(png))],
        child: MaterialApp(
          home: Lightbox(
            items: [
              photo("p"),
              if (multiple) photo("q"),
              if (clip) photo("v", type: "video/mp4"),
            ],
            initial: 0,
            sender: (_) => "A",
            avatar: (_) => const SizedBox(),
            arrival: (_) => (through: "Matrix", how: "Sent directly"),
            reacts: (_) => true,
            replies: (_) => true,
            onReply: (_) {},
            onReact: (_) {},
          ),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await t.pump();
    }
  });
  await t.pump();
  // On screen, after the FittedBox scales it.
  return t.getRect(find.byType(Image).first).size;
}

class _Player extends FakePlayer {
  @override
  Widget buildView(int playerId) => const SizedBox();
}

void main() {
  // Leave room for all four buttons even with the test runner's Ahem font.
  const androidViewport = Size(540, 800);

  test("a PNG's declared density becomes its scale", () async {
    final Uint8List retina = await _png(4, 4, dpi: 144);
    check(declaredScale(retina)).equals(2);
    check(declaredScale(await _png(4, 4, dpi: 72))).equals(1);
    check(declaredScale(await _png(4, 4))).isNull();
    check(declaredScale(Uint8List.fromList([0xff, 0xd8, 0xff, 0xe0]))).isNull();
    // No declaration: one image pixel is one device pixel.
    check(imageScale(await _png(4, 4), 3)).equals(3);
    check(imageScale(retina, 3)).equals(2);
  });

  test("an @2x source hint is a fallback for missing PNG density", () async {
    final Uint8List png = await _png(4, 4);
    check(imageScale(png, 3, source: "https://example.org/shot%402x.png?key=1"))
        .equals(2);
    check(
      imageScale(png, 3, source: "https://example.org/shot.png?key=@2x.png"),
    ).equals(3);
    check(imageScale(await _png(4, 4, dpi: 216), 1, filename: "shot@2x.png"))
        .equals(3);
  });

  test("invalid UTF-8 in a source hint falls back to device density", () {
    check(imageScale(Uint8List(0), 3, source: "https://example.org/%FF.png"))
        .equals(3);
  });

  testWidgets("a small image opens at its natural size, not upscaled", (
    t,
  ) async {
    final Uint8List? png = await t.runAsync(() => _png(200, 150));
    check(await _shown(t, png!, 200, 150)).equals(const Size(200, 150));
  });

  testWidgets("a 2x screenshot on a 2x display shows at its 1x size", (
    t,
  ) async {
    final Uint8List? png = await t.runAsync(() => _png(400, 800, dpi: 144));
    check(await _shown(t, png!, 400, 800, dpr: 2)).equals(const Size(200, 400));
  });

  testWidgets("a tall screenshot narrower than the page is not stretched", (
    t,
  ) async {
    final Uint8List? png = await t.runAsync(() => _png(300, 900));
    final ui.Size size = await _shown(t, png!, 300, 900);
    check(size.width).equals(300);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS}));

  testWidgets("a large image shrinks only enough to fit, without cropping", (
    t,
  ) async {
    // Between the 64 dp header and the 88 dp the action pill takes.
    final Uint8List? png = await t.runAsync(() => _png(1800, 1600));
    check(await _shown(t, png!, 1800, 1600)).equals(const Size(841.5, 748));
  });

  testWidgets("a photo is fitted between the controls, never under them", (
    t,
  ) async {
    final Uint8List? png = await t.runAsync(() => _png(1600, 2400));
    await _shown(t, png!, 1600, 2400, multiple: true);
    final ui.Rect photo = t.getRect(find.byType(Image).first);
    final ui.Rect header = t.getRect(find.byTooltip("Close"));
    final ui.Rect strip = t.getRect(find.byType(ListView));
    check(photo.top).isGreaterOrEqual(header.bottom);
    check(photo.bottom).isLessOrEqual(strip.top);
    // Whole, at its own shape.
    check(photo.width / photo.height).isCloseTo(1600 / 2400, .001);
  });

  testWidgets("a wide strip of code is whole and clear of the controls", (
    t,
  ) async {
    // The 780×232 screenshot from the report, as image two of two.
    final Uint8List? png = await t.runAsync(() => _png(780, 232));
    final ui.Size size = await _shown(t, png!, 780, 232, multiple: true);
    check(size).equals(const Size(780, 232));
    final ui.Rect photo = t.getRect(find.byType(Image).first);
    check(photo.left).isGreaterOrEqual(0);
    check(photo.right).isLessOrEqual(1200);
    check(photo.bottom).isLessOrEqual(t.getRect(find.byType(ListView)).top);
  });

  testWidgets("a long screenshot rests clear of the controls at both ends", (
    t,
  ) async {
    final Uint8List? png = await t.runAsync(() => _png(300, 2000));
    await _shown(t, png!, 300, 2000, multiple: true);
    final Finder photo = find.byType(Image).first;
    check(t.getRect(photo).top).equals(64);
    await t.dragFrom(const Offset(600, 450), const Offset(0, -3000));
    await t.pumpAndSettle();
    check(t.getRect(photo).bottom).equals(900 - 164);
  });

  testWidgets("a pinch zooms the photo while one finger stays still", (
    t,
  ) async {
    final Uint8List? png = await t.runAsync(() => _png(400, 300));
    await _shown(t, png!, 400, 300, multiple: true);
    for (final across in [const Offset(1, 0), const Offset(0, 1)]) {
      final Offset thumb = t.getCenter(find.byType(Image).first);
      final TestGesture still = await t.startGesture(thumb, pointer: 1);
      final TestGesture moving = await t.startGesture(
        thumb + across * 100,
        pointer: 2,
      );
      Future<void> spread(double by) async {
        for (var i = 0; i < 20; i++) {
          await t.pump(const Duration(milliseconds: 16));
          await moving.moveBy(across * (by / 20));
        }
        await t.pump();
      }

      await spread(100);
      expect(find.textContaining("×"), findsOneWidget);
      await spread(-140);
      expect(find.textContaining("×"), findsNothing);
      await still.up();
      await moving.up();
      await t.pumpAndSettle();
    }
    // One finger still swipes to the next photo.
    await t.fling(find.byType(PageView), const Offset(-400, 0), 1500);
    await t.pumpAndSettle();
    expect(find.textContaining("2 of 2"), findsOneWidget);
  });

  testWidgets("Android opens portrait screenshots at natural size", (t) async {
    final Uint8List? png = await t.runAsync(() => _png(360, 800));
    final ui.Size size = await _shown(
      t,
      png!,
      360,
      800,
      dpr: 3,
      viewport: androidViewport,
    );
    check(size.width).equals(120);
    check(size.height).isCloseTo(800 / 3, .001);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets("Android honors the @2x filename on a 3x screen", (t) async {
    final Uint8List? png = await t.runAsync(() => _png(360, 760));
    check(await _shown(t, png!, 360, 760, dpr: 3, filename: "shot@2x.png"))
        .equals(const Size(180, 380));
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets("one Android tap hides all photo controls and one shows them", (
    t,
  ) async {
    final Uint8List? png = await t.runAsync(() => _png(360, 760));
    final ui.Size size = await _shown(
      t,
      png!,
      360,
      760,
      dpr: 3,
      viewport: androidViewport,
      multiple: true,
    );
    final Finder photo = find.byType(Image).first;
    check(t.widget<Image>(photo).filterQuality).equals(FilterQuality.high);
    final List<Finder> controls = [
      find.byTooltip("Close"),
      find.byType(ListView),
      for (final label in ["Reply", "React", "Share", "Save"]) find.text(label),
    ];
    for (final control in controls) {
      expect(control.hitTestable(), findsOneWidget);
    }

    await t.tap(photo);
    await t.pump(const Duration(milliseconds: 350));
    await t.pumpAndSettle();
    for (final control in controls) {
      expect(control.hitTestable(), findsNothing);
    }
    check(t.getRect(photo).size).equals(size);

    await t.tap(photo);
    await t.pump(const Duration(milliseconds: 350));
    await t.pumpAndSettle();
    for (final control in controls) {
      expect(control.hitTestable(), findsOneWidget);
    }

    // The single-tap recognizer must not consume double-tap zoom.
    Future<void> doubleTapPhoto() async {
      await t.tap(photo);
      await t.pump(const Duration(milliseconds: 60));
      await t.tap(photo);
      await t.pumpAndSettle();
    }

    await doubleTapPhoto();
    expect(find.text("2.5×"), findsOneWidget);
    check(t.widget<Image>(photo).filterQuality).equals(FilterQuality.none);
    await doubleTapPhoto();
    expect(find.text("2.5×"), findsNothing);
    check(t.widget<Image>(photo).filterQuality).equals(FilterQuality.high);
    expect(find.byTooltip("Close").hitTestable(), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  // #62: a wide strip and a long screenshot opened without any zoom.
  group("an odd shape", () {
    final Finder photo = find.byType(Image).first;
    Rect at(WidgetTester t) => t.getRect(photo);

    Future<void> open(
      WidgetTester t,
      int w,
      int h, {
      Size page = const Size(1200, 900),
      double dpr = 1,
      (int?, int?)? said,
    }) async {
      final Uint8List? png = await t.runAsync(() => _png(w, h));
      final (int? sw, int? sh) = said ?? (w, h);
      await _shown(t, png!, sw, sh, viewport: page, dpr: dpr, multiple: true);
    }

    Future<void> doubleTap(WidgetTester t, Offset where) async {
      await t.tapAt(where);
      await t.pump(const Duration(milliseconds: 60));
      await t.tapAt(where);
      await t.pumpAndSettle();
    }

    /// Two fingers around [center], one of them still, spread by [by].
    Future<void> pinch(
      WidgetTester t,
      Offset center,
      Offset across,
      double by, {
      double apart = 60,
    }) async {
      final TestGesture still = await t.startGesture(center, pointer: 7);
      final TestGesture moving = await t.startGesture(
        center + across * apart,
        pointer: 8,
      );
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 16));
        await moving.moveBy(across * (by / 20));
      }
      await t.pump(const Duration(milliseconds: 200));
      await still.up();
      await moving.up();
      await t.pumpAndSettle();
    }

    Future<void> wheel(WidgetTester t, Offset where, double dy) async {
      final mouse = TestPointer(9, PointerDeviceKind.mouse)..hover(where);
      await t.sendEventToBinding(mouse.scroll(Offset(0, dy)));
      await t.pumpAndSettle();
    }

    void rests(WidgetTester t, Rect rect) {
      final Rect now = at(t);
      check(now.left).isCloseTo(rect.left, .01);
      check(now.top).isCloseTo(rect.top, .01);
      check(now.width).isCloseTo(rect.width, .01);
      check(now.height).isCloseTo(rect.height, .01);
      expect(find.textContaining(RegExp(r"^\d+\.\d×$")), findsNothing);
    }

    final Finder zoom = find.textContaining(RegExp(r"^\d+\.\d×$"));

    testWidgets("that is wide opens whole on a narrow page", (t) async {
      await open(t, 780, 232, page: const Size(600, 900));
      final Rect rect = at(t);
      check(rect.left).isGreaterOrEqual(0);
      check(rect.right).isLessOrEqual(600);
      check(rect.top).isGreaterOrEqual(64);
      check(rect.bottom).isLessOrEqual(900 - 164);
      check(rect.width / rect.height).isCloseTo(780 / 232, .001);
    });

    for (final (int w, int h) in [(780, 232), (300, 2000)]) {
      testWidgets("of $w×$h zooms at a double-tap, and back at another", (
        t,
      ) async {
        await open(t, w, h);
        final Rect rect = at(t);
        check(t.widget<Image>(photo).filterQuality).equals(FilterQuality.high);
        final where = Offset(rect.left + 50, rect.top + 80);
        await doubleTap(t, where);
        expect(find.text("2.5×"), findsOneWidget);
        check(at(t).width).isCloseTo(w * 2.5, .01);
        // What was tapped stays under the finger.
        check(at(t).left).isCloseTo(where.dx - 50 * 2.5, .01);
        check(at(t).top).isCloseTo(where.dy - 80 * 2.5, .01);
        check(t.widget<Image>(photo).filterQuality).equals(FilterQuality.none);
        await doubleTap(t, where);
        rests(t, rect);
        check(t.widget<Image>(photo).filterQuality).equals(FilterQuality.high);
      });

      testWidgets("of $w×$h zooms at a pinch with one finger still", (t) async {
        await open(t, w, h);
        for (final across in [const Offset(1, 0), const Offset(0, 1)]) {
          final Rect rect = at(t);
          await pinch(t, const Offset(600, 400), across, 120);
          expect(zoom, findsOneWidget);
          check(at(t).width).isGreaterThan(rect.width * 1.5);
          await pinch(t, const Offset(600, 200), across, -300, apart: 360);
          expect(zoom, findsNothing);
          check(at(t).width).isCloseTo(rect.width, .01);
          expect(find.textContaining("1 of 2"), findsOneWidget);
        }
      });

      testWidgets("of $w×$h zooms at Ctrl and the wheel", (t) async {
        await open(t, w, h);
        final Rect rect = at(t);
        const where = Offset(600, 400);
        final mouse = TestPointer(9, PointerDeviceKind.mouse)..hover(where);
        // As browsers send it, and as a Mac's Ctrl key does.
        await t.sendEventToBinding(mouse.scale(1.5));
        await t.pumpAndSettle();
        expect(find.text("1.5×"), findsOneWidget);
        await t.sendEventToBinding(mouse.scale(1 / 1.5));
        await t.pumpAndSettle();
        rests(t, rect);
        await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await wheel(t, where, -100);
        expect(find.text("1.6×"), findsOneWidget);
        check(at(t).height).isCloseTo(rect.height * 1.6487, .1);
        await wheel(t, where, 100);
        await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        rests(t, rect);
      });
    }

    testWidgets("that is wide turns at rest and pans when zoomed", (t) async {
      await open(t, 780, 232);
      final Offset middle = at(t).center;
      await doubleTap(t, middle);
      final Rect zoomed = at(t);
      await t.dragFrom(middle, const Offset(-200, 0));
      await t.pumpAndSettle();
      check(at(t).left).isLessThan(zoomed.left - 100);
      check(at(t).width).equals(zoomed.width);
      await doubleTap(t, middle);
      expect(find.textContaining("1 of 2"), findsOneWidget);
      await t.flingFrom(middle, const Offset(-400, 0), 1500);
      await t.pumpAndSettle();
      expect(find.textContaining("2 of 2"), findsOneWidget);
    });

    testWidgets("that is wide keeps to the photo when the black is tapped", (
      t,
    ) async {
      await open(t, 780, 232);
      await doubleTap(t, const Offset(600, 120));
      expect(find.text("2.5×"), findsOneWidget);
      check(at(t).overlaps(const Rect.fromLTWH(0, 0, 1200, 900))).isTrue();
      check(at(t).top).isGreaterThan(100);
      check(at(t).top).isLessThan(450);
    });

    for (final (double dpr, (int?, int?) said, String size) in [
      (1, (8000, 500), "its size"),
      (3, (8000, 500), "its size"),
      // iMessage never says.
      (1, (null, null), "no size"),
      (3, (null, null), "no size"),
      (3, (80, 500), "a wrong size"),
    ]) {
      testWidgets("such as a panorama sent with $size zooms to all its pixels "
          "at $dpr", (t) async {
        const page = Size(540, 800);
        await open(t, 8000, 500, page: page, dpr: dpr, said: said);
        check(at(t).width).isCloseTo(540, .01);
        final Offset middle = at(t).center;
        double pixels() => at(t).width * dpr / 8000;
        for (var i = 0; i < 6 && pixels() < 1; i++) {
          check(t.widget<Image>(photo).filterQuality)
              .equals(FilterQuality.high);
          await pinch(t, middle, const Offset(1, 0), 180);
        }
        check(pixels()).isGreaterOrEqual(1);
        await pinch(t, middle, const Offset(1, 0), 180);
        check(t.widget<Image>(photo).filterQuality).equals(FilterQuality.none);
      });
    }

    for (final (int?, int?) said in [(null, null), (2000, 300)]) {
      testWidgets("that is long opens at its own width though its sender said "
          "$said", (t) async {
        await open(t, 300, 2000, said: said);
        check(at(t).size).equals(const Size(300, 2000));
        check(at(t).top).equals(64);
        await t.dragFrom(const Offset(600, 450), const Offset(0, -3000));
        await t.pumpAndSettle();
        check(at(t).bottom).equals(900 - 164);
      });
    }

    testWidgets("that is long scrolls at a plain wheel, zoomed or not", (
      t,
    ) async {
      await open(t, 300, 2000);
      const where = Offset(600, 400);
      final Rect rect = at(t);
      // Nothing above the top, and no zoom in its place.
      await wheel(t, where, -120);
      rests(t, rect);
      await wheel(t, where, 120);
      rests(t, rect.translate(0, -120));
      await wheel(t, where, 9000);
      rests(t, rect.translate(0, 900 - 164 - rect.bottom));
      await wheel(t, where, 120);
      rests(t, rect.translate(0, 900 - 164 - rect.bottom));

      await doubleTap(t, where);
      final Rect zoomed = at(t);
      await wheel(t, where, -500);
      expect(find.text("2.5×"), findsOneWidget);
      check(at(t).top).isCloseTo(zoomed.top + 500, .01);
      check(at(t).size).equals(zoomed.size);
    });

    testWidgets("that is long shows all of itself in a zoom", (t) async {
      await open(t, 300, 2000);
      const where = Offset(600, 400);
      await doubleTap(t, where);
      for (final double by in [-600, 600]) {
        for (var i = 0; i < 12; i++) {
          await t.dragFrom(where, Offset(0, by));
          await t.pumpAndSettle();
        }
        final Rect end = at(t);
        expect(find.text("2.5×"), findsOneWidget);
        if (by < 0) {
          check(end.bottom).isCloseTo(900 - 164 * 2.5, .5);
        } else {
          check(end.top).isCloseTo(64 * 2.5, .5);
        }
      }
      // Zoomed back out half way down, it stays there, at its own width, and
      // scrolls on to both ends.
      for (var i = 0; i < 3; i++) {
        await t.dragFrom(where, const Offset(0, -600));
        await t.pumpAndSettle();
      }
      final double shown = (400 - at(t).top) / 2.5;
      await doubleTap(t, where);
      expect(zoom, findsNothing);
      check(at(t).width).isCloseTo(300, .01);
      check(400 - at(t).top).isCloseTo(shown, .5);
      await t.dragFrom(where, const Offset(0, 5000));
      await t.pumpAndSettle();
      check(at(t).top).isCloseTo(64, .01);
      await t.dragFrom(where, const Offset(0, -5000));
      await t.pumpAndSettle();
      check(at(t).bottom).isCloseTo(900 - 164, .01);
    });

    testWidgets("that is long pinches back to where it was read", (t) async {
      await open(t, 300, 2000);
      await wheel(t, const Offset(600, 400), 500);
      await doubleTap(t, const Offset(600, 400));
      for (var i = 0; i < 2; i++) {
        await t.dragFrom(const Offset(600, 700), const Offset(0, -600));
        await t.pumpAndSettle();
      }
      await pinch(
        t,
        const Offset(600, 200),
        const Offset(0, 1),
        -400,
        apart: 500,
      );
      expect(zoom, findsNothing);
      check(at(t).width).isCloseTo(300, .01);
      check(at(t).top).isLessThan(64 - 500);
      final Rect rest = at(t);
      await wheel(t, const Offset(600, 400), -100);
      check(at(t).top).isCloseTo(rest.top + 100, .01);
      expect(find.textContaining("1 of 2"), findsOneWidget);
    });

    // One at 1.01 looks like one at rest, so it has to act like one.
    testWidgets("that is long scrolls after a pinch that comes to nothing", (
      t,
    ) async {
      await open(t, 300, 2000);
      await wheel(t, const Offset(600, 400), 500);
      final Rect rest = at(t);
      final TestGesture still = await t.startGesture(
        const Offset(600, 300),
        pointer: 7,
      );
      final TestGesture moving = await t.startGesture(
        const Offset(600, 500),
        pointer: 8,
      );
      for (var i = 0; i < 20; i++) {
        await moving.moveBy(const Offset(0, 5));
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(zoom, findsOneWidget);
      for (var i = 0; i < 200 && at(t).width > 300 * 1.015; i++) {
        await moving.moveBy(const Offset(0, -1));
        await t.pump(const Duration(milliseconds: 16));
      }
      check(at(t).width).isGreaterThan(300 * 1.005);
      final double top = at(t).top;
      await t.pump(const Duration(milliseconds: 200));
      await still.up();
      await moving.up();
      await t.pumpAndSettle();
      check(at(t).width).isCloseTo(rest.width, .01);
      check(at(t).top).isCloseTo(top, 15);

      final Rect before = at(t);
      await t.flingFrom(const Offset(600, 600), const Offset(0, -200), 1000);
      await t.pumpAndSettle();
      check(at(t).top).isLessThan(before.top - 150);
      await t.flingFrom(const Offset(600, 400), const Offset(0, 200), 1000);
      await t.pumpAndSettle();
      expect(find.text("About"), findsNothing);
      expect(find.byType(Lightbox), findsOneWidget);
    });

    /// Moves [finger] by [by] in all and lifts it on the way.
    Future<void> flick(WidgetTester t, TestGesture finger, Offset by) async {
      for (var i = 1; i <= 10; i++) {
        await finger.moveBy(
          by / 10,
          timeStamp: Duration(milliseconds: 5000 + i * 16),
        );
        await t.pump(const Duration(milliseconds: 16));
      }
      await finger.up(timeStamp: const Duration(milliseconds: 5161));
    }

    testWidgets("that is long keeps its place when two fingers scroll it", (
      t,
    ) async {
      await open(t, 300, 2000);
      await wheel(t, const Offset(600, 400), 400);
      final double start = at(t).top;
      final TestGesture first = await t.startGesture(
        const Offset(500, 600),
        pointer: 7,
      );
      final TestGesture second = await t.startGesture(
        const Offset(700, 600),
        pointer: 8,
      );
      await t.pump(const Duration(milliseconds: 16));
      for (var i = 0; i < 10; i++) {
        await first.moveBy(const Offset(0, -10));
        await second.moveBy(const Offset(0, -10));
        await t.pump(const Duration(milliseconds: 16));
      }
      // One leaves before the other, which is still moving.
      await first.up();
      await flick(t, second, const Offset(0, -200));
      final double lifted = at(t).top;
      check(lifted).isLessThan(start - 200);
      await t.pumpAndSettle();
      check(at(t).top).isCloseTo(lifted, 15);
      check(at(t).width).isCloseTo(300, .01);
    });

    testWidgets("that is long keeps its place when a pinch ends moving", (
      t,
    ) async {
      await open(t, 300, 2000);
      await wheel(t, const Offset(600, 400), 400);
      await doubleTap(t, const Offset(600, 400));
      final TestGesture first = await t.startGesture(
        const Offset(600, 200),
        pointer: 7,
      );
      final TestGesture second = await t.startGesture(
        const Offset(600, 700),
        pointer: 8,
      );
      for (var i = 0; i < 20; i++) {
        await second.moveBy(const Offset(0, -22));
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(zoom, findsNothing);
      await second.up();
      await flick(t, first, const Offset(0, 200));
      final double lifted = at(t).top;
      await t.pumpAndSettle();
      check(at(t).top).isCloseTo(lifted, 15);
      check(at(t).width).isCloseTo(300, .01);
    });

    testWidgets("that is long zooms back out to one place at any frame", (
      t,
    ) async {
      await open(t, 300, 2000);
      const where = Offset(600, 400);
      await doubleTap(t, where);
      for (var i = 0; i < 3; i++) {
        await t.dragFrom(where, const Offset(0, -600));
        await t.pumpAndSettle();
      }
      final double shown = (400 - at(t).top) / 2.5;
      await t.tapAt(where);
      await t.pump(const Duration(milliseconds: 60));
      await t.tapAt(where);
      // Frames close enough together to have one just before the end.
      for (var i = 0; i < 800; i++) {
        await t.pump(const Duration(microseconds: 500));
      }
      await t.pumpAndSettle();
      expect(zoom, findsNothing);
      check(400 - at(t).top).isCloseTo(shown, .5);
    });

    testWidgets("zooms at a trackpad's smallest steps in a browser", (t) async {
      await open(t, 300, 2000);
      final Rect rect = at(t);
      final mouse = TestPointer(9, PointerDeviceKind.mouse)
        ..hover(const Offset(600, 400));
      Future<void> step(double by) async {
        await t.sendEventToBinding(mouse.scale(by));
        for (var i = 0; i < 5; i++) {
          await t.pump(const Duration(milliseconds: 16));
        }
      }

      for (var i = 0; i < 10; i++) {
        await step(1.005);
      }
      check(at(t).width).isCloseTo(300 * 1.0511, .1);
      for (var i = 0; i < 8; i++) {
        await step(1 / 1.005);
      }
      await t.pumpAndSettle();
      check(at(t).width).isCloseTo(rect.width, .01);
      final Rect rest = at(t);
      await wheel(t, const Offset(600, 400), 100);
      check(at(t).top).isCloseTo(rest.top - 100, .01);
    });

    for (final (int w, int h) in [(780, 232), (300, 2000)]) {
      testWidgets("of $w×$h keeps the browser from zooming its page", (
        t,
      ) async {
        _Player();
        final Uint8List? png = await t.runAsync(() => _png(w, h));
        check(pagePinchHeld).isFalse();
        await _shown(t, png!, w, h, clip: true);
        check(pagePinchHeld).isTrue();
        // Turning to a video lets go, and turning back holds again.
        await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        expect(find.textContaining("2 of 2"), findsOneWidget);
        check(pagePinchHeld).isFalse();
        await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        check(pagePinchHeld).isTrue();
        await t.pumpWidget(const SizedBox());
        check(pagePinchHeld).isFalse();
      });
    }

    testWidgets("that is long scrolls at a slanted drag", (t) async {
      await open(t, 300, 2000);
      final TestGesture finger = await t.startGesture(const Offset(600, 500));
      for (var i = 0; i < 20; i++) {
        await finger.moveBy(const Offset(-6, -10));
        await t.pump(const Duration(milliseconds: 16));
      }
      await finger.up();
      await t.pumpAndSettle();
      check(at(t).top).isLessThan(-60);
      expect(find.textContaining("1 of 2"), findsOneWidget);
    });

    for (final (int w, int h) in [(780, 232), (300, 2000), (400, 300)]) {
      testWidgets("or any other ($w×$h) has a map of what is on screen", (
        t,
      ) async {
        await open(t, w, h);
        // Part of the way down a long one.
        if (h > 900) await wheel(t, const Offset(600, 400), 700);
        await doubleTap(t, const Offset(600, 400));
        await t.dragFrom(const Offset(600, 450), const Offset(150, 120));
        await t.pumpAndSettle();
        const page = Rect.fromLTWH(0, 0, 1200, 900);
        final Rect big = at(t);
        final Rect seen = page.intersect(big);
        final Rect part = t.getRect(find.byKey(const ValueKey("minimap view")));
        final Rect map = t.getRect(
          find
              .ancestor(
                of: find.byKey(const ValueKey("minimap view")),
                matching: find.byType(Container),
              )
              .first,
        );
        check((part.left - map.left) / map.width)
            .isCloseTo((seen.left - big.left) / big.width, .001);
        check((part.top - map.top) / map.height)
            .isCloseTo((seen.top - big.top) / big.height, .001);
        check(part.width / map.width).isCloseTo(seen.width / big.width, .001);
        check(part.height / map.height)
            .isCloseTo(seen.height / big.height, .001);
      });
    }
  });

  testWidgets("Android's tap hides the controls over odd shapes too", (
    t,
  ) async {
    for (final (int w, int h) in [(780, 232), (300, 2000)]) {
      final Uint8List? png = await t.runAsync(() => _png(w, h));
      await _shown(t, png!, w, h, viewport: androidViewport, multiple: true);
      final Offset middle = t.getCenter(find.byType(PageView));
      expect(find.byTooltip("Close").hitTestable(), findsOneWidget);
      await t.tapAt(middle);
      await t.pumpAndSettle(const Duration(milliseconds: 350));
      expect(find.byTooltip("Close").hitTestable(), findsNothing);
      await t.tapAt(middle);
      await t.pumpAndSettle(const Duration(milliseconds: 350));
      expect(find.byTooltip("Close").hitTestable(), findsOneWidget);
    }
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));
}
