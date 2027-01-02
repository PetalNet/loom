import "dart:async";
import "dart:convert";
import "dart:io";
import "dart:math";
import "dart:typed_data";

import "package:crypto/crypto.dart";

import "package:loom_openbubbles_engine/loom_openbubbles_bridge.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_engine.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_engine_generated.dart"
    as native;

import "call_operations.dart";
import "capabilities.dart";
import "game_invite.dart";
import "history_reader.dart";
import "media_message.dart";
import "history_journal.dart";
import "live_media_store.dart";

part "direct_controls.dart";
part "live_media.dart";
part "history_operations.dart";

typedef Json = Map<String, Object?>;

final _id = RegExp(r"^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$");
final _address = RegExp(
  r"^(?:tel:\+[1-9][0-9]{5,14}|mailto:[^\s@,:;<>]+@[^\s@,:;<>]+)$",
);

bool _valid(String? value) =>
    value != null && value.length <= 512 && _address.hasMatch(value);

const _tapbacks = <String, native.Reaction>{
  "heart": native.Reaction.heart(),
  "like": native.Reaction.like(),
  "dislike": native.Reaction.dislike(),
  "laugh": native.Reaction.laugh(),
  "emphasize": native.Reaction.emphasize(),
  "question": native.Reaction.question(),
};

native.MessageParts _parts(String text) => native.MessageParts(
  field0: [
    native.IndexedMessagePart(
      idx: 0,
      part_: native.MessagePart.text(
        text,
        const native.TextFormat.flags(
          native.TextFlags(
            bold: false,
            italic: false,
            underline: false,
            strikethrough: false,
          ),
        ),
      ),
    ),
  ],
);

String? _singleText(native.MessageParts parts) {
  if (parts.field0.length != 1) return null;
  final part = parts.field0.single;
  if ((part.idx ?? 0) != 0 || part.ext != null) return null;
  if (part.part_ case native.MessagePart_Text(:final field0)) {
    if (field0.length <= 16384 && field0.trim().isNotEmpty) return field0;
  }
  return null;
}

typedef _Change = ({
  String target,
  String kind,
  String actor,
  String? value,
  bool enable,
  int time,
});

_Change? _decode(native.Message message, String actor, int time) {
  switch (message) {
    case native.Message_React(:final field0):
      if (field0.toPart != 0) return null;
      if (field0.reaction case native.ReactMessageType_React(
        :final reaction,
        :final enable,
      )) {
        for (final entry in _tapbacks.entries) {
          if (entry.value == reaction)
            return (
              target: field0.toUuid.toLowerCase(),
              kind: "reaction",
              actor: actor,
              time: time,
              value: entry.key,
              enable: enable,
            );
        }
      }
    case native.Message_Edit(:final field0):
      final text = _singleText(field0.newParts);
      if (field0.editPart != 0 || text == null) return null;
      return (
        target: field0.tuuid.toLowerCase(),
        kind: "edit",
        actor: actor,
        time: time,
        value: text,
        enable: true,
      );
    case native.Message_Unsend(:final field0):
      if (field0.editPart != 0) return null;
      return (
        target: field0.tuuid.toLowerCase(),
        kind: "unsend",
        actor: actor,
        time: time,
        value: null,
        enable: true,
      );
    default:
      return null;
  }
  return null;
}

class _Row {
  _Row(this.data);
  final Json data;
  final reactionTimes = <String, int>{};
  int? editedAt;

  bool matches(String a, String b) =>
      (data["sender"] == a && data["recipient"] == b) ||
      (data["sender"] == b && data["recipient"] == a);

  bool get available =>
      data["actionable"] == true &&
      data["pendingAction"] == null &&
      data["actionError"] == null;

  bool eligible(String actor, String kind, int time) {
    if (data["unsent"] == true) return false;
    if (data["actionable"] != true &&
        !(kind == "unsend" && data["game"] != null))
      return false;
    final elapsed = time - (data["time"]! as int);
    if (elapsed < 0) return false;
    if (kind == "reaction") return true;
    if (actor != data["sender"]) return false;
    if (kind == "unsend") return elapsed < 120000;
    return kind == "edit" &&
        data["media"] == null &&
        data["attachments"] == null &&
        elapsed < 900000 &&
        (data["editCount"] as int? ?? 0) < 5;
  }

