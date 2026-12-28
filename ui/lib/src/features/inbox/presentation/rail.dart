part of "inbox_page.dart";

/// What the panel over the chat holds.
enum RailPanel { find, create, contacts }

/// The rail's width.
const railWidth = 72.0;

/// A face's square, and from one to the next.
const _railFace = 44.0;
const _railStep = 48.0;

/// The hairline between the pins and the latest chats, with its margins.
const _railGap = 16.0;

/// How many pins the rail shows before they are expanded, as the grid does.
const _railPins = 6;

/// The inbox of a computer's window too narrow for the sidebar: search, the
/// pins and the latest chats as faces, New chat, Contacts and the account, in
/// a column beside the chat. Everything else is in a panel that opens over the chat.
///
/// It fills the window, over the chat, and takes only what lands on it.
class InboxRail extends StatelessWidget {
  const new({required this.panel, required this.pages, super.key});

  /// The panel that is open, if any.
  final ValueNotifier<RailPanel?> panel;

  /// The panel's own pages.
  final GlobalKey<NavigatorState> pages;

  @override
  Widget build(BuildContext context) => ProviderScope(
    overrides: [
      inboxStartProvider.overrideWithValue((tab: "Chats", panel: false)),
    ],
    child: _Rail(panel: panel, pages: pages),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<ValueNotifier<RailPanel?>>("panel", panel))
      ..add(DiagnosticsProperty<GlobalKey<NavigatorState>>("pages", pages));
  }
}

@Dependencies([inboxView, InboxActions])
class _Rail extends HookConsumerWidget {
  const new({required this.panel, required this.pages});
  final ValueNotifier<RailPanel?> panel;
  final GlobalKey<NavigatorState> pages;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    ref.listen(inboxActionsProvider, (_, _) {});
    final IList<String> pinned = ref.watch(
      inboxViewProvider.select((v) => v.pinIds),
    );
    final IList<String> latest = ref.watch(
      inboxViewProvider.select((v) => v.visible),
    );
    final bool expanded = ref.watch(
      controlProvider(session).select((p) => p.value("pins.expanded", false)),
    );
    final List<String> pins = [...expanded ? pinned : pinned.take(_railPins)];
    final String? open = _openChatId(c, ref);
    final RailPanel? shown = useValueListenable(panel);
    // The face under the pointer or the focus, and where its middle is.
    final ValueNotifier<(String, double)?> card = useState<(String, double)?>(
      null,
    );
    final ColorScheme cs = Theme.of(c).colorScheme;

    void toggle(RailPanel to) => panel.value = panel.value == to ? null : to;

