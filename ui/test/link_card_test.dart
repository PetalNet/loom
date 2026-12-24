import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:checks/checks.dart";
import "package:flutter_checks/flutter_checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/body_text.dart";
import "package:loom_ui_shell/src/features/media/data/link_preview_service.dart";
import "package:loom_ui_shell/src/features/media/presentation/link_card.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/application/account.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart";
import "package:loom_ui_shell/src/shared/http.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

void main() {
  test("web links, and whether one is the whole message", () {
    final ({String? shown, Uri uri, bool whole}) only = webLinks(
      "  https://www.androidauthority.com/a-b-123/ ",
    ).first;
    check(only.uri.host).equals("www.androidauthority.com");
    check(only.whole).isTrue();
    final ({String? shown, Uri uri, bool whole}) inText = webLinks(
      "see (https://x.org/a), then [b](https://y.org)",
    ).first;
    check(inText.uri.toString()).equals("https://x.org/a");
    check(inText.whole).isFalse();
    check(
      webLinks("see (https://x.org/a), then [b](https://y.org)")
          .map((l) => "${l.uri}"),
    ).deepEquals(["https://x.org/a", "https://y.org"]);
    // A Markdown link shows its label, so the text around it stays.
    check(webLinks("[read](https://y.org)").first.whole).isFalse();
    check(webLinks("no links here, ftp://x.org")).isEmpty();
    // The domain a Markdown label shows, for lookalike checks.
    check(webLinks("[paypal.com](https://bit.ly/x)").first.shown)
        .equals("paypal.com");
    check(webLinks("[https://www.paypal.com/x](https://bit.ly/x)").first.shown)
        .equals("www.paypal.com");
    check(webLinks("[read this](https://bit.ly/x)").first.shown).isNull();
    check(webLinks("https://bit.ly/x").first.shown).isNull();
  });

  test("tracked links: only trackers go, other parameters stay as written", () {
    String clean(String text, {Set<String> keep = const {}}) {
      var out = text;
      for (final ({String clean, int end, List<String> removed, int start}) f
          in trackedLinks(text, keep: keep).reversed) {
        out = out.replaceRange(f.start, f.end, f.clean);
      }
      return out;
    }

    check(clean("see https://a.com/x?utm_source=s&id=7&fbclid=Iw%20A#top now"))
        .equals("see https://a.com/x?id=7#top now");
    check(trackedLinks("https://youtu.be/v?si=abc&t=30").single.removed)
        .deepEquals(["si"]);
    // Only trackers: the query goes with them.
    check(clean("https://a.com/?UTM_Medium=x")).equals("https://a.com/");
    // A Markdown link's target is cleaned, its label is not.
    check(clean("[a.com?si=1](https://a.com/p?si=1)"))
        .equals("[a.com?si=1](https://a.com/p)");
    // Similar names (sid, a bare utm) are not trackers.
    check(trackedLinks("https://a.com/?sid=1&utm=2")).isEmpty();
    // Hash routes can contain their own query-like text.
    check(trackedLinks("https://a.com/#/item?si=keep")).isEmpty();
    // Pasted, malformed keys stay intact while actual trackers are removed.
    check(clean("https://a.com/?%=1&%GG=2&%FF=3&%73i=remove#x?si=keep"))
        .equals("https://a.com/?%=1&%GG=2&%FF=3#x?si=keep");
    // Links the user chose to keep.
    check(clean("https://a.com/?si=1", keep: {"https://a.com/?si=1"}))
        .equals("https://a.com/?si=1");
  });

  // The preview loads an asset and decodes it, which needs real async.
  Future<void> show(WidgetTester t, String url, {required bool whole}) =>
      t.runAsync(() async {
        await t.pumpWidget(
          ProviderScope(
            overrides: [
              accountProvider.overrideWithBuild((_, _) => MockLoom()),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: LinkCard(
                  links: [(uri: Uri.parse(url), whole: whole, shown: null)],
                  ink: Colors.black,
                  text: const Text("text"),
                ),
              ),
            ),
          ),
        );
        for (var i = 0; i < 20; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          await t.pump();
        }
      });

  const article =
      "https://www.androidauthority.com/google-messages-web-3742511/";
  testWidgets("a previewed link adds its preview under the text", (t) async {
    await show(t, article, whole: false);
    check(find.text("text")).findsOne();
    check(find.textContaining("Google Messages for web")).findsOne();
  });
  testWidgets("a message that is only the link becomes the preview", (t) async {
    await show(t, article, whole: true);
    check(find.text("text")).findsNothing();
    check(find.textContaining("Google Messages for web")).findsOne();
  });
  testWidgets("several links wait for each other, the first one large", (
    t,
  ) async {
    final session = _Slow();
    await t.runAsync(() async {
      await t.pumpWidget(
        ProviderScope(
          overrides: [accountProvider.overrideWithBuild((_, _) => session)],
          child: MaterialApp(
            home: Scaffold(
              body: LinkCard(
                links: [
                  for (final site in ["first", "none", "last"])
                    (
                      uri: Uri.parse("https://$site.example/"),
                      whole: false,
                      shown: null,
                    ),
                ],
                ink: Colors.black,
                text: const Text("text"),
              ),
            ),
          ),
        ),
      );
      Future<void> settle() async {
        for (var i = 0; i < 20; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          await t.pump();
        }
      }

      await settle();
      // The last link is ready but the first is not.
      check(find.text("text")).findsOne();
      check(find.text("last.example title")).findsNothing();
      session.first.complete();
      await settle();
    });
    final Size first = t.getSize(find.byType(Image).first);
    final Size last = t.getSize(find.byType(Image).last);
    check(find.byType(Image)).findsExactly(2);
    check(first.width).equals(LinkCard.width);
    check(last.width).isLessThan(100);
    check(t.getTopLeft(find.text("first.example title")).dy)
        .isLessThan(t.getTopLeft(find.text("last.example title")).dy);
  });
  // Loom vouches for no site (Eli 12-09): a link that is cleaned or
  // redirects gets no badge, only a lookalike does.
  testWidgets("only a lookalike gets a badge", (t) async {
    await show(t, "$article?utm_source=x&fbclid=y", whole: true);
    check(find.byTooltip("Link details")).findsNothing();
    check(find.byIcon(Symbols.verified_user_rounded)).findsNothing();
    await show(t, article, whole: true);
    check(find.byTooltip("Link details")).findsNothing();
  });
  testWidgets("a lookalike site gets a warning instead of a preview", (
    t,
  ) async {
    await t.runAsync(() async {
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            accountProvider.overrideWithBuild((_, _) => _Lookalike()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: LinkCard(
                links: [
                  (
                    uri: Uri.parse("https://bit.ly/3xAa"),
                    whole: true,
                    shown: null,
                  ),
                ],
                ink: Colors.black,
                text: const Text("text"),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await t.pump();
      }
    });
    check(
      find.text(
        "Lookalike site. The bit.ly link lands on androidauth0rity-login.com, "
        "which imitates androidauthority.com. No preview was loaded.",
      ),
    ).findsOne();
    check(find.byType(Image)).findsNothing();
    check(find.byTooltip("Link details")).findsOne();
    // Tapping the card shows the details rather than opening the site.
    await t.tap(find.textContaining("Lookalike site."));
    await t.pump();
    check(find.text("REALLY GOES TO")).findsOne();
    check(find.text("Open anyway")).findsOne();
    await t.tap(find.text("Don't open"));
    await t.pump();
    check(find.text("REALLY GOES TO")).findsNothing();
  });
  testWidgets("without a preview the text's own link stays", (t) async {
    await show(t, "https://example.org/nothing", whole: true);
    check(find.text("text")).findsOne();
    check(find.byType(Image)).findsNothing();
  });

  // #287 addendum: the HTTP client is injected, so a test can stand in
  // for the preview service.
  testWidgets("link previews go through the injected HTTP client", (t) async {
    final asked = <Uri>[];
    final service = MockClient((r) async {
      asked.add(r.url);
      return http.Response(
        jsonEncode({
          "final_url": "https://news.example/story",
          "title": "Injected story",
        }),
        200,
      );
    });
    await t.runAsync(() async {
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            accountProvider.overrideWithBuild((_, _) => _ViaService()),
            httpClientProvider.overrideWithValue(service),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: LinkCard(
                links: [
                  (
                    uri: Uri.parse("https://news.example/story"),
                    whole: true,
                    shown: null,
                  ),
                ],
                ink: Colors.black,
                text: const Text("text"),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await t.pump();
      }
    });
    check(asked).length.equals(1);
    check(find.text("Injected story")).findsOne();
  });

  group("the preview service", () {
    final Uri base = Uri.parse("https://app.example/_preview/");
    final asked = <Uri>[];
    MockClient service(int status, Map<String, Object?> body) =>
        MockClient((r) async {
          asked.add(r.url);
          if (r.url.path == "/_preview/image/ico") {
            return http.Response.bytes([4, 5], 200);
          }
          if (r.url.path.startsWith("/_preview/image/")) {
            return http.Response.bytes([1, 2, 3], 200);
          }
          return http.Response(jsonEncode(body), status);
        });
    setUp(asked.clear);

    test(
      "a preview opens its final link and its image comes from the service",
      () async {
        final LinkPreview p = (await fetchLinkPreview(
          service(200, {
            "final_url": "https://news.example/story",
            "removed": ["utm_source"],
            "title": "Story",
            "site_name": "News",
            "image": "/_preview/image/abc",
            "icon": "/_preview/image/ico",
          }),
          base,
          "https://t.example/x?utm_source=a",
        ))!;
        check(p.url).equals(Uri.parse("https://news.example/story"));
        check(p.title).equals("Story");
        check(p.removed).deepEquals(["utm_source"]);
        check(p.image).isNotNull().deepEquals([1, 2, 3]);
        check(p.icon).isNotNull().deepEquals([4, 5]);
        check(asked.first.queryParameters["url"])
            .equals("https://t.example/x?utm_source=a");
        check(asked.map((u) => u.host)).every((it) => it.equals("app.example"));
        check(asked.map((u) => u.path)).contains("/_preview/image/abc");
      },
    );

    test(
      "a lookalike comes back with no preview, and the shown domain is sent",
      () async {
        final LinkPreview p = (await fetchLinkPreview(
          service(200, {
            "final_url": "https://androidauth0rity-login.com/",
            "lookalike": "androidauthority.com",
          }),
          base,
          "https://bit.ly/x",
          shown: "androidauthority.com",
        ))!;
        check(p.lookalike).equals("androidauthority.com");
        check(p.title).isNull();
        check(asked.single.queryParameters["shown"])
            .equals("androidauthority.com");
      },
    );

    test("no preview and a refused link show no card", () async {
      for (final status in [404, 422]) {
        check(await fetchLinkPreview(service(status, {}), base, "https://a.b"))
            .isNull();
      }
      check(
        await fetchLinkPreview(
          service(200, {"final_url": "https://a.b"}),
          base,
          "https://a.b",
        ),
      ).isNull();
    });

    test(
      "an unreachable service is an error, so a later view asks again",
      () async {
        await check(fetchLinkPreview(service(502, {}), base, "https://a.b"))
            .throws<http.ClientException>();
      },
    );
  });
}