  void apply(_Change change) {
    final actor = change.actor;
    final time = change.time;
    if (!eligible(actor, change.kind, time)) return;
    switch (change.kind) {
      case "reaction":
        if ((reactionTimes[actor] ?? -1) > time) return;
        reactionTimes[actor] = time;
        final reactions = Map<String, String>.of(
          data["reactions"] as Map<String, String>? ?? const {},
        );
        if (change.enable) {
          reactions[actor] = change.value!;
        } else if (reactions[actor] == change.value) {
          reactions.remove(actor);
        }
        data["reactions"] = reactions;
      case "edit":
        if ((editedAt ?? -1) > time) return;
        editedAt = time;
        data["text"] = change.value;
        if (faceTimeLink(change.value!) == null) {
          data.remove("faceTimeInvitation");
        } else {
          data["faceTimeInvitation"] = true;
        }
        data["edited"] = true;
        data["editCount"] = (data["editCount"] as int? ?? 0) + 1;
      case "unsend":
        data["unsent"] = true;
        data["actionable"] = false;
        data["text"] = "Message unsent";
        data.remove("game");
        data.remove("media");
        data.remove("attachments");
        data.remove("unavailableAttachments");
        data.remove("faceTimeInvitation");
        data.remove("reactions");
        data.remove("replyTo");
        data.remove("actionError");
    }
  }
}

/// Transient private worker projection. Never replays sends, acknowledges
/// delivery, or treats a successful native send job as recipient delivery.
class DirectMessages {
  DirectMessages({
    int Function()? now,
    this.onIncoming,
    this.onAttachment,
    this.onForget,
  }) : _now = now ?? (() => DateTime.now().millisecondsSinceEpoch);
  final void Function(Json)? onIncoming;

  /// Called with the opaque source of each attachment a row shows, and with
  /// the source again once that message is unsent.
  final void Function(String source, native.Attachment attachment)?
  onAttachment;
  final void Function(String source)? onForget;
  final int Function() _now;
  final _messages = <String, _Row>{};
  final _attachments = <String, native.Attachment>{};
  final _submitted = <String>{};
  final _seen = <String>{};
  final _pending = <String, _Change>{};
  final _typing = <(String, String), int>{};
  final _threads = <(String, String), String>{};
  List<String> handles = const [];
  List<Json> get rows {
    final result = <Json>[];
    var remaining = 192 * 1024;
    for (final row in _messages.values.toList().reversed) {
      remaining -= utf8.encode(jsonEncode(row.data)).length;
      if (remaining < 0) break;
      result.add(Map.of(row.data));
    }
    return result.reversed.toList();
  }

  Iterable<String> _sources(Json row) sync* {
    final single = (row["media"] as Json?)?["source"];
    if (single is String) yield single;
    final list = row["attachments"];
    if (list is List) {
      for (final item in list) {
        final source = (item as Json?)?["source"];
        if (source is String) yield source;
      }
    }
  }

  bool _hasSource(Json row, String source) => _sources(row).contains(source);

  void _put(String id, Json row) {
    _messages[id] = _Row(row);
    while (_messages.length > 100) {
      final evicted = _messages.remove(_messages.keys.first)!;
      for (final source in _sources(evicted.data)) {
        _attachments.remove(source);
      }
    }
  }

  void _apply(_Row row, _Change change) {
    final sources = _sources(row.data).toList();
    row.apply(change);
    if (sources.isNotEmpty &&
        row.data["media"] == null &&
        row.data["attachments"] == null) {
      for (final source in sources) {
        _attachments.remove(source);
        onForget?.call(source);
      }
    }
  }

  void clearHistory() {
    _messages.clear();
    _attachments.clear();
    _pending.clear();
    _typing.clear();
    _threads.clear();
    // Keep operation IDs to suppress late confirmations and duplicate echoes.
  }

