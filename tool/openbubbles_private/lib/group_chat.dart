import "package:loom_openbubbles_engine/loom_openbubbles_bridge.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_engine_generated.dart"
    as native;

final _guid = RegExp(r"^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$");
final _handle = RegExp(
  r"^(?:tel:\+[1-9][0-9]{5,14}|mailto:[^\s@,:;<>]+@[^\s@,:;<>]+)$",
);

Never _fail(String code) => throw OpenBubblesSessionException(code);

bool _valid(String value) =>
    value.length <= 512 &&
    _handle.hasMatch(value) &&
    !RegExp(r"[\x00-\x1f\x7f]").hasMatch(value);

bool _validName(String name) =>
    name.trim().isNotEmpty &&
    name.length <= 4096 &&
    !RegExp(r"[\x00-\x1f\x7f]").hasMatch(name);

/// Construct only from a trusted, verified iMessage conversation snapshot.
/// [owner] is the active local sender, not an administrator privilege.
/// The owner must already appear in the authoritative participant list.
final class GroupChat {
  GroupChat({
    required String groupId,
    required this.owner,
    required this.version,
    required Iterable<String> participants,
    this.name,
  }) : groupId = groupId.toLowerCase(),
       participants = List.unmodifiable(participants) {
    final members = this.participants;
    if (!_guid.hasMatch(this.groupId) ||
        version < 0 ||
        (name != null && !_validName(name!)) ||
        members.length < 3 ||
        members.length > 256 ||
        !members.contains(owner) ||
        !members.every(_valid) ||
        members.map((s) => s.toLowerCase()).toSet().length != members.length) {
      _fail("invalid_group");
    }
  }

  final String groupId;
  final String owner;
  final String? name;
  final int version;
  final List<String> participants;

  bool _matchesHandles(Iterable<String> handles) {
    final registered = handles.toSet();
    if (!registered.contains(owner)) return false;
    final aliases = registered.map((s) => s.toLowerCase()).toSet();
    return participants.every(
      (s) => s == owner || !aliases.contains(s.toLowerCase()),
    );
  }
}

sealed class GroupCommand {
  const GroupCommand();
}

final class GroupText extends GroupCommand {
  const GroupText(this.text);
  final String text;
}

final class RenameGroup extends GroupCommand {
  const RenameGroup(this.name);
  final String name;
}

final class ChangeMember extends GroupCommand {
  const ChangeMember.add(this.member) : add = true;
  const ChangeMember.remove(this.member) : add = false;
  final String member;
  final bool add;
}

final class GroupPlan {
  const GroupPlan._(
    this._before,
    this._after,
    this.message,
    this._operation,
    this._command,
  );
  final String _operation;
  final GroupCommand _command;
  final GroupChat _before;
  final GroupChat _after;
  final native.MessageInst message;

  // The binding exposes mutable envelopes. A native factory or another
  // caller must not redirect a validated plan or switch its operation.
  bool get _intact {
    final chat = message.conversation;
    if (message.id.toLowerCase() != _operation ||
        message.sender != _before.owner ||
        message.verificationFailed ||
        message.target != null ||
        chat == null ||
        chat.senderGuid?.toLowerCase() != _before.groupId ||
        chat.cvName != _before.name ||
        !_sameMembers(chat.participants, _before.participants))
      return false;
    switch ((_command, message.message)) {
      case (ChangeMember(), native.Message_ChangeParticipants(:final field0)):
        return field0.groupVersion == _after.version &&
            _sameMembers(field0.newParticipants, _after.participants);
      case (
        RenameGroup(:final name),
        native.Message_RenameMessage(:final field0),
      ):
        return field0.newName == name;
      case (GroupText(:final text), native.Message_Message(:final field0)):
        final parts = field0.parts.field0;
        return field0.service is native.MessageType_IMessage &&
            field0.replyGuid == null &&
            field0.app == null &&
            parts.length == 1 &&
            parts.single.part_ is native.MessagePart_Text &&
            (parts.single.part_ as native.MessagePart_Text).field0 == text;
      default:
        return false;
    }
  }

  bool _sameMembers(List<String> actual, List<String> expected) =>
      actual.length == expected.length && actual.toSet().containsAll(expected);
}

/// One per connected group. This builds native envelopes only. A caller must
/// hold the same immutable snapshot until it receives a confirmed replacement,
/// and invalidate the planner on account changes. Never dispatch from a plan
/// without passing [authorized] into the runtime's pre-dispatch callback.
final class GroupPlanner {
  GroupPlanner({
    required this.current,
    required this.handles,
    required this.validateTarget,
    this.createMessage = native.newMsg,
  });

