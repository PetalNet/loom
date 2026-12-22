import "dart:async";
import "dart:math" as math;

import "package:collection/collection.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        DoubleProperty,
        FlagProperty,
        IntProperty,
        IterableProperty,
        StringProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../app/theme.dart";
import "../../shared/clock.dart";
import "../people/application/people.dart";
import "../session/domain/session.dart";
import "../settings/application/preferences.dart";
import "ghost_store.dart";

export "ghost_store.dart";

const _effect = Duration(milliseconds: 220);

/// A ghosted chat's name as the inbox shows it: its contact or group,
/// never a room ID.
String ghostChatName(WidgetRef ref, LoomSession session, String target) {
  final contacts = ref.watch(contactsProvider(session));
  final contact =
      contacts.firstWhereOrNull((c) => c.id == target) ??
      contacts.firstWhereOrNull(
        (c) => c.routes.any((r) => r.roomId == target),
      );
  return contact?.name ??
      ref.watch(roomNameProvider(session, target)) ??
      "Chat";
}

/// The four lengths Ghost Mode offers, as end times from [now].
List<(String, int)> ghostDurations(DateTime now) => [
  ("15m", now.add(const Duration(minutes: 15)).millisecondsSinceEpoch),
  ("1h", now.add(const Duration(hours: 1)).millisecondsSinceEpoch),
  (
    "Tomorrow",
    DateTime(now.year, now.month, now.day + 1).millisecondsSinceEpoch,
  ),
  ("∞", ghostForever),
];

/// "Ghost" or "Ghost · 42m", refreshed each minute while timed.
class _GhostLabel extends ConsumerWidget {
  const new(this.until, {this.suffix, this.style});
  final int? until;
  final String? suffix;
  final TextStyle? style;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final timed = until != null && until! < ghostForever;
    final now = timed ? ref.watch(nowProvider(Tick.minute)) : DateTime.now();
    final left = timed ? ghostRemaining(until, now) : null;
    return Text(
      ["Ghost", ?left, ?suffix].join(" · "),
      maxLines: 1,
      overflow: TextOverflow.fade,
      softWrap: false,
      style: style,
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IntProperty("until", until))
      ..add(StringProperty("suffix", suffix))
      ..add(DiagnosticsProperty<TextStyle>("style", style));
  }
}

/// The inbox's Ghost button: a tap flips Everywhere with a haptic tick and
/// morphs the icon into a tonal pill; a long press, or a tap on the pill's
/// timer, opens the compact popover.
class GhostButton extends ConsumerWidget {
  const new({required this.session, this.roomy = true, super.key});
  final LoomSession session;

  /// Whether there is width for the pill's label.
  final bool roomy;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final (:global, :until, :chats) = ref.watch(
      ghostProvider(session).select(
        (g) => (
          global: g.isGlobalActive,
          until: g.globalUntil,
          chats: g.activeChats.isNotEmpty,
        ),
      ),
    );
    final cs = Theme.of(c).colorScheme;
    final pill = global && roomy;
    final fg = global || chats ? cs.onSecondaryContainer : cs.onSurfaceVariant;
    void toggle() {
      ref.read(preferencesProvider.notifier).tick();
      unawaited(
        ref
            .read(ghostProvider(session))
            .toggleGlobal()
            .catchError((Object _) {}),
      );
    }

