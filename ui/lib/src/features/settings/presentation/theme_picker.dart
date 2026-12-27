import "dart:async";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/curated_themes.dart";
import "../../../app/loom_theme.dart";
import "../../../app/theme.dart";
import "../../../app/theme_store.dart";
import "../../../app/wallpaper.dart";
import "../../../components/confirm_dialog.dart";
import "../../../components/settings_rows.dart";
import "../../conversation/presentation/bubble_style.dart";
import "../../conversation/presentation/chat_background.dart";
import "../../conversation/presentation/chat_visuals.dart";
import "../application/preferences.dart";
import "theme_color_picker.dart";
import "theme_editor.dart";

/// Compact three-swatch badge shown on the Appearance -> Theme row.
class ActiveThemeDots extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    Widget dot(Color color) => Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: s.outlineVariant),
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        dot(s.surface),
        dot(s.primaryContainer),
        dot(s.primary),
        const SizedBox(width: 2),
        Icon(
          Symbols.chevron_right_rounded,
          size: 20,
          color: s.onSurfaceVariant,
        ),
      ],
    );
  }
}

/// Unified Theme picker embedded inside Settings -> Appearance -> Themes.
///
/// Includes Android 12+ dynamic wallpaper colors (when available), Loom's
/// curated presets, and device-local custom themes with live mini previews.
class ThemeGallery extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final ({bool haptics, bool night, bool system, bool wallpaper}) prefs = ref
        .watch(preferencesProvider);
    final WallpaperPalette? wallpaper = ref.watch(wallpaperProvider);
    final ThemeLibraryState library = ref.watch(themeStoreProvider);
    final ThemeStore store = ref.read(themeStoreProvider.notifier);
    final String activeId = library.effectiveId(
      wallpaperPref: prefs.wallpaper,
      wallpaper: wallpaper,
    );
    final night = Theme.of(c).brightness == Brightness.dark;
    final ColorScheme s = Theme.of(c).colorScheme;

    Future<void> select(String id) async {
      ref.read(preferencesProvider.notifier).tick();
      await store.select(id);
    }

    LoomTheme seedForNewTheme() {
      final LoomTheme? active =
          library.customById(activeId) ?? curatedThemeById(activeId);
      final LoomTheme base = active ?? defaultLoomTheme;
      return base.copyWith(
        id: store.uniqueCustomId("My Theme"),
        name: "",
        builtIn: false,
        clearAuthor: true,
        clearTagline: true,
      );
    }

    Future<void> openEditor(LoomTheme initial, {required bool isNew}) async {
      final LoomTheme? saved = await c.openPage<LoomTheme>(
        ThemeEditorPage(initial: initial, isNew: isNew),
      );
      if (saved != null && c.mounted) {
        await store.saveCustom(saved);
      }
    }

    Future<void> importTheme() async {
      final LoomTheme? imported = await showThemeImportDialog(c);
      if (imported == null || !c.mounted) return;
      final String id = store.uniqueCustomId(imported.name);
      await store.saveCustom(imported.copyWith(id: id, builtIn: false));
    }

    Future<void> deleteTheme(LoomTheme target) async {
      final bool ok = await c.confirm(
        title: "Delete “${target.name}”?",
        action: "Delete",
        note: "This removes the theme from this device.",
      );
      if (ok && c.mounted) {
        await store.deleteCustom(target.id);
      }
    }

    final List<Widget> builtInCards = [
      if (wallpaper != null)
        ThemeSwatchCard(
          key: const ValueKey("theme-card-wallpaper"),
          title: "Wallpaper",
          subtitle: "Dynamic colors",
          previewTheme: theme(night: night, wallpaper: wallpaper),
          selected: activeId == wallpaperThemeId,
          dynamicBadge: true,
          onTap: () => unawaited(select(wallpaperThemeId)),
        ),
      for (final preset in curatedThemes)
        ThemeSwatchCard(
          key: ValueKey("theme-card-${preset.id}"),
          title: preset.name,
          subtitle: preset.tagline,
          previewTheme: theme(
            night: night,
            custom: preset.id == defaultThemeId ? null : preset,
          ),
          selected: activeId == preset.id,
          onTap: () => unawaited(select(preset.id)),
          onCustomize: () => unawaited(
            openEditor(
              preset.copyWith(
                id: store.uniqueCustomId("${preset.name} custom"),
                name: "${preset.name} custom",
                builtIn: false,
                clearTagline: true,
              ),
              isNew: true,
            ),
          ),
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _GallerySection(title: "Theme", cards: builtInCards),
        if (library.custom.isNotEmpty)
          _GallerySection(
            title: "Your themes",
            cards: [
              for (final custom in library.custom)
                ThemeSwatchCard(
                  key: ValueKey("theme-card-${custom.id}"),
                  title: custom.name,
                  subtitle:
                      "${custom.bubbles.style.label} · ${custom.background.kind.label}",
                  previewTheme: theme(night: night, custom: custom),
                  selected: activeId == custom.id,
                  onTap: () => unawaited(select(custom.id)),
                  onEdit: () => unawaited(openEditor(custom, isNew: false)),
                  onDuplicate: () => unawaited(store.duplicate(custom)),
                  onShareJson: () => unawaited(
                    showThemeFormatDialog(c, theme: custom, editable: false),
                  ),
                  onDelete: () => unawaited(deleteTheme(custom)),
                ),
            ],
          ),
        SettingsGroup(library.custom.isEmpty ? "Custom themes" : null, [
          SettingsRow(
            "Create custom theme",
            detail: "Tune colors, bubble shape, and chat background",
            leading: CircleAvatar(
              radius: 18,
              backgroundColor: s.primaryContainer,
              foregroundColor: s.onPrimaryContainer,
              child: const Icon(Symbols.palette_rounded, size: 20),
            ),
            onTap: () => unawaited(openEditor(seedForNewTheme(), isNew: true)),
          ),
          SettingsRow(
            "Import theme",
            detail: "Paste $loomThemeFormatVersion JSON or open a file",
            leading: CircleAvatar(
              radius: 18,
              backgroundColor: s.secondaryContainer,
              foregroundColor: s.onSecondaryContainer,
              child: const Icon(Symbols.upload_file_rounded, size: 20),
            ),
            onTap: () => unawaited(importTheme()),
          ),
        ]),
      ],
    );
  }
}

