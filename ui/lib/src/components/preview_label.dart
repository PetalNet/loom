import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../features/session/domain/session.dart";

/// A one-line preview's optional Material Symbols icon and clean plain text.
typedef PreviewPresentation = ({IconData? icon, String text});

/// What the core calls a sticker in a one-line preview (#238).
const stickerLabel = "Sticker";

/// Icon and label for a [MediaInfo] attachment in quotes, reply bars and lists.
///
/// A [sticker]'s image says nothing about being one, and bridges often send
/// it with no type at all, so whoever knows says so; it is never a "File".
PreviewPresentation mediaPreview(MediaInfo m, {bool sticker = false}) {
  if (sticker) return previewPresentation(stickerLabel);
  final String? caption = m.caption?.trim();
  final String mime = m.mimetype ?? "";
  final (IconData icon, String fallback) = switch (mime) {
    _ when mime.startsWith("audio/") => (Symbols.mic_rounded, "Voice message"),
    _ when mime.startsWith("video/") || m.durationMs != null => (
      Symbols.videocam_rounded,
      "Video",
    ),
    _ when mime.startsWith("image/") => (Symbols.photo_rounded, "Photo"),
    _ => (
      Symbols.attach_file_rounded,
      m.filename.trim().isNotEmpty ? m.filename : "File",
    ),
  };
  return (
    icon: icon,
    text: caption != null && caption.isNotEmpty ? caption : fallback,
  );
}

/// Icon and label for the message a reply quotes. The core sends a quoted
/// sticker's image with [stickerLabel] as its text, and no kind.
PreviewPresentation quotePreview(
  ReplyQuote quote,
  String Function(String) formatBody,
) => switch (quote.media) {
  final MediaInfo m? => mediaPreview(
    m,
    sticker: quote.body?.trim() == stickerLabel,
  ),
  null => previewPresentation(formatBody(quote.body ?? "…")),
};

/// Icon and label for an event preview (such as the composer reply bar).
PreviewPresentation eventPreview(
  Event event,
  String Function(String) formatBody,
) {
  if (event.media case final m?) {
    return mediaPreview(m, sticker: event.kind == "sticker");
  }
  if (event.geo != null || event.kind == "location") {
    return (icon: Symbols.location_on_rounded, text: "Location");
  }
  if (event.kind == "utd") {
    return (icon: Symbols.lock_rounded, text: "Unable to decrypt");
  }
  return previewPresentation(formatBody(event.body));
}

/// Maps plain-text media and status preview labels to their Material Symbols
/// icon so rows and quotes never rely on emoji prefixes.
PreviewPresentation previewPresentation(String raw) => switch (raw.trim()) {
  "Photo" => (icon: Symbols.photo_rounded, text: "Photo"),
  "Video" => (icon: Symbols.videocam_rounded, text: "Video"),
  "Voice message" ||
  "Audio" => (icon: Symbols.mic_rounded, text: "Voice message"),
  "File" => (icon: Symbols.attach_file_rounded, text: "File"),
  "Attachment" => (icon: Symbols.attach_file_rounded, text: "Attachment"),
  "Attachment unavailable" => (
    icon: Symbols.attach_file_rounded,
    text: "Attachment unavailable",
  ),
  "Attachments unavailable" => (
    icon: Symbols.attach_file_rounded,
    text: "Attachments unavailable",
  ),
  "Location" => (icon: Symbols.location_on_rounded, text: "Location"),
  stickerLabel => (icon: Symbols.sticker_rounded, text: stickerLabel),
  "Voice call" => (icon: Symbols.call_rounded, text: "Voice call"),
  "Video call" => (icon: Symbols.videocam_rounded, text: "Video call"),
  "Unable to decrypt" => (
    icon: Symbols.lock_rounded,
    text: "Unable to decrypt",
  ),
  "Unable to decrypt this message" => (
    icon: Symbols.lock_rounded,
    text: "Unable to decrypt this message",
  ),
  _ => (icon: null, text: raw),
};