  void clear() {
    clearHistory();
    _submitted.clear();
    _seen.clear();
    handles = const [];
  }

  bool _pair(String sender, String recipient) =>
      _valid(sender) &&
      _valid(recipient) &&
      handles.contains(sender) &&
      !handles.any((s) => s.toLowerCase() == recipient.toLowerCase());

  void receive(native.MessageInst event) {
    if (_receipt(event)) return;
    final chat = event.conversation;
    final sender = event.sender;
    final id = event.id.toLowerCase();
    if (chat == null ||
        chat.cvName?.isNotEmpty == true ||
        sender == null ||
        !_valid(sender) ||
        event.verificationFailed ||
        !_id.hasMatch(id) ||
        _messages.containsKey(id) ||
        _submitted.contains(id) ||
        _seen.contains(id) ||
        chat.participants.length > 2 ||
        chat.participants.toSet().length != chat.participants.length)
      return;
    final participants = {...chat.participants, sender};
    if (participants.length != 2) return;
    final peer = participants.firstWhere((s) => s != sender);
    final mine = _pair(sender, peer);
    if (!mine && !_pair(peer, sender)) return;
    final time = event.sentTimestamp;
    if (event.message case native.Message_Typing(
      :final field0,
      :final field1,
    )) {
      if (mine || field1 != null || (_now() - time).abs() > 6000) return;
      _typing.remove((peer, sender));
      if (field0 && _typing.length < 128) {
        _typing[(peer, sender)] = _now() + 6000;
      }
      return;
    }
    if (event.message case native.Message_Message(:final field0)) {
      if (field0.service is! native.MessageType_IMessage) return;
      final game = gameInvite(field0.app);
      final words = StringBuffer();
      final files = <native.Attachment>[];
      var droppedFiles = 0;
      var sawSkippedMedia = false;
      var seenRealPart = false;
      var firstRealIsAttachment = false;
      if (game != null) {
        words.write("GamePigeon invitation");
      } else {
        for (final item in field0.parts.field0) {
          switch (item.part_) {
            case native.MessagePart_Text(:final field0):
              if (field0.isNotEmpty) seenRealPart = true;
              words.write(field0);
            case native.MessagePart_Mention(:final field1):
              if (field1.isNotEmpty) seenRealPart = true;
              words.write(field1);
            case native.MessagePart_Attachment(:final field0):
              // Live Photo companion motion clips (iris) and SMIL layout parts
              // are never standalone attachments.
              if (field0.iris ||
                  openBubblesMediaMime(field0.mime) == "application/smil") {
                sawSkippedMedia = true;
                continue;
              }
              if (!seenRealPart) {
                seenRealPart = true;
                firstRealIsAttachment = true;
              }
              files.add(field0);
            case native.MessagePart_Object(:final field0):
              seenRealPart = true;
              if (field0.trim().isNotEmpty) {
                words.write(field0);
              } else {
                droppedFiles++;
              }
          }
          if (words.length > 16384) return;
        }
      }
      if (words.isEmpty && files.isEmpty && droppedFiles == 0) {
        if (!sawSkippedMedia) return;
        droppedFiles = 1;
      }
      if (!mine) _typing.remove((peer, sender));
      final reply = field0.replyGuid?.toLowerCase();
      // Apple names the exact words answered ("0:0:13"), and the message may
      // have come before this worker started. Neither makes it less a reply;
      // only one that belongs to another chat is not shown as such.
      final linked =
          reply != null &&
          _id.hasMatch(reply) &&
          (_messages[reply]?.matches(sender, peer) ?? true);
      final caption = words.toString().trim();
      final attached = <Json>[];
      if (game == null) {
        for (final file in files) {
          final entry = _attach(
            file,
            attached.isEmpty ? caption : "",
            field0.voice,
          );
          if (entry != null) {
            attached.add(entry);
          } else {
            droppedFiles++;
          }
        }
      }
      final media = attached.length == 1 ? attached.single : null;
      final attachments = attached.length > 1 ? attached : null;
      // Name attachments for alerts, previews and any later view that cannot
      // render them, without leaking raw placeholder tokens.
      final String text;
      if (game != null) {
        text = "GamePigeon invitation";
      } else if (attached.isNotEmpty) {
        if (caption.isNotEmpty) {
          text = caption;
        } else if (attached.length == 1) {
          final only = attached.single;
          final mime = only["mimetype"]! as String;
          if (field0.voice || mime.startsWith("audio/")) {
            text = "Voice message";
          } else if (mime.startsWith("image/")) {
            text = "Photo";
          } else if (mime.startsWith("video/")) {
            text = "Video";
          } else {
            final name = (only["filename"] as String? ?? "").trim();
            text = name.isNotEmpty ? name : "Attachment";
          }
        } else {
          final mimes = attached.map((m) => m["mimetype"]! as String);
          if (mimes.every((m) => m.startsWith("image/"))) {
            text = "${attached.length} photos";
          } else if (mimes.every((m) => m.startsWith("video/"))) {
            text = "${attached.length} videos";
          } else {
            text = "${attached.length} attachments";
          }
        }
      } else if (droppedFiles > 0) {
        final note = droppedFiles == 1
            ? "Attachment unavailable"
            : "Attachments unavailable";
        text = caption.isEmpty ? note : "$note\n$caption";
      } else {
        text = words.toString();
      }
      if (text.isEmpty || text.length > 16384) return;
      _put(id, {
        "media": ?media,
        "attachments": ?attachments,
        if (attached.isNotEmpty && droppedFiles > 0)
          "unavailableAttachments": droppedFiles,
        "id": id,
        "sender": sender,
        "recipient": peer,
        "time": time,
        "text": text,
        "mine": mine,
        "status": mine ? "submitted" : "received",
        "actionable":
            field0.app == null &&
            field0.scheduled == null &&
            ((!field0.voice && _singleText(field0.parts) != null) ||
                (media != null &&
                    droppedFiles == 0 &&
                    files.single.part_ == 0 &&
                    firstRealIsAttachment)),
        if (linked) "replyTo": reply,
        "game": ?game,
        if (game == null && faceTimeLink(words.toString()) != null)
          "faceTimeInvitation": true,
      });
      // This path accepts only newly received, verified direct messages.
      // Never derive alerts from poll snapshots, sent echoes or history.
      if (!mine) {
        onIncoming?.call({
          "id": id,
          "chat": sender,
          "sender": sender,
          "local": peer,
          "text": text,
        });
      }
    } else {
      final change = _decode(event.message, sender, time);
      if (change == null) return;
      final row = _messages[change.target];
      if (row == null || !row.matches(sender, peer)) return;
      _apply(row, change);
    }
    _seen.add(id);
    if (_seen.length > 10000) _seen.remove(_seen.first);
  }

