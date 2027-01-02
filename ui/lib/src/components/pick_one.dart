import "package:material_ui/material_ui.dart";

import "loom_dialog.dart";

/// At least [least] of [choices], or null when dismissed. The button to take
/// them is only there once enough are ticked.
Future<Set<T>?> pickMany<T>(
  BuildContext context, {
  required String title,
  required List<T> choices,
  required Widget Function(T) row,
  required Widget Function(T) leading,
  required String action,
  int least = 1,
}) {
  final picked = <T>{};
  return showLoomDialog<Set<T>>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LoomDialogHeader(title: title),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  for (final T choice in choices)
                    CheckboxListTile(
                      value: picked.contains(choice),
                      onChanged: (on) => set(
                        () => on! ? picked.add(choice) : picked.remove(choice),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 24,
                      ),
                      secondary: leading(choice),
                      title: row(choice),
                    ),
                ],
              ),
            ),
          ),
          // Its room is kept, so the dialog holds still as it comes.
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: AnimatedSwitcher(
                duration: MediaQuery.disableAnimationsOf(c)
                    ? Duration.zero
                    : const Duration(milliseconds: 200),
                child: picked.length >= least
                    ? Align(
                        key: const ValueKey(true),
                        alignment: AlignmentDirectional.centerEnd,
                        child: FilledButton(
                          onPressed: () => Navigator.pop(c, picked),
                          child: Text(action),
                        ),
                      )
                    : Align(
                        key: const ValueKey(false),
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          least > 1 ? "Pick two or more" : "Pick one or more",
                          style: Theme.of(c).textTheme.bodySmall?.copyWith(
                            color: Theme.of(c).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// One of [choices], or null when dismissed.
Future<String?> pickOne(
  BuildContext context, {
  required String title,
  required String current,
  required List<String> choices,
  required String Function(String) label,
  required String? Function(String) detail,
  Widget Function(String)? titleFor,
}) => showLoomDialog<String>(
  context: context,
  builder: (c) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      LoomDialogHeader(title: title),
      Flexible(
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 16),
          child: RadioGroup<String>(
            groupValue: current,
            onChanged: (v) => Navigator.pop(c, v),
            child: Column(
              children: [
                for (final choice in choices)
                  RadioListTile<String>(
                    value: choice,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                    title: titleFor?.call(choice) ?? Text(label(choice)),
                    subtitle: switch (detail(choice)) {
                      final String d? => Text(d),
                      null => null,
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    ],
  ),
);
