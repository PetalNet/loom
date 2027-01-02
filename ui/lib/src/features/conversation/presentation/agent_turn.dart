import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        ObjectFlagProperty;
import "package:flutter/services.dart" show Clipboard, ClipboardData;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/ago.dart";
import "../../../components/run_dots.dart";
import "../../../components/unfold.dart";
import "../../session/domain/session.dart";
import "../domain/agent_parts.dart";
import "../domain/agent_run.dart";

/// Keep Loom's normal message renderer and selection inside the disclosure.
/// Only an explicit status can collapse. Ordinary replies stay readable.
class AgentTurn extends HookWidget {
  const new({
    required this.event,
    required this.run,
    required this.onReact,
    required this.selecting,
    required this.child,
    this.revert,
    super.key,
  });
  final Event event;
  final Future<bool> Function(bool)? revert;
  final AgentRun? run;
  final VoidCallback? onReact;
  final bool selecting;
  final Widget child;

  @override
  Widget build(BuildContext c) {
    final ValueNotifier<bool> open = useState(false);
    final ValueNotifier<bool> pending = useState(false);
    final ValueNotifier<String?> result = useState<String?>(null);
    final ColorScheme colors = Theme.of(c).colorScheme;
    final AgentRun? status = run;
    final List<AgentTool> tools = status == null
        ? const []
        : AgentParts(event).tools;
    final String names = tools.take(2).map((t) => t.name).join(", ");
    final String? summary = tools.isEmpty
        ? null
        : tools.length > 2
        ? "Used $names, and ${tools.length - 2} more"
        : "Used $names";
    final running = status?.state == RunState.working;
    final bool disclosure =
        status != null &&
        (running || (event.kind == "notice" && status.state == RunState.done));
    final TextStyle? label = Theme.of(c).textTheme.labelMedium
        ?.copyWith(color: colors.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (disclosure)
            InkWell(
              onTap: () => open.value = !open.value,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  spacing: 8,
                  children: [
                    if (running)
                      const RunDots()
                    else
                      Icon(
                        Symbols.layers_rounded,
                        color: colors.onSurfaceVariant,
                        size: 18,
                      ),
                    Expanded(
                      child: Text(
                        summary ??
                            status.step ??
                            status.result ??
                            (running ? "Working" : "Finished"),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: label,
                      ),
                    ),
                    Icon(
                      open.value
                          ? Symbols.expand_less_rounded
                          : Symbols.chevron_right_rounded,
                      size: 18,
                      color: colors.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          if (disclosure)
            Unfold(
              open: open.value || selecting,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final tool in tools)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        spacing: 8,
                        children: [
                          Icon(
                            switch (tool.state) {
                              "completed" => Symbols.check_circle_rounded,
                              "error" => Symbols.error_rounded,
                              "running" => Symbols.autorenew_rounded,
                              _ => Symbols.schedule_rounded,
                            },
                            size: 16,
                            color: tool.state == "error"
                                ? colors.error
                                : colors.onSurfaceVariant,
                          ),
                          Expanded(
                            child: Text(
                              [tool.name, tool.state, ?tool.detail].join(" · "),
                              style: label,
                            ),
                          ),
                        ],
                      ),
                    ),

                  child,
                ],
              ),
            )
          else
            child,
          if (!selecting && (!disclosure || open.value))
            Row(
              children: [
                IconButton(
                  tooltip: "Copy reply",
                  visualDensity: VisualDensity.compact,
                  iconSize: 16,
                  color: colors.onSurfaceVariant,
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: event.body));
                  },
                  icon: const Icon(Symbols.content_copy_rounded),
                ),
                if (onReact != null)
                  IconButton(
                    tooltip: "React to reply",
                    visualDensity: VisualDensity.compact,
                    iconSize: 16,
                    color: colors.onSurfaceVariant,
                    onPressed: onReact,
                    icon: const Icon(Symbols.add_reaction_rounded),
                  ),
                if (revert != null)
                  PopupMenuButton<bool>(
                    enabled: !pending.value,
                    tooltip: "Undo options",
                    icon: Icon(
                      Symbols.undo_rounded,
                      size: 16,
                      color: colors.onSurfaceVariant,
                    ),
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: false, child: Text("Undo to here")),
                      PopupMenuItem(
                        value: true,
                        child: Text("Clear staged undo"),
                      ),
                    ],
                    onSelected: (clear) async {
                      if (pending.value) return;
                      pending.value = true;
                      try {
                        if (await revert!(clear) && c.mounted) {
                          result.value = clear
                              ? "Asked to clear undo"
                              : "Asked to stage undo";
                        }
                      } on Object {
                        if (c.mounted) {
                          result.value = "Check the chat before retrying.";
                        }
                      } finally {
                        if (c.mounted) pending.value = false;
                      }
                    },
                  ),
                const SizedBox(width: 6),
                Flexible(child: Ago(event.time, style: label)),
              ],
            ),
          if (revert != null && result.value != null)
            Text(result.value!, style: label),
        ],
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Event>("event", event))
      ..add(DiagnosticsProperty<AgentRun>("run", run))
      ..add(FlagProperty("selecting", value: selecting, ifTrue: "selecting"))
      ..add(
        ObjectFlagProperty<Future<bool> Function(bool)?>.has("revert", revert),
      )
      ..add(ObjectFlagProperty<VoidCallback?>.has("onReact", onReact));
  }
}
