import "dart:convert";
import "dart:typed_data";

import "package:image_picker/image_picker.dart" show XFile;

import "media_drafts.dart";

/// A staged file. Its `id` is made anew each time a file is staged, and it
/// keeps that while it is saved, being sent, returned and removed. Only the ID
/// says whether two are the same: one photo can be staged twice, and two can
/// share a name.
typedef DraftPick = ({String id, XFile file, String caption});

int _made = 0;
String _newId() =>
    "${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-${_made++}";

/// Stages [file], as a file no draft has held.
DraftPick newPick(XFile file, {String caption = ""}) =>
    (id: _newId(), file: file, caption: caption);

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

DraftItem _withId(DraftItem item, String id) => (
  id: id,
  name: item.name,
  mime: item.mime,
  bytes: item.bytes,
  caption: item.caption,
  voiceMs: item.voiceMs,
  voiceBars: item.voiceBars,
);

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

  /// Adds those of [items] the draft doesn't hold yet, with nothing saved in
  /// between. A damaged draft is kept apart.
  static Future<void> add(
    String user,
    String room,
    List<DraftPick> items,
    int? voiceMs, [
    List<double>? voiceBars,
  ]) {
    final snapshot = List<DraftPick>.of(items);
    return MediaDrafts.together((drafts) async {
      final List<DraftItem> saved = await drafts.readable(user, room);
      final Set<String?> held = {for (final item in saved) item.id};
      final more = <DraftPick>[
        for (final item in snapshot)
          if (!held.contains(item.id)) item,
      ];
      if (more.isEmpty) return;
      await drafts.save(user, room, [
        ...saved,
        ...await StagedDrafts._(more, voiceMs, voiceBars)._read(),
      ]);
    });
  }

  /// Takes the file with this [id] out of the draft, if it is there.
  static Future<void> remove(String user, String room, String id) =>
      MediaDrafts.together((drafts) async {
        final List<DraftItem> saved = await drafts.readable(user, room);
        final List<DraftItem> left = [
          for (final item in saved)
            if (item.id != id) item,
        ];
        if (left.length < saved.length) await drafts.save(user, room, left);
      });

  Future<List<DraftItem>> _read() async {
    try {
      return await _open();
    } on Exception {
      // The file itself is gone, which no later try can mend.
      throw StateError("Attachment can't be read");
    }
  }

  Future<List<DraftItem>> _open() async {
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
        id: item.id,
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

  static Future<StagedMedia> load(String user, String room) async {
    final List<DraftItem> saved = await MediaDrafts.together((drafts) async {
      final List<DraftItem> held = await drafts.load(user, room);
      if (held.every((item) => item.id != null)) return held;
      // Saved before files had an ID. It is saved with them first, or it would
      // get others the next time.
      final List<DraftItem> named = [
        for (final item in held) _withId(item, item.id ?? _newId()),
      ];
      await drafts.save(user, room, named);
      return named;
    });
    final int? voiceMs = saved.length == 1
        ? _voice(saved.single.mime, saved.single.voiceMs)
        : null;
    return (
      items: [
        for (final item in saved)
          (
            id: item.id!,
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