    return Semantics(
      button: true,
      toggled: global,
      label: "Ghost Mode everywhere",
      child: Tooltip(
        message: global ? "Turn off Ghost Mode" : "Ghost Mode",
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: toggle,
          onLongPress: () => showGhostPopover(c, session),
          onSecondaryTap: () => showGhostPopover(c, session),
          child: AnimatedContainer(
            duration: _effect,
            curve: Curves.easeOutCubic,
            height: 36,
            constraints: BoxConstraints(
              minWidth: 36,
              maxWidth: pill ? 132 : 36,
            ),
            padding: EdgeInsets.symmetric(horizontal: pill ? 10 : 0),
            decoration: BoxDecoration(
              color: global || chats
                  ? cs.secondaryContainer
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Symbols.visibility_off_rounded,
                  size: 20,
                  fill: global ? 1 : 0,
                  color: fg,
                ),
                if (pill) ...[
                  const SizedBox(width: 6),
                  Flexible(
                    child: _GhostLabel(
                      until,
                      style: type(13, FontWeight.w600, fg),
                    ),
                  ),
                ],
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
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(FlagProperty("roomy", value: roomy, ifTrue: "roomy"));
  }
}

/// The compact popover anchored to [anchor] (the widget that opened it).
/// With no [target] it manages Everywhere and lists ghosted chats; with
/// one it manages that chat, and Everywhere when that is what applies.
Future<void> showGhostPopover(
  BuildContext anchor,
  LoomSession session, {
  String? target,
  List<String> rooms = const [],
}) {
  final box = anchor.findRenderObject() as RenderBox?;
  final from = box == null || !box.hasSize
      ? null
      : box.localToGlobal(Offset.zero) & box.size;
  return showGeneralDialog<void>(
    context: anchor,
    barrierDismissible: true,
    barrierLabel: "Close Ghost Mode",
    barrierColor: Colors.transparent,
    transitionDuration: anchor.motion,
    pageBuilder: (c, _, _) =>
        _Popover(session: session, from: from, target: target, rooms: rooms),
    transitionBuilder: (_, a, _, child) => FadeTransition(
      opacity: CurvedAnimation(parent: a, curve: Curves.easeOut),
      child: child,
    ),
  );
}

class _Popover extends ConsumerWidget {
  const new({
    required this.session,
    required this.from,
    required this.target,
    required this.rooms,
  });
  final LoomSession session;
  final Rect? from;
  final String? target;
  final List<String> rooms;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final ghost = ref.watch(ghostProvider(session));
    final size = MediaQuery.sizeOf(c);
    final cs = Theme.of(c).colorScheme;
    final text = Theme.of(c).textTheme;
    final now = DateTime.now();
    final width = math.min<double>(320, size.width - 24);
    final anchor =
        from ??
        Rect.fromCenter(
          center: size.center(Offset.zero),
          width: 0,
          height: 0,
        );
    final below = anchor.center.dy < size.height / 2;
    final left = (anchor.center.dx - width / 2)
        .clamp(12.0, math.max(12.0, size.width - width - 12))
        .toDouble();
    void fail(Object _) {}

    Widget chips(int? current, void Function(int) pick) => Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final (label, end) in ghostDurations(now))
          ChoiceChip(
            label: Text(label),
            showCheckmark: false,
            visualDensity: VisualDensity.compact,
            selected: label == "∞" && (current ?? 0) >= ghostForever,
            onSelected: (_) => pick(end),
          ),
      ],
    );

    Widget status(String title, String? detail) => Row(
      spacing: 10,
      children: [
        Icon(Symbols.visibility_off_rounded, color: cs.primary, size: 20),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: text.titleSmall),
              if (detail != null)
                Text(
                  detail,
                  style: text.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
            ],
          ),
        ),
      ],
    );

    String? ends(int? until) {
      final left = ghostRemaining(until, now);
      return left == null ? "Until turned off" : "$left left";
    }

    final children = <Widget>[];
    final t = target;
    if (t == null) {
      final chats = ghost.activeChats;
      children
        ..add(
          status(
            ghost.isGlobalActive ? "Ghost Mode is on everywhere" : "Ghost Mode",
            ghost.isGlobalActive
                ? ends(ghost.globalUntil)
                : "No read receipts or typing",
          ),
        )
        ..add(
          chips(
            ghost.globalUntil,
            (end) => unawaited(ghost.setGlobal(end).catchError(fail)),
          ),
        );
      if (ghost.isGlobalActive) {
        children.add(
          FilledButton.tonal(
            onPressed: () => unawaited(ghost.setGlobal(null).catchError(fail)),
            child: const Text("Turn off"),
          ),
        );
      }
      if (chats.isNotEmpty) {
        children
          ..add(const Divider(height: 8))
          ..add(
            Row(
              children: [
                Expanded(
                  child: Text(
                    "Ghosted chats",
                    style: text.labelLarge?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
                if (chats.length > 1)
                  TextButton(
                    onPressed: () =>
                        unawaited(ghost.clearChats().catchError(fail)),
                    child: const Text("Clear all"),
                  ),
              ],
            ),
          );
        for (final chat in chats) {
          final name = ghostChatName(ref, session, chat);
          children.add(
            Row(
              children: [
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodyMedium,
                  ),
                ),
                IconButton(
                  tooltip: "Turn off Ghost Mode for $name",
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Symbols.close_rounded, size: 18),
                  onPressed: () =>
                      unawaited(ghost.setChat(chat, null).catchError(fail)),
                ),
              ],
            ),
          );
        }
      }
    } else {
      final chatOn = ghost.isChatActive(t) || rooms.any(ghost.isRoomChatActive);
      final name = ghostChatName(ref, session, t);
      Future<void> setChat(int? end) async {
        // A room flag kept from before its contact was known goes too.
        for (final room in rooms) {
          if (room != t && ghost.isChatActive(room)) {
            await ghost.setChat(room, null);
          }
        }
        await ghost.setChat(t, end, rooms: rooms);
      }

      if (chatOn || !ghost.isGlobalActive) {
        children
          ..add(
            status(
              chatOn ? "Ghost Mode for $name" : "Ghost Mode for $name is off",
              chatOn ? ends(ghost.chatUntil(t)) : null,
            ),
          )
          ..add(
            chips(
              ghost.chatUntil(t),
              (end) => unawaited(setChat(end).catchError(fail)),
            ),
          );
        if (chatOn) {
          children.add(
            FilledButton.tonal(
              onPressed: () => unawaited(setChat(null).catchError(fail)),
              child: const Text("Turn off"),
            ),
          );
        }
      }
      if (ghost.isGlobalActive) {
        if (children.isNotEmpty) children.add(const Divider(height: 8));
        children
          ..add(status("Ghost Mode is on everywhere", ends(ghost.globalUntil)))
          ..add(
            FilledButton.tonal(
              onPressed: () =>
                  unawaited(ghost.setGlobal(null).catchError(fail)),
              child: const Text("Turn off everywhere"),
            ),
          );
        if (!chatOn) {
          children.add(
            TextButton(
              onPressed: () =>
                  unawaited(setChat(ghostForever).catchError(fail)),
              child: const Text("Also ghost just this chat"),
            ),
          );
        }
      }
    }

    final card = Material(
      color: cs.surfaceContainerHigh,
      elevation: 3,
      shadowColor: Colors.black54,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: size.height * .6),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 12),
          child: Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: children,
            ),
          ),
        ),
      ),
    );
    return Stack(
      children: [
        Positioned(
          left: left,
          width: width,
          top: below ? anchor.bottom + 8 : null,
          bottom: below ? null : size.height - anchor.top + 8,
          child: card,
        ),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<Rect>("from", from))
      ..add(StringProperty("target", target))
      ..add(IterableProperty<String>("rooms", rooms));
  }
}

