import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/app/screens.dart";
import "package:loom_ui_shell/src/components/deferred.dart";
import "package:loom_ui_shell/src/features/media/presentation/lightbox.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:material_ui/material_ui.dart";

/// A 1×1 PNG.
final Uint8List _png = base64Decode(
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA"
  "60e6kgAAAABJRU5ErkJggg==",
);

class _Bytes extends MockLoom {
  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) async => _png;
}

final Event _photo = Event(
  id: "p",
  roomId: "!fixture:example.test",
  eventId: "p",
  body: "tide.png",
  time: DateTime(2026),
  delivery: Delivery.received,
  media: const MediaInfo(
    source: "open-lightbox-test",
    filename: "tide.png",
    mimetype: "image/png",
    width: 1,
    height: 1,
  ),
  sender: "@fixture:example.test",
  readers: [],
  reactions: {},
  myReactions: {},
  tapbacks: {},
);

void main() {
  // #73: the viewer's page opens on the tap, downloaded or not, so tapping
  // again while it downloads lands on that page and cannot stack a second.
  testWidgets("tapping a photo twice opens one viewer", (t) async {
    final session = _Bytes();
    await t.pumpWidget(
      ProviderScope(
        overrides: [accountProvider.overrideWithBuild((_, _) => session)],
        child: MaterialApp(
          home: Builder(
            builder: (c) => Center(
              child: TextButton(
                onPressed: () => unawaited(
                  openLightbox(
                    c,
                    items: [_photo],
                    at: _photo,
                    sender: (_) => "Fixture",
                    avatar: (_) => const SizedBox(),
                    network: (_) => Network.matrix,
                    reacts: (_) => true,
                    replies: (_) => true,
                    onReply: (_) {},
                    onReact: (_) {},
                  ),
                ),
                child: const Text("Photo"),
              ),
            ),
          ),
        ),
      ),
    );
    final Offset at = t.getCenter(find.text("Photo"));
    await t.tapAt(at);
    await t.pump();
    await t.pump(const Duration(milliseconds: 16));
    // The viewer's page is up straight after the tap; it does not wait for
    // a download (deferred_test covers what the page shows meanwhile).
    check(find.byType(Deferred).evaluate().length).equals(1);
    await t.tapAt(at);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    check(find.byType(Deferred, skipOffstage: false).evaluate().length)
        .equals(1);
    check(find.byType(Lightbox).evaluate().length).equals(1);
  });
}
