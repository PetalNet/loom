import "dart:async";
import "dart:math" as math;

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty, ObjectFlagProperty;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/unfold.dart";
import "../../../shared/clock.dart";
import "../../../shared/shown_id.dart";
import "../../../shared/untrusted_text.dart";
import "../domain/agent_parts.dart";
import "../domain/agent_quota.dart";
import "../domain/agent_run.dart";
import "agent_usage.dart";

typedef AnswerAgent = Future<bool> Function(AgentRun, String);

/// A run belongs to the selected route. The agent's original message
/// remains in the timeline, including on clients without MSC4564.
class AgentDock extends HookWidget {
  const new({
    required this.run,
    required this.onChoice,
    this.onReject,
    this.quota,
    this.childRuns,
    super.key,
  });
  final AgentRun run;
  final AgentQuota? quota;
  final AnswerAgent? onChoice;
  final AnswerAgent? onReject;
  final Widget? childRuns;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme cs = theme.colorScheme;
    final ValueNotifier<bool> expanded = useState(false);
    final ValueNotifier<bool> sending = useState(false);
    final ValueNotifier<AgentChoice?> picked = useState<AgentChoice?>(null);
    final ValueNotifier<bool> failed = useState(false);
    final ValueNotifier<String?> pending = useState<String?>(null);
    final ValueNotifier<String?> switchError = useState<String?>(null);
    useEffect(() {
      if (pending.value == null) return null;
      final timer = Timer(const Duration(seconds: 30), () {
        pending.value = null;
        switchError.value =
            "Switch not confirmed. Check usage before retrying.";
      });
      return timer.cancel;
    }, [pending.value]);
    final waiting = run.state == RunState.waiting;
    final AgentPermission? permission = waiting
        ? AgentPermission.read(run.event)
        : null;
    final AgentChoice? deny = run.choices
        .where((choice) => choice.key == "❌")
        .firstOrNull;
    final ValueNotifier<bool> noteSent = useState(false);
    final AgentChoice? answered =
        run.choices
            .where((choice) => run.event.myReactions.containsKey(choice.key))
            .firstOrNull ??
        picked.value;
    final String? delivery = run.event.myReactions[answered?.key];
    final String sender = shownId(run.event.sender!);
    final String question = plainName(run.event.body, max: 8192);
    final List<String> details = [
      ?run.model,
      if (run.context case final fraction?)
        "${(fraction * 100).round()}% context",
      if (run.cost case final cost?) "\$${cost.toStringAsFixed(2)}",
      ?run.cwd,
    ];
    final List<AgentTask> tasks = AgentParts(run.event).tasks;
    final int finished = tasks.where((t) => t.state == "completed").length;
    final bool canExpand =
        quota != null ||
        tasks.isNotEmpty ||
        !waiting ||
        run.step != null ||
        details.isNotEmpty;
    Future<void> choose(AgentChoice choice) async {
      if (sending.value ||
          picked.value != null ||
          answered != null ||
          onChoice == null) {
        return;
      }
      sending.value = true;
      final bool sent = await onChoice!(run, choice.key);
      if (!context.mounted) return;
      if (sent) picked.value = choice;
      failed.value = !sent;
      sending.value = false;
    }

    Future<void> reject() async {
      if (sending.value ||
          answered != null ||
          onReject == null ||
          deny == null) {
        return;
      }
      sending.value = true;
      var input = "";
      final String? note = await showDialog<String>(
        context: context,
        // The denial dialog collects a free-text reply for the agent.
        // ignore: loom_lints/shared_confirm
        builder: (dialog) => AlertDialog(
          title: const Text("Deny with note"),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(sender),
                TextField(
                  autofocus: true,
                  maxLength: 1024,
                  maxLines: 4,
                  onChanged: (value) => input = value,
                  decoration: const InputDecoration(
                    hintText: "What should change?",
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text("Cancel"),
            ),
            FilledButton(
              onPressed: () {
                if (input.trim().isNotEmpty) {
                  Navigator.pop(dialog, input.trim());
                }
              },
              child: const Text("Send denial"),
            ),
          ],
        ),
      );
      if (!context.mounted) return;
      if (note != null) {
        final bool sent = await onReject!(run, note);
        if (!context.mounted) return;
        if (sent) {
          noteSent.value = true;
          picked.value = deny;
        }
        failed.value = !sent;
      }
      sending.value = false;
    }

