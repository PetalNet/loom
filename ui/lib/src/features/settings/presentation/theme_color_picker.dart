import "dart:async";
import "dart:convert";

import "package:file_selector/file_selector.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        DoubleProperty,
        FlagProperty,
        IterableProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/loom_theme.dart";
import "../../../app/theme.dart";
import "../../../components/loom_dialog.dart";
import "../../media/data/save_attachment.dart";

/// Curated harmonious quick-pick swatches covering neutral surfaces, OLED
/// black, warm paper, and expressive accents.
const List<Color> _quickSwatches = [
  Color(0xff000000),
  Color(0xff111318),
  Color(0xff1c1c1e),
  Color(0xfff7f2e8),
  Color(0xffffffff),
  Color(0xff415f91),
  Color(0xff006ce0),
  Color(0xff3b78ff),
  Color(0xff527a50),
  Color(0xff2a8f7c),
  Color(0xffb8537a),
  Color(0xff8e5cd9),
  Color(0xffb5623d),
  Color(0xffc98a2c),
  Color(0xffc74545),
  Color(0xff6b6b6b),
];

/// Result returned by [showThemeColorPicker].
sealed class ColorPickerResult {
  const new();
}

final class ColorPicked extends ColorPickerResult {
  const new(this.color);
  final Color color;
}

final class ColorReset extends ColorPickerResult {
  const new();
}

/// Opens a tactile Material 3 HSL + hex color picker for [label].
Future<ColorPickerResult?> showThemeColorPicker(
  BuildContext context, {
  required String label,
  required Color initial,
  bool canReset = false,
}) => showLoomDialog<ColorPickerResult>(
  context: context,
  constraints: const BoxConstraints(maxWidth: 420),
  builder: (_) =>
      _ColorPickerBody(label: label, initial: initial, canReset: canReset),
);

class _ColorPickerBody extends HookWidget {
  const new({
    required this.label,
    required this.initial,
    required this.canReset,
  });

