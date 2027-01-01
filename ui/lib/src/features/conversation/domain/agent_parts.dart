import "dart:convert";

import "../../../shared/untrusted_text.dart";
import "../../session/domain/session.dart";

typedef AgentModel = ({String id, String label, bool active});
typedef AgentCommand = ({String name, String description});
typedef AgentTask = ({String text, String state});
typedef AgentTool = ({String name, String state, String? detail});
typedef AgentMap = Map<String, dynamic>;

/// Call only for a sender the contact book has confirmed. Keep protocol
/// identifiers exact. Labels must never be silently shortened on controls.
AgentMap? agentField(Event event, String field) {
  final String? raw = event.agentParts;
  if (raw == null || raw.length > 49152) return null;
  try {
    final Object? envelope = jsonDecode(raw);
    if (envelope is! AgentMap) return null;
    final Object? value = envelope["dev.petalnet.loom.$field"];
    if (value is AgentMap && value["v"] is int && value["v"] == 1) return value;
  } on FormatException {
    return null;
  }
  return null;
}

String? _text(Object? value, {int limit = 160}) =>
    value is String && value.isNotEmpty && plainName(value, max: limit) == value
    ? value
    : null;

Iterable<AgentMap> _items(Object? value) =>
    value is List<Object?> && value.length <= 64
    ? value.whereType<AgentMap>()
    : const [];

class AgentParts {
  new(Event event) {
    final AgentMap? run = agentField(event, "run");
    if (run == null) return;
    for (final AgentMap tool in _items(run["tools"])) {
      if (tool["status"] case final String state
          when const {
            "streaming",
            "running",
            "completed",
            "error",
          }.contains(state)) {
        if (_text(tool["name"]) case final String name) {
          tools.add((
            name: name,
            state: state,
            detail: _text(tool["detail"], limit: 512),
          ));
        }
      }
    }
    for (final AgentMap item in _items(run["todos"])) {
      if (item["status"] case final String state
          when const {
            "pending",
            "in_progress",
            "completed",
            "cancelled",
          }.contains(state)) {
        if (_text(item["content"], limit: 512) case final String text) {
          tasks.add((text: text, state: state));
        }
      }
    }
    final Object? controls = run["controls"];
    if (controls is! AgentMap) return;
    cancelKey = _text(controls["cancel_key"], limit: 255);
    if (controls["delivery"] case final List<Object?> modes) {
      delivery.addAll(const ["steer", "queue"].where(modes.contains));
    }
    final ids = <String>{};
    final labels = <String>{};
    for (final AgentMap item in _items(controls["models"])) {
      final String? id = _text(item["id"], limit: 255);
      final String? label = _text(item["label"]);
      if (id == null || label == null || !ids.add(id) || !labels.add(label)) {
        models.clear();
        break;
      }
      models.add((id: id, label: label, active: item["active"] == true));
    }
    if (models.where((m) => m.active).length > 1) models.clear();
    final names = <String>{};
    for (final AgentMap item in _items(controls["commands"])) {
      final String? name = _text(item["name"]);
      if (name != null &&
          RegExp(r"^[a-zA-Z0-9_-]{1,64}$").hasMatch(name) &&
          names.add(name)) {
        commands.add((
          name: name,
          description: _text(item["description"]) ?? "",
        ));
      }
    }
  }

  final models = <AgentModel>[];
  final delivery = <String>[];
  final commands = <AgentCommand>[];
  final tools = <AgentTool>[];
  final tasks = <AgentTask>[];
  String? cancelKey;
}