  final GroupChat? Function() current;
  final Iterable<String> Function() handles;

  /// Use the registered client's validateTargets, scoped to this sender.
  final Future<List<String>> Function(String owner, String member)
  validateTarget;
  final OpenBubblesMessageFactory createMessage;
  final _used = <String>{};
  bool _busy = false;
  GroupPlan? _pending;
  GroupChat? _retired;

  bool _current(GroupChat before) =>
      !identical(_retired, before) &&
      identical(current(), before) &&
      before._matchesHandles(handles());

  Future<GroupPlan> prepare({
    required String operationId,
    required String groupId,
    required int expectedVersion,
    required GroupCommand command,
  }) async {
    final before = current();
    if (before == null ||
        before.groupId != groupId.toLowerCase() ||
        expectedVersion != before.version ||
        !_current(before))
      _fail("stale_group");
    if (_busy || _pending != null) _fail("action_pending");
    final id = operationId.toLowerCase();
    if (!_guid.hasMatch(id) ||
        id == before.groupId ||
        _used.length >= 10000 ||
        !_used.add(id)) {
      _fail("invalid_send");
    }
    _busy = true;
    try {
      final native.Message body;
      var after = before;
      switch (command) {
        case GroupText(:final text):
          if (text.trim().isEmpty || text.length > 16384) _fail("invalid_send");
          body = native.Message.message(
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
          );
        case RenameGroup(:final name):
          if (name == before.name || !_validName(name))
            _fail("invalid_group_name");
          after = GroupChat(
            groupId: before.groupId,
            owner: before.owner,
            version: before.version,
            participants: before.participants,
            name: name,
          );
          body = native.Message.renameMessage(
            native.RenameMessage(newName: name),
          );
        case ChangeMember(:final member, :final add):
          if (!_valid(member) ||
              member == before.owner ||
              before.version == 0x7fffffffffffffff) {
            _fail("invalid_member");
          }
          final members = [...before.participants];
          if (add) {
            members.add(member);
          } else if (!members.remove(member)) {
            _fail("invalid_member");
          }
          after = GroupChat(
            groupId: before.groupId,
            owner: before.owner,
            version: before.version + 1,
            participants: members,
            name: before.name,
          );
          if (!after._matchesHandles(handles())) _fail("invalid_member");
          if (add) {
            final validated = await validateTarget(before.owner, member);
            if (validated.length != 1 || validated.single != member)
              _fail("invalid_member");
            if (!_current(before) || !after._matchesHandles(handles()))
              _fail("stale_group");
          }
          body = native.Message.changeParticipants(
            native.ChangeParticipantMessage(
              groupVersion: after.version,
              newParticipants: after.participants,
            ),
          );
      }
      // Prior Loom targets the old roster, carrying the new one in the body.
      final chat = native.ConversationData(
        participants: [...before.participants],
        senderGuid: before.groupId,
        cvName: before.name,
      );
      // 1.15 constructs ordinary texts in the runtime. Its constructor bypass
      // for group controls means rename and roster changes need newMsg here.
      final result = body is native.Message_Message
          ? native.MessageInst(
              id: id,
              sender: before.owner,
              conversation: chat,
              message: body,
              sentTimestamp: DateTime.now().millisecondsSinceEpoch,
              sendDelivered: false,
              verificationFailed: false,
            )
          : await createMessage(
              conversation: chat,
              sender: before.owner,
              message: body,
            );
      if (!_current(before) || !after._matchesHandles(handles()))
        _fail("stale_group");
      result.id = id.toUpperCase();
      final plan = GroupPlan._(before, after, result, id, command);
      if (!plan._intact) _fail("invalid_group_envelope");
      _pending = plan;
      return plan;
    } finally {
      _busy = false;
    }
  }

  bool authorized(GroupPlan plan) =>
      identical(plan, _pending) &&
      plan._intact &&
      _current(plan._before) &&
      plan._after._matchesHandles(handles());

  /// Return a replacement snapshot only for confirmed, still-current changes.
  /// Ambiguous structural sends retire the snapshot until a verified refresh.
  GroupChat? finish(GroupPlan plan, {required bool submitted}) {
    if (!identical(_pending, plan)) return null;
    final valid = authorized(plan);
    _pending = null;
    if (!identical(plan._before, plan._after)) _retired = plan._before;
    return submitted && valid ? plan._after : null;
  }
}