  native.MessageInst prepare(Json command) {
    const invalid = OpenBubblesSessionException("invalid_send");
    const unavailable = OpenBubblesSessionException("invalid_target");
    final id = (command["id"]! as String).toLowerCase();
    final sender = command["sender"]! as String;
    final recipient = command["recipient"]! as String;
    final kind = command["type"] as String? ?? "send";
    final text = command["text"] as String?;
    if (!_id.hasMatch(id) ||
        !_pair(sender, recipient) ||
        _seen.contains(id) ||
        _messages.containsKey(id) ||
        _submitted.length >= 10000 ||
        _submitted.contains(id))
      throw invalid;
    final time = _now();
    final targetId =
        (command[kind == "send" ? "replyTo" : "targetId"] as String?)
            ?.toLowerCase();
    final row = _messages[targetId];
    if (targetId != null || kind != "send") {
      if (row == null || !row.matches(sender, recipient)) throw unavailable;
      if (row.data["pendingAction"] != null)
        throw const OpenBubblesSessionException("action_pending");
      if (!row.available ||
          (kind != "send" && !row.eligible(sender, kind, time)))
        throw unavailable;
    }
    if ((kind == "send" || kind == "edit") &&
        (text == null || text.length > 16384 || text.trim().isEmpty))
      throw invalid;
    final native.Message message;
    switch (kind) {
      case "send":
        message = native.Message.message(
          native.NormalMessage(
            parts: _parts(text!),
            service: const native.MessageType.iMessage(),
            voice: false,
            replyGuid: targetId,
            replyPart: targetId == null ? null : "0",
          ),
        );
        _put(id, {
          "id": id,
          "sender": sender,
          "recipient": recipient,
          "time": time,
          "text": text,
          "mine": true,
          "status": "sending",
          "actionable": false,
          "replyTo": ?targetId,
        });
      case "reaction":
        final reaction = _tapbacks[command["reaction"]];
        final enable = command["enable"];
        if (reaction == null || enable is! bool) throw invalid;
        final current =
            (row!.data["reactions"] as Map<String, String>?)?[sender];
        if ((current == command["reaction"]) == enable) throw unavailable;
        message = native.Message.react(
          native.ReactMessage(
            toUuid: targetId!,
            toPart: 0,
            toText: row.data["text"]! as String,
            reaction: native.ReactMessageType.react(
              reaction: reaction,
              enable: enable,
            ),
          ),
        );
      case "edit":
        message = native.Message.edit(
          native.EditMessage(
            tuuid: targetId!,
            editPart: 0,
            newParts: _parts(text!),
          ),
        );
      case "unsend":
        message = native.Message.unsend(
          native.UnsendMessage(tuuid: targetId!, editPart: 0),
        );
      default:
        throw invalid;
    }
    if (kind != "send") {
      _pending[id] = _decode(message, sender, time)!;
      row!.data["pendingAction"] = kind;
    }
    _submitted.add(id);
    final thread = _threads.putIfAbsent((sender, recipient), () => id);
    return native.MessageInst(
      id: id,
      sender: sender,
      sentTimestamp: time,
      sendDelivered: false,
      verificationFailed: false,
      conversation: native.ConversationData(
        participants: [recipient, sender],
        senderGuid: thread,
      ),
      message: message,
    );
  }

