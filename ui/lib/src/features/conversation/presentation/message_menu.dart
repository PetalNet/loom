import "dart:async";
import "dart:math" as math;
import "dart:ui" show ImageFilter;

import "package:clock/clock.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        IterableProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:flutter/services.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/ago.dart";
import "../../../components/context_menu.dart";
import "../../../components/loom_dialog.dart";
import "../../../components/unfold.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/members.dart";
import "body_blocks.dart";
import "bubble_style.dart";
import "chat_visuals.dart";
import "html_body.dart";
import "message_content.dart" show isEmojiOnly;
import "select_text.dart";

/// What the long-press menu returns: a reaction key or one of its actions.
sealed class MessageChoice;

final class ReactWith extends MessageChoice {
  new(this.key);
  final String key;
}

enum MessageAction implements MessageChoice {
  reply,

  /// Open the message's thread, to read or answer in (#236).
  thread,
  edit,

  /// Close a poll for everyone (#237).
  endPoll,
  copy,

  /// Keep a voice note's file.
  save,
  gallery,
  delete,

  /// Send it on to other chats.
  forward,

  /// Tick it, and others, to act on together.
  select,

  /// Hide someone else's message on this account only.
  hide,

  /// Put the sender on the account's ignore list (#252).
  ignore,

  /// Pin the message for everyone in the room, or take it down (#247).
  pin,
  unpin,
  moreReactions,

  /// Hold Copy on a long message: open the full-screen Select text view.
  selectLong,

  /// When it was sent, and written if it waited (#461).
  info,
}

/// The locked long-press mock (longpress3): six quick reactions in a pill,
/// the lifted bubble, and a 220 dp menu, over the chat blurred under a scrim.
const quickReactions = ["❤️", "😂", "👍", "😮", "😢", "🙏"];

/// The words [PlainBubble] stands for [e] with. A shared post's card is not a
/// bubble, so it goes by what the sender wrote, or by what it is.
String liftedText(Event e) => switch (e.share) {
  null => e.body,
  SharedPost(:final String words?) => words,
  SharedPost(kind: ShareKind.reel) => "Reel",
  SharedPost(kind: ShareKind.post) => "Post",
  SharedPost() => "Story",
};

/// A text bubble as the timeline draws it, for the long-press lift and the
/// confirm dialog. Yours is primaryContainer, theirs surfaceContainerHigh,
/// and one that calls on you carries the timeline's wash (#239).
class PlainBubble extends ConsumerWidget {
  const new(
    this.text, {
    required this.own,
    this.html,
    this.room,
    this.mention = false,
    this.emoji = false,
    this.shadow = false,
    super.key,
  });

  final String text;
  final bool own;

  /// The message's HTML, drawn as in the timeline (#29).
  final String? html;

  /// The message's room, whose people give its mention pills their names
  /// and faces, as in the timeline.
  final String? room;

  /// The message calls on this account: the timeline's mention fill.
  final bool mention;

  /// Only emoji, so large and without the bubble ([isEmojiOnly]).
  final bool emoji;
  final bool shadow;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final ColorScheme s = Theme.of(c).colorScheme;
    final TextStyle style = (emoji ? emojiText : bubbleText)(
      own ? s.onPrimaryContainer : s.onSurface,
    );
    final Color fill = own
        ? s.primaryContainer
        : mention
        ? mentionFill(s)
        : s.surfaceContainerHigh;
    Widget body(MentionNames? names) {
      final List<BodyBlock>? rich = html == null
          ? null
          : htmlBlocks(
              html!,
              style,
              link: own ? s.onPrimaryContainer : s.primary,
              me: session.userId(),
              mentioned: names,
              fill: fill,
            );
      return rich == null ? Text(text, style: style) : BodyBlocks(rich);
    }

