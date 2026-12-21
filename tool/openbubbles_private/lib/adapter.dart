import "dart:convert";

import "package:loom_openbubbles_engine/loom_openbubbles_bridge.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_engine.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_engine_generated.dart"
    as native;

typedef Json = Map<String, Object?>;

final _id = RegExp(r"^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$");
final _address = RegExp(
  r"^(?:tel:\+[1-9][0-9]{5,14}|mailto:[^\s@,:;<>]+@[^\s@,:;<>]+)$",
);

bool _valid(String? value) =>
    value != null && value.length <= 512 && _address.hasMatch(value);

/// Transient private worker projection. Never replays sends, acknowledges
/// delivery, or treats a successful native send job as recipient delivery.
class DirectMessages {
  final _messages = <String, Json>{};
  final _submitted = <String>{};
  final _threads = <(String, String), String>{};
  List<String> handles = const [];
  List<Json> get rows {
    final result = <Json>[];
    var remaining = 192 * 1024;
    for (final row in _messages.values.toList().reversed) {
      remaining -= utf8.encode(jsonEncode(row)).length;
      if (remaining < 0) break;
      result.add(row);
    }
    return result.reversed.toList();
  }

  void _put(String id, Json row) {
    _messages[id] = row;
    while (_messages.length > 100) {
      _messages.remove(_messages.keys.first);
    }
  }

  void clear() {
    _messages.clear();
    _submitted.clear();
    _threads.clear();
    handles = const [];
  }

  void receive(native.MessageInst event) {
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
        chat.participants.length > 2)
      return;
    final participants = {...chat.participants, sender};
    if (participants.length != 2 || !participants.every(_valid)) return;
    final me = participants.where(handles.contains);
    if (me.length != 1) return;
    if (event.message case native.Message_Message(:final field0)) {
      if (field0.service is! native.MessageType_IMessage) return;
      final buffer = StringBuffer();
      for (final item in field0.parts.field0) {
        switch (item.part_) {
          case native.MessagePart_Text(:final field0):
            buffer.write(field0);
          case native.MessagePart_Mention(:final field1):
            buffer.write(field1);
          default:
            buffer.write("[Attachment]");
        }
        if (buffer.length > 16384) return;
      }
      if (buffer.isEmpty) return;
      final mine = me.single == sender;
      final peer = participants.firstWhere((s) => s != sender);
      _put(id, {
        "id": id,
        "sender": sender,
        "recipient": peer,
        "time": event.sentTimestamp,
        "text": buffer.toString(),
        "mine": mine,
        "status": mine ? "submitted" : "received",
      });
    }
  }

  native.MessageInst prepare(Json command) {
    final id = (command["id"]! as String).toLowerCase();
    final sender = command["sender"]! as String;
    final recipient = command["recipient"]! as String;
    final text = command["text"]! as String;
    if (!_id.hasMatch(id) ||
        !_valid(sender) ||
        !_valid(recipient) ||
        !handles.contains(sender) ||
        handles.any((s) => s.toLowerCase() == recipient.toLowerCase()) ||
        text.length > 16384 ||
        text.trim().isEmpty ||
        _messages.containsKey(id) ||
        _submitted.length >= 10000 ||
        !_submitted.add(id)) {
      throw const OpenBubblesSessionException("invalid_send");
    }
    final time = DateTime.now().millisecondsSinceEpoch;
    _put(id, {
      "id": id,
      "sender": sender,
      "recipient": recipient,
      "time": time,
      "text": text,
      "mine": true,
      "status": "sending",
    });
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
      message: native.Message.message(
        native.NormalMessage(
          parts: native.MessageParts(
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
          ),
          service: const native.MessageType.iMessage(),
          voice: false,
        ),
      ),
    );
  }

  void confirm(String uuid, bool success) {
    final id = uuid.toLowerCase();
    if (_submitted.contains(id)) {
      _messages[id]?["status"] = success ? "submitted" : "uncertain";
    }
  }
}

/// One connection per isolated process. All calls are serialized, including
/// disposal. The owner terminates the worker after stop or a native timeout.
class OpenBubblesAdapter {
  OpenBubblesAdapter({Future<OpenBubblesSession> Function()? open})
    : _open = open ?? _native;
  final Future<OpenBubblesSession> Function() _open;
  final _messages = DirectMessages();
  OpenBubblesSession? _session;
  OpenBubblesRuntime? _runtime;
  Future<void> _tail = Future.value();
  bool _stopped = false;
  String? _connection;
  String? _failed;
  bool get _connected =>
      !_stopped &&
      _failed == null &&
      _runtime != null &&
      _connection == "connected";

  static Future<OpenBubblesSession> _native() async {
    final engine = await LoomOpenBubblesEngine.initialize(
      instanceId: "4a647738-8024-4208-9114-d81159fc0409",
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
    try {
      if (_stopped) throw const OpenBubblesSessionException("worker_stopped");
      if (json.length > 65536) throw const FormatException();
      final action = jsonDecode(json) as Json;
      final type = action["type"];
      if (type == "stop") {
        await _stop();
      } else if (_failed == null) {
        await _dispatch(action);
      }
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
      "handles": _connected ? _messages.handles : const <String>[],
      "errorCode": _failed ?? error ?? state?.errorCode,
      "messages": _messages.rows,
    });
  }

  Future<void> _dispatch(Json action) async {
    final type = action["type"];
    if (type == "send") {
      if (!_connected) throw const OpenBubblesSessionException("offline");
      final message = _messages.prepare(action);
      try {
        await _runtime!.send(
          message,
          authorize: () async =>
              _connected && _messages.handles.contains(message.sender),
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
      if (type != "restore" && type != "configure")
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
          await session.signIn(string("username"), string("password"));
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
          onFailure: (code) async => _failed = "runtime_failed",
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
      _runtime = null;
      _messages.clear();
      await session?.dispose();
    }
  }
}