  final String label;
  final Color initial;
  final bool canReset;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("label", label))
      ..add(ColorProperty("initial", initial))
      ..add(FlagProperty("canReset", value: canReset, ifTrue: "canReset"));
  }

  @override
  Widget build(BuildContext c) {
    final ValueNotifier<HSLColor> hsl = useState(HSLColor.fromColor(initial));
    final TextEditingController hexCtrl = useTextEditingController(
      text: formatHexColor(initial),
    );
    final ValueNotifier<bool> hexError = useState(false);

    final Color current = hsl.value.toColor();
    final Color onCurrent = readableInk(current);
    final ColorScheme s = Theme.of(c).colorScheme;

    void setColor(Color next, {bool updateText = true}) {
      hsl.value = HSLColor.fromColor(next);
      hexError.value = false;
      if (updateText) {
        hexCtrl.text = formatHexColor(next);
      }
    }

    void setHsl(HSLColor next) {
      hsl.value = next;
      hexError.value = false;
      hexCtrl.text = formatHexColor(next.toColor());
    }

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LoomDialogHeader(title: label),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 14,
              children: [
                AnimatedContainer(
                  duration: c.withTheme(const Duration(milliseconds: 90)),
                  height: 56,
                  decoration: BoxDecoration(
                    color: current,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: s.outlineVariant.withValues(alpha: .7),
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    formatHexColor(current),
                    style: figures.copyWith(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: onCurrent,
                    ),
                  ),
                ),
                _GradientSlider(
                  label: "Hue",
                  value: hsl.value.hue,
                  max: 360,
                  readout: "${hsl.value.hue.round()}°",
                  colors: const [
                    Color(0xffff0000),
                    Color(0xffffff00),
                    Color(0xff00ff00),
                    Color(0xff00ffff),
                    Color(0xff0000ff),
                    Color(0xffff00ff),
                    Color(0xffff0000),
                  ],
                  onChanged: (v) => setHsl(hsl.value.withHue(v)),
                ),
                _GradientSlider(
                  label: "Saturation",
                  value: hsl.value.saturation,
                  max: 1,
                  readout: "${(hsl.value.saturation * 100).round()}%",
                  colors: [
                    hsl.value.withSaturation(0).toColor(),
                    hsl.value.withSaturation(1).toColor(),
                  ],
                  onChanged: (v) => setHsl(hsl.value.withSaturation(v)),
                ),
                _GradientSlider(
                  label: "Lightness",
                  value: hsl.value.lightness,
                  max: 1,
                  readout: "${(hsl.value.lightness * 100).round()}%",
                  colors: [
                    const Color(0xff000000),
                    hsl.value.withLightness(0.5).toColor(),
                    const Color(0xffffffff),
                  ],
                  onChanged: (v) => setHsl(hsl.value.withLightness(v)),
                ),
                TextField(
                  controller: hexCtrl,
                  autocorrect: false,
                  enableSuggestions: false,
                  textCapitalization: TextCapitalization.characters,
                  style: figures.copyWith(fontSize: 15),
                  decoration: InputDecoration(
                    hintText: "#415F91",
                    prefixIcon: const Icon(Symbols.tag_rounded, size: 18),
                    errorText: hexError.value
                        ? "Enter a 6-digit hex color like #415F91"
                        : null,
                  ),
                  onChanged: (raw) {
                    final Color? parsed = parseHexColor(raw);
                    if (parsed != null) {
                      setColor(parsed, updateText: false);
                    } else {
                      hexError.value = raw.trim().isNotEmpty;
                    }
                  },
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final swatch in _quickSwatches)
                      _SwatchDot(
                        color: swatch,
                        selected: swatch.toARGB32() == current.toARGB32(),
                        onTap: () => setColor(swatch),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Row(
                  spacing: 10,
                  children: [
                    if (canReset)
                      TextButton(
                        onPressed: () => Navigator.pop(c, const ColorReset()),
                        child: const Text("Reset"),
                      ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => Navigator.pop(c),
                      child: const Text("Cancel"),
                    ),
                    FilledButton(
                      onPressed: hexError.value
                          ? null
                          : () => Navigator.pop(c, ColorPicked(current)),
                      child: const Text("Apply"),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GradientSlider extends StatelessWidget {
  const new({
    required this.label,
    required this.value,
    required this.max,
    required this.readout,
    required this.colors,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double max;
  final String readout;
  final List<Color> colors;
  final ValueChanged<double> onChanged;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("label", label))
      ..add(DoubleProperty("value", value))
      ..add(DoubleProperty("max", max))
      ..add(StringProperty("readout", readout))
      ..add(IterableProperty<Color>("colors", colors))
      ..add(
        ObjectFlagProperty<ValueChanged<double>>.has("onChanged", onChanged),
      );
  }

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        Row(
          children: [
            Text(label, style: type(13, FontWeight.w500, s.onSurfaceVariant)),
            const Spacer(),
            Text(
              readout,
              style: figures.copyWith(fontSize: 13, color: s.onSurfaceVariant),
            ),
          ],
        ),
        Stack(
          alignment: Alignment.center,
          children: [
            Container(
              height: 12,
              margin: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(6),
                gradient: LinearGradient(colors: colors),
                border: Border.all(
                  color: s.outlineVariant.withValues(alpha: .6),
                ),
              ),
            ),
            SliderTheme(
              data: SliderTheme.of(c).copyWith(
                trackHeight: 12,
                activeTrackColor: Colors.transparent,
                inactiveTrackColor: Colors.transparent,
                thumbColor: s.surface,
                overlayColor: s.primary.withValues(alpha: .14),
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: 9,
                  elevation: 2,
                ),
              ),
              child: Slider(
                value: value.clamp(0, max),
                max: max,
                onChanged: onChanged,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SwatchDot extends StatelessWidget {
  const new({required this.color, required this.selected, required this.onTap});

  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(ColorProperty("color", color))
      ..add(FlagProperty("selected", value: selected, ifTrue: "selected"))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap));
  }

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    final Color ink = readableInk(color);
    return Semantics(
      button: true,
      selected: selected,
      label: formatHexColor(color),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? s.primary : s.outlineVariant,
              width: selected ? 2.5 : 1,
            ),
          ),
          child: selected
              ? Icon(Symbols.check_rounded, size: 17, color: ink)
              : null,
        ),
      ),
    );
  }
}

/// Opens a dialog to inspect, copy, export, or paste-edit `loom.theme.v1` JSON.
///
/// When [editable] is true, returns the parsed [LoomTheme] if the user applies
/// pasted/edited JSON.
Future<LoomTheme?> showThemeFormatDialog(
  BuildContext context, {
  required LoomTheme theme,
  bool editable = true,
  String? title,
  String? confirmLabel,
}) => showLoomDialog<LoomTheme>(
  context: context,
  builder: (_) => _ThemeFormatBody(
    initialTheme: theme,
    editable: editable,
    title: title ?? (editable ? "Theme JSON" : "${theme.name} JSON"),
    confirmLabel: confirmLabel ?? "Apply JSON",
  ),
);

/// Opens an import dialog accepting pasted `loom.theme.v1` JSON or a
/// `.loomtheme.json` / `.json` file.
Future<LoomTheme?> showThemeImportDialog(BuildContext context) =>
    showLoomDialog<LoomTheme>(
      context: context,
      builder: (_) => const _ThemeFormatBody(
        initialTheme: null,
        editable: true,
        title: "Import theme",
        confirmLabel: "Import",
      ),
    );

/// Exports [theme] as a `.loomtheme.json` file on Android, Web, and Desktop.
Future<void> exportThemeFile(LoomTheme theme) async {
  final String json = encodeLoomTheme(theme);
  final bytes = Uint8List.fromList(utf8.encode("$json\n"));
  final String slug = slugifyThemeId(theme.name).replaceFirst("custom-", "");
  await saveAttachment(
    bytes: bytes,
    filename: "$slug.loomtheme.json",
    mimeType: "application/json",
  );
}

class _ThemeFormatBody extends HookWidget {
  const new({
    required this.initialTheme,
    required this.editable,
    required this.title,
    required this.confirmLabel,
  });

  final LoomTheme? initialTheme;
  final bool editable;
  final String title;
  final String confirmLabel;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomTheme?>("initialTheme", initialTheme))
      ..add(FlagProperty("editable", value: editable, ifTrue: "editable"))
      ..add(StringProperty("title", title))
      ..add(StringProperty("confirmLabel", confirmLabel));
  }

  @override
  Widget build(BuildContext c) {
    final TextEditingController ctrl = useTextEditingController(
      text: initialTheme == null ? "" : encodeLoomTheme(initialTheme!),
    );
    final ValueNotifier<String?> error = useState(null);
    final ValueNotifier<LoomTheme?> parsed = useState(initialTheme);
    final ValueNotifier<bool> copied = useState(false);
    final ValueNotifier<bool> exported = useState(false);
    final ColorScheme s = Theme.of(c).colorScheme;

    void validate(String raw) {
      if (raw.trim().isEmpty) {
        parsed.value = null;
        error.value = null;
        return;
      }
      final ({LoomTheme? theme, String? error}) result = decodeLoomTheme(
        raw,
        fallbackId: initialTheme?.id,
      );
      parsed.value = result.theme;
      error.value = result.error;
    }

    Future<void> pickFile() async {
      try {
        final XFile? file = await openFile(
          acceptedTypeGroups: const [
            XTypeGroup(
              label: "Loom theme JSON",
              extensions: ["json", "loomtheme"],
              mimeTypes: ["application/json", "text/plain"],
            ),
          ],
        );
        if (file == null || !c.mounted) return;
        final String content = await file.readAsString();
        ctrl.text = content;
        validate(content);
      } on Object {
        if (c.mounted) {
          error.value = "Could not read that file.";
        }
      }
    }

    Future<void> copyJson() async {
      final String text = ctrl.text.trim();
      if (text.isEmpty) return;
      await Clipboard.setData(ClipboardData(text: text));
      if (!c.mounted) return;
      copied.value = true;
      await Future<void>.delayed(const Duration(seconds: 2));
      if (c.mounted) copied.value = false;
    }

    Future<void> exportFile() async {
      final LoomTheme? target = parsed.value ?? initialTheme;
      if (target == null) return;
      await exportThemeFile(target);
      if (!c.mounted) return;
      exported.value = true;
      await Future<void>.delayed(const Duration(seconds: 2));
      if (c.mounted) exported.value = false;
    }

    final LoomTheme? ready = parsed.value;
    final night = Theme.of(c).brightness == Brightness.dark;
    final ColorScheme? previewScheme = ready?.colorScheme(night: night);

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LoomDialogHeader(title: title),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                Text(
                  "Format: $loomThemeFormatVersion · Portable JSON for sharing and backups.",
                  style: type(13, FontWeight.w400, s.onSurfaceVariant),
                ),
                if (ready != null && previewScheme != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: previewScheme.surface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: s.outlineVariant),
                    ),
                    child: Row(
                      spacing: 10,
                      children: [
                        _MiniDot(previewScheme.primary),
                        _MiniDot(previewScheme.primaryContainer),
                        _MiniDot(previewScheme.surfaceContainerHigh),
                        Expanded(
                          child: Text(
                            ready.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: type(
                              14,
                              FontWeight.w600,
                              previewScheme.onSurface,
                            ),
                          ),
                        ),
                        Text(
                          "${ready.bubbles.style.label} · ${ready.background.kind.label}",
                          style: type(
                            12,
                            FontWeight.w500,
                            previewScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                TextField(
                  controller: ctrl,
                  readOnly: !editable,
                  minLines: 8,
                  maxLines: 14,
                  style: const TextStyle(
                    fontFamily: "IBM Plex Mono",
                    fontSize: 12.5,
                    height: 1.4,
                  ),
                  decoration: InputDecoration(
                    hintText:
                        '{\n  "format": "$loomThemeFormatVersion",\n  "name": "My Theme",\n  "seed": "#415F91"\n}',
                    errorText: error.value,
                    contentPadding: const EdgeInsets.all(14),
                  ),
                  onChanged: validate,
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (editable)
                      ActionChip(
                        avatar: const Icon(
                          Symbols.upload_file_rounded,
                          size: 18,
                        ),
                        label: const Text("Load file"),
                        onPressed: () => unawaited(pickFile()),
                      ),
                    if (editable)
                      ActionChip(
                        avatar: const Icon(
                          Symbols.content_paste_rounded,
                          size: 18,
                        ),
                        label: const Text("Paste"),
                        onPressed: () async {
                          final ClipboardData? clip = await Clipboard.getData(
                            Clipboard.kTextPlain,
                          );
                          final String text = clip?.text ?? "";
                          if (text.isNotEmpty && c.mounted) {
                            ctrl.text = text;
                            validate(text);
                          }
                        },
                      ),
                    if (ctrl.text.trim().isNotEmpty)
                      ActionChip(
                        avatar: Icon(
                          copied.value
                              ? Symbols.check_rounded
                              : Symbols.content_copy_rounded,
                          size: 18,
                        ),
                        label: Text(copied.value ? "Copied" : "Copy JSON"),
                        onPressed: () => unawaited(copyJson()),
                      ),
                    if (ready != null)
                      ActionChip(
                        avatar: Icon(
                          exported.value
                              ? Symbols.check_rounded
                              : Symbols.download_rounded,
                          size: 18,
                        ),
                        label: Text(exported.value ? "Saved" : "Export file"),
                        onPressed: () => unawaited(exportFile()),
                      ),
                  ],
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(c),
                      child: Text(editable ? "Cancel" : "Close"),
                    ),
                    if (editable)
                      FilledButton(
                        onPressed: ready != null && error.value == null
                            ? () => Navigator.pop(c, ready)
                            : null,
                        child: Text(confirmLabel),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniDot extends StatelessWidget {
  const new(this.color);
  final Color color;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(ColorProperty("color", color));
  }

  @override
  Widget build(BuildContext c) => Container(
    width: 14,
    height: 14,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      border: Border.all(
        color: Theme.of(c).colorScheme.outlineVariant.withValues(alpha: .7),
      ),
    ),
  );
}