    return Container(
      padding: emoji ? EdgeInsets.zero : bubblePaddingOf(c),
      decoration: BoxDecoration(
        color: emoji ? null : fill,
        borderRadius: BorderRadius.circular(20),
        boxShadow: shadow && !emoji
            ? const [
                BoxShadow(
                  color: Color(0x73000000),
                  blurRadius: 14,
                  offset: Offset(0, 4),
                ),
              ]
            : null,
      ),
      // Only a message that mentions someone needs the room's people.
      child: switch (room) {
        final String room? when (html ?? "").contains("matrix.to/#/") =>
          Consumer(
            builder: (_, ref, _) =>
                body(ref.watch(mentionNamesProvider((session, room)))),
          ),
        _ => body(null),
      },
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<String>("text", text))
      ..add(DiagnosticsProperty<bool>("own", own))
      ..add(DiagnosticsProperty<String?>("html", html))
      ..add(DiagnosticsProperty<bool>("shadow", shadow))
      ..add(DiagnosticsProperty<bool>("mention", mention))
      ..add(DiagnosticsProperty<bool>("emoji", emoji))
      ..add(StringProperty("room", room));
  }
}

/// A message's menu. From a mouse it is a context menu beside [at], a
/// right-click's point or the bounds of the button pressed; from a hold,
/// null, it is the lifted bubble's.
Future<MessageChoice?> showMessageMenu(
  BuildContext context, {
  required Event event,
  required bool own,
  required Rect from,
  Rect? at,

  /// The network takes reactions; without, the reaction bar is left out (#35).
  bool reactions = true,

  /// The sender can be ignored: a Matrix account other than this one.
  bool ignore = false,

  /// Whether the message is pinned in its room, where this account may
  /// change that; null leaves Pin out.
  bool? pinned,
  bool reply = true,

  /// A thread can be started or answered under the message (#236).
  bool thread = false,
  bool edit = true,
  bool delete = true,

  /// Someone else's message this account may delete for everyone: a
  /// moderator in a Matrix room (#245).
  bool deleteOther = false,

  /// An open poll this account may end.
  bool endPoll = false,
  bool save = false,
  bool? inGallery,

  /// It can be sent on to another chat.
  bool forward = false,

  /// It can be ticked with others.
  bool select = false,
  bool moreReactions = true,
  List<String> shortcuts = quickReactions,
}) async {
  final entries = <MenuEntry<MessageAction>>[
    if (reply)
      const MenuEntry(Symbols.reply_rounded, "Reply", MessageAction.reply),
    if (thread)
      const MenuEntry(
        Symbols.forum_rounded,
        "Reply in thread",
        MessageAction.thread,
      ),
    if (own && edit)
      const MenuEntry(Symbols.edit_rounded, "Edit", MessageAction.edit),
    if (endPoll)
      const MenuEntry(
        Symbols.ballot_rounded,
        "End poll",
        MessageAction.endPoll,
      ),
    const MenuEntry(Symbols.content_copy_rounded, "Copy", MessageAction.copy),
    if (inGallery != null)
      MenuEntry(
        Symbols.bookmark_rounded,
        inGallery ? "Remove from Gallery" : "Save to Gallery",
        MessageAction.gallery,
      ),
    if (save)
      const MenuEntry(
        Symbols.download_rounded,
        "Save audio",
        MessageAction.save,
      ),
    if (own && delete)
      const MenuEntry(
        Symbols.delete_rounded,
        "Delete",
        MessageAction.delete,
        danger: true,
      )
    else if (!own)
      const MenuEntry(
        Symbols.delete_rounded,
        "Delete for me",
        MessageAction.hide,
        danger: true,
      ),
    if (!own && deleteOther)
      const MenuEntry(
        Symbols.delete_forever_rounded,
        "Delete for everyone",
        MessageAction.delete,
        danger: true,
      ),
    if (!own && ignore)
      const MenuEntry(
        Symbols.block_rounded,
        "Ignore this person",
        MessageAction.ignore,
        danger: true,
      ),
  ];
  final more = <MenuEntry<MessageAction>>[
    if (forward)
      const MenuEntry(
        Symbols.forward_rounded,
        "Forward",
        MessageAction.forward,
      ),
    if (pinned == false)
      const MenuEntry(Symbols.keep_rounded, "Pin", MessageAction.pin)
    else if (pinned == true)
      const MenuEntry(Symbols.keep_off_rounded, "Unpin", MessageAction.unpin),
    if (select)
      const MenuEntry(
        Symbols.check_circle_rounded,
        "Select",
        MessageAction.select,
      ),
    const MenuEntry(Symbols.info_rounded, "Info", MessageAction.info),
  ];
  if (at != null) {
    final MessageAction? picked = await showContextMenu(
      context,
      label: "Message menu",
      at: at,
      entries: [
        if (reactions)
          const MenuEntry(
            Symbols.add_reaction_rounded,
            "React",
            MessageAction.moreReactions,
          ),
        ...entries,
      ],
      more: more,
    );
    if (picked == MessageAction.copy) {
      await Clipboard.setData(ClipboardData(text: event.body));
    }
    return picked;
  }
  return await showGeneralDialog<MessageChoice>(
    context: context,
    barrierDismissible: true,
    barrierLabel: "Close message menu",
    barrierColor: Colors.transparent,
    transitionDuration: context.motion,
    pageBuilder: (c, _, _) => _MessageMenu(
      event: event,
      own: own,
      from: from,
      entries: entries,
      more: more,
      moreReactions: moreReactions,
      reactions: reactions,
      shortcuts: shortcuts,
    ),
    transitionBuilder: (c, a, _, child) =>
        FadeTransition(opacity: a, child: child),
  );
}

