import "dart:async";

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, IterableProperty, ObjectFlagProperty;
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/network_mark.dart";
import "../../networks/registry.dart";
import "../../session/domain/session.dart";

/// Offers each connected network once, however many addresses the contact
/// has. The address is only asked for when a network has more than one.
class StartChatCard extends StatelessWidget {
  const new({required this.targets, required this.onStart, super.key});

  final List<NewChatTarget> targets;
  final void Function(NewChatTarget target) onStart;

  Future<void> _choose(
    BuildContext context,
    Network service,
    List<NewChatTarget> options,
  ) async {
    if (options.length == 1) {
      onStart(options.single);
      return;
    }
    final bool senders = options.map((o) => o.sender).toSet().length > 1;
    final NewChatTarget? chosen = await showDialog<NewChatTarget>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text("Start ${service.label} chat with"),
        children: [
          for (final option in options)
            ListTile(
              title: Text(option.recipient),
              subtitle: senders ? Text("From ${option.sender}") : null,
              onTap: () => Navigator.pop(c, option),
            ),
        ],
      ),
    );
    if (chosen != null) onStart(chosen);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final services = <Network, List<NewChatTarget>>{};
    for (final NewChatTarget target in targets) {
      services.putIfAbsent(target.service, () => []).add(target);
    }
    return Material(
      color: cs.surfaceContainer,
      borderRadius: BorderRadius.circular(22),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(15, 12, 15, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Text(
              "Start a chat",
              style: type(12.5, FontWeight.w600, cs.onSurfaceVariant),
            ),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final MapEntry(key: service, value: options)
                    in services.entries)
                  Material(
                    color: cs.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(16),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () =>
                          unawaited(_choose(context, service, options)),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 6, 12, 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          spacing: 7,
                          children: [
                            Mark(service, size: 18),
                            Text(
                              service.label,
                              style: type(12.5, FontWeight.w500, cs.onSurface),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IterableProperty<NewChatTarget>("targets", targets))
      ..add(
        ObjectFlagProperty<void Function(NewChatTarget)>.has(
          "onStart",
          onStart,
        ),
      );
  }
}
