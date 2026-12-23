import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../features/session/domain/session.dart";

/// A one-line preview's optional Material Symbols icon and clean plain text.
typedef PreviewPresentation = ({IconData? icon, String text});

/// Icon and label for a [MediaInfo] attachment in quotes, reply bars and lists.
PreviewPresentation mediaPreview(MediaInfo m) {
  final caption = m.caption?.trim();
  final mime = m.mimetype ?? "";
  final (icon, fallback) = switch (mime) {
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

/// Icon and label for an event preview (such as the composer reply bar).
PreviewPresentation eventPreview(
  Event event,
  String Function(String) formatBody,
) {
  if (event.media case final m?) return mediaPreview(m);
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
  "Location" => (icon: Symbols.location_on_rounded, text: "Location"),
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