/// When [e] was sent. The timeline is in that order, but a message that waited
/// for a connection shows when it was written, so both are here.
Future<void> showMessageInfo(BuildContext context, Event e) {
  final DateTime now = clock.now();
  String at(DateTime t) => "${dayLabel(t, now)} · ${clockTime(t)}";
  final bool unsent =
      e.eventId == null &&
      (e.delivery == Delivery.queued || e.delivery == Delivery.failed);
  final DateTime? written = unsent ? e.time : e.written;
  return showLoomDialog<void>(
    context: context,
    constraints: const BoxConstraints(maxWidth: 400),
    builder: (c) => SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const LoomDialogHeader(title: "Info"),
          for (final (icon, title, detail) in [
            if (written != null) (Symbols.edit_rounded, "Written", at(written)),
            (
              Symbols.schedule_rounded,
              "Sent",
              unsent ? "Not sent yet" : at(e.time),
            ),
          ])
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: Icon(icon),
              title: Text(title),
              subtitle: Text(detail),
            ),
        ],
      ),
    ),
  );
}

class _MessageMenu extends StatefulWidget {
  const new({
    required this.event,
    required this.own,
    required this.from,
    required this.entries,
    required this.more,
    required this.moreReactions,
    required this.reactions,
    required this.shortcuts,
  });
  final Event event;
  final bool own;
  final Rect from;
  final List<MenuEntry<MessageAction>> entries;
  final List<MenuEntry<MessageAction>> more;
  final bool moreReactions;
  final bool reactions;
  final List<String> shortcuts;

  @override
  State<_MessageMenu> createState() => _MessageMenuState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Event>("event", event))
      ..add(DiagnosticsProperty<bool>("own", own))
      ..add(DiagnosticsProperty<Rect>("from", from))
      ..add(IterableProperty<String>("shortcuts", shortcuts))
      ..add(IterableProperty<MenuEntry<MessageAction>>("entries", entries))
      ..add(IterableProperty<MenuEntry<MessageAction>>("more", more))
      ..add(DiagnosticsProperty<bool>("moreReactions", moreReactions))
      ..add(DiagnosticsProperty<bool>("reactions", reactions));
  }
}

class _MessageMenuState extends State<_MessageMenu> {
  /// Copy confirms on its own row, then the menu closes (no toasts).
  bool copied = false;

  /// Hold Copy on a short message: select in place (smartcopy2, 2).
  TextEditingController? select;

  @override
  void dispose() {
    select?.dispose();
    super.dispose();
  }

  Future<void> copyAll() async {
    await Clipboard.setData(ClipboardData(text: widget.event.body));
    if (!mounted) return;
    setState(() => copied = true);
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (mounted) Navigator.pop(context, MessageAction.copy);
  }

