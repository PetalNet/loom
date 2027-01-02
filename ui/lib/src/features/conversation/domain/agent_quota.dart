import "../../../shared/untrusted_text.dart";
import "../../session/domain/session.dart";
import "agent_parts.dart";
import "agent_run.dart";

typedef QuotaWindow = ({String label, double? left, int? reset, int? seconds});
typedef PoolSwitch = ({
  String key,
  String label,
  String target,
  String? name,
  double? left,
});
typedef UsagePool = ({AgentQuota quota, Set<String> agents});

String? quotaText(Object? s) =>
    s is String && s.isNotEmpty && plainName(s, max: 100) == s ? s : null;
double? quotaNumber(Object? n) =>
    n is num && n.isFinite && n >= 0 && n <= 1e15 ? n.toDouble() : null;
double? _percent(Object? n) => n is num && n <= 100 ? quotaNumber(n) : null;
int? _time(Object? n) => n is int && n > 0 && n <= 8640000000000000 ? n : null;

class AgentQuota {
  const new _(
    this.id,
    this.provider,
    this.label,
    this.status,
    this.checked,
    this.windows,
    this.credits,
    this.session,
    this.actions,
  );
  final String id;
  final String provider;
  final String label;
  final String status;
  final int checked;
  final List<QuotaWindow> windows;
  final AgentMap? credits;
  final AgentMap? session;
  final List<PoolSwitch> actions;

  bool reset(QuotaWindow window, int now) =>
      window.reset != null && checked < window.reset! && window.reset! <= now;
  bool stale(int now) => windows.any((w) => reset(w, now));
  bool warn(int now) =>
      !stale(now) &&
      (status == "warning" ||
          status == "exhausted" ||
          windows.any((w) => (w.left ?? 101) <= 20));

  static AgentQuota? parse(Object? data) {
    if (data is! AgentMap || data["v"] is! int || data["v"] != 1) return null;
    final String? id = quotaText(data["pool_id"]);
    final String? provider = quotaText(data["provider"]);
    final String? label = quotaText(data["label"]);
    final String? status = quotaText(data["status"]);
    final int? checked = _time(data["checked_at"]);
    if (id == null ||
        provider == null ||
        label == null ||
        status == null ||
        checked == null ||
        !const {"ok", "warning", "unknown", "exhausted"}.contains(status)) {
      return null;
    }
    final windows = <QuotaWindow>[];
    if (data["windows"] case final List<Object?> rows) {
      if (rows.length > 16) return null;
      for (final AgentMap row in rows.whereType<AgentMap>()) {
        final String? title = quotaText(row["label"]);
        if (title == null) continue;
        windows.add((
          label: title,
          left: _percent(row["remaining_pct"]),
          reset: _time(row["resets_at"]),
          seconds: _time(row["window_sec"]),
        ));
      }
    }
    final actions = <PoolSwitch>[];
    if (data["actions"] case final List<Object?> choices
        when choices.length <= 8) {
      final keys = <String>{};
      for (final AgentMap a in choices.whereType<AgentMap>()) {
        final String? key = quotaText(a["key"]);
        final String? name = quotaText(a["label"]);
        final String? target = quotaText(a["target_pool_id"]);
        if (a["kind"] != "switch_pool" ||
            key == null ||
            !RegExp(r"^switch:[a-zA-Z0-9_.-]+$").hasMatch(key) ||
            name == null ||
            target == null ||
            target == id) {
          continue;
        }
        if (!keys.add(key)) return null;
        actions.add((
          key: key,
          label: name,
          target: target,
          name: quotaText(a["target_label"]),
          left: _percent(a["target_remaining_pct"]),
        ));
      }
    }
    return AgentQuota._(
      id,
      provider,
      label,
      status,
      checked,
      windows,
      data["credits"] is AgentMap ? data["credits"] as AgentMap : null,
      data["session"] is AgentMap ? data["session"] as AgentMap : null,
      actions,
    );
  }
}

/// Choose the latest report per sender first. Switching accounts must remove
/// the old membership, even when two agents still share that old pool.
List<UsagePool> quotaPools(
  Iterable<RoomSummary> rooms,
  bool Function(String) trusted,
) {
  final latest = <String, ({int ts, AgentQuota quota})>{};
  for (final room in rooms) {
    if (!room.encrypted || room.invite || room.isBridgeBot) continue;
    for (final AgentUpdate u in room.agentUpdates ?? const <AgentUpdate>[]) {
      if (!u.claim.contains('"_loom_pool"') || !trusted(u.sender)) continue;
      final AgentStatus? status = AgentRun.parseStatus(u.claim, u.eventId);
      final AgentQuota? q = AgentQuota.parse(status?.data["_loom_pool"]);
      if (q == null) continue;
      final int ts = u.ts.toInt();
      if ((latest[u.sender]?.ts ?? -1) < ts) {
        latest[u.sender] = (ts: ts, quota: q);
      }
    }
  }
  final pools = <({String provider, String id}), UsagePool>{};
  for (final MapEntry(key: sender, value: report) in latest.entries) {
    final AgentQuota q = report.quota;
    final ({String provider, String id}) key = (provider: q.provider, id: q.id);
    final UsagePool? old = pools[key];
    pools[key] = (
      quota: old != null && old.quota.checked >= q.checked ? old.quota : q,
      agents: {...?old?.agents, sender},
    );
  }
  return pools.values.toList()
    ..sort((a, b) => a.quota.label.compareTo(b.quota.label));
}
