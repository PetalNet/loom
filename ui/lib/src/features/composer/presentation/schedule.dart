import "package:clock/clock.dart";
import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty, StringProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/confirm_dialog.dart";
import "../../../components/pick_one.dart";
import "../../session/domain/session.dart";
import "../application/scheduled.dart";

String _when(BuildContext context, DateTime at) =>
    "${MaterialLocalizations.of(context).formatMediumDate(at)} · ${TimeOfDay.fromDateTime(at).format(context)}";

Future<DateTime?> scheduleTime(
  BuildContext c,
  String name,
  Network network,
  String body,
) async {
  final DateTime now = clock.now();
  final DateTime? day = await showDatePicker(
    context: c,
    firstDate: now,
    initialDate: now.add(const Duration(minutes: 10)),
    lastDate: DateTime(now.year + 2, 12, 31),
    helpText: "Schedule send",
  );
  if (!c.mounted || day == null) return null;
  final TimeOfDay? time = await showTimePicker(
    context: c,
    initialTime: TimeOfDay.fromDateTime(now.add(const Duration(minutes: 10))),
  );
  if (!c.mounted || time == null) return null;
  final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
  if (!at.isAfter(clock.now()) ||
      at.hour != time.hour ||
      at.minute != time.minute) {
    final bool retry = await c.confirm(
      title: "Choose a future time",
      action: "Try again",
      destructive: false,
    );
    if (retry && c.mounted) return await scheduleTime(c, name, network, body);
    return null;
  }
  final bool yes = await c.confirm(
    title: "Schedule for $name?",
    action: "Schedule",
    destructive: false,
    icon: Symbols.schedule_send_rounded,
    network: network,
    subject: Text(body, maxLines: 3, overflow: TextOverflow.ellipsis),
    note:
        "${_when(c, at)}\nKeep Loom running on this device. If it misses the time by a minute, the message waits for review. Offline delivery can be delayed.",
  );
  return yes ? at : null;
}

class ScheduleLine extends ConsumerWidget {
  const new({
    required this.session,
    required this.route,
    required this.name,
    super.key,
  });
  final LoomSession session;
  final Endpoint route;
  final String name;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ScheduledMessages queue = ref.watch(scheduledProvider(session));
    final List<ScheduledText> items = queue.inRoom(route.roomId).toList();
    if (items.isEmpty) return const SizedBox.shrink();
    String status(ScheduledText m) => m.claimed
        ? "Check chat before retrying"
        : ScheduledMessages.missed(m)
        ? "Missed"
        : _when(context, m.at);
    Future<void> manage() async {
      final String? selected = await pickOne(
        context,
        title: "Scheduled messages",
        current: "",
        choices: [for (var i = 0; i < items.length; i++) "$i"],
        label: (id) => status(items[int.parse(id)]),
        detail: (id) => items[int.parse(id)].body,
      );
      if (selected == null || !context.mounted) return;
      final ScheduledText item = items[int.parse(selected)];
      final String? action = await pickOne(
        context,
        title: status(item),
        current: "",
        choices: [
          if (!item.claimed) "Reschedule",
          if (item.claimed) "Dismiss" else "Cancel message",
        ],
        label: (s) => s,
        detail: (_) => null,
      );
      if (action == null || !context.mounted) return;
      ScheduledText? replacement;
      if (action == "Reschedule") {
        final DateTime? at = await scheduleTime(
          context,
          name,
          route.network,
          item.body,
        );
        if (at == null || !context.mounted) return;
        replacement = (
          room: item.room,
          body: item.body,
          at: at,
          claimed: false,
        );
      }
      await queue.change(remove: item, add: replacement);
    }

    return TextButton.icon(
      onPressed: queue.busy ? null : manage,
      icon: const Icon(Symbols.schedule_send_rounded, size: 18),
      label: Text(
        queue.failed
            ? "Couldn’t update schedule"
            : "${items.length} scheduled · ${status(items.first)}",
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<Endpoint>("route", route))
      ..add(StringProperty("name", name));
  }
}
