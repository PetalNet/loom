import "dart:async";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        EnumProperty,
        FlagProperty,
        IntProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../app/wallpaper.dart";
import "../../../components/network_mark.dart";
import "../../../components/setup_page.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../../settings/application/preferences.dart";
import "../../settings/presentation/chat_preferences.dart";
import "../application/first_run.dart";
import "sample_chat.dart";
import "sample_inbox.dart";

/// Shows [OnboardingPage] over [child] after an account's first sign-in here.
class OnboardingGate extends ConsumerWidget {
  const new({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final String user = ref.watch(currentSessionProvider).userId();
    return AnimatedSwitcher(
      duration: c.motion,
      child: ref.watch(firstRunProvider(user))
          ? OnboardingPage(
              onDone: ref.read(firstRunProvider(user).notifier).end,
            )
          : child,
    );
  }
}

enum _Step { networks, swipes, discovery, look }

/// The choices worth making before the inbox opens (#446), each beside a
/// sample chat that changes as it is made. They are the ones in Settings,
/// saved as they are picked, so there is nothing to confirm and Skip loses
/// nothing. No step offers to hide anything about security.
class OnboardingPage extends HookConsumerWidget {
  const new({required this.onDone, super.key});
  final VoidCallback onDone;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final Control control = ref.watch(controlProvider(session));
    final ({bool haptics, bool night, bool system, bool wallpaper}) prefs = ref
        .watch(preferencesProvider);
    final Preferences look = ref.read(preferencesProvider.notifier);
    final bool hasWallpaper = ref.watch(
      wallpaperProvider.select((palette) => palette != null),
    );
    // A computer has buttons in place of swipes, already set.
    final List<_Step> steps = [
      _Step.networks,
      if (!c.canHover) _Step.swipes,
      _Step.discovery,
      _Step.look,
    ];
    final ValueNotifier<int> at = useState(0);
    final _Step step = steps[at.value];
    final ColorScheme colors = Theme.of(c).colorScheme;
    final ThemeMode mode = prefs.system
        ? ThemeMode.system
        : prefs.night
        ? ThemeMode.dark
        : ThemeMode.light;
    final bool combined = control.value("combined", true);
    final LoomDiscovery discovery = control.loomDiscovery;
    SwipeChoice swipe(String side) =>
        swipeChoice(c, side, control.value<String>("swipe.$side", ""));

    final sample = Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: AnimatedSwitcher(
        duration: c.motion,
        child: switch (step) {
          _Step.swipes => SampleInbox(
            left: swipe("left"),
            right: swipe("right"),
          ),
          _Step.discovery => _DiscoverySample(mode: discovery),
          _ => SampleChat(combined: combined),
        },
      ),
    );