  // The native message factory awaits FFI before dispatch. Recheck ownership,
  // recency and target existence after that asynchronous boundary.
  bool authorize(String uuid, String sender, String recipient) {
    final id = uuid.toLowerCase();
    if (!_pair(sender, recipient) || !_submitted.contains(id)) return false;
    final change = _pending[id];
    if (change == null) {
      final row = _messages[id];
      if (row == null ||
          row.data["status"] != "sending" ||
          !row.matches(sender, recipient))
        return false;
      final reply = row.data["replyTo"];
      if (reply == null) return true;
      final origin = _messages[reply];
      return origin != null &&
          origin.available &&
          origin.matches(sender, recipient);
    }
    final row = _messages[change.target];
    return row != null &&
        row.matches(sender, recipient) &&
        change.actor == sender &&
        row.data["pendingAction"] == change.kind &&
        row.eligible(sender, change.kind, _now());
  }

  void confirm(String uuid, bool success) {
    final id = uuid.toLowerCase();
    if (!_submitted.contains(id)) return;
    final change = _pending.remove(id);
    if (change != null) {
      final row = _messages[change.target];
      if (row == null) return;
      row.data.remove("pendingAction");
      if (success) {
        _apply(row, change);
      } else if (row.data["unsent"] != true) {
        row.data["actionError"] = "send_uncertain";
        row.data["actionable"] = false;
      }
      return;
    }
    final row = _messages[id];
    if (row == null || row.data["status"] != "sending") return;
    row.data["status"] = success ? "submitted" : "uncertain";
    row.data["actionable"] = success;
  }
}

/// A random login namespace, independent of Apple identifiers and handles.
/// Never use the engine instance ID, which is shared by every login.
class HistoryScope {
  HistoryScope(String directory, {this.clearStaging})
    : _file = File("$directory/loom-history-scope");
  final File _file;
  final Future<void> Function(String)? clearStaging;

