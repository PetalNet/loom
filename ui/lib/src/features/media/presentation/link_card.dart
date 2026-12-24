// The link previews inside a message with web links (#172): under the text,
// edge to edge in the bubble, each tinted from its preview image. The first is
// large, with the image at 1.91:1, the page title, and a source row with the
// site's icon (else a link glyph), the domain and the path; the rest are rows
// with a thumbnail. Previews come from the preview service, never the device.
// A redirect or removed trackers need no badge: the preview opens the clean
// final link, whose domain the source row shows. Loom vouches for no site (Eli
// 12-09: "Warning if bad, but don't endorse"), so only a lookalike gets a
// badge: an error banner instead of a preview, a crossed shield that opens
// compact details, and a second tap to open it ("Open anyway").
import "dart:async";
import "dart:ui" as ui;

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        IterableProperty,
        ObjectFlagProperty,
        StringProperty,
        Uint8List;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:url_launcher/link.dart";
import "package:url_launcher/url_launcher.dart";

import "../../../app/cursors.dart";
import "../../../app/theme.dart";
import "../../../components/small_image.dart";
import "../../conversation/presentation/bubble_style.dart";
import "../../session/domain/session.dart";
import "../application/media.dart";

/// A page's preview image, whoever's page it is.
SmallImage _picture(Uint8List bytes) => SmallImage(bytes, side: 800);

typedef _Loaded = ({
  Uri sent,
  LinkPreview preview,
  Uint8List? image,
  Uint8List? icon,
  ColorScheme? tint,
});

/// A bubble's [text] with the previews of its [links] under it once all have
/// loaded. A message that is only the link becomes just the preview; without
/// one the text's own tappable link stays. It pads the text itself, so the
/// bubble around it has no padding.
class LinkCard extends HookConsumerWidget {
  const new({
    required this.session,
    required this.links,
    required this.ink,
    required this.text,
    super.key,
  });
  final LoomSession session;

  /// Each link, whether it is the whole message, and the domain its text
  /// displays, if any.
  final List<({Uri uri, bool whole, String? shown})> links;

  /// The bubble's text colour, which the hairlines take.
  final Color ink;
  final Widget text;

  static const width = 344.0;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(IterableProperty("links", links))
      ..add(ColorProperty("ink", ink));
  }

  static Future<_Loaded?> _load(
    Uri sent,
    LinkPreview? preview,
    Brightness brightness,
  ) async {
    if (preview == null) return null;
    Uint8List? image = preview.image;
    ColorScheme? tint;
    if (image != null) {
      try {
        tint = await ColorScheme.fromImageProvider(
          provider: _picture(image),
          brightness: brightness,
        );
      } on Object {
        // Not an image Flutter can decode.
        image = null;
      }
    }
    if (image == null && preview.title == null && preview.lookalike == null) {
      return null;
    }
    // An icon the browser or Skia can't decode is no icon.
    Uint8List? icon = preview.icon;
    if (icon != null) {
      try {
        await checkPicture(icon);
      } on Object {
        icon = null;
      }
    }
    return (sent: sent, preview: preview, image: image, icon: icon, tint: tint);
  }

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final ui.Brightness brightness = Theme.of(c).brightness;
    final List<AsyncValue<LinkPreview?>> states = [
      for (final l in links)
        ref.watch(linkPreviewProvider(session, "${l.uri}", shown: l.shown)),
    ];
    // All at once: the first preview is the large one, so a later link that
    // loads sooner would start large and then shrink to a row.
    final List<LinkPreview?>? previews = states.any((s) => s.isLoading)
        ? null
        : [for (final s in states) s.value];
    final Future<List<_Loaded?>?> loaded = useMemoized(
      () async => previews == null
          ? null
          : await Future.wait([
              for (final (i, l) in links.indexed)
                _load(l.uri, previews[i], brightness),
            ]),
      [...links, ...?previews, brightness],
    );
    final List<_Loaded> all = [...?useFuture(loaded).data?.nonNulls];
    final body = Padding(padding: bubblePadding, child: text);
    // The text alone until then: its links are already tappable.
    if (all.isEmpty) return body;
    final bool whole = links.first.whole;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: width),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!whole) body,
          for (final (i, d) in all.indexed) ...[
            if (i > 0 || !whole)
              Divider(
                height: 1,
                thickness: 1,
                color: ink.withValues(alpha: .16),
              ),
            _Preview(
              key: ValueKey(d.sent),
              data: d,
              // A lookalike's warning always shows in full.
              compact: i > 0 && d.preview.lookalike == null,
            ),
          ],
        ],
      ),
    );
  }
}

