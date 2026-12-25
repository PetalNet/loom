import "dart:convert";
import "dart:typed_data";

import "package:image_picker/image_picker.dart" show XFile;

import "media_drafts.dart";

typedef DraftPick = ({XFile file, String caption});
typedef StagedMedia = ({
  List<DraftPick> items,
  int? voiceMs,
  List<double>? voiceBars,
});

/// A recorder's waveform as drafts keep it, each level from 0 to 255.
Uint8List? levels(List<double>? bars) => bars == null
    ? null
    : Uint8List.fromList([
        for (final bar in bars) (bar.clamp(0, 1) * 255).round(),
      ]);

/// Snapshot list membership and captions immediately. Opening the files is
/// ordered with saves, clears and restores, even when the route is gone.
final class StagedDrafts {
  new _(List<DraftPick> items, int? voiceMs, List<double>? voiceBars)
    : _items = List.of(items),
      _voiceMs = items.length == 1 ? voiceMs : null,
      _voiceBars = levels(voiceBars);

  final List<DraftPick> _items;
  final int? _voiceMs;
  final Uint8List? _voiceBars;

  // An absent MIME is valid for a recording from a native picker.
  static int? _voice(String? mime, int? duration) =>
      duration != null &&
          duration > 0 &&
          (mime == null || mime.startsWith("audio/"))
      ? duration
      : null;

  static Future<void> save(
    String user,
    String room,
    List<DraftPick> items,
    int? voiceMs, [
    List<double>? voiceBars,
  ]) => MediaDrafts.savePrepared(
    user,
    room,
    StagedDrafts._(items, voiceMs, voiceBars)._read,
  );

  /// Adds [items] to what the draft holds, with nothing saved in between. What
  /// can't be read is set aside, so these are not lost with it.
  static Future<void> add(
    String user,
    String room,
    List<DraftPick> items,
    int? voiceMs, [
    List<double>? voiceBars,
  ]) {
    final more = StagedDrafts._(items, voiceMs, voiceBars);
    return MediaDrafts.together((drafts) async {
      final List<DraftItem> added = await more._read();
      await drafts.save(user, room, [
        ...await drafts.load(user, room, orAside: true),
        ...added,
      ]);
    });
  }

  Future<List<DraftItem>> _read() async {
    // Check the whole batch before reading any bytes. Oversized attachments
    // remain sendable; only persistence is refused.
    int remaining = draftByteLimit;
    if (_items.length > draftItemLimit) {
      throw StateError("Too many attachments");
    }
    final sizes = <int>[];
    for (final DraftPick item in _items) {
      final int size = await item.file.length();
      remaining -=
          size +
          utf8.encode(item.caption).length +
          utf8.encode(item.file.name).length +
          utf8.encode(item.file.mimeType ?? "").length;
      if (size < 0 || remaining < 0) {
        throw StateError("Draft exceeds local storage limit");
      }
      sizes.add(size);
    }
    final result = <DraftItem>[];
    for (final (i, item) in _items.indexed) {
      final XFile file = item.file;
      final Uint8List bytes = await file.readAsBytes();
      if (bytes.length != sizes[i]) {
        throw StateError("Attachment changed while saving");
      }
      final int? voiceMs = _voice(file.mimeType, _voiceMs);
      result.add((
        name: file.name,
        mime: file.mimeType,
        bytes: bytes,
        caption: item.caption,
        voiceMs: voiceMs,
        voiceBars: voiceMs == null ? null : _voiceBars,
      ));
    }
    return result;
  }

  static Future<StagedMedia> load(
    String user,
    String room, {
    bool orAside = false,
  }) async {
    final List<DraftItem> saved = await MediaDrafts.load(
      user,
      room,
      orAside: orAside,
    );
    final int? voiceMs = saved.length == 1
        ? _voice(saved.single.mime, saved.single.voiceMs)
        : null;
    return (
      items: [
        for (final item in saved)
          (
            // IO derives the name from path. Web uses name and creates its
            // own blob URL. Always read the XFile, never open this path.
            file: XFile.fromData(
              item.bytes,
              name: item.name,
              path: item.name,
              mimeType: item.mime,
            ),
            caption: item.caption,
          ),
      ],
      voiceMs: voiceMs,
      voiceBars: switch (saved.singleOrNull?.voiceBars) {
        final Uint8List levels? when voiceMs != null => [
          for (final level in levels) level / 255,
        ],
        _ => null,
      },
    );
  }
}