    // Extra actions are available only with the matching advertised key.
    final AgentChoice? always = permission?.patterns.isNotEmpty == true
        ? run.choices.where((choice) => choice.key == "🔁").firstOrNull
        : null;
    final bool hasOnce = run.choices.any((choice) => choice.key == "✅");
    Widget action(AgentChoice choice) {
      final bool denial = permission != null && choice.key == "❌";
      final bool note = denial && permission.feedback && onReject != null;
      final bool save = choice.key == "✅" && always != null;
      final Color fill = denial ? cs.errorContainer : cs.primaryContainer;
      final Color ink = denial ? cs.onErrorContainer : cs.onPrimaryContainer;
      final Widget button = FilledButton.tonal(
        style: permission == null
            ? null
            : FilledButton.styleFrom(
                backgroundColor: fill,
                foregroundColor: ink,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadiusDirectional.horizontal(
                    start: const Radius.circular(24),
                    end: Radius.circular(note || save ? 4 : 24),
                  ),
                ),
              ),
        onPressed: sending.value ? null : () => choose(choice),
        child: Text(choice.label),
      );
      if (!note && !save) return button;
      return Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 2,
        children: [
          Flexible(child: button),
          MenuAnchor(
            menuChildren: [
              if (note)
                MenuItemButton(
                  onPressed: sending.value ? null : reject,
                  child: const Text("Deny with note…"),
                ),
              if (save)
                MenuItemButton(
                  onPressed: sending.value ? null : () => choose(always),
                  child: Text(always.label),
                ),
            ],
            builder: (_, controller, _) => IconButton.filledTonal(
              tooltip: note ? "Denial options" : "Allow options",
              style: IconButton.styleFrom(
                backgroundColor: fill,
                foregroundColor: ink,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadiusDirectional.horizontal(
                    start: Radius.circular(4),
                    end: Radius.circular(24),
                  ),
                ),
              ),
              onPressed: sending.value
                  ? null
                  : controller.isOpen
                  ? controller.close
                  : controller.open,
              icon: const Icon(Symbols.expand_more_rounded, size: 18),
            ),
          ),
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: math.min(
            320,
            MediaQuery.sizeOf(context).height *
                (permission == null ? .35 : .48),
          ),
        ),
        child: Material(
          color: theme.colorScheme.surfaceContainer,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: cs.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InkWell(
                  onTap: canExpand
                      ? () => expanded.value = !expanded.value
                      : null,
                  child: Row(
                    spacing: 8,
                    children: [
                      Icon(
                        waiting
                            ? permission == null
                                  ? Symbols.pending_actions_rounded
                                  : Symbols.shield_rounded
                            : Symbols.layers_rounded,
                        size: 18,
                        color: cs.primary,
                      ),
                      Expanded(
                        child: Text(
                          waiting
                              ? permission?.category ?? "Waiting on you"
                              : tasks.isNotEmpty
                              ? "$finished/${tasks.length} steps"
                              : switch (run.steps) {
                                  1 => "1 step",
                                  final int count => "$count steps",
                                  null => "Run details",
                                },
                          style: theme.textTheme.labelLarge,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (canExpand)
                        Icon(
                          expanded.value
                              ? Symbols.expand_less_rounded
                              : Symbols.expand_more_rounded,
                          size: 22,
                        ),
                    ],
                  ),
                ),
                ?childRuns,
                if (quota case final q?)
                  Consumer(
                    builder: (context, ref, _) {
                      final int now = ref
                          .watch(nowProvider(Tick.minute))
                          .millisecondsSinceEpoch;
                      if (!expanded.value &&
                          (q.status != "exhausted" || q.stale(now))) {
                        return const SizedBox.shrink();
                      }
                      return usageDock(
                        context,
                        q,
                        expanded: expanded.value,
                        send: onChoice == null
                            ? null
                            : (key) => onChoice!(run, key),
                        pending: pending,
                        failure: switchError,
                      );
                    },
                  ),
                if (waiting)
                  Text(
                    sender,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                Unfold(
                  open: expanded.value,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 6,
                      children: [
                        for (final line in [
                          if (!waiting) sender,
                          if (!waiting) run.label,
                          if (waiting && run.step != null) run.step!,
                          ...details,
                        ])
                          Text(line, style: theme.textTheme.bodySmall),
                        for (final task in tasks)
                          Row(
                            spacing: 8,
                            children: [
                              Icon(
                                switch (task.state) {
                                  "completed" => Symbols.check_circle_rounded,
                                  "cancelled" => Symbols.cancel_rounded,
                                  "in_progress" => Symbols.autorenew_rounded,
                                  _ => Symbols.schedule_rounded,
                                },
                                size: 16,
                                color: task.state == "in_progress"
                                    ? cs.primary
                                    : cs.onSurfaceVariant,
                                semanticLabel: switch (task.state) {
                                  "completed" => "Done",
                                  "cancelled" => "Cancelled",
                                  "in_progress" => "In progress",
                                  _ => "Pending",
                                },
                              ),
                              Expanded(
                                child: Text(
                                  task.text,
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
                if (waiting) ...[
                  const SizedBox(height: 8),
                  Text(
                    question.isEmpty
                        ? run.step ?? "Waiting for a reply"
                        : question,
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 6),
                  if (permission != null) ...[
                    if (!permission.valid)
                      const Text(
                        "Can’t safely display this request. Ask for a new prompt.",
                      )
                    else if (permission.command != null ||
                        permission.cwd != null ||
                        permission.patterns.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 4,
                          children: [
                            if (permission.cwd case final path?)
                              Row(
                                spacing: 6,
                                children: [
                                  Icon(
                                    Symbols.folder_rounded,
                                    size: 16,
                                    color: cs.onSurfaceVariant,
                                  ),
                                  Expanded(
                                    child: Text(
                                      path,
                                      textDirection: TextDirection.ltr,
                                      style: theme.textTheme.labelSmall,
                                    ),
                                  ),
                                ],
                              ),
                            if (permission.command case final command?)
                              Text(
                                command,
                                textDirection: TextDirection.ltr,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  fontFamily: "IBM Plex Mono",
                                ),
                              ),
                            if (permission.patterns.isNotEmpty) ...[
                              Text(
                                "Always applies to",
                                style: theme.textTheme.labelMedium,
                              ),
                              for (final pattern in permission.patterns)
                                Text(
                                  pattern,
                                  textDirection: TextDirection.ltr,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontFamily: "IBM Plex Mono",
                                  ),
                                ),
                            ],
                          ],
                        ),
                      ),
                  ],
                  if (noteSent.value)
                    const Text("Denial queued with note")
                  else if (answered != null)
                    Text(switch (delivery) {
                      "failed" || "failed_permanent" =>
                        "Reaction failed. Check the original message.",
                      "sending" || null => "Sending ${answered.label}…",
                      _ => "You chose ${answered.label}",
                    })
                  else if ((permission?.valid ?? true) &&
                      onChoice != null &&
                      question.isNotEmpty &&
                      run.event.body.length <= 8192)
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final choice in run.choices)
                          if (permission == null ||
                              choice.key != "🔁" ||
                              (!hasOnce && always != null))
                            action(choice),
                      ],
                    ),
                  if (failed.value)
                    Text(
                      "Couldn’t confirm your choice. Check the message before trying again.",
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.error,
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<AgentQuota>("quota", quota))
      ..add(DiagnosticsProperty<AgentRun>("run", run))
      ..add(ObjectFlagProperty<AnswerAgent?>.has("onChoice", onChoice))
      ..add(ObjectFlagProperty<AnswerAgent?>.has("onReject", onReject));
  }
}
