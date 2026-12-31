import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty;
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";

import "../../../app/theme.dart";
import "../../../components/selection_bar.dart";
import "../../session/domain/session.dart";
import "../application/chat.dart";
import "../application/composer.dart";
import "../application/message_selection.dart";
import "message_dialogs.dart";

/// Select mode's ways out, around the chat: Back and Esc untick everything
/// before they leave anything. Entering it puts the keyboard and the panels
/// in its place away.
@Dependencies([MessageSelection, Composer])
class SelectionExits extends HookConsumerWidget {
  const new({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final bool selecting = ref.watch(
      messageSelectionProvider.select((s) => s.isNotEmpty),
    );
    final FocusNode focus = useFocusNode(debugLabel: "message selection");
    useEffect(() {
      if (!selecting) return null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!c.mounted) return;
        focus.requestFocus();
        ref.read(composerProvider.notifier).closePanels();
      });
      return null;
    }, [selecting]);
    final MessageSelection selection = ref.watch(
      messageSelectionProvider.notifier,
    );
    return PopScope<void>(
      canPop: !selecting,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && selecting) selection.clear();
      },
      child: Focus(
        focusNode: focus,
        skipTraversal: true,
        onKeyEvent: (_, key) {
          if (!selecting ||
              key is! KeyDownEvent ||
              key.logicalKey != LogicalKeyboardKey.escape) {
            return KeyEventResult.ignored;
          }
          selection.clear();
          return KeyEventResult.handled;
        },
        child: child,
      ),
    );
  }
}

/// The message bar, or what can be done with the ticked messages while there
/// are any.
@Dependencies([MessageSelection, shownTimeline, MessageDialogs])
class MessageSelectionBar extends HookConsumerWidget {
  const new({required this.margin, required this.child, super.key});
  final EdgeInsets margin;

  /// The message bar.
  final Widget child;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final ISet<MessageKey> picks = ref.watch(messageSelectionProvider);
    final IList<Event> events = ref.watch(
      shownTimelineProvider.select((s) => s.events),
    );
    final List<Event> chosen = [
      if (picks.isNotEmpty)
        for (final e in events)
          if (picks.contains(messageKey(e)) && selectable(e)) e,
    ];
    final MessageDialogs dialogs = ref.watch(messageDialogsProvider.notifier);
    final MessageSelection selection = ref.watch(
      messageSelectionProvider.notifier,
    );
    // Copy says it did on its own button, then the ticks go (no toasts).
    final ValueNotifier<bool> copied = useState(false);
    // Everything ticked can be deleted or left while it was ticked.
    useEffect(() {
      if (picks.isNotEmpty && chosen.isEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (c.mounted) selection.clear();
        });
      }
      return null;
    }, [picks, chosen, selection]);

    Future<void> copy(String text) async {
      await Clipboard.setData(ClipboardData(text: text));
      if (!c.mounted) return;
      copied.value = true;
      await Future<void>.delayed(const Duration(milliseconds: 700));
      if (!c.mounted) return;
      selection.clear();
      // Once the bar has faded, so the tick doesn't turn back on the way.
      await Future<void>.delayed(c.motion);
      if (c.mounted) copied.value = false;
    }

    final String text = dialogs.copyText(chosen);
    final (:bool mine, :bool everyone) = dialogs.deletable(chosen);
    final bool allOthers = chosen.every((e) => e.delivery == Delivery.received);
    return SelectionSwap(
      count: chosen.length,
      margin: margin,
      onClear: selection.clear,
      actions: [
        if (dialogs.canForward(chosen))
          (
            tip: "Forward",
            icon: Symbols.forward_rounded,
            onPressed: () => unawaited(
              dialogs.forward(chosen).then((sent) {
                if (sent && c.mounted) selection.clear();
              }),
            ),
          ),
        if (text.isNotEmpty)
          (
            tip: copied.value ? "Copied" : "Copy",
            icon: copied.value
                ? Symbols.check_rounded
                : Symbols.content_copy_rounded,
            onPressed: () => unawaited(copy(text)),
          ),
        if (mine)
          (
            tip: allOthers ? "Delete for me" : "Delete",
            icon: Symbols.delete_rounded,
            onPressed: () => unawaited(
              dialogs.deleteAll(chosen).then((done) {
                if (done && c.mounted) selection.clear();
              }),
            ),
          ),
        if (everyone)
          (
            tip: "Delete for everyone",
            icon: Symbols.delete_forever_rounded,
            onPressed: () => unawaited(
              dialogs.deleteAll(chosen, everyone: true).then((done) {
                if (done && c.mounted) selection.clear();
              }),
            ),
          ),
      ],
      child: child,
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<EdgeInsets>("margin", margin));
  }
}