  void hold() {
    final String body = widget.event.body;
    if (isLong(body)) return Navigator.pop(context, MessageAction.selectLong);
    setState(
      () => select = TextEditingController(text: body)
        ..selection = TextSelection(baseOffset: 0, extentOffset: body.length),
    );
  }

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    final bool own = widget.own;
    void pick(MessageChoice v) => Navigator.pop(c, v);

    MenuRow row(
      MenuEntry<MessageAction> e, {
      bool first = false,
      bool last = false,
    }) {
      final copy = e.value == MessageAction.copy;
      if (copy && copied) {
        return MenuRow(
          Symbols.check_rounded,
          "Copied",
          () {},
          done: true,
          first: first,
          last: last,
        );
      }
      return MenuRow(
        e.icon,
        e.label,
        switch (e.value) {
          null => null,
          MessageAction.copy => () => unawaited(copyAll()),
          final MessageAction action => () => pick(action),
        },
        danger: e.danger,
        onHold: copy ? hold : null,
        first: first,
        last: last,
      );
    }

    const pill = [
      BoxShadow(color: Color(0x59000000), blurRadius: 6, offset: Offset(0, 2)),
    ];
    final reactions = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: s.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(28),
        boxShadow: pill,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 2,
        children: [
          for (final r in widget.shortcuts)
            _Cell(
              label: "React $r",
              onTap: () => pick(ReactWith(r)),
              child: Text(
                r,
                style: const TextStyle(
                  fontFamily: emojiFamily,
                  fontSize: 24,
                  height: 1,
                ),
              ),
            ),
          // Opens the emoji panel (stock1, 3) to react with any emoji.
          if (widget.moreReactions)
            _Cell(
              label: "More reactions",
              onTap: () => pick(MessageAction.moreReactions),
              child: Icon(
                Symbols.add_reaction_rounded,
                size: 22,
                color: s.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
    // No wider than in the chat, so its lines break in the same places.
    final double widest = math.max(widget.from.width, 120);
    if (select case final sel?) {
      return _HeldMenu(
        from: widget.from,
        end: own,
        bar: SelectPill(sel, onDone: () => Navigator.pop(c)),
        item: SelectBubble(
          sel,
          own: own,
          maxWidth: widest,
          emoji: isEmojiOnly(widget.event),
        ),
        menu: Chips(widget.event.body, onDone: () => Navigator.pop(c)),
      );
    }
    return HeldActions(
      from: widget.from,
      end: own,
      bar: widget.reactions ? reactions : null,
      item: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: widest),
        child: PlainBubble(
          liftedText(widget.event),
          own: own,
          html: widget.event.html,
          room: widget.event.roomId,
          mention: widget.event.mentionsMe,
          emoji: isEmojiOnly(widget.event),
          shadow: true,
        ),
      ),
      entries: [
        for (final e in widget.entries)
          ({first = false, last = false}) => row(e, first: first, last: last),
      ],
      more: [
        for (final e in widget.more)
          ({first = false, last = false}) => row(e, first: first, last: last),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<bool>("copied", copied))
      ..add(DiagnosticsProperty<TextEditingController?>("select", select));
  }
}

class _Cell extends StatelessWidget {
  const new({required this.label, required this.child, required this.onTap});
  final String label;
  final Widget child;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext c) => Tooltip(
    message: label,
    child: InkWell(
      onTap: onTap,
      customBorder: const CircleBorder(),
      child: SizedBox.square(dimension: 40, child: Center(child: child)),
    ),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<String>("label", label))
      ..add(DiagnosticsProperty<Widget>("child", child))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onTap", onTap));
  }
}

/// M3's 32% scrim, over the blur behind a held item.
const menuScrim = Color(0x52000000);

/// Draws one action, told whether it starts or ends its menu.
typedef HeldRow = MenuRow Function({bool first, bool last});

/// A held item's actions, lifted with it over the blurred page.
///
/// The item stays where it was held and the menu never covers it. The menu
/// opens below, or above where it would not fit below with More unfolded. Where
/// it would not fit on either side, More opens as a page in the menu's place,
/// and takes in the last [entries] until the rest fit. Only an item with no room
/// for a menu beside it, such as a long message, is covered.
class HeldActions extends StatefulWidget {
  const new({
    required this.from,
    required this.item,
    required this.entries,
    required this.more,
    this.bar,
    this.end = false,
    super.key,
  });