  // Missing is safe. Any other error must block credential replacement.
  Future<void> reset() async {
    try {
      final previous = await registered(newLogin: false);
      if (previous != null) {
        try {
          await clearStaging?.call(previous);
        } on Object {
          throw const OpenBubblesSessionException("history_scope_reset_failed");
        }
      }
      await _file.delete();
    } on PathNotFoundException {
      return;
    } on FileSystemException {
      throw const OpenBubblesSessionException("history_scope_reset_failed");
    }
  }

  Future<String?> registered({required bool newLogin}) async {
    try {
      if (newLogin) {
        final random = Random.secure();
        final value = List.generate(
          16,
          (_) => random.nextInt(256).toRadixString(16).padLeft(2, "0"),
        ).join();
        // A failed read need not mean an old installation without a scope.
        // Only a missing file or an explicit reset permits a new identity.
        await _file.create(exclusive: true);
        await _file.writeAsString(value, flush: true);
        return value;
      }
      if (await _file.length() != 32) return null;
      final value = await _file.readAsString();
      return RegExp(r"^[a-f0-9]{32}$").hasMatch(value) ? value : null;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }
}

/// One connection per isolated process. All calls are serialized, including
/// disposal. The owner terminates the worker after stop or a native timeout.
class OpenBubblesAdapter {
  OpenBubblesAdapter({
    Future<OpenBubblesSession> Function()? open,
    HistoryScope? scope,
    this.backgroundAllowed,
    void Function(Json)? onIncoming,
  }) : _scope = scope {
    _messages = DirectMessages(
      onIncoming: (event) {
        // Match localRoomId, including the active registration at event time.
        final route = jsonEncode([
          _historyScope,
          event["local"],
          event["chat"],
        ]);
        onIncoming?.call({
          ...event,
          "room": sha256.convert(utf8.encode(route)).toString(),
        });
      },
      onAttachment: (source, attachment) =>
          unawaited(_media.save(source, attachment)),
      onForget: (source) => unawaited(_media.forget(source)),
    );
    _open = open ?? _native;
  }
  final Future<bool> Function()? backgroundAllowed;
  HistoryScope? _scope;
  String? _historyScope;
  bool _newLogin = false;
  late final Future<OpenBubblesSession> Function() _open;
  late final DirectMessages _messages;
  late final _media = LiveMediaStore(scope: () => _historyScope);
  _Transfer? _transfer;
  OpenBubblesSession? _session;
  OpenBubblesRuntime? _runtime;
  CallOperations? _calls;
  Future<void> _tail = Future.value();
  bool _stopped = false;
  String? _connection;
  String? _failed;
  bool get _connected =>
      !_stopped &&
      _failed == null &&
      _runtime != null &&
      _connection == "connected";

  Future<OpenBubblesSession> _native() async {
    final engine = await LoomOpenBubblesEngine.initialize(
      instanceId: "4a647738-8024-4208-9114-d81159fc0409",
    );
    _scope = HistoryScope(
      engine.statePath,
      // The native store independently checks this worker's on-disk login
      // scope before deleting its encrypted staging and associated key.
      clearStaging: (scope) async {
        await EncryptedHistoryJournal(
          scope: scope,
          isCurrent: (id) => !_stopped && id == scope,
        ).clear();
        await LiveMediaStore.clearScope(scope);
      },
    );
    return OpenBubblesSession.fromEngine(engine);
  }