/// Asks the preview service through the client it is handed, as the live
/// session does.
class _ViaService extends MockLoom {
  @override
  Future<LinkPreview?> linkPreview({
    required http.Client client,
    required String url,
    String? shown,
  }) =>
      fetchLinkPreview(client, Uri.parse("https://app.example/_preview/"), url);
}

/// The first site answers only once [first] completes; "none" has no preview.
class _Slow extends MockLoom {
  final first = Completer<void>();

  @override
  Future<LinkPreview?> linkPreview({
    required http.Client client,
    required String url,
    String? shown,
  }) async {
    final Uri uri = Uri.parse(url);
    if (uri.host == "none.example") return null;
    if (uri.host == "first.example") await first.future;
    return LinkPreview(
      url: uri,
      removed: const <String>[],
      title: "${uri.host} title",
      image: Uint8List.fromList(await mediaBytes(source: "launch")),
    );
  }
}

/// A short link the service found landing on a lookalike of another site.
class _Lookalike extends MockLoom {
  @override
  Future<LinkPreview?> linkPreview({
    required http.Client client,
    required String url,
    String? shown,
  }) async => LinkPreview(
    url: Uri.parse("https://androidauth0rity-login.com/verify"),
    removed: const <String>[],
    lookalike: "androidauthority.com",
  );
}
