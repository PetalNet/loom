import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/unfold.dart";
import "../../people/application/address_book.dart";
import "../../people/application/people.dart" show contactsProvider;
import "../../people/domain/people_book.dart" show sameName;
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/preferences.dart";
import "../application/codes.dart";
import "../domain/verification_code.dart";

/// A sign-in code as digits to tap (#443): a tap copies it, and the copy
/// mark turns into a tick where the tap was. The chat list's preview and
/// the message bubble both show a code with this.
class CodeChip extends HookConsumerWidget {
  const new({
    required this.roomId,
    required this.code,
    this.large = false,
    super.key,
  });

  /// The chat the code arrived in.
  final String roomId;

  /// A secret: kept out of debug output, with everything else that would
  /// print it.
  // ignore: diagnostic_describe_all_properties
  final VerificationCode code;

  /// The bubble's size; the chat list's is small enough for a preview line.
  final bool large;

  /// Six digits read as two threes and eight as two fours.
  static String spaced(String code) => switch (code.length) {
    6 || 8 =>
      "${code.substring(0, code.length ~/ 2)} "
          "${code.substring(code.length ~/ 2)}",
    _ => code,
  };

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final ColorScheme cs = Theme.of(c).colorScheme;
    final ValueNotifier<bool> copied = useState(false);
    final ObjectRef<Timer?> reset = useRef<Timer?>(null);
    useEffect(
      () =>
          () => reset.value?.cancel(),
      const [],
    );
    Future<void> copy() async {
      ref.read(preferencesProvider.notifier).tick();
      await ref.read(codeSendersProvider.notifier).copy(roomId, code);
      if (!c.mounted) return;
      copied.value = true;
      reset.value?.cancel();
      reset.value = Timer(
        const Duration(seconds: 2),
        () => copied.value = false,
      );
    }

