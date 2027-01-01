import "package:loom_contacts/loom_contacts.dart";
// The bridge exports preview variants from its generated API only.
// ignore: implementation_imports
import "package:loom_spike/src/rust/api/loom.dart" as rust;

import "../../conversation/domain/agent_run.dart";
import "../../people/domain/agents.dart";

/// Android can be woken without an open address book. A personal exclusion
/// always wins over a rule, just as it does in the foreground.
bool savedAgent(ContactStore store, String login, String sender) {
  if (login == sender) return false;
  final String id = ContactStore.key(login, sender);
  if (store.get("agentMark/$id") case final bool marked) return marked;
  return store
      .ids("agentRule")
      .any(
        (rule) =>
            store.get("agentRule/$rule") == true &&
            matchesAgentRule(rule, sender),
      );
}

typedef _Transition = ({String event, RunState state, BigInt ts});

/// Nothing here creates an alert. These are candidates that already passed
/// the account's mute, ignore, push and room notification rules.
class AgentNotices {
  new();
  factory of(Object session) => _sessions[session] ??= AgentNotices();

  static final _sessions = Expando<AgentNotices>();

  // Separate prompts on a single run each need their own decision.
  final _recent = <(String, String, String), _Transition>{};

  bool allows(
    rust.PushPreview_Message message,
    String room,
    String event,
    bool Function(String) trusted,
  ) {
    final String? target = message.agent?.editOf;
    final String? raw = message.agent?.json;
    if (raw == null || !trusted(message.senderId)) return target == null;
    final RunState? state = AgentRun.parseStatus(raw, target ?? event)?.state;
    if (state == null) return target == null;
    final (String, String, String) key = (
      room,
      message.senderId,
      target ?? event,
    );
    final _Transition? before = _recent[key];
    if (before != null && before.ts > message.ts) return false;
    if (before != null && before.event != event && before.state == state) {
      return false;
    }
    _recent.remove(key);
    _recent[key] = (event: event, state: state, ts: message.ts);
    if (_recent.length > 256) _recent.remove(_recent.keys.first);
    return state != RunState.working;
  }
}
