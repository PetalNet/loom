import "../../../shared/untrusted_text.dart";
import "../../session/domain/session.dart";
import "agent_parts.dart";

typedef AgentDiff = ({String file, String status, String patch});

List<AgentDiff> diffFiles(Event event) {
  final Object? raw = agentField(event, "run")?["diffs"];
  if (raw is! List<Object?> || raw.length > 32) return const [];
  final files = <AgentDiff>[];
  for (final Object? item in raw) {
    if (item is! AgentMap) continue;
    final Object? file = item["file"];
    final Object? patch = item["patch"];
    final Object? status = item["status"];
    if (file is! String ||
        file.isEmpty ||
        plainName(file, max: 512) != file ||
        patch is! String ||
        patch.isEmpty ||
        patch.length > 32768 ||
        status is! String ||
        !const {"added", "modified", "deleted", "renamed"}.contains(status)) {
      continue;
    }
    files.add((file: file, status: status, patch: patch));
  }
  return files;
}

/// Strip the common leading spaces of each hunk while keeping the column
/// containing the change marker. No changes to the source used for copying.
List<String> diffLines(String patch, {required bool compact}) {
  final List<String> lines = patch.split("\n");
  if (!compact) return lines;
  int? start;
  void finish(int end) {
    final first = start;
    if (first == null) return;
    int? margin;
    for (int i = first; i < end; i++) {
      final String line = lines[i];
      if (line.isEmpty ||
          !" +-".contains(line[0]) ||
          line.substring(1).trim().isEmpty) {
        continue;
      }
      var n = 0;
      while (n + 1 < line.length && line[n + 1] == " ") {
        n++;
      }
      if (margin == null || n < margin) margin = n;
    }
    if (margin == null || margin == 0) return;
    for (int i = first; i < end; i++) {
      final String line = lines[i];
      if (line.length > margin &&
          " +-".contains(line[0]) &&
          line.substring(1, margin + 1).trim().isEmpty) {
        lines[i] = line[0] + line.substring(1 + margin);
      }
    }
  }

  for (var i = 0; i < lines.length; i++) {
    if (lines[i].startsWith("@@") || lines[i].startsWith("diff --git ")) {
      finish(i);
      start = lines[i].startsWith("@@") ? i + 1 : null;
    }
  }
  finish(lines.length);
  return lines;
}

typedef Deliverable = ({String title, String kind, int rev, String id});

Deliverable? artifact(Event event) {
  final AgentMap? data = agentField(event, "artifact");
  if (data == null) return null;
  final Object? title = data["title"];
  final Object? id = data["id"];
  final Object? kind = data["kind"];
  final Object? rev = data["rev"];
  if (title is! String ||
      title.isEmpty ||
      plainName(title, max: 160) != title ||
      id is! String ||
      id.isEmpty ||
      plainName(id, max: 255) != id ||
      rev is! int ||
      rev < 1 ||
      rev > 2147483647 ||
      kind is! String ||
      !const {
        "pitch",
        "research",
        "mock",
        "piece",
        "doc",
        "media",
        "diff",
      }.contains(kind)) {
    return null;
  }
  return (title: title, kind: kind, rev: rev, id: id);
}
