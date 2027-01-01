import "dart:convert";

import "../../../shared/untrusted_text.dart";
import "../../session/domain/session.dart";

typedef AgentModel = ({String id, String label, bool active});
typedef AgentCommand = ({String name, String description});
typedef ChildRun = ({
  String id,
  String title,
  String state,
  String? room,
  String? cancel,
  double? cost,
});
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
    final childrenSeen = <String>{};
    for (final AgentMap item in _items(run["subagents"])) {
      final String? id = _text(item["id"]);
      final String? title = _text(item["title"]);
      final String? status = _text(item["status"]);
      if (id == null ||
          title == null ||
          status == null ||
          !const {
            "pending",
            "running",
            "completed",
            "error",
            "cancelled",
          }.contains(status) ||
          !childrenSeen.add(id)) {
        continue;
      }
      final Object? cost = item["cost_usd"];
      children.add((
        id: id,
        title: title,
        state: status,
        room: _text(item["room_id"], limit: 255),
        cancel: status == "running"
            ? _text(item["cancel_key"], limit: 255)
            : null,
        cost: cost is num && cost.isFinite && cost >= 0
            ? cost.toDouble()
            : null,
      ));
    }
    final Object? controls = run["controls"];
    if (controls is! AgentMap) return;
    revert = controls["revert_supported"] == true;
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

  final children = <ChildRun>[];
  bool revert = false;
  final models = <AgentModel>[];
  final delivery = <String>[];
  final commands = <AgentCommand>[];
  final tools = <AgentTool>[];
  final tasks = <AgentTask>[];
  String? cancelKey;
}

/// Permission keys are exact protocol values. Never infer consent from prose.
class AgentPermission {
  new(AgentMap data) {
    category = _text(data["category"]) ?? "Grant access";
    command = _text(data["command"], limit: 4096);
    cwd = _text(data["cwd"], limit: 1024);
    valid =
        (data["command"] == null || command != null) &&
        (data["cwd"] == null || cwd != null);
    feedback = data["allow_feedback"] == true;
    final Object? values = data["save_patterns"];
    if (values is List<Object?> && values.length <= 16) {
      for (final Object? pattern in values) {
        final String? value = _text(pattern, limit: 512);
        if (value == null) {
          patterns.clear();
          return;
        }
        patterns.add(value);
      }
    }
  }

  static AgentPermission? read(Event event) {
    final AgentMap? data = agentField(event, "prompt");
    return data != null && data["kind"] == "permission"
        ? AgentPermission(data)
        : null;
  }

  late final String category;
  late final String? command;
  late final String? cwd;
  late final bool valid;
  late final bool feedback;
  final patterns = <String>[];
}