  Future<String> request(String json) {
    final result = _tail.then((_) => _request(json));
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<String> _request(String json) async {
    String? error;
    Json? callResult;
    Json? cloudResult;
    try {
      if (_stopped) throw const OpenBubblesSessionException("worker_stopped");
      if (json.length > 65536) throw const FormatException();
      final action = jsonDecode(json) as Json;
      final type = action["type"];
      if (type == "blob") {
        return jsonEncode(await _blob(action));
      } else if (type == "sendMedia") {
        await _sendMedia(action);
      } else if (type == "stop") {
        await _stop();
      } else if (type == "reregister") {
        if (!_connected || _historyScope == null || action["login"] != _historyScope) {
          throw const OpenBubblesSessionException("offline");
        }
        await _runtime!.reregister();
      } else if (type == "restore_background") {
        if (await backgroundAllowed?.call() != true) {
          throw const OpenBubblesSessionException("background_disabled");
        }
        if (_runtime == null && _failed == null) {
          await _dispatch(const {"type": "restore_background"});
        }
      } else if (type is String && type.startsWith("cloud.")) {
        final scope = _historyScope;
        if (!_connected || scope == null) throw HistoryFailure.inactive;
        bool current(String id) => _connected && id == _historyScope;
        cloudResult = await HistoryOperations(
          scope: scope,
          isCurrent: current,
          handles: () => _messages.handles,
          journal: EncryptedHistoryJournal(scope: scope, isCurrent: current),
          open: _runtime!.openCloudHistory,
          release: _runtime!.closeCloudHistory,
        ).dispatch(action);
      } else if (type is String && type.startsWith("facetime.")) {
        final scope = _historyScope;
        if (!_connected || scope == null) throw CallError.unavailable;
        final calls = _calls ??= CallOperations(_runtime!.calls, scope);
        callResult = await calls.dispatch(action);
      } else if (_failed == null) {
        await _dispatch(action);
      }
    } on HistoryFailure catch (e) {
      error = "cloud_${e.name}";
    } on CallError catch (e) {
      error = "facetime_${e.name}";
    } on OpenBubblesSessionException catch (e) {
      error = e.code;
      if (error == "native_owner_restart_required") _failed = error;
    } on FormatException {
      error = "invalid_request";
    } on TypeError {
      error = "invalid_request";
    } catch (_) {
      error = "worker_error";
    }
    final state = _session?.snapshot;
    return jsonEncode({
      ...?state?.toJson(),
      "stage": _stopped
          ? "stopped"
          : state?.hardware == null
          ? "needs_hardware"
          : state!.stage,
      "lifecycle": _stopped
          ? "stopped"
          : _failed != null
          ? "offline"
          : _connection ?? state?.lifecycle ?? "unconfigured",
      "connected": _connected,
      "callResult": ?callResult,
      "cloudResult": ?cloudResult,
      "capabilities": localCapabilities(
        connected: _connected,
        scoped: _historyScope != null,
      ),
      if (_connected) "historyScope": ?_historyScope,
      "handles": _connected ? _messages.handles : const <String>[],
      "errorCode": _stopped ? error : _failed ?? error ?? state?.errorCode,
      if (_connected) "typing": _messages.typing,
      "messages": _messages.rows,
    });
  }

  Future<void> _dispatch(Json action) async {
    final type = action["type"];
    if (type == "typing" || type == "read") {
      if (!_connected) throw const OpenBubblesSessionException("offline");
      final message = _messages.prepareControl(action);
      if (message == null) {
        throw const OpenBubblesSessionException("invalid_control");
      }
      bool allowed() => _connected && _messages.prepareControl(action) != null;
      await _runtime!.sendControl(
        message.id,
        () async => allowed() ? message : null,
        authorize: () async => allowed() ? "send" : "skip",
      );
      return;
    }
    if (type == "clearHistory") {
      await _media.clear();
      _messages.clearHistory();
      return;
    }
    if (const {"send", "reaction", "edit", "unsend"}.contains(type)) {
      if (!_connected) throw const OpenBubblesSessionException("offline");
      final message = _messages.prepare(action);
      try {
        await _runtime!.send(
          message,
          authorize: () async =>
              _connected &&
              _messages.authorize(
                message.id,
                action["sender"]! as String,
                action["recipient"]! as String,
              ),
        );
      } catch (_) {
        _messages.confirm(message.id, false);
        throw const OpenBubblesSessionException("send_uncertain");
      }
      return;
    }
    if (_runtime != null) {
      if (type != "poll")
        throw const OpenBubblesSessionException("already_running");
      return;
    }
    if (_session == null) {
      if (type == "poll") return;
      if (type != "restore" &&
          type != "restore_background" &&
          type != "configure")
        throw const FormatException();
      final session = _session = await _open();
      try {
        await session.restoreHardware();
      } catch (_) {
        // A failed read cannot prove this worker has an empty account.
        _failed = "hardware_restore_failed";
        rethrow;
      }
    }
    final session = _session!;
    final snapshot = session.snapshot;
    final pending = {"registering", "recovering"}.contains(snapshot.lifecycle);
    String string(String key) => action[key]! as String;
    String challenge() {
      final id = string("challengeId");
      if (id != snapshot.challengeId)
        throw const OpenBubblesSessionException("invalid_challenge");
      return id;
    }

    switch (type) {
      case "configure":
        if (snapshot.hardware != null)
          throw const OpenBubblesSessionException(
            "hardware_already_configured",
          );
        final bytes = base64Decode(string("hardware"));
        try {
          await session.configureValidatedHardware(bytes);
        } finally {
          bytes.fillRange(0, bytes.length, 0);
        }
      case "restore_background":
        if (pending ||
            snapshot.stage != "ready_to_restore" ||
            await _scope?.registered(newLogin: false) == null ||
            await backgroundAllowed?.call() != true) {
          throw const OpenBubblesSessionException("background_not_registered");
        }
        await session.start();
        await session.restoreRegistration();
      case "restore":
        if (snapshot.stage == "ready_to_restore" && !pending) {
          await session.start();
          await session.restoreRegistration();
        }
      case "sign_in":
      case "resume_sign_in":
        if (snapshot.stage != "needs_login" || pending)
          throw const FormatException();
        await session.start();
        if (type == "sign_in") {
          final username = string("username");
          final password = string("password");
          await _scope?.reset();
          _newLogin = true;
          await session.signIn(username, password);
        } else {
          await session.resumeSignIn();
        }
      case "verify_code":
        await session.submitCode(challenge(), string("code"));
      case "sms_alternative":
        challenge();
        await session.requestSmsOptions();
      case "choose_phone":
        await session.chooseSmsPhone(challenge(), action["phoneId"]! as int);
      case "request_terms":
        challenge();
        await session.loadTerms();
      case "accept_terms":
        await session.acceptTerms(challenge());
      case "register":
        if (pending) {
          await session.refreshRegistration();
        } else {
          await session.register();
        }
      case "poll":
        if (pending) await session.refreshRegistration();
      default:
        throw const FormatException();
    }
    if (session.snapshot.stage == "registered") {
      _historyScope = await _scope?.registered(newLogin: _newLogin);
      if (type == "restore_background" &&
          (_historyScope == null || await backgroundAllowed?.call() != true)) {
        throw const OpenBubblesSessionException("background_disabled");
      }
      // A registration made before live history existed starts a fresh scope.
      if (!_newLogin && _historyScope == null) {
        _historyScope = await _scope?.registered(newLogin: true);
      }
      if (_scope != null && _historyScope == null) {
        _failed = "history_scope_unavailable";
        throw const OpenBubblesSessionException("history_scope_unavailable");
      }
      _messages.handles = session.snapshot.handles;
      _connection = "connected";
      try {
        final lease = await session.takeRegisteredLease();
        _runtime = await OpenBubblesRuntime.start(
          lease,
          onMessage: (event) async {
            if (!_stopped && _failed == null) _messages.receive(event);
          },
          onSendConfirm: (id, success, {error}) async {
            _messages.confirm(id, success);
          },
          onFailure: (code) async => _failed = code == "registration_failed"
              ? "registration_failed"
              : "runtime_failed",
          onConnectionState: (state, handles) async {
            if (_stopped) return;
            _connection = state;
            if (state == "connected")
              _messages.handles = validatedRegisteredHandles(handles);
          },
        );
      } catch (_) {
        _failed = "native_owner_restart_required";
      }
    }
  }

  Future<void> _stop() async {
    _stopped = true;
    try {
      await _runtime?.dispose();
    } finally {
      final session = _session;
      _session = null;
      _calls = null;
      _runtime = null;
      _messages.clear();
      _transfer = null;
      await session?.dispose();
    }
  }
}
