part of "adapter.dart";

/// Explicit foreground actions only. No receipt is produced by restoring,
/// polling, opening history, or receiving an event. Typing is never persisted.
extension DirectControls on DirectMessages {
  List<Json> get typing {
    final now = _now();
    _typing.removeWhere(
      (pair, until) => until <= now || !_pair(pair.$1, pair.$2),
    );
    return [
      for (final key in _typing.keys) {"sender": key.$1, "peer": key.$2},
    ];
  }

  bool _receipt(native.MessageInst event) {
    final kind = event.message;
    if (kind is! native.Message_Read && kind is! native.Message_Delivered) {
      return false;
    }
    final row = _messages[event.id.toLowerCase()]?.data;
    if (row == null ||
        row["mine"] != true ||
        event.verificationFailed ||
        row["unsent"] == true ||
        event.sender != row["recipient"] ||
        !_pair(row["sender"]! as String, row["recipient"]! as String)) {
      return true;
    }
    final participants = event.conversation?.participants;
    if (participants != null &&
        participants.any((p) => p != row["sender"] && p != row["recipient"]))
      return true;
    if (kind is native.Message_Read) {
      row["receipt"] = "read";
    } else {
      row["receipt"] ??= "delivered";
    }
    return true;
  }

  native.MessageInst? prepareControl(Json action) {
    final sender = action["sender"];
    final peer = action["recipient"];
    final at = action["at"];
    final now = _now();
    final type = action["type"];
    final read = type == "read";
    final id = action[read ? "targetId" : "id"];
    if (sender is! String ||
        peer is! String ||
        !_pair(sender, peer) ||
        id is! String ||
        !_id.hasMatch(id) ||
        at is! int ||
        at > now ||
        now - at > (read ? 15000 : 4000) ||
        action["share"] != true)
      return null;
    if (read) {
      final target = _messages[id]?.data;
      if (target == null ||
          target["sender"] != peer ||
          target["recipient"] != sender ||
          target["mine"] != false ||
          target["unsent"] == true)
        return null;
    } else if (type != "typing" ||
        action["active"] is! bool ||
        _seen.contains(id) ||
        _messages.containsKey(id) ||
        _submitted.contains(id)) {
      return null;
    }
    return native.MessageInst(
      id: id,
      sender: sender,
      sentTimestamp: now,
      sendDelivered: false,
      verificationFailed: false,
      conversation: native.ConversationData(
        participants: [peer, sender],
        senderGuid: _threads[(sender, peer)] ?? id,
      ),
      message: read
          ? const native.Message.read()
          : native.Message.typing(action["active"]! as bool),
    );
  }
}
