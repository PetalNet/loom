import "package:collection/collection.dart";

import "../../../shared/untrusted_text.dart";
import "../../session/domain/session.dart";
import "agent_diff.dart";
import "agent_parts.dart";
import "piece_patch.dart";

typedef PieceKey = ({String room, String sender, String id});
typedef PieceVersion = ({int rev, String title, AgentMap data, String source});
typedef PieceLocation = ({String room, String event});

class PieceHistory {
  new(this.key, this.kind, this.home);
  final PieceKey key;
  final String kind;
  PieceLocation home;
  final versions = <PieceVersion>[];
  PieceVersion get current => versions.last;
}

const _supported = {
  "questions",
  "choices",
  "form",
  "table",
  "cards",
  "list",
  "chart",
  "diagram",
};

/// Fold an already decrypted timeline oldest first. Event IDs are scoped to
/// the room. A sender never updates someone else's piece in a shared chat.
class PieceIndex {
  new(
    Iterable<Event> events, {
    required bool Function(String) enabled,
    required bool Function(String) trusted,
  }) {
    for (final event in events) {
      final String? sender = event.sender;
      final String? id = event.eventId;
      if (sender == null ||
          id == null ||
          event.delivery != Delivery.received ||
          event.agentParts == null ||
          event.body.trim().isEmpty ||
          !trusted(sender)) {
        continue;
      }
      final PieceLocation location = (room: event.roomId, event: id);
      if (artifact(event) case final tag?) {
        final PieceKey key = (room: event.roomId, sender: sender, id: tag.id);
        if ((artifacts[key]?.tag.rev ?? 0) < tag.rev) {
          artifacts[key] = (home: location, tag: tag);
        }
      }
      for (final AgentDiff file in diffFiles(event)) {
        changes.add((home: location, file: file));
      }
      if (!enabled(event.roomId)) continue;
      final AgentMap? value = agentField(event, "ui");
      if (value == null) continue;
      final PieceLocation source = (room: event.roomId, event: id);
      try {
        _add(source, sender, value);
      } on FormatException {
        errors[source] = "invalid_data";
      }
    }
  }

  final changes = <({PieceLocation home, AgentDiff file})>[];
  final artifacts = <PieceKey, ({PieceLocation home, Deliverable tag})>{};
  final histories = <PieceKey, PieceHistory>{};
  final links = <PieceLocation, PieceHistory>{};
  final errors = <PieceLocation, String>{};

  void _add(PieceLocation source, String sender, AgentMap value) {
    final Object? id = value["id"];
    final Object? rev = value["rev"];
    final Object? kind = value["piece"];
    final Object? title = value["title"];
    final Object? base = value["base_rev"];
    if (id is! String ||
        id.isEmpty ||
        id.length > 255 ||
        plainName(id, max: 255) != id ||
        rev is! int ||
        rev < 1 ||
        rev > 2147483647 ||
        (base != null && base is! int) ||
        kind is! String ||
        (value["move"] != null && value["move"] is! bool) ||
        (title != null &&
            (title is! String ||
                title.isEmpty ||
                plainName(title, max: 160) != title))) {
      throw const FormatException();
    }
    if (!_supported.contains(kind)) {
      errors[source] = "unknown_piece";
      return;
    }
    final PieceKey key = (room: source.room, sender: sender, id: id);
    final PieceHistory? previous = histories[key];
    if (value.containsKey("data") == value.containsKey("patch")) {
      throw const FormatException();
    }
    if (previous != null && previous.kind != kind) {
      errors[source] = "stale_update";
      return;
    }
    if (previous != null &&
        rev == previous.current.rev &&
        const DeepCollectionEquality().equals(
          previous.current.data,
          value["data"],
        ) &&
        (title == null || title == previous.current.title)) {
      links[source] = previous;
      return;
    }
    if ((previous != null &&
            (base != previous.current.rev ||
                rev != previous.current.rev + 1)) ||
        (previous == null &&
            (value.containsKey("patch") ||
                (base != null && base != rev - 1)))) {
      errors[source] = "stale_update";
      return;
    }
    final Object? raw = value["data"];
    if (value.containsKey("data") && raw is! AgentMap) {
      throw const FormatException();
    }
    final AgentMap data = patchPiece(
      raw is AgentMap ? raw : previous!.current.data,
      value.containsKey("patch") ? value["patch"] : const [],
    );
    final String heading = title as String? ?? previous?.current.title ?? kind;
    final PieceHistory history = previous ?? PieceHistory(key, kind, source);
    history.versions.add((
      rev: rev,
      title: heading,
      data: data,
      source: source.event,
    ));
    if (value["move"] == true) history.home = source;
    histories[key] = history;
    links[source] = history;
  }
}
