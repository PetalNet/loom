import "dart:convert";

import "package:flutter/foundation.dart";

import "../../composer/application/room_drafts.dart";
import "../../media/data/media_drafts.dart";
import "contacts.dart";

/// Where drafts of iMessage chats were before those were Matrix rooms: files,
/// words, and messages the app was closed on before they were sent (#447).
const _files = "local:imessage";
const _words = "local:imessage:text";
const _unsent = "local:imessage:unsent";
const _listed = "local:imessage:rooms";

/// Moves what was not sent in the chats of [scope] to where the drafts of any
/// room are. [routes] are the chats known otherwise. Nothing is sent: what
/// the worker was given is in the chat, and the rest is a draft again. False if
/// some of it did not fit, which stays where it was for the next time.
Future<bool> moveAppleDrafts({
  required String scope,
  required Iterable<Direct> routes,
  required String user,
  required RoomDrafts drafts,
  required Future<String> Function(Direct route) open,
}) => MediaDrafts.together((saved) async {
  final List<DraftItem> chats = await saved.readable(_unsent, _listed);
  final Map<String, Object?> index = chats.isEmpty
      ? {}
      : jsonDecode(utf8.decode(chats.first.bytes)) as Map<String, Object?>;
  final all = <Direct>{
    ...routes,
    for (final Object? chat in index.values)
      if (chat case [final String of, final String sender, final String peer, _]
          when of == scope)
        (sender: sender, peer: peer),
  };
  var whole = true;
  for (final route in all) {
    final String hash = localRoomHash(localRoomId(route, scope))!;
    final old = "$_files:$hash";
    final List<DraftItem> staged = await saved.readable(_files, old);
    final List<DraftItem> text = await saved.readable(_words, old);
    final List<DraftItem> list = await saved.readable(_unsent, old);
    if (staged.isEmpty && text.isEmpty && list.isEmpty) continue;

    final words = <String>[];
    final files = <DraftItem>[];
    final copies = <String>[];
    final items = <Map<String, Object?>>[
      if (list.firstOrNull case final list?)
        for (final item in jsonDecode(utf8.decode(list.bytes)) as List<Object?>)
          item! as Map<String, Object?>,
    ];
    // The worker has these files, whatever else still holds them, and what was
    // said with them.
    final said = <(Object?, Object?)>{
      for (final m in items)
        if (m["handed"] == true && m["fileId"] != null)
          (m["fileId"], m["text"]),
    };
    final Set<Object?> handed = {for (final (id, _) in said) id};
    for (final m in items) {
      if (m["file"] != null) copies.add("$old:${m["id"]}");
      if (m["handed"] == true) continue;
      final Object? id = m["fileId"];
      // Words written anew for another try are nowhere else.
      if (!said.contains((id, m["text"]))) words.add(m["text"]! as String);
      if (m["file"] == null ||
          handed.contains(id) ||
          staged.any((f) => f.id != null && f.id == id)) {
        continue;
      }
      files.addAll(await saved.readable(_unsent, copies.last));
    }
    // The caption of what is staged is on the first file, and moves to what
    // is first now.
    files.addAll([
      for (final (i, item) in staged.indexed)
        if (!handed.contains(item.id))
          if (i == 0) _said(item, "") else item,
    ]);
    if (staged case [final first, ...]
        when !said.contains((first.id, first.caption))) {
      words.add(first.caption);
    }
    words.addAll(text.map((item) => item.caption));

    final left = <DraftItem>[];
    if (words.any((w) => w.trim().isNotEmpty) || files.isNotEmpty) {
      final String room = await open(route);
      // Something may have been written there since.
      final List<DraftItem> there = await saved.readable(user, room);
      var draft = "";
      for (final String said in [
        ?there.firstOrNull?.caption,
        drafts.read(room).text,
        ...words,
      ]) {
        // Some may be there already, if this was cut short the last time.
        if (said.trim().isEmpty || "\n$draft\n".contains("\n$said\n")) continue;
        draft = draft.isEmpty ? said : "$draft\n$said";
      }
      files.removeWhere((file) => there.any((f) => _same(f, file)));
      final List<DraftItem> fits = there.toList();
      int size = fits.fold(utf8.encode(draft).length, _add);
      for (final file in files) {
        if (fits.length < draftItemLimit &&
            _add(size, file) < draftByteLimit - _spare) {
          size = _add(size, file);
          fits.add(file);
        } else {
          left.add(file);
        }
      }
      if (fits case [final first, ...final rest]) {
        await saved.save(user, room, [_said(first, draft), ...rest]);
        drafts.write(room, "", null);
      } else {
        drafts.write(room, draft, null);
      }
      // The old copy goes only once this one is safe. The queue is held here,
      // so it is written from here.
      await drafts.saveLocal(saved);
      whole = whole && left.isEmpty;
    }
    for (final (String owner, String key) in [
      for (final copy in copies) (_unsent, copy),
      (_unsent, old),
      (_words, old),
    ]) {
      await saved.save(owner, key, []);
    }
    await saved.save(_files, old, left);
  }
  index.removeWhere(
    (_, chat) => chat is List<Object?> && chat.firstOrNull == scope,
  );
  await saved.save(_unsent, _listed, [
    if (index.isNotEmpty)
      (
        id: null,
        name: "",
        mime: "application/json",
        bytes: utf8.encode(jsonEncode(index)),
        caption: "",
        voiceMs: null,
        voiceBars: null,
      ),
  ]);
  return whole;
});

/// Room for what packing a draft adds to it.
const int _spare = 64 * 1024;
int _add(int size, DraftItem item) =>
    size + item.bytes.length + utf8.encode(item.caption).length;

bool _same(DraftItem a, DraftItem b) =>
    a.id == b.id && a.name == b.name && listEquals(a.bytes, b.bytes);

DraftItem _said(DraftItem item, String caption) => (
  id: item.id,
  name: item.name,
  mime: item.mime,
  bytes: item.bytes,
  caption: caption,
  voiceMs: item.voiceMs,
  voiceBars: item.voiceBars,
);
