import "dart:convert";

import "../../../shared/untrusted_text.dart";
import "../../session/domain/session.dart";

enum RunState { working, waiting, done, failed }

typedef AgentChoice = ({String key, String label});

/// A claim by a confirmed agent, never authority to run a command.
class AgentRun {
  const new _(
    this.event,
    this.run,
    this.state,
    this.step,
    this.steps,
    this.progress,
    this.model,
    this.context,
    this.cwd,
    this.cost,
    this.result,
    this.choices,
  );

  final Event event;
  final String run;
  final RunState state;
  final String? step;
  final String? model;
  final String? cwd;
  final String? result;
  final int? steps;
  final double? progress;
  final double? context;
  final double? cost;
  final List<AgentChoice> choices;

  String get label {
    if (state == RunState.waiting) return "Waiting on you";
    if (state == RunState.done) return "Done";
    if (state == RunState.failed) return "Failed";
    return [
      "Running",
      if (steps case final int n)
        if (n == 1) "1 step" else "$n steps",
      if (progress case final double fraction) "${(fraction * 100).round()}%",
    ].join(" · ");
  }

  static AgentRun? read(Event event, bool Function(String) trusted) {
    final String? raw = event.agentJson;
    final String? sender = event.sender;
    if (raw == null ||
        sender == null ||
        event.delivery != Delivery.received ||
        (event.kind != "text" && event.kind != "notice") ||
        !trusted(sender)) {
      return null;
    }
    final Object? data;
    try {
      data = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (data is! Map<String, dynamic> || data["v"] is! int || data["v"] != 1) {
      return null;
    }
    final RunState? state = switch (data["state"]) {
      "working" => RunState.working,
      "waiting" => RunState.waiting,
      "done" => RunState.done,
      "failed" => RunState.failed,
      _ => null,
    };
    final Object? id = data["run"] ?? event.eventId;
    if (state == null ||
        id is! String ||
        !id.startsWith(r"$") ||
        id.length < 2 ||
        id.length > 255 ||
        id.contains(RegExp("[^!-~]"))) {
      return null;
    }

    String? text(Object? value) {
      if (value is! String) return null;
      final String clean = plainName(value, max: 160);
      return clean.isEmpty ? null : clean;
    }

    double? number(Object? value, {bool fraction = true}) =>
        value is num &&
            value.isFinite &&
            value >= 0 &&
            (!fraction || value <= 1)
        ? value.toDouble()
        : null;

    final choices = <AgentChoice>[];
    final keys = <String>{};
    final labels = <String>{};
    if (data["choices"] case final List<Object?> options
        when state == RunState.waiting) {
      for (final option in options) {
        if (option case {
          "key": final String key,
          "label": final String label,
        }) {
          final String? shown = text(label);
          if (shown != null &&
              shown == label &&
              plainName(key, max: 255).isNotEmpty &&
              key.length <= 255 &&
              keys.add(key) &&
              labels.add(shown)) {
            choices.add((key: key, label: shown));
            continue;
          }
        }
        // Never present a subset of an ambiguous approval.
        choices.clear();
        break;
      }
    }
    return AgentRun._(
      event,
      id,
      state,
      text(data["step"]),
      switch (data["steps"]) {
        final int n when n >= 0 => n,
        _ => null,
      },
      number(data["progress"]),
      text(data["model"]),
      number(data["context"]),
      text(data["cwd"]),
      number(data["cost_usd"], fraction: false),
      text(data["result"]),
      List.unmodifiable(choices),
    );
  }
}

/// The SDK supplies the latest content for each event. A separate, still
/// open prompt takes precedence even if its status message has moved on.
AgentRun? activeRun(
  Iterable<Event> newestFirst,
  bool Function(String) trusted,
) {
  final seen = <(String, String?, String)>{};
  AgentRun? working;
  for (final event in newestFirst) {
    final AgentRun? status = AgentRun.read(event, trusted);
    if (status == null) continue;
    if (status.choices.isNotEmpty) return status;
    if (!seen.add((event.roomId, event.sender, status.run))) continue;
    if (status.state == RunState.waiting) return status;
    if (status.state == RunState.working) working ??= status;
  }
  return working;
}