/// Compact theme chip strip for Onboarding's "Pick a look" step.
class OnboardingThemeStrip extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final ({bool haptics, bool night, bool system, bool wallpaper}) prefs = ref
        .watch(preferencesProvider);
    final WallpaperPalette? wallpaper = ref.watch(wallpaperProvider);
    final ThemeLibraryState library = ref.watch(themeStoreProvider);
    final ThemeStore store = ref.read(themeStoreProvider.notifier);
    final String activeId = library.effectiveId(
      wallpaperPref: prefs.wallpaper,
      wallpaper: wallpaper,
    );
    final night = Theme.of(c).brightness == Brightness.dark;

    Widget chip({
      required String id,
      required String label,
      required Color accent,
      required Color surface,
      required Color bubble,
    }) {
      final selected = activeId == id;
      final ColorScheme s = Theme.of(c).colorScheme;
      return ChoiceChip(
        selected: selected,
        showCheckmark: false,
        avatar: Container(
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            color: surface,
            shape: BoxShape.circle,
            border: Border.all(color: s.outlineVariant),
          ),
          child: Center(
            child: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: bubble,
                shape: BoxShape.circle,
                border: Border.all(color: accent, width: 1.5),
              ),
            ),
          ),
        ),
        label: Text(label),
        onSelected: (_) {
          ref.read(preferencesProvider.notifier).tick();
          unawaited(store.select(id));
        },
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (wallpaper != null)
          chip(
            id: wallpaperThemeId,
            label: "Wallpaper",
            accent: (night ? wallpaper.dark : wallpaper.light).primary,
            surface: (night ? wallpaper.dark : wallpaper.light).surface,
            bubble: (night ? wallpaper.dark : wallpaper.light).primaryContainer,
          ),
        for (final preset in curatedThemes)
          Builder(
            builder: (_) {
              final ColorScheme cs = theme(
                night: night,
                custom: preset.id == defaultThemeId ? null : preset,
              ).colorScheme;
              return chip(
                id: preset.id,
                label: preset.name,
                accent: cs.primary,
                surface: cs.surface,
                bubble: cs.primaryContainer,
              );
            },
          ),
      ],
    );
  }
}

