import "dart:async";

import "package:clock/clock.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/ago.dart";
import "../../../components/settings_rows.dart";
import "../../../shared/clock.dart";
import "../../networks/registry.dart";
import "../../people/application/address_book.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../domain/agent_parts.dart";
import "../domain/agent_quota.dart";

final Provider<List<UsagePool>> usagePoolsProvider =
    Provider.autoDispose<List<UsagePool>>((ref) {
      final LoomSession session = ref.watch(currentSessionProvider);
      final AddressBook book = ref.watch(addressBookProvider(session));
      final Map<String, RoomSummary> rooms =
          ref.watch(roomMapProvider(session)).value ?? const {};
      return quotaPools(rooms.values, book.isAgentUser);
    });

String _duration(int ms) {
  final int minutes = (ms / 60000).ceil();
  if (minutes <= 0) return "now";
  if (minutes < 60) return "${minutes}m";
  if (minutes >= 1440) return "${minutes ~/ 1440}d ${minutes ~/ 60 % 24}h";
  return "${minutes ~/ 60}h ${minutes % 60}m";
}

class UsagePage extends ConsumerWidget {
  const new({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<UsagePool> pools = ref.watch(usagePoolsProvider);
    final bool used = ref.watch(
      controlProvider(ref.watch(currentSessionProvider))
          .select((c) => c.value("usageUsed", false)),
    );
    ref.watch(nowProvider(Tick.minute));
    final int now = clock.now().millisecondsSinceEpoch;
    final groups = <String, List<Widget>>{};
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    Color tint(double left) => left == 0
        ? cs.error
        : left <= 20
        ? cs.tertiary
        : cs.primary;
    for (final pool in pools) {
      final AgentQuota q = pool.quota;
      final String group = switch (q.provider) {
        "anthropic" => "Claude accounts",
        "google_antigravity" => "Google Antigravity",
        "openai" => "OpenAI",
        "openrouter" => "OpenRouter",
        _ => "Other accounts",
      };
      final AgentMap? credits = q.credits;
      final double? spend = quotaNumber(credits?["spend"]);
      final double? cap = quotaNumber(credits?["cap"]);
      final double? balance = quotaNumber(credits?["remaining"]);
      (groups[group] ??= []).add(
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 9,
            children: [
              Text(q.label, style: theme.textTheme.titleMedium),
              if (q.windows.isEmpty && spend == null && balance == null)
                const Text("No usage reported"),
              for (final w in q.windows) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(w.label, style: theme.textTheme.labelLarge),
                    ),
                    if (w.left case final left? when !q.reset(w, now))
                      Text(
                        used
                            ? "${(100 - left).round()}% used"
                            : "${left.round()}% left",
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: tint(left),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                  ],
                ),
                if (q.reset(w, now))
                  Text(
                    "Window reset · awaiting next check",
                    style: TextStyle(color: cs.onSurfaceVariant),
                  )
                else if (w.left case final left?) ...[
                  if (q.provider == "google_antigravity")
                    Align(
                      alignment: Alignment.centerLeft,
                      child: SizedBox.square(
                        dimension: 32,
                        child: CircularProgressIndicator(
                          value: (used ? 100 - left : left) / 100,
                          color: tint(left),
                          backgroundColor: cs.surfaceContainerHighest,
                        ),
                      ),
                    )
                  else
                    Stack(
                      alignment: Alignment.centerLeft,
                      children: [
                        LinearProgressIndicator(
                          value: (used ? 100 - left : left) / 100,
                          color: tint(left),
                          minHeight: 6,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        if (w.seconds != null &&
                            w.seconds! >= Duration.secondsPerDay &&
                            w.reset != null &&
                            w.reset! > now &&
                            w.reset! - now <= w.seconds! * 1000)
                          Align(
                            alignment: Alignment(
                              (used ? -1 : 1) *
                                  (2 * (w.reset! - now) / (w.seconds! * 1000) -
                                      1),
                              0,
                            ),
                            child: Container(
                              width: 1.5,
                              height: 12,
                              color: cs.onSurface,
                            ),
                          ),
                      ],
                    ),
                  if (w.reset case final reset? when reset > now)
                    Text(
                      "Resets in ${_duration(reset - now)}",
                      style: theme.textTheme.bodySmall,
                    ),
                ] else
                  const Text("Unknown"),
              ],
              if (credits != null && credits["unit"] == "usd" && spend != null)
                Text(
                  [
                    if (credits["estimate"] == true) "Estimated",
                    "\$${spend.toStringAsFixed(2)}",
                    ?quotaText(credits["period_label"]),
                    if (cap != null)
                      "\$${cap.toStringAsFixed(2)} cap"
                    else if (credits.containsKey("cap") &&
                        credits["cap"] == null)
                      "No spending cap",
                  ].join(" · "),
                ),
              if (credits?["unit"] == "credits" && balance != null)
                Text(
                  "${quotaText(credits?["label"]) ?? "Credits"} · $balance left",
                ),
              Row(
                children: [
                  for (final sender in pool.agents.take(3))
                    CircleAvatar(
                      radius: 11,
                      backgroundColor: cs.secondaryContainer,
                      child: Text(
                        sender
                            .replaceFirst("@", "")
                            .characters
                            .take(1)
                            .toString()
                            .toUpperCase(),
                        style: theme.textTheme.labelSmall,
                      ),
                    ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      pool.agents.length == 1
                          ? "1 agent"
                          : "Shared by ${pool.agents.length} agents",
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
              Consumer(
                builder: (context, ref, _) {
                  final (String label, Tick? tick) = ago(
                    DateTime.fromMillisecondsSinceEpoch(q.checked),
                    clock.now(),
                  );
                  if (tick != null) ref.watch(nowProvider(tick));
                  final suffix =
                      tick == Tick.second ||
                          tick == Tick.minute &&
                              RegExp(r"^\d+m$").hasMatch(label)
                      ? " ago"
                      : "";
                  return Text(
                    "Last checked $label$suffix",
                    style: theme.textTheme.bodySmall,
                  );
                },
              ),
            ],
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text("Usage")),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              children: [
                if (groups.isEmpty)
                  const Center(child: Text("No usage reported")),
                for (final MapEntry(key: title, value: rows) in groups.entries)
                  SettingsGroup(title, rows),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Widget usageDock(
  BuildContext context,
  AgentQuota q, {
  required bool expanded,
  required Future<bool> Function(String)? send,
  required ValueNotifier<String?> pending,
  required ValueNotifier<String?> failure,
}) {
  final ThemeData theme = Theme.of(context);
  final ColorScheme cs = theme.colorScheme;
  final int now = clock.now().millisecondsSinceEpoch;
  final AgentMap? session = q.session;
  final Object? data = session?["context"];
  final AgentMap? info = data is AgentMap ? data : null;
  final double? used = quotaNumber(info?["used_tokens"]);
  final double? max = quotaNumber(info?["max_tokens"]);
  final double? instructions = quotaNumber(info?["instructions_tokens"]);
  final double? chat = quotaNumber(info?["conversation_tokens"]);
  final bool exhausted = q.status == "exhausted" && !q.stale(now);
  final double? cost = quotaNumber(session?["cost_usd"]);
  final int? reset = q.windows.where((w) => w.left == 0).firstOrNull?.reset;
  return Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: exhausted
          ? Color.alphaBlend(
              cs.errorContainer.withValues(alpha: .30),
              cs.surfaceContainerHigh,
            )
          : cs.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        if (expanded) ...[
          Text("This run", style: theme.textTheme.labelMedium),
          if (session != null)
            Text(
              [
                ?quotaText(session["model"]),
                ?quotaText(session["variant"]),
                if (cost != null) "\$${cost.toStringAsFixed(2)}",
                ?quotaText(session["cwd"]),
              ].join(" · "),
            ),
          if (used != null && max != null && max > 0 && used <= max) ...[
            Text("Context window · ${(used / max * 100).round()}% used"),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SizedBox(
                height: 6,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (instructions != null &&
                        chat != null &&
                        instructions + chat == used) ...[
                      if (instructions > 0)
                        Expanded(
                          flex: instructions.ceil(),
                          child: ColoredBox(color: cs.primary),
                        ),
                      if (chat > 0)
                        Expanded(
                          flex: chat.ceil(),
                          child: ColoredBox(color: cs.tertiary),
                        ),
                    ] else if (used > 0)
                      Expanded(
                        flex: used.ceil(),
                        child: ColoredBox(color: cs.primary),
                      ),
                    if (max > used)
                      Expanded(
                        flex: (max - used).ceil(),
                        child: ColoredBox(color: cs.outlineVariant),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
        Text(
          exhausted
              ? "${q.label} · Limit reached"
              : "Account pool · ${q.label}",
        ),
        if (exhausted && reset != null && reset > now)
          Text("Resets in ${_duration(reset - now)}"),
        if (q.warn(now) && send != null)
          for (final action in q.actions)
            if (action.left case final left? when action.name != null)
              Text(
                "${action.name} · ${left.round()}% left",
                style: theme.textTheme.bodySmall,
              ),
        if (failure.value case final message?) Text(message),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 6,
          children: [
            TextButton(
              style: exhausted
                  ? TextButton.styleFrom(foregroundColor: cs.onErrorContainer)
                  : null,
              onPressed: () =>
                  unawaited(context.openPage<void>(const UsagePage())),
              child: const Text("View usage"),
            ),
            if (q.warn(now) && send != null)
              for (final action in q.actions)
                FilledButton.tonal(
                  style: exhausted
                      ? FilledButton.styleFrom(
                          backgroundColor: cs.error,
                          foregroundColor: cs.onError,
                        )
                      : null,
                  onPressed: pending.value != null
                      ? null
                      : () async {
                          pending.value = action.key;
                          failure.value = null;
                          var sent = false;
                          try {
                            sent = await send(action.key);
                          } on Object {
                            sent = false;
                          }
                          if (context.mounted && !sent) {
                            pending.value = null;
                            failure.value = "Couldn’t request the switch";
                          }
                        },
                  child: Text(
                    pending.value == action.key ? "Switching…" : action.label,
                  ),
                ),
          ],
        ),
      ],
    ),
  );
}
