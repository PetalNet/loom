import "dart:convert";
import "dart:ui" as ui;

import "package:flutter/foundation.dart";
import "package:flutter/widgets.dart" show IconData;
import "package:material_symbols_icons/symbols.dart";

import "../../../shared/debug.dart";
import "../../ghost/ghost_store.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";

enum NoticePreview {
  full("Full", "Show sender, message and available media"),
  sender("Sender only", "Hide text, captions, attachments and reply history"),
  private("Private", "Show only Loom and “New message”");

  new(this.label, this.description);
  final String label;
  final String description;
  static NoticePreview parse(String name) =>
      values.where((p) => p.name == name).firstOrNull ?? private;
}

/// Resolve from disk in background isolates and when another tab may have
/// changed a preference. Never display account identifiers while uncertain.
class NoticePolicy {
  const new({
    required this.enabled,
    required this.preview,
    required this.allowRead,
    this.privateReceipt = false,
    this.label,
    this.artwork,
  });

  static const unknown = NoticePolicy(
    enabled: true,
    preview: NoticePreview.private,
    allowRead: false,
  );

  final bool enabled;
  final NoticePreview preview;
  final bool allowRead;
  final bool privateReceipt;
  final String? label;
  final Uint8List? artwork;

  static Future<NoticePolicy> load(
    LoomSession session,
    String id, {
    RoomSummary? room,
    Control? snapshot,
    GhostController? ghost,
    ValueChanged<RoomSummary>? onObserved,
  }) async {
    try {
      final Control prefs = snapshot ?? await Control.load(session.userId());
      if (room != null) {
        prefs.observe(room);
      } else if (!prefs.knows(id)) {
        // A cold background start can miss this deadline. The room then
        // takes the strictest preference it could have; see [_resolve].
        try {
          // Timing out the stream cancels the subscription too.
          final List<RoomSummary> rooms = await session
              .rooms()
              .timeout(const Duration(seconds: 3))
              .first;
          final RoomSummary? match = rooms.where((r) => r.id == id).firstOrNull;
          if (match != null) {
            prefs.observe(match);
            onObserved?.call(match);
          }
        } on Object {
          trace("Notification room lookup unavailable");
        }
      }
      final GhostController guard =
          ghost ??
          (prefs.store != null
              ? GhostController(session.userId(), prefs.store)
              : await GhostController.forSession(session));
      return await _resolve(prefs, guard, id);
    } on Object {
      return unknown;
    }
  }
}

/// Both notifications and Android share suggestions can reveal a chat name.
(bool, NoticePreview) noticeVisibility(Control prefs, String id) {
  if (!prefs.valid) return (false, NoticePreview.private);
  final String scope = roomScope(id);
  final String? service = prefs.service(id);
  final bool uncertain =
      prefs.account(id) == null &&
      prefs.savedAccounts.any(
        (account) => service == null || account.startsWith("account:$service:"),
      );
  final bool enabled =
      prefs.value("notifications", true, scope: scope) &&
      !(uncertain &&
          prefs.savedAccounts.any(
            (account) =>
                (service == null || account.startsWith("account:$service:")) &&
                prefs.turnedOff(account),
          ));
  NoticePreview preview = enabled
      ? NoticePreview.parse(
          prefs.value("notificationPreview", "full", scope: scope),
        )
      : NoticePreview.private;
  // The room's account isn't known, so any that could own it may hide the
  // preview, unless the chat has its own setting.
  if (uncertain && prefs.local("notificationPreview", scope) == null) {
    for (final String account in prefs.savedAccounts) {
      if (service != null && !account.startsWith("account:$service:")) continue;
      if (prefs.local("notificationPreview", account) case final String name) {
        final NoticePreview theirs = NoticePreview.parse(name);
        if (theirs.index > preview.index) preview = theirs;
      }
    }
  }
  return (enabled, preview);
}

Future<NoticePolicy> _resolve(
  Control prefs,
  GhostController ghost,
  String id,
) async {
  final String scope = roomScope(id);
  if (!prefs.valid) return NoticePolicy.unknown;
  final (bool enabled, NoticePreview preview) = noticeVisibility(prefs, id);
  final bool known = prefs.knows(id);
  final canIdentify = preview != NoticePreview.private;
  final String? icon = canIdentify ? prefs.icon(id) : null;
  // Only a name chosen for the account: the app the other person uses
  // (#434) is the chat's badge, not something a notification says.
  final String label = canIdentify ? prefs.accountLabel(id, "") : "";
  final String subtext = [
    if (icon != null && icon.startsWith("emoji:")) icon.substring(6),
    if (label.isNotEmpty) label,
  ].join(" ");
  Uint8List? image;
  if (icon != null && icon.startsWith("image:")) {
    try {
      image = base64Decode(icon.substring(6));
    } on FormatException {
      // An invalid account picture should not prevent a notification.
    }
  }
  if (icon != null && icon.startsWith("symbol:")) {
    try {
      image = await _symbol(icon);
    } on Object {
      // Some headless runtimes lack an available font or raster surface.
    }
  }
  return NoticePolicy(
    enabled: enabled,
    preview: preview,
    allowRead: known && !ghost.isRoomProtected(id),
    privateReceipt: prefs.value("privateReceipts", false, scope: scope),
    label: subtext.isEmpty ? null : subtext,
    artwork: image,
  );
}

final _symbolCache = <String, Uint8List?>{};

Future<Uint8List?> _symbol(String data) async {
  if (_symbolCache.containsKey(data)) return _symbolCache[data];
  final List<String> parts = data.split(":");
  if (parts.length != 3) return null;
  final int? code = int.tryParse(parts[1]);
  final int? color = int.tryParse(parts[2]);
  if (code == null || code < 0 || code > 0x10ffff || color == null) return null;
  const IconData sample = Symbols.work_rounded;
  final String? font = sample.fontPackage == null
      ? sample.fontFamily
      : "packages/${sample.fontPackage}/${sample.fontFamily}";
  final ui.Paragraph glyph =
      (ui.ParagraphBuilder(
              ui.ParagraphStyle(
                fontFamily: font,
                fontSize: 68,
                textAlign: ui.TextAlign.center,
              ),
            )
            ..pushStyle(ui.TextStyle(color: const ui.Color(0xffffffff)))
            ..addText(String.fromCharCode(code)))
          .build()
        ..layout(const ui.ParagraphConstraints(width: 96));
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder)
    ..drawCircle(
      const ui.Offset(48, 48),
      48,
      ui.Paint()..color = ui.Color(color),
    )
    ..drawParagraph(glyph, ui.Offset(0, (96 - glyph.height) / 2));
  final ui.Picture picture = recorder.endRecording();
  glyph.dispose();
  try {
    final ui.Image image = await picture.toImage(96, 96);
    try {
      final ByteData? bytes = await image.toByteData(
        format: ui.ImageByteFormat.png,
      );
      final Uint8List? encoded = bytes?.buffer.asUint8List();
      if (_symbolCache.length >= 32) _symbolCache.clear();
      _symbolCache[data] = encoded;
      return encoded;
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}