/// The conversation header's pill while Ghost Mode covers the shown chat
/// (its visible rooms in Split mode): "Ghost", "Ghost · 42m" or
/// "Ghost · Everywhere". Tapping it opens the popover for this chat.
class GhostHeaderPill extends ConsumerWidget {
  const new({
    required this.session,
    required this.target,
    required this.rooms,
    super.key,
  });
  final LoomSession session;
  final String target;
  final List<String> rooms;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final (:chat, :chatUntil, :global) = ref.watch(
      ghostProvider(session).select(
        (g) => (
          chat: g.isChatActive(target) || rooms.any(g.isRoomChatActive),
          chatUntil: g.chatUntil(target),
          global: g.isGlobalActive,
        ),
      ),
    );
    final cs = Theme.of(c).colorScheme;
    final on = chat || global;
    return AnimatedSwitcher(
      duration: _effect,
      transitionBuilder: (child, a) => FadeTransition(
        opacity: a,
        child: SizeTransition(
          sizeFactor: a,
          axis: Axis.horizontal,
          child: child,
        ),
      ),
      child: !on
          ? const SizedBox.shrink()
          : Padding(
              key: const ValueKey("ghost pill"),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Builder(
                builder: (at) => ActionChip(
                  backgroundColor: cs.secondaryContainer,
                  side: BorderSide.none,
                  shape: const StadiumBorder(),
                  visualDensity: VisualDensity.compact,
                  avatar: Icon(
                    Symbols.visibility_off_rounded,
                    size: 17,
                    color: cs.onSecondaryContainer,
                  ),
                  label: _GhostLabel(
                    chat ? chatUntil : null,
                    suffix: chat ? null : "Everywhere",
                    style:
                        Theme.of(
                          c,
                        ).textTheme.labelLarge?.copyWith(
                          color: cs.onSecondaryContainer,
                        ),
                  ),
                  onPressed: () => showGhostPopover(
                    at,
                    session,
                    target: target,
                    rooms: rooms,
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
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(StringProperty("target", target))
      ..add(IterableProperty<String>("rooms", rooms));
  }
}

/// A faint tonal wash behind the conversation header while Ghost Mode
/// covers the shown chat. It watches its own answer, so the chat around it
/// never rebuilds for a Ghost change.
class GhostHeaderTint extends ConsumerWidget {
  const new({
    required this.session,
    required this.target,
    required this.rooms,
    super.key,
  });
  final LoomSession session;
  final String target;
  final List<String> rooms;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final on = ref.watch(
      ghostProvider(session).select(
        (g) => g.isProtected(target) || rooms.any(g.isRoomProtected),
      ),
    );
    return AnimatedContainer(
      duration: _effect,
      color: on
          ? Theme.of(c).colorScheme.secondaryContainer.withValues(alpha: .35)
          : Colors.transparent,
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(StringProperty("target", target))
      ..add(IterableProperty<String>("rooms", rooms));
  }
}

/// Whether [contact]'s own chat flag is on, on any of its linked routes.
bool contactGhosted(GhostController g, Contact contact) =>
    g.isChatActive(contact.id) ||
    contact.routes.any((r) => g.isRoomChatActive(r.roomId));

/// The in-place ghost effect on an inbox row or pin: a soft fade, gentle
/// desaturation and a faint tonal wash, eased in and out over ~220 ms. No
/// snackbar; the row itself shows the change.
class GhostRowEffect extends ConsumerWidget {
  const new({
    required this.session,
    required this.contact,
    required this.child,
    this.radius = 16,
    super.key,
  });
  final LoomSession session;
  final Contact contact;
  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final on = ref.watch(
      ghostProvider(session).select((g) => contactGhosted(g, contact)),
    );
    final wash = Theme.of(c).colorScheme.secondaryContainer;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: on ? 1 : 0),
      duration: MediaQuery.disableAnimationsOf(c) ? Duration.zero : _effect,
      curve: Curves.easeInOut,
      child: child,
      builder: (_, t, child) => DecoratedBox(
        decoration: BoxDecoration(
          color: wash.withValues(alpha: .28 * t),
          borderRadius: BorderRadius.circular(radius),
        ),
        child: Opacity(
          opacity: 1 - .3 * t,
          child: t == 0
              ? child
              : ColorFiltered(
                  colorFilter: _saturation(1 - .6 * t),
                  child: child,
                ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<Contact>("contact", contact))
      ..add(DoubleProperty("radius", radius));
  }
}

ColorFilter _saturation(double s) {
  const r = .2126;
  const g = .7152;
  const b = .0722;
  final i = 1 - s;
  return ColorFilter.matrix([
    r * i + s, g * i, b * i, 0, 0, //
    r * i, g * i + s, b * i, 0, 0, //
    r * i, g * i, b * i + s, 0, 0, //
    0, 0, 0, 1, 0,
  ]);
}

/// The crisp ghost mark on a row or pin, scaling in and out in place while
/// Ghost Mode covers the chat's own flag.
class GhostMark extends ConsumerWidget {
  const new({
    required this.session,
    required this.contact,
    this.size = 16,
    super.key,
  });
  final LoomSession session;
  final Contact contact;
  final double size;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final on = ref.watch(
      ghostProvider(session).select((g) => contactGhosted(g, contact)),
    );
    return AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(c) ? Duration.zero : _effect,
      transitionBuilder: (child, a) => ScaleTransition(
        scale: CurvedAnimation(parent: a, curve: Curves.easeOutBack),
        child: FadeTransition(opacity: a, child: child),
      ),
      child: on
          ? Icon(
              Symbols.visibility_off_rounded,
              key: const ValueKey("ghost"),
              size: size,
              color: Theme.of(c).colorScheme.onSecondaryContainer,
              semanticLabel: "Ghost Mode",
            )
          : SizedBox(key: const ValueKey("none"), width: 0, height: size),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<Contact>("contact", contact))
      ..add(DoubleProperty("size", size));
  }
}
