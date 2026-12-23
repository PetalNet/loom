import "dart:async";

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty, IterableProperty;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/context_menu.dart";
import "../../conversation/presentation/message_menu.dart"
    show HeldActions, HeldRow, MenuRow;
import "../../session/domain/session.dart";

enum ChatAction {
  pin,
  mute,
  read,
  archive,
  ghost,
  low,
  combine,
  split,

  /// Send a chat to Channels by hand, or bring it back (#426).
  moveChannel,
}

extension ChatMenu on BuildContext {
  /// A chat's menu: Pin, Mute, Mark as read or unread, Archive and Ghost Mode,
  /// with More holding the rest: Low, and for a person, Combine and Split
  /// (#111). A right-click at [pointer] opens it there as a context menu.
  /// A hold (stock1, 4) lifts the row like a message, over the same blur and
  /// scrim, in [HeldActions].
  ///
  /// [ghosted] is this chat's own Ghost Mode flag. [toChannels] true offers
  /// "Move to Channels", false "Move back to Chats"; null offers neither, as
  /// for a server's own channels.
  Future<ChatAction?> showChatMenu({
    required ThreadRow row,
    required Widget lifted,
    required Rect from,
    required bool canArchive,
    Offset? pointer,
    bool canCombine = false,
    bool canRead = true,
    bool ghosted = false,
    bool? toChannels,
  }) {
    final entries = <MenuEntry<ChatAction>>[
      MenuEntry(
        row.pinned ? Symbols.keep_off_rounded : Symbols.keep_rounded,
        row.pinned ? "Unpin" : "Pin",
        ChatAction.pin,
      ),
      MenuEntry(
        row.muted
            ? Symbols.notifications_rounded
            : Symbols.notifications_off_rounded,
        row.muted ? "Unmute" : "Mute",
        ChatAction.mute,
      ),
      MenuEntry(
        row.unread > 0
            ? Symbols.mark_chat_read_rounded
            : Symbols.mark_chat_unread_rounded,
        row.unread > 0 ? "Mark as read" : "Mark as unread",
        row.unread == 0 || canRead ? ChatAction.read : null,
      ),
      MenuEntry(
        Symbols.archive_rounded,
        row.folder == Folder.archive ? "Unarchive" : "Archive",
        canArchive ? ChatAction.archive : null,
      ),
      MenuEntry(
        ghosted ? Symbols.visibility_rounded : Symbols.visibility_off_rounded,
        ghosted ? "Turn off Ghost Mode" : "Ghost Mode",
        ChatAction.ghost,
      ),
    ];
    final more = <MenuEntry<ChatAction>>[
      MenuEntry(
        Symbols.low_priority_rounded,
        row.folder == Folder.low ? "Move out of Low" : "Move to Low",
        ChatAction.low,
      ),
      if (toChannels case final to?)
        MenuEntry(
          to ? Symbols.tag_rounded : Symbols.chat_bubble_rounded,
          to ? "Move to Channels" : "Move back to Chats",
          ChatAction.moveChannel,
        ),
      if (canCombine)
        const MenuEntry(
          Symbols.person_add_rounded,
          "Combine with…",
          ChatAction.combine,
        ),
      if (canCombine && row.contact.routes.length > 1)
        const MenuEntry(
          Symbols.call_split_rounded,
          "Split",
          ChatAction.split,
        ),
    ];
    if (pointer != null) {
      return showContextMenu(
        this,
        label: "Chat menu",
        at: pointer & Size.zero,
        entries: entries,
        more: more,
      );
    }
    return showGeneralDialog<ChatAction>(
      context: this,
      barrierDismissible: true,
      barrierLabel: "Close chat menu",
      barrierColor: Colors.transparent,
      transitionDuration: motion,
      pageBuilder: (c, _, _) =>
          _ChatMenu(lifted: lifted, from: from, entries: entries, more: more),
      transitionBuilder: (c, a, _, child) =>
          FadeTransition(opacity: a, child: child),
    );
  }
}

class _ChatMenu extends StatelessWidget {
  const new({
    required this.lifted,
    required this.from,
    required this.entries,
    required this.more,
  });
  final Widget lifted;
  final Rect from;
  final List<MenuEntry<ChatAction>> entries;
  final List<MenuEntry<ChatAction>> more;

  @override
  Widget build(BuildContext c) {
    HeldRow row(MenuEntry<ChatAction> e) =>
        ({first = false, last = false}) => MenuRow(
          e.icon,
          e.label,
          e.value == null ? null : () => Navigator.pop(c, e.value),
          first: first,
          last: last,
        );
    // The card stands 8 dp inside the row on each side.
    final card = Rect.fromLTRB(
      from.left + 8,
      from.top,
      from.right - 8,
      from.bottom,
    );
    return HeldActions(
      from: card,
      item: Material(
        color: Theme.of(c).colorScheme.surfaceContainerHigh,
        elevation: 3,
        shape: menuShape,
        child: SizedBox.fromSize(
          size: card.size,
          // As wide as the row, not the card, so the row's content stays
          // where it was.
          child: OverflowBox(
            minWidth: from.width,
            maxWidth: from.width,
            child: lifted,
          ),
        ),
      ),
      entries: [for (final e in entries) row(e)],
      more: [for (final e in more) row(e)],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Rect>("from", from))
      ..add(IterableProperty<MenuEntry<ChatAction>>("entries", entries))
      ..add(IterableProperty<MenuEntry<ChatAction>>("more", more));
  }
}
