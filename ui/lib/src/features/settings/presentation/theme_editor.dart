import "dart:async";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/curated_themes.dart";
import "../../../app/loom_theme.dart";
import "../../../app/theme.dart";
import "../../../components/confirm_dialog.dart";
import "../../../components/settings_rows.dart";
import "../../onboarding/presentation/sample_chat.dart";
import "../application/preferences.dart";
import "theme_color_picker.dart";

/// Live interactive editor for creating and refining a [LoomTheme].
///
/// Renders Loom's real [SampleChat] in the draft theme beside (wide windows)
/// or pinned above (phones) the controls so every color, bubble, and
/// background change is visible immediately.
class ThemeEditorPage extends HookConsumerWidget {
  const new({required this.initial, required this.isNew, super.key});

  final LoomTheme initial;
  final bool isNew;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomTheme>("initial", initial))
      ..add(FlagProperty("isNew", value: isNew, ifTrue: "new"));
  }

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final ValueNotifier<LoomTheme> draft = useState(initial);
    final ValueNotifier<bool> previewNight = useState(
      Theme.of(c).brightness == Brightness.dark,
    );
    final TextEditingController nameCtrl = useTextEditingController(
      text: initial.name,
    );
    final ValueNotifier<bool> nameError = useState(false);
    final ValueNotifier<bool> copiedJson = useState(false);
    final ValueNotifier<bool> savedFile = useState(false);

    final LoomTheme current = draft.value;
    final bool night = previewNight.value;
    final ThemeData previewTheme = theme(
      night: night,
      custom: current.copyWith(id: "preview"),
    );
    final ColorScheme previewScheme = previewTheme.colorScheme;
    final ThemeColorOverrides modeOverrides = current.overridesFor(
      night: night,
    );
    final List<ContrastIssue> contrastIssues = checkThemeContrast(
      current,
      night: night,
    );
    final dirty = current != initial;

    void update(LoomTheme next) {
      draft.value = next;
    }

    void updateOverrides(ThemeColorOverrides next) {
      update(current.withOverrides(night: night, overrides: next));
    }

    Future<void> editRole({
      required String label,
      required Color shown,
      required bool customized,
      required ThemeColorOverrides Function(Color picked) onPick,
      required ThemeColorOverrides Function() onReset,
    }) async {
      final ColorPickerResult? result = await showThemeColorPicker(
        c,
        label: "$label (${night ? "Dark" : "Light"})",
        initial: shown,
        canReset: customized,
      );
      if (!c.mounted || result == null) return;
      switch (result) {
        case ColorPicked(:final Color color):
          updateOverrides(onPick(color));
        case ColorReset():
          updateOverrides(onReset());
      }
    }

    Future<void> editSeed() async {
      final ColorPickerResult? result = await showThemeColorPicker(
        c,
        label: "Seed color",
        initial: current.seed,
      );
      if (c.mounted && result is ColorPicked) {
        update(current.copyWith(seed: result.color));
      }
    }

    Future<void> editBackgroundTint() async {
      final Color? existing = current.background.tintFor(night: night);
      final ColorPickerResult? result = await showThemeColorPicker(
        c,
        label: "Background tint (${night ? "Dark" : "Light"})",
        initial: existing ?? previewScheme.primary,
        canReset: existing != null,
      );
      if (!c.mounted || result == null) return;
      switch (result) {
        case ColorPicked(:final Color color):
          update(
            current.copyWith(
              background: night
                  ? current.background.copyWith(darkTint: color)
                  : current.background.copyWith(lightTint: color),
            ),
          );
        case ColorReset():
          update(
            current.copyWith(
              background: night
                  ? current.background.copyWith(clearDarkTint: true)
                  : current.background.copyWith(clearLightTint: true),
            ),
          );
      }
    }

    void save() {
      final String trimmed = nameCtrl.text.trim();
      if (trimmed.isEmpty) {
        nameError.value = true;
        return;
      }
      ref.read(preferencesProvider.notifier).tick();
      Navigator.pop(c, current.copyWith(name: trimmed, builtIn: false));
    }

    Future<void> maybeDiscard() async {
      if (!dirty) {
        Navigator.pop(c);
        return;
      }
      final bool discard = await c.confirm(
        title: "Discard theme changes?",
        action: "Discard",
        note: "Your edits to this theme have not been saved yet.",
      );
      if (discard && c.mounted) Navigator.pop(c);
    }

    Future<void> openJsonDialog() async {
      final LoomTheme candidate = current.copyWith(
        name: nameCtrl.text.trim().isEmpty ? "Untitled" : nameCtrl.text.trim(),
      );
      final LoomTheme? applied = await showThemeFormatDialog(
        c,
        theme: candidate,
      );
      if (applied == null || !c.mounted) return;
      final LoomTheme merged = applied.copyWith(id: current.id, builtIn: false);
      nameCtrl.text = merged.name;
      nameError.value = false;
      update(merged);
    }

    Future<void> copyJson() async {
      final LoomTheme candidate = current.copyWith(
        name: nameCtrl.text.trim().isEmpty ? "Untitled" : nameCtrl.text.trim(),
      );
      await Clipboard.setData(ClipboardData(text: encodeLoomTheme(candidate)));
      if (!c.mounted) return;
      ref.read(preferencesProvider.notifier).tick();
      copiedJson.value = true;
      await Future<void>.delayed(const Duration(seconds: 2));
      if (c.mounted) copiedJson.value = false;
    }

    Future<void> exportFile() async {
      final LoomTheme candidate = current.copyWith(
        name: nameCtrl.text.trim().isEmpty ? "Untitled" : nameCtrl.text.trim(),
      );
      await exportThemeFile(candidate);
      if (!c.mounted) return;
      savedFile.value = true;
      await Future<void>.delayed(const Duration(seconds: 2));
      if (c.mounted) savedFile.value = false;
    }

    final bool sideBySide = c.isWide;
    final ColorScheme appColors = Theme.of(c).colorScheme;
    final Widget previewCard = Theme(
      data: previewTheme,
      child: Material(
        color: previewScheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: appColors.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: SampleChat(combined: sideBySide),
      ),
    );

    final Color receivedInkShown =
        current.chatStyle(night: night).receivedInk ?? previewScheme.onSurface;

    final Widget controls = ListView(
      padding: const EdgeInsets.only(bottom: 40),
      children: [
        if (contrastIssues.isNotEmpty)
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Material(
                  color: appColors.errorContainer,
                  borderRadius: BorderRadius.circular(20),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                    child: Row(
                      spacing: 12,
                      children: [
                        Icon(
                          Symbols.contrast_rounded,
                          color: appColors.onErrorContainer,
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 2,
                            children: [
                              Text(
                                "Low contrast in ${night ? "dark" : "light"} mode",
                                style: type(
                                  14,
                                  FontWeight.w600,
                                  appColors.onErrorContainer,
                                ),
                              ),
                              Text(
                                contrastIssues
                                    .map(
                                      (i) =>
                                          "${i.label} (${i.ratio.toStringAsFixed(1)}:1)",
                                    )
                                    .join(" · "),
                                style: type(
                                  12.5,
                                  FontWeight.w400,
                                  appColors.onErrorContainer,
                                ),
                              ),
                            ],
                          ),
                        ),
                        FilledButton.tonal(
                          onPressed: () =>
                              update(fixThemeContrast(current, night: night)),
                          child: const Text("Fix"),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),

        // Identity & starting point
        SettingsGroup("Theme", [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                TextField(
                  controller: nameCtrl,
                  maxLength: 40,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                    hintText: "Theme name",
                    fillColor: appColors.surfaceContainerHigh,
                    counterText: "",
                    errorText: nameError.value
                        ? "Give this theme a name before saving"
                        : null,
                  ),
                  onChanged: (text) {
                    nameError.value = false;
                    update(current.copyWith(name: text));
                  },
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    spacing: 8,
                    children: [
                      Text(
                        "Start from",
                        style: type(
                          12.5,
                          FontWeight.w500,
                          appColors.onSurfaceVariant,
                        ),
                      ),
                      for (final preset in curatedThemes)
                        ActionChip(
                          label: Text(preset.name),
                          onPressed: () {
                            ref.read(preferencesProvider.notifier).tick();
                            update(
                              preset.copyWith(
                                id: current.id,
                                name: nameCtrl.text.trim().isEmpty
                                    ? "${preset.name} custom"
                                    : nameCtrl.text,
                                builtIn: false,
                                clearTagline: true,
                              ),
                            );
                            if (nameCtrl.text.trim().isEmpty) {
                              nameCtrl.text = "${preset.name} custom";
                              nameError.value = false;
                            }
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ]),

        // Palette engine
        SettingsGroup("Palette", [
          _ColorRoleRow(
            title: "Seed color",
            detail: "Base hue for Material 3 tonal roles",
            color: current.seed,
            customized: false,
            onTap: () => unawaited(editSeed()),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                Text(
                  "Palette style",
                  style: type(14, FontWeight.w500, appColors.onSurface),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final style in ThemePaletteStyle.values)
                      ChoiceChip(
                        selected: current.style == style,
                        label: Text(style.label),
                        onSelected: (_) {
                          ref.read(preferencesProvider.notifier).tick();
                          update(current.copyWith(style: style));
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Text(
                  "Contrast",
                  style: type(14, FontWeight.w500, appColors.onSurface),
                ),
                SegmentedButton<ThemeContrast>(
                  showSelectedIcon: false,
                  segments: [
                    for (final level in ThemeContrast.values)
                      ButtonSegment(value: level, label: Text(level.label)),
                  ],
                  selected: {current.contrast},
                  onSelectionChanged: (picked) {
                    ref.read(preferencesProvider.notifier).tick();
                    update(current.copyWith(contrast: picked.single));
                  },
                ),
              ],
            ),
          ),
          SettingsRow(
            "Pure black OLED dark",
            detail: "Use #000000 canvas in dark mode unless overridden",
            value: current.oled,
            onChanged: (on) {
              ref.read(preferencesProvider.notifier).tick();
              update(current.copyWith(oled: on));
            },
          ),
        ]),

        // Per-mode color role overrides
        SettingsGroup("${night ? "Dark" : "Light"} colors", [
          _ColorRoleRow(
            title: "Accent",
            detail: modeOverrides.accent == null ? "Auto" : "Custom",
            color: previewScheme.primary,
            customized: modeOverrides.accent != null,
            onTap: () => unawaited(
              editRole(
                label: "Accent",
                shown: previewScheme.primary,
                customized: modeOverrides.accent != null,
                onPick: (col) => modeOverrides.copyWith(accent: col),
                onReset: () => modeOverrides.copyWith(clearAccent: true),
              ),
            ),
            onReset: modeOverrides.accent == null
                ? null
                : () => updateOverrides(
                    modeOverrides.copyWith(clearAccent: true),
                  ),
          ),
          _ColorRoleRow(
            title: "Canvas",
            detail: modeOverrides.surface == null ? "Auto" : "Custom",
            color: previewScheme.surface,
            customized: modeOverrides.surface != null,
            onTap: () => unawaited(
              editRole(
                label: "Canvas",
                shown: previewScheme.surface,
                customized: modeOverrides.surface != null,
                onPick: (col) => modeOverrides.copyWith(surface: col),
                onReset: () => modeOverrides.copyWith(clearSurface: true),
              ),
            ),
            onReset: modeOverrides.surface == null
                ? null
                : () => updateOverrides(
                    modeOverrides.copyWith(clearSurface: true),
                  ),
          ),
          _ColorRoleRow(
            title: "Chrome & bars",
            detail: modeOverrides.chrome == null ? "Auto" : "Custom",
            color: previewScheme.surfaceContainer,
            customized: modeOverrides.chrome != null,
            onTap: () => unawaited(
              editRole(
                label: "Chrome & bars",
                shown: previewScheme.surfaceContainer,
                customized: modeOverrides.chrome != null,
                onPick: (col) => modeOverrides.copyWith(chrome: col),
                onReset: () => modeOverrides.copyWith(clearChrome: true),
              ),
            ),
            onReset: modeOverrides.chrome == null
                ? null
                : () => updateOverrides(
                    modeOverrides.copyWith(clearChrome: true),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      "Top bar scroll tint",
                      style: type(14, FontWeight.w500, appColors.onSurface),
                    ),
                    Text(
                      current.topBarScrollTint.description,
                      style: type(
                        12.5,
                        FontWeight.w400,
                        appColors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                SegmentedButton<TopBarScrollTint>(
                  showSelectedIcon: false,
                  segments: [
                    for (final mode in TopBarScrollTint.values)
                      ButtonSegment(value: mode, label: Text(mode.label)),
                  ],
                  selected: {current.topBarScrollTint},
                  onSelectionChanged: (picked) {
                    ref.read(preferencesProvider.notifier).tick();
                    update(current.copyWith(topBarScrollTint: picked.single));
                  },
                ),
              ],
            ),
          ),
          SettingsReveal(
            show: current.topBarScrollTint != TopBarScrollTint.off,
            child: _ColorRoleRow(
              title: "Scrolled top bar",
              detail: modeOverrides.topBarScroll == null
                  ? "Follows chrome"
                  : "Custom",
              color:
                  modeOverrides.topBarScroll ?? previewScheme.surfaceContainer,
              customized: modeOverrides.topBarScroll != null,
              onTap: () => unawaited(
                editRole(
                  label: "Scrolled top bar",
                  shown:
                      modeOverrides.topBarScroll ??
                      previewScheme.surfaceContainer,
                  customized: modeOverrides.topBarScroll != null,
                  onPick: (col) => modeOverrides.copyWith(topBarScroll: col),
                  onReset: () =>
                      modeOverrides.copyWith(clearTopBarScroll: true),
                ),
              ),
              onReset: modeOverrides.topBarScroll == null
                  ? null
                  : () => updateOverrides(
                      modeOverrides.copyWith(clearTopBarScroll: true),
                    ),
            ),
          ),
          _ColorRoleRow(
            title: "Active tab pill",
            detail: modeOverrides.activeTab == null ? "Auto" : "Custom",
            color: previewScheme.secondaryContainer,
            customized: modeOverrides.activeTab != null,
            onTap: () => unawaited(
              editRole(
                label: "Active tab pill",
                shown: previewScheme.secondaryContainer,
                customized: modeOverrides.activeTab != null,
                onPick: (col) => modeOverrides.copyWith(activeTab: col),
                onReset: () => modeOverrides.copyWith(clearActiveTab: true),
              ),
            ),
            onReset: modeOverrides.activeTab == null
                ? null
                : () => updateOverrides(
                    modeOverrides.copyWith(clearActiveTab: true),
                  ),
          ),
          _ColorRoleRow(
            title: "Sent bubble",
            detail: modeOverrides.sentBubble == null ? "Auto" : "Custom",
            color: previewScheme.primaryContainer,
            customized: modeOverrides.sentBubble != null,
            onTap: () => unawaited(
              editRole(
                label: "Sent bubble",
                shown: previewScheme.primaryContainer,
                customized: modeOverrides.sentBubble != null,
                onPick: (col) => modeOverrides.copyWith(sentBubble: col),
                onReset: () => modeOverrides.copyWith(clearSentBubble: true),
              ),
            ),
            onReset: modeOverrides.sentBubble == null
                ? null
                : () => updateOverrides(
                    modeOverrides.copyWith(clearSentBubble: true),
                  ),
          ),
          _ColorRoleRow(
            title: "Sent text",
            detail: modeOverrides.sentInk == null ? "Auto" : "Custom",
            color: previewScheme.onPrimaryContainer,
            customized: modeOverrides.sentInk != null,
            onTap: () => unawaited(
              editRole(
                label: "Sent text",
                shown: previewScheme.onPrimaryContainer,
                customized: modeOverrides.sentInk != null,
                onPick: (col) => modeOverrides.copyWith(sentInk: col),
                onReset: () => modeOverrides.copyWith(clearSentInk: true),
              ),
            ),
            onReset: modeOverrides.sentInk == null
                ? null
                : () => updateOverrides(
                    modeOverrides.copyWith(clearSentInk: true),
                  ),
          ),
          _ColorRoleRow(
            title: "Received bubble",
            detail: modeOverrides.receivedBubble == null ? "Auto" : "Custom",
            color: previewScheme.surfaceContainerHigh,
            customized: modeOverrides.receivedBubble != null,
            onTap: () => unawaited(
              editRole(
                label: "Received bubble",
                shown: previewScheme.surfaceContainerHigh,
                customized: modeOverrides.receivedBubble != null,
                onPick: (col) => modeOverrides.copyWith(receivedBubble: col),
                onReset: () =>
                    modeOverrides.copyWith(clearReceivedBubble: true),
              ),
            ),
            onReset: modeOverrides.receivedBubble == null
                ? null
                : () => updateOverrides(
                    modeOverrides.copyWith(clearReceivedBubble: true),
                  ),
          ),
          _ColorRoleRow(
            title: "Received text",
            detail: modeOverrides.receivedInk == null ? "Auto" : "Custom",
            color: receivedInkShown,
            customized: modeOverrides.receivedInk != null,
            onTap: () => unawaited(
              editRole(
                label: "Received text",
                shown: receivedInkShown,
                customized: modeOverrides.receivedInk != null,
                onPick: (col) => modeOverrides.copyWith(receivedInk: col),
                onReset: () => modeOverrides.copyWith(clearReceivedInk: true),
              ),
            ),
            onReset: modeOverrides.receivedInk == null
                ? null
                : () => updateOverrides(
                    modeOverrides.copyWith(clearReceivedInk: true),
                  ),
          ),
        ]),

        // Bubble shape & density
        SettingsGroup("Bubbles", [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Text(
                  "Shape",
                  style: type(14, FontWeight.w500, appColors.onSurface),
                ),
                SegmentedButton<BubbleStyleKind>(
                  showSelectedIcon: false,
                  segments: [
                    for (final kind in BubbleStyleKind.values)
                      ButtonSegment(value: kind, label: Text(kind.label)),
                  ],
                  selected: {current.bubbles.style},
                  onSelectionChanged: (picked) {
                    ref.read(preferencesProvider.notifier).tick();
                    final BubbleStyleKind kind = picked.single;
                    final double suggestedRadius = switch (kind) {
                      BubbleStyleKind.sharp => 12,
                      BubbleStyleKind.tailed => 18,
                      BubbleStyleKind.rounded => 20,
                    };
                    final double suggestedGrouped = switch (kind) {
                      BubbleStyleKind.sharp => 4,
                      BubbleStyleKind.tailed => 5,
                      BubbleStyleKind.rounded => 6,
                    };
                    update(
                      current.copyWith(
                        bubbles: current.bubbles.copyWith(
                          style: kind,
                          radius: suggestedRadius,
                          groupedRadius: suggestedGrouped,
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(
                      "Corner radius",
                      style: type(14, FontWeight.w500, appColors.onSurface),
                    ),
                    const Spacer(),
                    Text(
                      "${current.bubbles.radius.round()} dp",
                      style: figures.copyWith(
                        fontSize: 13.5,
                        color: appColors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: current.bubbles.radius.clamp(8, 26),
                  min: 8,
                  max: 26,
                  divisions: 18,
                  onChanged: (v) => update(
                    current.copyWith(
                      bubbles: current.bubbles.copyWith(
                        radius: v,
                        groupedRadius: current.bubbles.groupedRadius
                            .clamp(2, v * 0.5)
                            .toDouble(),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Text(
                  "Padding",
                  style: type(14, FontWeight.w500, appColors.onSurface),
                ),
                SegmentedButton<BubbleDensity>(
                  showSelectedIcon: false,
                  segments: [
                    for (final density in BubbleDensity.values)
                      ButtonSegment(value: density, label: Text(density.label)),
                  ],
                  selected: {current.bubbles.density},
                  onSelectionChanged: (picked) {
                    ref.read(preferencesProvider.notifier).tick();
                    update(
                      current.copyWith(
                        bubbles: current.bubbles.copyWith(
                          density: picked.single,
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ]),

        // Subtle chat background
        SettingsGroup("Chat background", [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 10,
              children: [
                Text(
                  "Surface style",
                  style: type(14, FontWeight.w500, appColors.onSurface),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final kind in ChatBackgroundKind.values)
                      ChoiceChip(
                        selected: current.background.kind == kind,
                        label: Text(kind.label),
                        onSelected: (_) {
                          ref.read(preferencesProvider.notifier).tick();
                          update(
                            current.copyWith(
                              background: current.background.copyWith(
                                kind: kind,
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
          SettingsReveal(
            show: current.background.kind != ChatBackgroundKind.solid,
            child: _ColorRoleRow(
              title: "Tint color",
              detail: current.background.tintFor(night: night) == null
                  ? "Follows accent"
                  : "Custom",
              color:
                  current.background.tintFor(night: night) ??
                  previewScheme.primary,
              customized: current.background.tintFor(night: night) != null,
              onTap: () => unawaited(editBackgroundTint()),
              onReset: current.background.tintFor(night: night) == null
                  ? null
                  : () => update(
                      current.copyWith(
                        background: night
                            ? current.background.copyWith(clearDarkTint: true)
                            : current.background.copyWith(clearLightTint: true),
                      ),
                    ),
            ),
          ),
          SettingsReveal(
            show: current.background.kind != ChatBackgroundKind.solid,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text(
                        "Intensity",
                        style: type(14, FontWeight.w500, appColors.onSurface),
                      ),
                      const Spacer(),
                      Text(
                        "${(current.background.intensity * 100).round()}%",
                        style: figures.copyWith(
                          fontSize: 13.5,
                          color: appColors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: current.background.intensity.clamp(0.05, 1),
                    min: 0.05,
                    divisions: 19,
                    onChanged: (v) => update(
                      current.copyWith(
                        background: current.background.copyWith(intensity: v),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ]),

        // Theme format & sharing
        SettingsGroup("Theme format", [
          SettingsRow(
            copiedJson.value ? "Copied JSON" : "Copy JSON",
            detail: "Portable $loomThemeFormatVersion document",
            leading: Icon(
              copiedJson.value
                  ? Symbols.check_rounded
                  : Symbols.content_copy_rounded,
            ),
            onTap: () => unawaited(copyJson()),
          ),
          SettingsRow(
            savedFile.value ? "Exported file" : "Export .loomtheme.json",
            detail: "Save a shareable theme file to this device",
            leading: Icon(
              savedFile.value
                  ? Symbols.check_rounded
                  : Symbols.download_rounded,
            ),
            onTap: () => unawaited(exportFile()),
          ),
          SettingsRow(
            "View or paste JSON",
            detail: "Inspect or edit the raw theme format directly",
            leading: const Icon(Symbols.code_rounded),
            onTap: () => unawaited(openJsonDialog()),
          ),
        ]),
      ],
    );

    return PopScope(
      canPop: !dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(maybeDiscard());
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: () => unawaited(maybeDiscard())),
          title: Text(isNew ? "New theme" : "Edit theme"),
          actions: [
            IconButton(
              tooltip: night ? "Preview light mode" : "Preview dark mode",
              icon: Icon(
                night ? Symbols.light_mode_rounded : Symbols.dark_mode_rounded,
              ),
              onPressed: () {
                ref.read(preferencesProvider.notifier).tick();
                previewNight.value = !night;
              },
            ),
            IconButton(
              tooltip: "Theme JSON",
              icon: const Icon(Symbols.code_rounded),
              onPressed: () => unawaited(openJsonDialog()),
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 12),
              child: FilledButton(onPressed: save, child: const Text("Save")),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: sideBySide
              ? Row(
                  children: [
                    SizedBox(
                      width: 390,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 12, 8, 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 10,
                          children: [
                            _PreviewBar(
                              night: night,
                              onToggle: (v) => previewNight.value = v,
                            ),
                            Expanded(child: previewCard),
                          ],
                        ),
                      ),
                    ),
                    Expanded(child: controls),
                  ],
                )
              : Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: SizedBox(height: 226, child: previewCard),
                    ),
                    Expanded(child: controls),
                  ],
                ),
        ),
      ),
    );
  }
}

class _PreviewBar extends StatelessWidget {
  const new({required this.night, required this.onToggle});

  final bool night;
  final ValueChanged<bool> onToggle;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(FlagProperty("night", value: night, ifTrue: "dark"))
      ..add(ObjectFlagProperty<ValueChanged<bool>>.has("onToggle", onToggle));
  }

  @override
  Widget build(BuildContext c) => SegmentedButton<bool>(
    showSelectedIcon: false,
    segments: const [
      ButtonSegment(
        value: false,
        icon: Icon(Symbols.light_mode_rounded, size: 18),
        label: Text("Light"),
      ),
      ButtonSegment(
        value: true,
        icon: Icon(Symbols.dark_mode_rounded, size: 18),
        label: Text("Dark"),
      ),
    ],
    selected: {night},
    onSelectionChanged: (s) => onToggle(s.single),
  );
}

class _ColorRoleRow extends StatelessWidget {
  const new({
    required this.title,
    required this.detail,
    required this.color,
    required this.customized,
    required this.onTap,
    this.onReset,
  });

  final String title;
  final String detail;
  final Color color;
  final bool customized;
  final VoidCallback onTap;
  final VoidCallback? onReset;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("title", title))
      ..add(StringProperty("detail", detail))
      ..add(ColorProperty("color", color))
      ..add(FlagProperty("customized", value: customized, ifTrue: "custom"))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onReset", onReset));
  }

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    return SettingsRow(
      title,
      detail: "$detail · ${formatHexColor(color)}",
      leading: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: customized ? s.primary : s.outlineVariant,
            width: customized ? 2 : 1,
          ),
        ),
      ),
      trailing: onReset == null
          ? null
          : IconButton(
              tooltip: "Reset $title",
              icon: const Icon(Symbols.restore_rounded, size: 20),
              onPressed: onReset,
            ),
      onTap: onTap,
    );
  }
}