class _GallerySection extends StatelessWidget {
  const new({required this.title, required this.cards});

  final String title;
  final List<Widget> cards;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("title", title));
  }

  @override
  Widget build(BuildContext c) {
    final ThemeData th = Theme.of(c);
    final ColorScheme s = th.colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 22, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 12, 10),
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: th.textTheme.labelLarge?.copyWith(
                      color: s.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              LayoutBuilder(
                builder: (_, box) {
                  const spacing = 10.0;
                  final cols = box.maxWidth >= 560 ? 3 : 2;
                  final double width =
                      (box.maxWidth - spacing * (cols - 1)) / cols;
                  return Wrap(
                    spacing: spacing,
                    runSpacing: spacing,
                    children: [
                      for (final card in cards)
                        SizedBox(width: width, child: card),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _CardAction { edit, customize, duplicate, json, delete }

/// Miniature live conversation card rendered with Loom's real [ChatBackground],
/// [messageBubble], [bubbleCornersFor], and composer styling so every preview
/// matches the real chat 1:1.
class ThemeSwatchCard extends StatelessWidget {
  const new({
    required this.title,
    required this.previewTheme,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.dynamicBadge = false,
    this.onCustomize,
    this.onEdit,
    this.onDuplicate,
    this.onShareJson,
    this.onDelete,
    super.key,
  });

  final String title;
  final String? subtitle;
  final ThemeData previewTheme;
  final bool selected;
  final bool dynamicBadge;
  final VoidCallback onTap;
  final VoidCallback? onCustomize;
  final VoidCallback? onEdit;
  final VoidCallback? onDuplicate;
  final VoidCallback? onShareJson;
  final VoidCallback? onDelete;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("title", title))
      ..add(StringProperty("subtitle", subtitle))
      ..add(DiagnosticsProperty<ThemeData>("previewTheme", previewTheme))
      ..add(FlagProperty("selected", value: selected, ifTrue: "selected"))
      ..add(
        FlagProperty(
          "dynamicBadge",
          value: dynamicBadge,
          ifTrue: "dynamicBadge",
        ),
      )
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onCustomize", onCustomize))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onEdit", onEdit))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onDuplicate", onDuplicate))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onShareJson", onShareJson))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onDelete", onDelete));
  }

  @override
  Widget build(BuildContext c) {
    final ColorScheme app = Theme.of(c).colorScheme;
    final ColorScheme scheme = previewTheme.colorScheme;
    final bool hasMenu =
        onCustomize != null ||
        onEdit != null ||
        onDuplicate != null ||
        onShareJson != null ||
        onDelete != null;

    return Semantics(
      button: true,
      selected: selected,
      label: "$title theme",
      child: AnimatedContainer(
        duration: c.withTheme(c.motion),
        curve: swift,
        decoration: BoxDecoration(
          color: selected ? app.secondaryContainer : app.surfaceContainer,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected
                ? app.primary
                : app.outlineVariant.withValues(alpha: .45),
            width: selected ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Miniature conversation rendered directly with Loom's real
              // chat widgets at phone proportions and scaled to fit cleanly.
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Theme(
                    data: previewTheme,
                    child: Container(
                      height: 112,
                      color: scheme.surface,
                      child: ChatBackground(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            const IgnorePointer(
                              child: FittedBox(
                                alignment: Alignment.bottomCenter,
                                child: SizedBox(
                                  width: 312,
                                  child: Builder(builder: _realMiniChat),
                                ),
                              ),
                            ),
                            if (selected)
                              Positioned(
                                top: 6,
                                right: 6,
                                child: Container(
                                  width: 22,
                                  height: 22,
                                  decoration: BoxDecoration(
                                    color: app.primary,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    Symbols.check_rounded,
                                    size: 14,
                                    color: app.onPrimary,
                                  ),
                                ),
                              )
                            else if (dynamicBadge)
                              Positioned(
                                top: 6,
                                right: 6,
                                child: Container(
                                  width: 20,
                                  height: 20,
                                  decoration: BoxDecoration(
                                    color: scheme.surfaceContainerHigh
                                        .withValues(alpha: .9),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    Symbols.wallpaper_rounded,
                                    size: 12,
                                    color: scheme.primary,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsetsDirectional.fromSTEB(
                  12,
                  2,
                  hasMenu ? 2 : 12,
                  10,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 1,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: type(
                              14,
                              FontWeight.w600,
                              selected
                                  ? app.onSecondaryContainer
                                  : app.onSurface,
                            ),
                          ),
                          if (subtitle case final String sub)
                            Text(
                              sub,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: type(
                                11.5,
                                FontWeight.w400,
                                selected
                                    ? app.onSecondaryContainer.withValues(
                                        alpha: .82,
                                      )
                                    : app.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (hasMenu)
                      PopupMenuButton<_CardAction>(
                        tooltip: "Theme options for $title",
                        icon: Icon(
                          Symbols.more_vert_rounded,
                          size: 18,
                          color: selected
                              ? app.onSecondaryContainer
                              : app.onSurfaceVariant,
                        ),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 28,
                          minHeight: 28,
                        ),
                        onSelected: (action) {
                          switch (action) {
                            case _CardAction.edit:
                              onEdit?.call();
                            case _CardAction.customize:
                              onCustomize?.call();
                            case _CardAction.duplicate:
                              onDuplicate?.call();
                            case _CardAction.json:
                              onShareJson?.call();
                            case _CardAction.delete:
                              onDelete?.call();
                          }
                        },
                        itemBuilder: (_) => [
                          if (onEdit != null)
                            const PopupMenuItem(
                              value: _CardAction.edit,
                              child: ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(Symbols.edit_rounded, size: 20),
                                title: Text("Edit"),
                              ),
                            ),
                          if (onCustomize != null)
                            const PopupMenuItem(
                              value: _CardAction.customize,
                              child: ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(Symbols.tune_rounded, size: 20),
                                title: Text("Customize copy"),
                              ),
                            ),
                          if (onDuplicate != null)
                            const PopupMenuItem(
                              value: _CardAction.duplicate,
                              child: ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(
                                  Symbols.content_copy_rounded,
                                  size: 20,
                                ),
                                title: Text("Duplicate"),
                              ),
                            ),
                          if (onShareJson != null)
                            const PopupMenuItem(
                              value: _CardAction.json,
                              child: ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(Symbols.code_rounded, size: 20),
                                title: Text("JSON / Export"),
                              ),
                            ),
                          if (onDelete != null)
                            PopupMenuItem(
                              value: _CardAction.delete,
                              child: ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(
                                  Symbols.delete_rounded,
                                  size: 20,
                                  color: app.error,
                                ),
                                title: Text(
                                  "Delete",
                                  style: TextStyle(color: app.error),
                                ),
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Real mini conversation rendered with Loom's exact [messageBubble],
/// [bubbleCornersFor], [bubbleText], [receivedInk], and composer styling.
Widget _realMiniChat(BuildContext c) {
  final ColorScheme colors = Theme.of(c).colorScheme;
  Widget bubble({
    required String text,
    required bool own,
    required bool first,
    required bool last,
  }) => Align(
    alignment: own ? Alignment.centerRight : Alignment.centerLeft,
    child: messageBubble(
      c,
      corners: bubbleCornersFor(c, own: own, first: first, last: last),
      maxWidth: 230,
      own: own,
      first: first,
      last: last,
      child: Text(
        text,
        style: bubbleText(own ? colors.onPrimaryContainer : receivedInk(c)),
      ),
    ),
  );

  return Padding(
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        bubble(
          text: "Still on for eight?",
          own: false,
          first: true,
          last: true,
        ),
        const SizedBox(height: 8),
        bubble(text: "On my way!", own: true, first: true, last: false),
        const SizedBox(height: 2),
        bubble(
          text: "Bringing coffee too",
          own: true,
          first: false,
          last: true,
        ),
        const SizedBox(height: 10),
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: Container(
                height: 38,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: colors.surfaceContainer,
                  borderRadius: BorderRadius.circular(19),
                ),
                alignment: Alignment.centerLeft,
                child: Text(
                  "Message",
                  style: type(14, FontWeight.w400, colors.onSurfaceVariant),
                ),
              ),
            ),
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: colors.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Symbols.send_rounded,
                size: 18,
                fill: 1,
                color: colors.onPrimaryContainer,
              ),
            ),
          ],
        ),
      ],
    ),
  );
}