    final Widget choices = switch (step) {
      _Step.networks => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SetupHeading(
            title: "Combined or split?",
            line:
                "Wren is on three networks. Pick how you see a chat "
                "like this.",
          ),
          const SizedBox(height: 20),
          _Choice(
            title: "Combined",
            detail: "One timeline. The chips choose where you reply.",
            chosen: combined,
            onTap: () => control.set("combined", true),
          ),
          const SizedBox(height: 8),
          _Choice(
            title: "Split",
            detail:
                "A timeline for each network. The chips switch between "
                "them.",
            chosen: !combined,
            onTap: () => control.set("combined", false),
          ),
        ],
      ),
      _Step.swipes => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SetupHeading(
            title: "Swipe your inbox",
            line: "Give each direction a job, then try it on the sample chat.",
          ),
          const SizedBox(height: 20),
          for (final (side, icon) in const [
            ("right", Symbols.arrow_forward_rounded),
            ("left", Symbols.arrow_back_rounded),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _SwipeSide(
                side: side,
                icon: icon,
                choice: swipe(side),
                onPick: (choice) => control.set("swipe.$side", choice.name),
              ),
            ),
        ],
      ),
      _Step.discovery => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SetupHeading(
            title: "Loom client discovery",
            line:
                "Encrypted device-to-device only — never public rooms or "
                "server state.",
          ),
          const SizedBox(height: 16),
          SegmentedButton<LoomDiscovery>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: LoomDiscovery.verified,
                label: _OneLine("Verified people"),
              ),
              ButtonSegment(
                value: LoomDiscovery.direct,
                label: _OneLine("Direct chats"),
              ),
              ButtonSegment(
                value: LoomDiscovery.off,
                label: _OneLine("Off"),
              ),
            ],
            selected: {discovery},
            onSelectionChanged: (picked) =>
                unawaited(control.set(loomDiscoveryKey, picked.single.name)),
          ),
          const SizedBox(height: 12),
          Text(
            discovery.detail,
            style: type(14, FontWeight.w400, c.muted),
          ),
        ],
      ),
      _Step.look => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SetupHeading(
            title: "Pick a look",
            line:
                "All of these choices are in Settings too, whenever you "
                "change your mind.",
          ),
          const SizedBox(height: 20),
          SegmentedButton<ThemeMode>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: ThemeMode.light,
                icon: Icon(Symbols.light_mode_rounded),
                label: _OneLine("Light"),
              ),
              ButtonSegment(
                value: ThemeMode.dark,
                icon: Icon(Symbols.dark_mode_rounded),
                label: _OneLine("Dark"),
              ),
              ButtonSegment(
                value: ThemeMode.system,
                icon: Icon(Symbols.brightness_auto_rounded),
                label: _OneLine("Device"),
              ),
            ],
            selected: {mode},
            onSelectionChanged: (picked) async {
              final ThemeMode mode = picked.single;
              await look.followSystem(system: mode == ThemeMode.system);
              if (mode != ThemeMode.system) {
                await look.themeMode(night: mode == ThemeMode.dark);
              }
            },
          ),
          // Only where the phone has a palette to give, as in Settings.
          if (hasWallpaper) ...[
            const SizedBox(height: 12),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              title: const Text("Use wallpaper colors"),
              subtitle: const Text(
                "Match the colors your phone takes from its wallpaper",
              ),
              value: prefs.wallpaper,
              onChanged: (on) => unawaited(look.wallpaperColors(on: on)),
            ),
          ],
        ],
      ),
    };

    final bool beside = c.setupBeside;
    final asked = AnimatedSwitcher(
      duration: c.motion,
      layoutBuilder: (now, before) =>
          Stack(alignment: Alignment.topCenter, children: [...before, ?now]),
      child: KeyedSubtree(key: ValueKey(step), child: choices),
    );
    final VoidCallback go = step == steps.last ? onDone : () => at.value++;
    final goLabel = step == steps.last ? "Open inbox" : "Next";
    // The room at each end of the top row, the same so the dots are centered.
    final double side = beside ? 240 : 72;

    return PopScope(
      canPop: at.value == 0,
      onPopInvokedWithResult: (left, _) {
        if (!left) at.value--;
      },
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: beside ? 960 : 480),
              child: Column(
                children: [
                  SizedBox(
                    height: kToolbarHeight,
                    child: Row(
                      children: [
                        SizedBox(
                          width: side,
                          child: at.value == 0
                              ? null
                              : Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: BackButton(
                                    onPressed: () => at.value--,
                                  ),
                                ),
                        ),
                        Expanded(
                          child: _Progress(at: at.value, of: steps.length),
                        ),
                        SizedBox(
                          width: side,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              if (step != steps.last)
                                Flexible(
                                  child: TextButton(
                                    onPressed: onDone,
                                    child: const _OneLine("Skip"),
                                  ),
                                ),
                              if (beside) ...[
                                const SizedBox(width: 8),
                                Flexible(
                                  child: FilledButton(
                                    onPressed: go,
                                    child: _OneLine(goLabel),
                                  ),
                                ),
                                const SizedBox(width: 24),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (beside)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 24,
                          children: [
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 16),
                                child: sample,
                              ),
                            ),
                            Expanded(
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.only(bottom: 16),
                                child: asked,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else ...[
                    Expanded(
                      child: LayoutBuilder(
                        builder: (c, box) => CustomScrollView(
                          slivers: [
                            SliverPadding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                              ),
                              sliver: SliverFillRemaining(
                                hasScrollBody: false,
                                child: Column(
                                  children: [
                                    // The choices take the height they need
                                    // and the sample what is left, down to
                                    // its least. Then the page scrolls.
                                    Flexible(
                                      child: ConstrainedBox(
                                        constraints: BoxConstraints(
                                          maxHeight: (box.maxHeight - 344)
                                              .clamp(260, 440),
                                        ),
                                        child: Stack(
                                          fit: StackFit.expand,
                                          children: [
                                            const SizedBox(height: 150),
                                            Positioned.fill(child: sample),
                                          ],
                                        ),
                                      ),
                                    ),
                                    SizedBox(height: c.setupShort ? 16 : 24),
                                    asked,
                                    const SizedBox(height: 8),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
                      child: SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          style: setupButton,
                          onPressed: go,
                          child: Text(goLabel),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(ObjectFlagProperty<VoidCallback>.has("onDone", onDone));
  }
}

/// A short label that shrinks rather than break where there is no room.
class _OneLine extends StatelessWidget {
  const new(this.text);
  final String text;

  @override
  Widget build(BuildContext c) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(text, maxLines: 1, softWrap: false),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("text", text));
  }
}

/// Live sample for the Loom client discovery step: shows how a Matrix direct
/// chat's badge switches between Loom and Matrix depending on [mode].
class _DiscoverySample extends StatelessWidget {
  const new({required this.mode});
  final LoomDiscovery mode;

  @override
  Widget build(BuildContext c) {
    final ColorScheme colors = Theme.of(c).colorScheme;
    final enabled = mode != LoomDiscovery.off;
    final MatrixApp? app = enabled ? MatrixApp.loom : null;
    final badgeLabel = enabled ? "Loom" : "Matrix";
    final String caption = switch (mode) {
      LoomDiscovery.verified =>
        "Encrypted device-to-device · verified Matrix contacts only",
      LoomDiscovery.direct =>
        "Encrypted device-to-device · joined Matrix direct chats",
      LoomDiscovery.off =>
        "No discovery messages sent or answered",
    };
    return LayoutBuilder(
      builder: (c, box) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      const SampleFace("Wren", size: 44),
                      Positioned(
                        right: -2,
                        bottom: -2,
                        child: MarkWrap(
                          size: 16,
                          ring: 1.5,
                          child: Mark(Network.matrix, size: 16, app: app),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "Wren",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: type(16, FontWeight.w600),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          "Encrypted direct chat · $badgeLabel",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: type(13, FontWeight.w400, c.muted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (box.maxHeight >= 150) ...[
                const SizedBox(height: 12),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          enabled
                              ? Symbols.lock_rounded
                              : Symbols.visibility_off_rounded,
                          size: 16,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            caption,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: type(12, FontWeight.w400, c.muted),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(EnumProperty<LoomDiscovery>("mode", mode));
  }
}

/// One of a few answers, with what it means under it.
class _Choice extends StatelessWidget {
  const new({
    required this.title,
    required this.detail,
    required this.chosen,
    required this.onTap,
  });
  final String title;
  final String detail;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext c) {
    final ColorScheme colors = Theme.of(c).colorScheme;
    final Color ink = chosen ? colors.onSecondaryContainer : colors.onSurface;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: chosen,
      child: AnimatedContainer(
        duration: c.withTheme(c.motion),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: chosen ? colors.secondaryContainer : colors.surfaceContainer,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: type(16, FontWeight.w600, ink)),
                        const SizedBox(height: 2),
                        Text(
                          detail,
                          style: type(
                            14,
                            FontWeight.w400,
                            chosen ? ink : colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Icon(
                    chosen
                        ? Symbols.radio_button_checked_rounded
                        : Symbols.radio_button_unchecked_rounded,
                    color: chosen ? ink : colors.onSurfaceVariant,
                  ),
                ],
              ),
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
      ..add(StringProperty("title", title))
      ..add(StringProperty("detail", detail))
      ..add(FlagProperty("chosen", value: chosen, ifTrue: "chosen"))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap));
  }
}

/// What a swipe to one side does, and the way to change it.
class _SwipeSide extends StatelessWidget {
  const new({
    required this.side,
    required this.icon,
    required this.choice,
    required this.onPick,
  });
  final String side;
  final IconData icon;
  final SwipeChoice choice;
  final ValueChanged<SwipeChoice> onPick;

  @override
  Widget build(BuildContext c) {
    final ColorScheme colors = Theme.of(c).colorScheme;
    return Material(
      color: colors.surfaceContainer,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          final SwipeChoice? picked = await c.pickSwipe("Swipe $side", choice);
          if (picked != null && c.mounted) onPick(picked);
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 16, 12),
          child: Row(
            children: [
              Icon(icon, size: 20, color: colors.onSurfaceVariant),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text("Swipe $side", style: type(16, FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(
                      choice == SwipeChoice.setup
                          ? "Pick an action"
                          : choice.label,
                      style: type(14, FontWeight.w400, colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Icon(
                choice == SwipeChoice.setup
                    ? Symbols.expand_more_rounded
                    : choice.icon,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("side", side))
      ..add(DiagnosticsProperty<IconData>("icon", icon))
      ..add(EnumProperty<SwipeChoice>("choice", choice))
      ..add(
        ObjectFlagProperty<ValueChanged<SwipeChoice>>.has("onPick", onPick),
      );
  }
}

/// How many steps there are and which one this is.
class _Progress extends StatelessWidget {
  const new({required this.at, required this.of});
  final int at;
  final int of;

  @override
  Widget build(BuildContext c) {
    final ColorScheme colors = Theme.of(c).colorScheme;
    return Semantics(
      label: "Step ${at + 1} of $of",
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 6,
        children: [
          for (var i = 0; i < of; i++)
            AnimatedContainer(
              duration: c.withTheme(c.springMotion),
              curve: swift,
              width: i == at ? 28 : 8,
              height: 8,
              decoration: BoxDecoration(
                color: i == at ? colors.primary : colors.outlineVariant,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
        ],
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IntProperty("at", at))
      ..add(IntProperty("of", of));
  }
}
