import "dart:async";

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, EnumProperty, StringProperty;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/unfold.dart";
import "../../inbox/presentation/swipe_row.dart";
import "../../settings/application/preferences.dart";
import "../../settings/presentation/chat_preferences.dart";
import "sample_chat.dart";

/// One made-up chat as it sits in the inbox, to try the chosen swipes on. It
/// shows what each action does, and comes back after one that takes a chat
/// out of the list.
class SampleInbox extends HookConsumerWidget {
  const new({required this.left, required this.right, super.key});
  final SwipeChoice left;
  final SwipeChoice right;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final ColorScheme colors = Theme.of(c).colorScheme;
    final ValueNotifier<Set<SwipeChoice>> on = useState(const {});
    final ValueNotifier<bool> away = useState(false);
    final ValueNotifier<String?> said = useState<String?>(null);
    final ObjectRef<Timer?> back = useRef<Timer?>(null);
    useEffect(
      () =>
          () => back.value?.cancel(),
      const [],
    );

    void run(SwipeChoice action) {
      final bool now = !on.value.contains(action);
      switch (action) {
        case SwipeChoice.setup:
          said.value = "Pick what this swipe does below";
          return;
        case SwipeChoice.none:
          return;
        case SwipeChoice.archive || SwipeChoice.low:
          away.value = true;
          said.value = action == SwipeChoice.archive
              ? "Archived"
              : "Moved to Low priority";
          back.value?.cancel();
          back.value = Timer(const Duration(milliseconds: 1400), () {
            away.value = false;
            said.value = null;
          });
          return;
        case SwipeChoice.read ||
            SwipeChoice.pin ||
            SwipeChoice.mute ||
            SwipeChoice.ghost:
          on.value = now
              ? {...on.value, action}
              : ({...on.value}..remove(action));
          said.value = switch (action) {
            SwipeChoice.read => now ? "Marked as read" : "Marked as unread",
            SwipeChoice.pin => now ? "Pinned" : "Unpinned",
            SwipeChoice.mute => now ? "Muted" : "Unmuted",
            _ => now ? "Ghost Mode on" : "Ghost Mode off",
          };
      }
    }

    final bool unread = !on.value.contains(SwipeChoice.read);
    // Where the sample is short, the chat to try is what stays.
    return LayoutBuilder(
      builder: (c, box) => Center(
        child: SingleChildScrollView(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (box.maxHeight >= 260)
                const _Neighbour("Juno", "The print came out great"),
              Unfold(
                open: !away.value,
                child: SwipeRow(
                  left: left,
                  right: right,
                  run: run,
                  haptics: () => ref.read(preferencesProvider).haptics,
                  radius: 20,
                  backdrop: ColoredBox(color: colors.surfaceContainer),
                  // Between the texts too, the row takes the finger.
                  child: ColoredBox(
                    color: Colors.transparent,
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          SampleFace(samplePerson.name, size: 48),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  samplePerson.name,
                                  style: type(
                                    16,
                                    unread ? FontWeight.w700 : FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  sampleLast,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: type(
                                    14,
                                    unread ? FontWeight.w600 : FontWeight.w400,
                                    unread ? colors.onSurface : c.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          for (final a in const [
                            SwipeChoice.ghost,
                            SwipeChoice.mute,
                            SwipeChoice.pin,
                          ])
                            if (on.value.contains(a))
                              Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  start: 8,
                                ),
                                child: Icon(a.icon, size: 18, color: c.muted),
                              ),
                          if (unread)
                            Padding(
                              padding: const EdgeInsetsDirectional.only(
                                start: 10,
                              ),
                              child: Badge(
                                smallSize: 10,
                                backgroundColor: colors.primary,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (box.maxHeight >= 260)
                const _Neighbour("Book club", "Tamsin: chapter nine!!"),
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: Text(
                  said.value ?? "Swipe it either way to try",
                  textAlign: TextAlign.center,
                  style: type(14, FontWeight.w500, c.muted),
                ),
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
      ..add(EnumProperty<SwipeChoice>("left", left))
      ..add(EnumProperty<SwipeChoice>("right", right));
  }
}

/// A chat beside the one to try, so the row reads as part of a list.
class _Neighbour extends StatelessWidget {
  const new(this.name, this.last);
  final String name;
  final String last;

  @override
  Widget build(BuildContext c) => ExcludeSemantics(
    child: Opacity(
      opacity: .45,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            SampleFace(name, size: 48),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, maxLines: 1, style: type(16, FontWeight.w500)),
                  const SizedBox(height: 2),
                  Text(
                    last,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: type(14, FontWeight.w400, c.muted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("name", name))
      ..add(StringProperty("last", last));
  }
}