  /// The item's place on the screen.
  final Rect from;
  final Widget item;
  final List<HeldRow> entries;

  /// What More always holds.
  final List<HeldRow> more;

  /// The reactions, always right above the item.
  final Widget? bar;

  /// Lines everything up with the item's right edge, for your own messages.
  final bool end;

  @override
  State<HeldActions> createState() => _HeldActionsState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Rect>("from", from))
      ..add(IterableProperty<HeldRow>("entries", entries))
      ..add(IterableProperty<HeldRow>("more", more))
      ..add(FlagProperty("end", value: end, ifTrue: "end"));
  }
}

class _HeldActionsState extends State<HeldActions> {
  bool more = false;

  /// Fewer rows than this are no menu worth keeping clear of the item.
  static const _fewest = 3;

  static double _heightOf(int rows, {bool divider = false}) =>
      menuPadding.vertical +
      rows * MenuRow.height +
      (divider ? MenuDivider.height : 0);

  @override
  Widget build(BuildContext c) {
    final List<HeldRow> entries = widget.entries;
    final space = _HeldSpace(
      MediaQuery.sizeOf(c),
      MediaQuery.viewPaddingOf(c),
      widget.from.top,
      item: widget.from.height,
      bar: widget.bar == null ? null : _HeldSpace.barHeight,
    );
    final double room = math.max(space.above, space.below);
    final int fits = (room - menuPadding.vertical) ~/ MenuRow.height;
    final double unfolded = _heightOf(
      entries.length + 1 + widget.more.length,
      divider: true,
    );
    final bool paged = unfolded > room && fits >= _fewest;
    final int kept = paged
        ? math.min(entries.length, fits - 1)
        : entries.length;
    final List<MenuRow Function({bool first, bool last})> rest = [
      ...entries.skip(kept),
      ...widget.more,
    ];
    final double closed = _heightOf(kept + 1);
    final double open = paged
        ? math.min(
            room,
            math.max(closed, _heightOf(rest.length + 1, divider: true)),
          )
        : unfolded;

    void toggle() => setState(() => more = !more);
    final List<MenuRow> first = [
      for (final (i, e) in entries.take(kept).indexed) e(first: i == 0),
      MenuRow(
        Symbols.more_horiz_rounded,
        "More",
        toggle,
        trailing: paged
            ? Symbols.chevron_right_rounded
            : Symbols.expand_more_rounded,
        turned: !paged && more,
        last: paged || !more,
      ),
    ];
    final List<StatelessWidget> others = [
      const MenuDivider(),
      for (final (i, e) in rest.indexed) e(last: i == rest.length - 1),
    ];
    return _HeldMenu(
      from: widget.from,
      end: widget.end,
      bar: widget.bar,
      item: widget.item,
      heights: (closed: closed, open: open),
      menu: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: paged ? room : double.infinity),
        child: MenuSurface(
          child: paged
              ? AnimatedSize(
                  duration: c.motion,
                  curve: Unfold.curve,
                  alignment: Alignment.topCenter,
                  child: AnimatedSwitcher(
                    duration: c.motion,
                    // As tall as the page coming in.
                    layoutBuilder: (page, old) => Stack(
                      children: [
                        for (final o in old)
                          Positioned(top: 0, left: 0, right: 0, child: o),
                        ?page,
                      ],
                    ),
                    child: Column(
                      key: ValueKey(more),
                      mainAxisSize: MainAxisSize.min,
                      children: more
                          ? [
                              MenuRow(
                                Symbols.arrow_back_rounded,
                                "Back",
                                toggle,
                                first: true,
                              ),
                              ...others,
                            ]
                          : first,
                    ),
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ...first,
                    Unfold(
                      open: more,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: others,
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
    properties.add(DiagnosticsProperty<bool>("more", more));
  }
}

/// The room around a held item whose top is at `from`.
class _HeldSpace {
  new(
    Size screen,
    EdgeInsets padding,
    double from, {
    required double item,
    required double? bar,
  }) : top = padding.top + _margin,
       bottom = math.max(
         padding.top + _margin,
         screen.height - padding.bottom - _margin,
       ) {
    menuBottom = from - gap;
    menuTop = from + item + gap;
    ceiling = top;
    barTop = bar == null
        ? top
        : (menuBottom - bar).clamp(top, math.max(top, bottom - bar)).toDouble();
    if (bar != null) {
      menuBottom = barTop - gap;
      ceiling = barTop + bar + gap;
      menuTop = math.max(menuTop, ceiling);
    }
  }

  static const gap = 8.0;
  static const _margin = 16.0;
  static const barHeight = 48.0;

  /// The part of the screen that anything may use.
  final double top;
  final double bottom;

  late final double barTop;

  /// Where a menu above the item ends, and one below it starts.
  late double menuBottom;
  late double menuTop;

  /// The highest a menu below may rise, which leaves the bar clear.
  late double ceiling;

  double get above => menuBottom - top;
  double get below => bottom - menuTop;
}

class _HeldMenu extends StatelessWidget {
  const new({
    required this.from,
    required this.item,
    required this.menu,
    this.heights,
    this.bar,
    this.end = false,
  });
  final Rect from;
  final Widget item;
  final Widget menu;

  /// The menu's height as it opens, and at its tallest; null for one of a
  /// single size.
  final ({double closed, double open})? heights;
  final Widget? bar;
  final bool end;

  @override
  Widget build(BuildContext c) => Stack(
    children: [
      Positioned.fill(
        child: GestureDetector(
          onTap: () => Navigator.pop(c),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
            child: const ColoredBox(color: menuScrim),
          ),
        ),
      ),
      Positioned.fill(
        child: Material(
          type: MaterialType.transparency,
          child: CustomMultiChildLayout(
            delegate: _HeldLayout(
              from: from,
              end: end,
              padding: MediaQuery.viewPaddingOf(c),
              heights: heights,
            ),
            children: [
              LayoutId(id: _Held.item, child: item),
              if (bar case final bar?) LayoutId(id: _Held.bar, child: bar),
              LayoutId(id: _Held.menu, child: menu),
            ],
          ),
        ),
      ),
    ],
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Rect>("from", from))
      ..add(
        DiagnosticsProperty<({double closed, double open})?>(
          "heights",
          heights,
        ),
      )
      ..add(FlagProperty("end", value: end, ifTrue: "end"));
  }
}

enum _Held { item, bar, menu }

class _HeldLayout extends MultiChildLayoutDelegate {
  new({
    required this.from,
    required this.end,
    required this.padding,
    required this.heights,
  });
  final Rect from;
  final bool end;
  final EdgeInsets padding;
  final ({double closed, double open})? heights;

  @override
  void performLayout(Size size) {
    double left(Size child) => end ? from.right - child.width : from.left;
    double onScreen(Size child) => left(child)
        .clamp(
          _HeldSpace.gap,
          math.max(_HeldSpace.gap, size.width - child.width - _HeldSpace.gap),
        )
        .toDouble();

    final Size item = layoutChild(
      _Held.item,
      BoxConstraints(maxWidth: size.width),
    );
    positionChild(_Held.item, Offset(left(item), from.top));
    final Size? bar = hasChild(_Held.bar)
        ? layoutChild(_Held.bar, BoxConstraints.loose(size))
        : null;
    final space = _HeldSpace(
      size,
      padding,
      from.top,
      item: item.height,
      bar: bar?.height,
    );
    if (bar != null) {
      positionChild(_Held.bar, Offset(onScreen(bar), space.barTop));
    }

    Size layoutMenu(double top) => layoutChild(
      _Held.menu,
      BoxConstraints(
        maxWidth: size.width,
        maxHeight: math.max(0, space.bottom - top),
      ),
    );
    final Size? only = heights == null ? layoutMenu(space.top) : null;
    final double closed = heights?.closed ?? only!.height;
    final double open = heights?.open ?? only!.height;
    final bool goesBelow =
        open <= space.below ||
        open > space.above &&
            (closed <= space.below ||
                closed > space.above && space.below >= space.above);
    final Size menu = only ?? layoutMenu(goesBelow ? space.ceiling : space.top);
    positionChild(
      _Held.menu,
      Offset(
        onScreen(menu),
        goesBelow
            ? math.max(
                space.ceiling,
                math.min(space.menuTop, space.bottom - menu.height),
              )
            : math.max(
                space.top,
                math.min(space.menuBottom, space.bottom) - menu.height,
              ),
      ),
    );
  }

  @override
  bool shouldRelayout(_HeldLayout old) =>
      from != old.from ||
      end != old.end ||
      padding != old.padding ||
      heights != old.heights;
}

/// A held item's menu, in M3's sizes. It scrolls where there is too little room.
class MenuSurface extends StatelessWidget {
  const new({required this.child, super.key});

  /// [MenuRow]s and [MenuDivider]s.
  final Widget child;

  @override
  Widget build(BuildContext c) => Material(
    color: Theme.of(c).colorScheme.surfaceContainerHigh,
    elevation: 3,
    shape: menuShape,
    clipBehavior: Clip.antiAlias,
    child: Container(
      width: 220,
      padding: menuPadding,
      child: SingleChildScrollView(child: child),
    ),
  );
}

class MenuDivider extends StatelessWidget {
  const new({super.key});
  static const height = 9.0;

  @override
  Widget build(BuildContext c) => Divider(
    height: height,
    thickness: 1,
    indent: 12,
    endIndent: 12,
    color: Theme.of(c).colorScheme.outlineVariant,
  );
}

class MenuRow extends StatelessWidget {
  const new(
    this.icon,
    this.label,
    this.onTap, {
    this.trailing,
    this.turned = false,
    this.danger = false,
    this.done = false,
    this.onHold,
    this.first = false,
    this.last = false,
    super.key,
  });

  /// The highlight is 4 dp shorter.
  static const height = 48.0;
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final IconData? trailing;

  /// Turns [trailing] over, in step with the [Unfold] it opened.
  final bool turned;
  final bool danger;
  final bool done;
  final VoidCallback? onHold;

  /// Whether this row starts or ends its menu, whose corners it follows.
  final bool first;
  final bool last;

  @override
  Widget build(BuildContext c) {
    final ColorScheme s = Theme.of(c).colorScheme;
    final Color fg = danger
        ? s.error
        : done
        ? s.onPrimaryContainer
        : s.onSurface;
    final BorderRadius radius = menuItemRadius(first: first, last: last);
    // Rows without a wired action yet stay visible, at disabled opacity.
    return Opacity(
      opacity: onTap == null ? .38 : 1,
      child: GestureDetector(
        // Takes a tap in the gap between two highlights.
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: InkWell(
            onTap: onTap,
            onLongPress: onHold,
            borderRadius: radius,
            child: Ink(
              height: height - 4,
              decoration: BoxDecoration(
                color: done ? s.primaryContainer : null,
                borderRadius: radius,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  spacing: 8,
                  children: [
                    Icon(
                      icon,
                      size: 20,
                      color: danger
                          ? s.error
                          : done
                          ? s.onPrimaryContainer
                          : s.onSurfaceVariant,
                    ),
                    Expanded(
                      child: Text(
                        label,
                        style: type(
                          14,
                          FontWeight.w400,
                          fg,
                        ).copyWith(height: 20 / 14),
                      ),
                    ),
                    if (trailing != null)
                      AnimatedRotation(
                        turns: turned ? .5 : 0,
                        duration: c.motion,
                        curve: Unfold.curve,
                        child: Icon(
                          trailing,
                          size: 20,
                          color: s.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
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
      ..add(DiagnosticsProperty<IconData>("icon", icon))
      ..add(DiagnosticsProperty<String>("label", label))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onTap", onTap))
      ..add(DiagnosticsProperty<IconData?>("trailing", trailing))
      ..add(FlagProperty("turned", value: turned, ifTrue: "turned"))
      ..add(DiagnosticsProperty<bool>("danger", danger))
      ..add(DiagnosticsProperty<bool>("done", done))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onHold", onHold))
      ..add(FlagProperty("first", value: first, ifTrue: "first"))
      ..add(FlagProperty("last", value: last, ifTrue: "last"));
  }
}
