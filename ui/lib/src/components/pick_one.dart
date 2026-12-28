import "package:material_ui/material_ui.dart";

import "loom_dialog.dart";

/// One of [choices], or null when dismissed.
Future<String?> pickOne(
  BuildContext context, {
  required String title,
  required String current,
  required List<String> choices,
  required String Function(String) label,
  required String? Function(String) detail,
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
                    title: Text(label(choice)),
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