/// One link's preview.
class _Preview extends HookWidget {
  const new({required this.data, required this.compact, super.key});
  final _Loaded data;

  /// A thumbnail beside the title instead of the image above it.
  final bool compact;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Uri>("sent", data.sent))
      ..add(FlagProperty("compact", value: compact, ifTrue: "compact"));
  }

  @override
  Widget build(BuildContext c) {
    final ValueNotifier<bool> open = useState(false);
    final ColorScheme scheme = data.tint ?? Theme.of(c).colorScheme;
    final ui.Color ink = scheme.onSecondaryContainer;
    final ui.Color muted = scheme.onSurfaceVariant;
    // Where the link ends up, without trackers; the card opens that too.
    final Uri target = data.preview.url;
    final String domain = _site(target);
    final redirected = domain != _site(data.sent);
    final List<String> removed = data.preview.removed;
    final String? imitates = data.preview.lookalike;
    final ui.Color alert = Theme.of(c).colorScheme.error;
    final path =
        "${target.path == "/" ? "" : target.path}"
        "${target.hasQuery ? "?${target.query}" : ""}";
    final Text? title = switch (data.preview.title) {
      final String title? => Text(
        title,
        maxLines: compact ? 2 : 3,
        overflow: TextOverflow.ellipsis,
        style: compact
            ? type(14, FontWeight.w500, ink).copyWith(height: 20 / 14)
            : type(
                16,
                FontWeight.w500,
                ink,
              ).copyWith(height: 24 / 16, letterSpacing: .15),
      ),
      null => null,
    };
    final source = ConstrainedBox(
      constraints: BoxConstraints(minHeight: compact ? 20 : 24),
      child: Row(
        spacing: compact ? 6 : 8,
        children: [
          // The site's icon, not the preview image again; the link glyph
          // without one (Eli 12-09).
          if (data.icon case final icon?)
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Image(
                image: SmallImage(icon, side: 64),
                width: compact ? 16 : 20,
                height: compact ? 16 : 20,
                fit: BoxFit.contain,
              ),
            )
          else
            Icon(Symbols.link_rounded, size: compact ? 16 : 20, color: muted),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: domain,
                    style: type(
                      compact ? 12 : 14,
                      FontWeight.w500,
                      ink,
                    ).copyWith(letterSpacing: .1),
                  ),
                  TextSpan(
                    text: path,
                    style: type(compact ? 12 : 14, FontWeight.w400, muted),
                  ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (imitates != null)
            IconButton(
              onPressed: () => open.value = !open.value,
              tooltip: open.value ? "Hide link details" : "Link details",
              style: IconButton.styleFrom(
                backgroundColor: open.value
                    ? alert.withValues(alpha: .16)
                    : null,
              ),
              icon: Icon(
                Symbols.gpp_bad_rounded,
                fill: open.value ? 1 : 0,
                color: alert,
              ),
            ),
        ],
      ),
    );
    final Widget content;
    if (compact) {
      content = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          spacing: 12,
          children: [
            if (data.image case final image?)
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image(
                  image: _picture(image),
                  width: 64,
                  height: 64,
                  fit: BoxFit.cover,
                ),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [?title, source],
              ),
            ),
          ],
        ),
      );
    } else {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (imitates != null)
            _Warning(
              text:
                  "Lookalike site. ${redirected ? "The ${_site(data.sent)} link lands on" : "This link goes to"} "
                  "$domain, which imitates $imitates. No preview was "
                  "loaded.",
            ),
          if (data.image case final image?)
            AspectRatio(
              aspectRatio: 1.91,
              child: Image(image: _picture(image), fit: BoxFit.cover),
            ),
          Padding(
            padding: bubblePadding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [?title, source],
            ),
          ),
        ],
      );
    }
    return Material(
      color: scheme.secondaryContainer,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          // A real link (#316 follow-up): on the web it is an anchor, so
          // middle-click, "Open in new tab" and the status-bar URL work.
          Link(
            uri: imitates != null ? null : target,
            target: LinkTarget.blank,
            builder: (c, follow) => InkWell(
              mouseCursor: imitates != null ? null : linkCursor,
              // A lookalike opens only from its details ("Open anyway").
              onTap: imitates != null ? () => open.value = !open.value : follow,
              child: content,
            ),
          ),
          if (imitates != null && open.value)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
              child: _Details(
                ink: ink,
                muted: muted,
                sent: data.sent,
                target: target,
                redirected: redirected,
                removed: removed,
                onClose: () => open.value = false,
              ),
            ),
        ],
      ),
    );
  }
}

