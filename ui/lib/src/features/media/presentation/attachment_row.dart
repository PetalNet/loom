// What is attached under a bubble's text, edge to edge: a link's preview or a
// file. The bubble clips it, so it takes the bubble's grouped corners.
import "dart:math" as math;

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../conversation/presentation/message_parts.dart";
import "../../session/domain/session.dart";

/// The hairline between a bubble's text, in [ink], and what is attached to
/// it.
Widget attachmentDivider(Color ink) =>
    Divider(height: 1, thickness: 1, color: ink.withValues(alpha: .16));

/// "1.2 MB", or "31 KB" for anything smaller than one.
String bytesLabel(int b) => b >= 1 << 20
    ? "${(b / (1 << 20)).toStringAsFixed(1)} MB"
    : "${math.max(1, (b / 1024).round())} KB";

/// A small attachment: a [thumb]nail beside its [title], over a [source]
/// line that says what or where it is.
class AttachmentRow extends StatelessWidget {
  const new({
    required this.title,
    required this.ink,
    required this.source,
    this.thumb,
    super.key,
  });
  final String? title;
  final Color ink;
  final Widget source;

  /// [thumbSize] square.
  final Widget? thumb;

  static const thumbSize = 64.0;

  @override
  Widget build(BuildContext c) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    child: Row(
      spacing: 12,
      children: [
        ?thumb,
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              if (title case final title?)
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: type(
                    14,
                    FontWeight.w500,
                    ink,
                  ).copyWith(height: 20 / 14),
                ),
              source,
            ],
          ),
        ),
      ],
    ),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("title", title))
      ..add(ColorProperty("ink", ink));
  }
}

/// A file that has no picture or player of its own: its name, type and
/// size, with its thumbnail if it came with one.
class FileRow extends StatelessWidget {
  const new({required this.media, required this.onOpen, super.key});
  final MediaInfo media;
  final VoidCallback onOpen;

  /// "PDF" for "tides.pdf"; null for a name without a short extension.
  static String? _type(String name) =>
      RegExp(r"[^.]\.([A-Za-z0-9]{1,5})$").firstMatch(name)?[1]?.toUpperCase();

  @override
  Widget build(BuildContext c) {
    final ColorScheme scheme = Theme.of(c).colorScheme;
    final Color muted = scheme.onSurfaceVariant;
    final String name = media.filename.trim();
    return Material(
      color: scheme.secondaryContainer,
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onOpen,
          child: AttachmentRow(
            title: name.isEmpty ? "File" : name,
            ink: scheme.onSecondaryContainer,
            thumb: media.thumbnail == null
                ? null
                : QuoteThumb(
                    media: media,
                    size: AttachmentRow.thumbSize,
                    // Holds the thumbnail's place while it loads.
                    fallback: Container(
                      width: AttachmentRow.thumbSize,
                      height: AttachmentRow.thumbSize,
                      decoration: BoxDecoration(
                        color: scheme.onSecondaryContainer.withValues(
                          alpha: .12,
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Symbols.description_rounded, color: muted),
                    ),
                  ),
            source: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 20),
              child: Row(
                spacing: 6,
                children: [
                  Icon(Symbols.description_rounded, size: 16, color: muted),
                  Expanded(
                    child: Text(
                      [
                        _type(name) ?? "File",
                        if (media.size case final size?)
                          bytesLabel(size.toInt()),
                      ].join(" · "),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: type(12, FontWeight.w400, muted),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<MediaInfo>("media", media))
      ..add(ObjectFlagProperty<VoidCallback>.has("onOpen", onOpen));
  }
}