    final size = large ? 22.0 : 13.0;
    return Semantics(
      button: true,
      label: copied.value ? "Code copied" : "Copy code ${code.code}",
      excludeSemantics: true,
      child: Tooltip(
        message: "Copy code",
        child: Material(
          color: cs.secondaryContainer,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => unawaited(copy()),
            child: Padding(
              padding: large
                  ? const EdgeInsets.fromLTRB(14, 6, 10, 6)
                  : const EdgeInsets.fromLTRB(8, 2, 6, 2),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: large ? 8 : 4,
                children: [
                  Text(
                    spaced(code.code),
                    maxLines: 1,
                    style: type(
                      size,
                      FontWeight.w600,
                      cs.onSecondaryContainer,
                    ).merge(figures).copyWith(letterSpacing: large ? 1 : .5),
                  ),
                  // The two marks share one box, so the digits never move
                  // as one turns into the other.
                  AnimatedSwitcher(
                    duration: c.motion,
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeIn,
                    transitionBuilder: (child, shown) => FadeTransition(
                      opacity: shown,
                      child: ScaleTransition(
                        scale: Tween<double>(begin: .6, end: 1).animate(shown),
                        child: child,
                      ),
                    ),
                    child: Icon(
                      copied.value
                          ? Symbols.check_rounded
                          : Symbols.content_copy_rounded,
                      key: ValueKey(copied.value),
                      size: large ? 20 : 14,
                      color: cs.onSecondaryContainer,
                    ),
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
    // The code itself stays out of debug output.
    properties
      ..add(StringProperty("roomId", roomId))
      ..add(FlagProperty("large", value: large, ifTrue: "large"));
  }
}

/// A code message in the chat (#443): the code to tap, and the message it
/// came in folded under a chevron, one tap away, so who sent it and what
/// it is for can be checked before the code is used.
class CodeBody extends HookWidget {
  const new({
    required this.roomId,
    required this.code,
    required this.full,
    required this.ink,
    super.key,
  });
  final String roomId;

  /// A secret: kept out of debug output, with everything else that would
  /// print it.
  // ignore: diagnostic_describe_all_properties
  final VerificationCode code;

  /// The message as it would otherwise show.
  final Widget full;
  final Color ink;

  @override
  Widget build(BuildContext c) {
    final ValueNotifier<bool> open = useState(false);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 2,
          children: [
            CodeChip(roomId: roomId, code: code, large: true),
            IconButton(
              tooltip: open.value ? "Hide message" : "Show message",
              onPressed: () => open.value = !open.value,
              constraints: const BoxConstraints.tightFor(width: 36, height: 36),
              padding: EdgeInsets.zero,
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: AnimatedRotation(
                turns: open.value ? .5 : 0,
                duration: c.motion,
                curve: Unfold.curve,
                child: Icon(
                  Symbols.keyboard_arrow_down_rounded,
                  size: 22,
                  color: ink,
                ),
              ),
            ),
          ],
        ),
        Unfold(
          open: open.value,
          sideways: true,
          child: Padding(padding: const EdgeInsets.only(top: 6), child: full),
        ),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("roomId", roomId))
      ..add(ColorProperty("ink", ink));
  }
}

/// Near the top of a chat with a number nobody has named, once one of its
/// codes was copied (#443): offers to save the sender under the name its
/// message gave. It is only ever an offer. Nothing is saved without Save,
/// and Not now is remembered for that chat.
class SaveSenderSuggestion extends HookConsumerWidget {
  const new({required this.person, super.key});
  final Contact person;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final ({String name, String roomId})? asked = ref.watch(
      codeSendersProvider.select((names) {
        for (final Endpoint r in person.routes) {
          if (names[r.roomId] case final name?) {
            return (roomId: r.roomId, name: name);
          }
        }
        return null;
      }),
    );
    final bool unsaved = ref.watch(
      addressBookProvider(session)
          .select((b) => !b.store.saved(b.store.root(person.id))),
    );
    // The name is the message's word. One that somebody here already has is
    // not offered: a stranger must not end up looking like them.
    final bool taken = ref.watch(
      contactsProvider(session).select(
        (people) =>
            asked != null &&
            (people.value ?? const IListConst<Contact>([])).any(
              (p) => p.id != person.id && sameName(p.name, asked.name),
            ),
      ),
    );
    final ({String name, String roomId})? offer =
        unsaved && !taken && unlabeledNumber(person.name) ? asked : null;
    // What it last offered stays drawn while it folds away.
    final ObjectRef<({String name, String roomId})?> last = useRef(offer);
    if (offer != null) last.value = offer;
    final ({String name, String roomId})? shown = last.value;
    final ValueNotifier<bool> busy = useState(false);
    final ValueNotifier<bool> failed = useState(false);
    final ColorScheme cs = Theme.of(c).colorScheme;
    Future<void> save() async {
      if (shown == null || busy.value) return;
      busy.value = true;
      failed.value = false;
      ref.read(preferencesProvider.notifier).tick();
      try {
        final AddressBook book = ref.read(addressBookProvider(session));
        final CodeSenders senders = ref.read(codeSendersProvider.notifier);
        final String id = book.store.root(person.id);
        // Never over a name or a contact that is already there.
        if (!book.store.saved(id) && book.store.get("name/$id") == null) {
          book.store
            ..save(id)
            ..put("name/$id", shown.name);
        }
        await book.commit();
        await senders.settle(shown.roomId, declined: false);
      } on Object {
        // Said on the banner, where Save can be tapped again.
        if (c.mounted) failed.value = true;
      } finally {
        if (c.mounted) busy.value = false;
      }
    }

    return Unfold(
      open: offer != null,
      child: shown == null
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Material(
                color: cs.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(20),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                  child: Row(
                    children: [
                      Icon(
                        Symbols.person_add_rounded,
                        size: 22,
                        color: cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              "Save sender as ${shown.name}?",
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: type(14, FontWeight.w600, cs.onSurface),
                            ),
                            Text(
                              failed.value ? "Couldn't save. Try again." : "Its message used that name, and you copied the code.",
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: type(
                                12,
                                FontWeight.w400,
                                failed.value ? cs.error : cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.tonal(
                        onPressed: () => unawaited(save()),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text("Save"),
                      ),
                      IconButton(
                        tooltip: "Not now",
                        onPressed: () => unawaited(
                          ref
                              .read(codeSendersProvider.notifier)
                              .settle(shown.roomId, declined: true),
                        ),
                        icon: const Icon(Symbols.close_rounded, size: 20),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<Contact>("person", person));
  }
}