/// The lookalike banner: an error container above the source row.
class _Warning extends StatelessWidget {
  const new({required this.text});
  final String text;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("text", text));
  }

  @override
  Widget build(BuildContext c) {
    final ColorScheme scheme = Theme.of(c).colorScheme;
    return ColoredBox(
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Icon(
              Symbols.warning_rounded,
              size: 20,
              fill: 1,
              color: scheme.onErrorContainer,
            ),
            Expanded(
              child: Text(
                text,
                style: type(
                  14,
                  FontWeight.w400,
                  scheme.onErrorContainer,
                ).copyWith(height: 20 / 14),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _site(Uri u) => u.host.replaceFirst(RegExp(r"^www\."), "");

/// Why each tracker is removed, for the REMOVED row's tooltip.
const _why = {
  "utm_": "campaign tracking",
  "fbclid": "Facebook click ID",
  "gclid": "Google Ads click ID",
  "igsh": "Instagram share tracking",
  "si": "share tracking",
  "ref_src": "referral tracking",
  "mc_eid": "Mailchimp subscriber ID",
};

/// A lookalike's details: the redirect (SENT, REALLY GOES TO), the removed
/// trackers, who checked the link, and "Open anyway" or "Don't open".
class _Details extends StatelessWidget {
  const new({
    required this.ink,
    required this.muted,
    required this.sent,
    required this.target,
    required this.redirected,
    required this.removed,
    required this.onClose,
  });
  final Color ink;
  final Color muted;
  final Uri sent;
  final Uri target;
  final bool redirected;
  final List<String> removed;

  /// Collapses the details: "Don't open" on a lookalike.
  final VoidCallback onClose;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(ColorProperty("ink", ink))
      ..add(ColorProperty("muted", muted))
      ..add(DiagnosticsProperty<Uri>("sent", sent))
      ..add(DiagnosticsProperty<Uri>("target", target))
      ..add(FlagProperty("redirected", value: redirected, ifTrue: "redirected"))
      ..add(IterableProperty<String>("removed", removed))
      ..add(ObjectFlagProperty<VoidCallback>.has("onClose", onClose));
  }

  @override
  Widget build(BuildContext c) {
    final ColorScheme scheme = Theme.of(c).colorScheme;
    Widget row(IconData icon, String label, String value, {String? why}) {
      final body = Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Icon(icon, size: 18, color: muted),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: type(
                    12,
                    FontWeight.w500,
                    muted,
                  ).copyWith(letterSpacing: .5),
                ),
                Text(
                  value,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: type(13, FontWeight.w400, ink),
                ),
              ],
            ),
          ),
        ],
      );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: why == null ? body : Tooltip(message: why, child: body),
      );
    }

    String reason(String name) =>
        "$name: ${_why[name] ?? _why[name.startsWith("utm_") ? "utm_" : ""] ?? "tracking"}";
    // Both actions fit one row of the 316 dp card, as in the mock.
    const ({
      ui.Size minimumSize,
      EdgeInsets padding,
      MaterialTapTargetSize tapTargetSize,
    })
    button = (
      minimumSize: Size(0, 36),
      padding: EdgeInsets.symmetric(horizontal: 16),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Divider(height: 17, thickness: 1, color: ink.withValues(alpha: .16)),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (redirected) ...[
              row(Symbols.link_rounded, "SENT", "$sent"),
              row(Symbols.arrow_forward_rounded, "REALLY GOES TO", "$target"),
            ],
            if (removed.isNotEmpty)
              row(
                Symbols.delete_rounded,
                "REMOVED",
                removed.join(", "),
                why: removed.map(reason).join("\n"),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 5, bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 6,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(Symbols.lock_rounded, size: 14, color: muted),
                  ),
                  Expanded(
                    child: Text(
                      redirected
                          ? "Redirect checked by the preview server, not "
                                "your device."
                          : "Checked by the preview server, not your device.",
                      style: type(12, FontWeight.w400, muted),
                    ),
                  ),
                ],
              ),
            ),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: button.minimumSize,
                    padding: button.padding,
                    tapTargetSize: button.tapTargetSize,
                    foregroundColor: ink,
                  ),
                  onPressed: () => unawaited(
                    launchUrl(target, mode: LaunchMode.externalApplication),
                  ),
                  child: const Text("Open anyway"),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: button.minimumSize,
                    padding: button.padding,
                    tapTargetSize: button.tapTargetSize,
                    backgroundColor: scheme.error,
                    foregroundColor: scheme.onError,
                  ),
                  onPressed: onClose,
                  child: const Text("Don't open"),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}
