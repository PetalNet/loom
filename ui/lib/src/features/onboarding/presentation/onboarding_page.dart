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
import "../../../components/loom_dialog.dart";
import "../../../components/setup_page.dart";
import "../../push/application/matrix_delivery.dart";
import "../../push/application/push.dart";
import "../../push/presentation/delivery_mode.dart";
import "../../session/application/account.dart";
import "../../session/data/live_session.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../../settings/application/preferences.dart";
import "../../settings/presentation/chat_preferences.dart";
import "../../settings/presentation/theme_picker.dart";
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
              key: ValueKey(user),
              onDone: ref.read(firstRunProvider(user).notifier).end,
            )
          : child,
    );
  }
}

enum _Step { networks, swipes, delivery, look }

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
    // A computer has buttons in place of swipes, already set.
    final List<_Step> steps = [
      _Step.networks,
      if (!c.canHover) _Step.swipes,
      if (pushSupported && session is LiveSession) _Step.delivery,
      _Step.look,
    ];
    final FirstRun progress = ref.watch(
      firstRunProvider(session.userId()).notifier,
    );
    final ValueNotifier<String?> position = useState(progress.savedStep());
    final int index = steps.indexWhere((s) => s.name == position.value);
    final at = index < 0 ? 0 : index;
    final _Step step = steps[at];
    void move(int offset) {
      final String id = steps[at + offset].name;
      progress.resumeAt(id);
      position.value = id;
    }

    final ColorScheme colors = Theme.of(c).colorScheme;
    final ThemeMode mode = prefs.system
        ? ThemeMode.system
        : prefs.night
        ? ThemeMode.dark
        : ThemeMode.light;
    final bool combined = control.value("combined", true);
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
        child: step == _Step.swipes
            ? SampleInbox(left: swipe("left"), right: swipe("right"))
            : SampleChat(combined: combined),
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
      _Step.delivery => const Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SetupHeading(
            title: "Background alerts",
            line: "How should this phone check for Matrix messages when you leave Loom?",
          ),
          SizedBox(height: 20),
          DeliveryChoices(),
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
          const SizedBox(height: 16),
          const OnboardingThemeStrip(),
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
    final VoidCallback go = step == steps.last ? onDone : () => move(1);
    final goLabel = step == steps.last ? "Open inbox" : "Next";
    // The room at each end of the top row, the same so the dots are centered.
    final double side = beside ? 240 : 72;

    return PopScope(
      canPop: at == 0,
      onPopInvokedWithResult: (left, _) {
        if (!left) move(-1);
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
                          child: at == 0
                              ? null
                              : Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: BackButton(onPressed: () => move(-1)),
                                ),
                        ),
                        Expanded(
                          child: _Progress(at: at, of: steps.length),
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

class DeliveryChoices extends HookConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ValueNotifier<int> revision = useState(0);
    final ValueNotifier<bool> saving = useState(false);
    final ValueNotifier<bool> failed = useState(false);
    final AsyncSnapshot<MatrixDeliveryStatus?> state = useFuture(
      useMemoized(
        () async => await backgroundDeliveryEnabled()
            ? await matrixDeliveryStatus()
            : null,
        [revision.value],
      ),
    );
    if (state.connectionState != ConnectionState.done) {
      return const LinearProgressIndicator();
    }
    final MatrixDeliveryStatus? status = state.data;
    if (status == null) {
      return Text(
        state.hasError ? "Check Background alerts in Settings." : "Direct connections are paused. Push alerts can still arrive. To change this, open Settings → Notifications → Background alerts.",
      );
    }
    Future<void> pick(DeliveryMode mode) async {
      if (saving.value) return;
      saving.value = true;
      var ok = false;
      try {
        if (mode == DeliveryMode.push) {
          await stopMatrixDelivery();
          ok = true;
        } else {
          ok = await enableMatrixDelivery(
            ref.read(currentSessionProvider) as LiveSession,
            battery: mode == DeliveryMode.auto,
          );
        }
      } on Object {
        // Never imply a connection started if Android rejected it.
      }
      if (context.mounted) {
        failed.value = !ok;
        saving.value = false;
        revision.value++;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final mode in DeliveryMode.values)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _Choice(
              title: mode.title,
              detail: mode.detail,
              chosen: DeliveryMode.of(status) == mode,
              onTap: () => pick(mode),
            ),
          ),
        Text(
          "iMessage uses its own connection.",
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (failed.value)
          const Text("Couldn’t start delivery. Check Settings."),
      ],
    );
  }
}

List<UpdateNote> updatesFor(LoomSession session) => [
  if (pushSupported && session is LiveSession) UpdateNote.delivery,
  UpdateNote.agents,
];

Future<void> showUpdates(BuildContext context, List<UpdateNote> notes) async {
  await showLoomDialog<void>(
    context: context,
    builder: (c) => SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const LoomDialogHeader(title: "What’s new in Loom"),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [
                for (final note in notes) ...[
                  if (note != notes.first) const Divider(),
                  Text(note.title, style: Theme.of(c).textTheme.titleMedium),
                  Text(note.summary, style: Theme.of(c).textTheme.bodyMedium),
                  if (note == UpdateNote.delivery) const DeliveryChoices(),
                ],
                FilledButton(
                  onPressed: () => Navigator.pop(c),
                  child: const Text("Done"),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