    return LayoutBuilder(
      builder: (c, box) {
        // The rail less its margins, search, New chat, Contacts and the
        // account.
        final double room = box.maxHeight - 16 - 40 - 8 - 40 - 48 - 48;
        final int slots = math.max(
          1,
          ((room - pins.length * _railStep - _railGap) / _railStep).floor(),
        );
        // An open chat that is not among them takes the last place, so the
        // others stay put.
        final List<String> chats = [...latest.take(slots)];
        if (open != null && !pins.contains(open) && !chats.contains(open)) {
          if (chats.length == slots) chats.removeLast();
          chats.add(open);
        }
        final double divider = pins.isEmpty ? 0 : _railGap;
        final Map<String, double> tops = {
          for (final (i, id) in pins.indexed) id: i * _railStep,
          for (final (i, id) in chats.indexed)
            id: pins.length * _railStep + divider + i * _railStep,
        };
        // Those past the end wait there unseen, so one that rises, and the
        // one it pushes out, move with the rest.
        for (final (i, id) in latest.skip(slots).take(slots).indexed) {
          tops.putIfAbsent(
            id,
            () => pins.length * _railStep + divider + (slots + i) * _railStep,
          );
        }
        final ISet<String> seen = {...pins, ...chats}.lock;
        // A click here is not one outside the message field, which keeps the
        // focus.
        return TextFieldTapRegion(
          child: Stack(
            children: [
              _RailPanelHost(panel: panel, pages: pages, width: box.maxWidth),
              PositionedDirectional(
                start: 0,
                top: 0,
                bottom: 0,
                width: railWidth,
                child: Material(
                  color: cs.surfaceContainerLow,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      children: [
                        _FindButton(
                          seen: seen,
                          open: shown == RailPanel.find,
                          onPressed: () => toggle(RailPanel.find),
                        ),
                        const SizedBox(height: 8),
                        Expanded(
                          child: SingleChildScrollView(
                            child: SizedBox(
                              width: railWidth,
                              height: math.max(
                                0,
                                (pins.length + chats.length) * _railStep +
                                    divider,
                              ),
                              child: Stack(
                                children: [
                                  if (pins.isNotEmpty && chats.isNotEmpty)
                                    Positioned(
                                      left: 20,
                                      right: 20,
                                      top: pins.length * _railStep + 5,
                                      height: 1,
                                      child: ColoredBox(
                                        color: cs.outlineVariant,
                                      ),
                                    ),
                                  for (final MapEntry(key: id, value: top)
                                      in tops.entries)
                                    AnimatedPositioned(
                                      key: ValueKey("face $id"),
                                      duration: c.motion,
                                      curve: swift,
                                      left: (railWidth - _railFace) / 2,
                                      top: top,
                                      width: _railFace,
                                      height: _railFace,
                                      child: _RailFace(
                                        id: id,
                                        selected: id == open,
                                        shown: seen.contains(id),
                                        pinned: pins.contains(id),
                                        onCard: (middle) => middle == null
                                            ? card.value?.$1 == id
                                                  ? card.value = null
                                                  : null
                                            : card.value = (id, middle),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: "New chat",
                          isSelected: shown == RailPanel.create,
                          onPressed: () => toggle(RailPanel.create),
                          constraints: const BoxConstraints.tightFor(
                            width: 40,
                            height: 40,
                          ),
                          padding: EdgeInsets.zero,
                          icon: const Icon(Symbols.add_rounded),
                        ),
                        IconButton(
                          tooltip: "Contacts",
                          isSelected: shown == RailPanel.contacts,
                          onPressed: () => toggle(RailPanel.contacts),
                          constraints: const BoxConstraints.tightFor(
                            width: 48,
                            height: 48,
                          ),
                          padding: EdgeInsets.zero,
                          icon: const Icon(Symbols.contacts_rounded),
                        ),
                        AccountButton(
                          onPressed: () {
                            panel.value = null;
                            c.openSettings(settingsPage());
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (card.value case (final id, final middle)
                  when shown == null && seen.contains(id))
                PositionedDirectional(
                  start: railWidth,
                  top: middle,
                  child: FractionalTranslation(
                    translation: const Offset(0, -.5),
                    child: IgnorePointer(child: _RailCard(id: id)),
                  ),
                ),
              _RailKeys(
                panel: panel,
                ids: [...pins, ...chats].lock,
                open: open,
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<ValueNotifier<RailPanel?>>("panel", panel))
      ..add(DiagnosticsProperty<GlobalKey<NavigatorState>>("pages", pages));
  }
}

/// Ctrl+K, or Command+K on a Mac, opens and closes the panel, and Alt with an
/// arrow steps through the rail's chats, wherever the focus is.
@Dependencies([inboxView])
class _RailKeys extends HookConsumerWidget {
  const new({required this.panel, required this.ids, required this.open});
  final ValueNotifier<RailPanel?> panel;
  final IList<String> ids;
  final String? open;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    @Dependencies([inboxView])
    bool press(KeyEvent key) {
      // Not from under Settings, a photo or a dialog.
      if (key is KeyUpEvent || !(ModalRoute.of(c)?.isCurrent ?? true)) {
        return false;
      }
      final bool mac = switch (Theme.of(c).platform) {
        TargetPlatform.macOS => true,
        _ => false,
      };
      if (key is KeyDownEvent &&
          SingleActivator(
            LogicalKeyboardKey.keyK,
            control: !mac,
            meta: mac,
          ).accepts(key, HardwareKeyboard.instance)) {
        panel.value = panel.value == RailPanel.find ? null : RailPanel.find;
        return true;
      }
      for (final (LogicalKeyboardKey arrow, int by) in [
        (LogicalKeyboardKey.arrowDown, 1),
        (LogicalKeyboardKey.arrowUp, -1),
      ]) {
        if (!SingleActivator(
              arrow,
              alt: true,
            ).accepts(key, HardwareKeyboard.instance) ||
            ids.isEmpty) {
          continue;
        }
        final int at = open == null ? -1 : ids.indexOf(open!);
        final String id =
            ids[at < 0
                ? (by > 0 ? 0 : ids.length - 1)
                : (at + by) % ids.length];
        if (_railPerson(ref, id) case final person?) {
          openChat(c, person.$1, room: person.$2?.full.latest.roomId);
        }
        return true;
      }
      return false;
    }

    final ObjectRef<bool Function(KeyEvent)> latest = useRef(press)
      ..value = press;
    // The handler reads the rail as it is when a key comes.
    useEffect(() {
      bool handler(KeyEvent key) => latest.value(key);
      HardwareKeyboard.instance.addHandler(handler);
      return () => HardwareKeyboard.instance.removeHandler(handler);
      // ignore_keys: latest
    }, const []);
    return const SizedBox.shrink();
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<ValueNotifier<RailPanel?>>("panel", panel))
      ..add(IterableProperty<String>("ids", ids))
      ..add(StringProperty("open", open));
  }
}

/// Who [id] is and their chat, which a contact without one and an open chat
/// that Chats does not list, such as a channel, do not have.
@Dependencies([inboxView])
(Contact, InboxEntry?)? _railPerson(WidgetRef ref, String id) {
  final InboxView view = ref.read(inboxViewProvider);
  if (view.pins[id] case final pin?) return (pin.person, pin.entry);
  if (view.entries[id] case final entry?) return (entry.person, entry);
  final Contact? person = ref
      .read(contactsProvider(ref.read(currentSessionProvider)))
      .value
      ?.where((p) => p.id == id)
      .firstOrNull;
  return person == null ? null : (person, null);
}

/// The way to every chat that is not on the rail, with how many of those are
/// unread. The rail lists no channels or agents, so this is also where the
/// dots of those tabs show while the panel that has the tab is closed.
@Dependencies([inboxView])
class _FindButton extends ConsumerWidget {
  const new({required this.seen, required this.open, required this.onPressed});
  final ISet<String> seen;
  final bool open;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final int unread = ref.watch(
      inboxViewProvider.select(
        (v) => v.entries.values
            .where((e) => e.row.unread > 0 && !seen.contains(e.person.id))
            .length,
      ),
    );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        IconButton(
          tooltip: "Find a chat",
          isSelected: open,
          onPressed: onPressed,
          constraints: const BoxConstraints.tightFor(width: 40, height: 40),
          padding: EdgeInsets.zero,
          icon: const Icon(Symbols.search_rounded),
        ),
        // Across from the count, so both can show.
        const PositionedDirectional(
          top: 4,
          start: 4,
          child: IgnorePointer(
            child: _TabDot(tab: "Channels", label: "Unread in Channels"),
          ),
        ),
        const PositionedDirectional(
          bottom: 4,
          start: 4,
          child: IgnorePointer(
            child: _TabDot(tab: "Agents", label: "Unread in Agents"),
          ),
        ),
        if (unread > 0)
          PositionedDirectional(
            top: -2,
            end: -6,
            child: IgnorePointer(
              child: Semantics(
                label: "$unread more unread",
                excludeSemantics: true,
                child: _Count(unread),
              ),
            ),
          ),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IterableProperty<String>("seen", seen))
      ..add(FlagProperty("open", value: open, ifTrue: "open"))
      ..add(ObjectFlagProperty<VoidCallback>.has("onPressed", onPressed));
  }
}

/// One chat on the rail: a face in a square, which the open chat fills.
@Dependencies([inboxView, InboxActions])
class _RailFace extends HookConsumerWidget {
  const new({
    required this.id,
    required this.selected,
    required this.shown,
    required this.pinned,
    required this.onCard,
  });
  final String id;
  final bool selected;

  /// Whether there is room for it. It waits past the end otherwise.
  final bool shown;
  final bool pinned;

  /// Shows its card, level with the given middle, or puts it away.
  final ValueChanged<double?> onCard;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    // Built again when the chat changes, whichever list it is in.
    ref
      ..watch(inboxViewProvider.select((v) => (v.pins[id], v.entries[id])))
      ..watch(contactsProvider(ref.watch(currentSessionProvider)));
    final (Contact, InboxEntry?)? who = _railPerson(ref, id);
    if (who == null) return const SizedBox.shrink();
    final (Contact person, InboxEntry? entry) = who;
    final int unread = entry?.full.unread ?? 0;
    final ColorScheme cs = Theme.of(c).colorScheme;

    void point({required bool on}) {
      if (!on) return onCard(null);
      final box = c.findRenderObject()! as RenderBox;
      final rail =
          c
                  .findAncestorStateOfType<ScaffoldState>()!
                  .context
                  .findRenderObject()!
              as RenderBox;
      onCard(
        box.localToGlobal(box.size.center(Offset.zero), ancestor: rail).dy,
      );
    }

    final Widget tile = PinDrag(
      id: id,
      enabled: pinned,
      selected: selected,
      selectedFill: cs.secondaryContainer,
      radius: 12,
      onMove: (id, target) =>
          unawaited(ref.read(inboxActionsProvider.notifier).move(id, target)),
      onDrag: (_) {},
      onMenu: (at, pointer) {
        if (entry == null) return;
        onCard(null);
        unawaited(
          _openMenu(
            at,
            ref,
            entry,
            _liftedPin(ref, entry),
            pointer: pointer,
            row: false,
          ),
        );
      },
      onOpen: () {
        // The card has said who it is.
        onCard(null);
        entry != null
            ? _open(c, ref, entry)
            : person.routes.isEmpty
            ? unawaited(openContactProfile(c, person))
            : openChat(c, person);
      },
      child: Center(
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            GhostRowEffect(
              contact: person,
              radius: 18,
              child: Avatar(
                person,
                size: 36,
                active: entry?.full.latest.roomId,
                unread: unread,
              ),
            ),
            if (unread > 0)
              Positioned(top: -4, right: -4, child: _Count(unread))
            else
              Positioned(
                top: -4,
                right: -4,
                child: ReadWaitingMark(contact: person, onPhoto: true),
              ),
          ],
        ),
      ),
    );
    return AnimatedOpacity(
      opacity: shown ? 1 : 0,
      duration: c.motion,
      curve: swift,
      child: IgnorePointer(
        ignoring: !shown,
        child: ExcludeFocus(
          excluding: !shown,
          child: ExcludeSemantics(
            excluding: !shown,
            child: Semantics(
              label: unread > 0
                  ? "${person.name}, $unread unread"
                  : person.name,
              child: MouseRegion(
                onEnter: (_) => point(on: true),
                onExit: (_) => point(on: false),
                child: Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onFocusChange: (on) => point(on: on),
                  child: tile,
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
      ..add(StringProperty("id", id))
      ..add(FlagProperty("selected", value: selected, ifTrue: "selected"))
      ..add(FlagProperty("shown", value: shown, ifFalse: "waiting"))
      ..add(FlagProperty("pinned", value: pinned, ifTrue: "pinned"))
      ..add(ObjectFlagProperty<ValueChanged<double?>>.has("onCard", onCard));
  }
}

/// Who a face is and what they last said, beside it.
@Dependencies([inboxView, InboxActions])
class _RailCard extends ConsumerWidget {
  const new({required this.id});
  final String id;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    ref.watch(inboxViewProvider.select((v) => (v.pins[id], v.entries[id])));
    final (Contact, InboxEntry?)? who = _railPerson(ref, id);
    if (who == null) return const SizedBox.shrink();
    final (Contact person, InboxEntry? entry) = who;
    final ColorScheme cs = Theme.of(c).colorScheme;
    return Material(
      color: cs.surfaceContainerHighest,
      elevation: 3,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        constraints: BoxConstraints(maxWidth: entry == null ? 240 : 256),
        width: entry == null ? null : 256,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: entry == null
            ? Text(person.name, style: type(14, FontWeight.w600, cs.onSurface))
            : _RowText(
                roomId: entry.full.latest.roomId,
                contact: person,
                time: entry.full.latest.time,
                preview: _preview(
                  entry.full,
                  ref
                      .watch(roomMapProvider(ref.watch(currentSessionProvider)))
                      .value?[entry.full.latest.roomId],
                ),
                media: entry.full.latest.media,
                unread: entry.full.unread,
                delivery: entry.full.latest.delivery,
                failed: ref.watch(inboxActionsProvider) == id,
              ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("id", id));
  }
}

/// The panel over the chat, which leaves the chat where it was: a click
/// beside it, Esc or a chat picked in it closes it, and the focus goes back
/// to what had it.
class _RailPanelHost extends HookConsumerWidget {
  const new({required this.panel, required this.pages, required this.width});
  final ValueNotifier<RailPanel?> panel;
  final GlobalKey<NavigatorState> pages;

  /// The window's.
  final double width;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    // What it holds, kept while it fades away.
    final ValueNotifier<RailPanel?> held = useState(panel.value);
    final AnimationController open = useAnimationController(
      initialValue: panel.value == null ? 0 : 1,
    );
    final ObjectRef<FocusNode?> before = useRef<FocusNode?>(null);
    useEffect(() {
      void sync() {
        final RailPanel? now = panel.value;
        if (now != null) {
          if (held.value == null) before.value = primaryFocus;
          held.value = now;
          open.animateTo(1, duration: c.motion, curve: swift);
          return;
        }
        if (before.value case final node? when node.context != null) {
          node.requestFocus();
        }
        before.value = null;
        unawaited(
          open.animateTo(0, duration: c.motion, curve: swift).then((_) {
            if (c.mounted && panel.value == null) held.value = null;
          }),
        );
      }

      panel.addListener(sync);
      return () => panel.removeListener(sync);
      // ignore_keys: held.value
    }, [panel]);
    final live = useValueListenable(panel) != null;
    final RailPanel? now = held.value;
    if (now == null) return const SizedBox.shrink();
    final ThemeData base = Theme.of(c);
    final Color fill = base.colorScheme.surfaceContainer;
    return Positioned.fill(
      child: IgnorePointer(
        ignoring: !live,
        child: ExcludeFocus(
          excluding: !live,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTapDown: (_) => panel.value = null,
                  onSecondaryTapDown: (_) => panel.value = null,
                ),
              ),
              PositionedDirectional(
                start: railWidth + 4,
                top: 8,
                bottom: 8,
                width: math.min(320, width - railWidth - 12),
                child: FadeTransition(
                  opacity: open,
                  child: SlideTransition(
                    position: open.drive(
                      Tween(begin: const Offset(-.04, 0), end: Offset.zero),
                    ),
                    textDirection: Directionality.of(c),
                    child: Theme(
                      data: base.copyWith(
                        scaffoldBackgroundColor: fill,
                        appBarTheme: base.appBarTheme.copyWith(
                          backgroundColor: fill,
                        ),
                      ),
                      child: Material(
                        color: fill,
                        elevation: 6,
                        borderRadius: BorderRadius.circular(16),
                        clipBehavior: Clip.antiAlias,
                        child: Navigator(
                          key: pages,
                          pages: [
                            MaterialPage<void>(
                              key: ValueKey(now),
                              child: switch (now) {
                                RailPanel.find => const Inbox(panel: true),
                                RailPanel.create => _newChat(c, ref),
                                RailPanel.contacts => _contacts,
                              },
                            ),
                          ],
                          onDidRemovePage: (_) {},
                        ),
                      ),
                    ),
                  ),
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
      ..add(DiagnosticsProperty<ValueNotifier<RailPanel?>>("panel", panel))
      ..add(DiagnosticsProperty<GlobalKey<NavigatorState>>("pages", pages))
      ..add(DoubleProperty("width", width));
  }
}
