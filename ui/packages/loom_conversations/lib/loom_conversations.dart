import "package:flutter/services.dart";

const _channel = MethodChannel("loom/conversations");

/// Publishes the room as an Android conversation shortcut, so its
/// notifications land in the Conversations section and the launcher lists
/// it. [icon] is a cached photo file; without one the app icon stands in.
/// A [group] has no single person behind it.
Future<void> publishConversation(
  String roomId, {
  required String name,
  required bool group,
  String? icon,
}) => _channel.invokeMethod("publish", {
  "roomId": roomId,
  "name": name,
  "icon": icon,
  "group": group,
});

/// Writes a round avatar PNG to [out]: the cached [photo] file, else
/// [initials], else a person, on an ARGB [color].
Future<void> drawFace(
  String out, {
  required int color,
  String? photo,
  String? initials,
}) => _channel.invokeMethod("face", {
  "out": out,
  "color": color,
  "photo": photo,
  "initials": initials,
});

/// Lets the room's showing notification [id] open as a bubble (Android 11+),
/// without alerting again. Call after showing it with the room's shortcut.
Future<void> allowBubble(int id, String roomId) =>
    _channel.invokeMethod("bubble", {"id": id, "roomId": roomId});

/// Refresh Android Direct Share without publishing message bodies.
Future<void> shareConversations(List<Map<String, String>> rooms) =>
    _channel.invokeMethod("recent", {"rooms": rooms});
