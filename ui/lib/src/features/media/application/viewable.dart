import "../../session/domain/session.dart";

/// Photos and videos open in the viewer; other files do not.
bool isViewable(Event e) => _isKind(e, "image") || isVideo(e);

/// Whether [e] is a video, which the viewer plays.
bool isVideo(Event e) => _isKind(e, "video");

/// The file's own type decides. Matrix lets a sender leave it out, and some
/// send one that says nothing; then what the message was sent as does.
bool _isKind(Event e, String kind) => switch (e.media?.mimetype) {
  _ when e.media == null => false,
  null || "" || "application/octet-stream" => e.kind == kind,
  final String mime => mime.startsWith("$kind/"),
};
