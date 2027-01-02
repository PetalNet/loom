part of "inbox_page.dart";

/// What the search bar says while empty, which the thread bar paints.
const _searchHint = "Search conversations";

/// Search (stock1, 3 search pill): one 48 dp pill holding back, the field and
/// Contacts. The [_ThreadBar] over it paints Back's arrow and the hint, and has
/// the account button. The panel beside the rail has none of the buttons: it
/// has no page to go back to, and the rail has the others.
@Dependencies([inboxView, InboxFilters])
class _SearchBar extends ConsumerWidget {
  const new({
    required this.focus,
    required this.onQuery,
    this.autofocus = true,
    this.onBack,
  });
  final FocusNode focus;

  /// Whether the field takes the focus, and so the keyboard, as it appears.
  final bool autofocus;
  final ValueChanged<String> onQuery;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    return Container(
      margin: EdgeInsets.fromLTRB(12, 10 + MediaQuery.paddingOf(c).top, 12, 10),
      height: 48,
      decoration: BoxDecoration(
        color: Theme.of(c).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        children: [
          if (onBack == null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 13),
              child: Icon(Symbols.search_rounded, size: 22, color: c.muted),
            )
          else
            IconButton(
              tooltip: "Back",
              onPressed: onBack,
              icon: const SizedBox.square(dimension: 22),
            ),
          Expanded(
            child: TextField(
              focusNode: focus,
              autofocus: autofocus,
              onChanged: (v) => onQuery(v.trim()),
              // Enter opens the best match, as it does in any finder.
              onSubmitted: !c.canHover
                  ? null
                  : (_) {
                      final InboxView view = ref.read(inboxViewProvider);
                      if (ref.read(inboxFiltersProvider).query.isEmpty ||
                          view.visible.isEmpty) {
                        focus.requestFocus();
                      } else {
                        _open(c, ref, view.entries[view.visible.first]!);
                      }
                    },
              style: type(
                16,
                FontWeight.w400,
                Theme.of(c).colorScheme.onSurface,
              ),
              decoration: InputDecoration(
                hintText: _searchHint,
                // Still there to be read out.
                hintStyle: onBack == null
                    ? null
                    : const TextStyle(color: Color(0x00000000)),
                hintMaxLines: 1,
                filled: false,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
              ),
            ),
          ),
          if (onBack != null) ...[
            IconButton(
              tooltip: "Contacts",
              constraints: const BoxConstraints.tightFor(width: 48, height: 48),
              onPressed: () => unawaited(c.openPage<void>(_contacts)),
              icon: const Icon(Symbols.contacts_rounded, size: 22),
            ),
            // The account button's place.
            const SizedBox(width: 48),
          ] else
            const SizedBox(width: 12),
        ],
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<FocusNode>("focus", focus))
      ..add(DiagnosticsProperty<bool>("autofocus", autofocus))
      ..add(ObjectFlagProperty<ValueChanged<String>>.has("onQuery", onQuery))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onBack", onBack));
  }
}

/// The first row of Chats and Channels, which scrolls with the rest. The panel
/// beside the rail has the view switcher and invite count here (#242).
/// Everywhere else [_ThreadBar] / [_ThreadSpace] above the list owns both.
@Dependencies([inboxView, InboxFilters])
class _ListHeader extends ConsumerWidget {
  const new({required this.onView});

  /// Shows another view of Chats.
  final ValueChanged<ChatsView> onView;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final (:bool chats, :bool panel) = ref.watch(
      inboxFiltersProvider.select((f) => (chats: f.chats, panel: f.panel)),
    );
    if (!panel) return const SizedBox.shrink();
    final bool loaded = ref.watch(
      inboxViewProvider.select((v) => v.rooms.hasValue),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(_gutter, 6, _gutter, 0),
      child: chats && loaded
          ? _ViewHeading(onView: onView)
          : const SizedBox.shrink(),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(
      ObjectFlagProperty<ValueChanged<ChatsView>>.has("onView", onView),
    );
  }
}

/// Whether at least half the height of [line] is in view where it [scroll]s.
bool _inView(BuildContext? line, ScrollPosition? scroll) {
  final RenderObject? box = line?.findRenderObject();
  final RenderObject? view = scroll?.context.notificationContext
      ?.findRenderObject();
  if (box is! RenderBox || !box.hasSize || !box.attached) return false;
  if (view is! RenderBox || !view.hasSize) return false;
  final Rect at = box.localToGlobal(Offset.zero, ancestor: view) & box.size;
  final Rect seen = at.intersect(Offset.zero & view.size);
  return seen.width > 0 && seen.height >= at.height / 2;
}

/// Says once, at the head of Chats, that chats left it by themselves (#42),
/// and how to have one back.
class _MovedNotice extends HookConsumerWidget {
  const new();

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final ChannelsNoticeProvider notice = channelsNoticeProvider(
      ref.watch(currentSessionProvider),
    );
    final bool open = ref.watch(notice);
    // Once it has been on the screen, a restart does not bring it back. It is
    // built under an open chat too, and when it is scrolled away.
    final bool front =
        open &&
        (ModalRoute.isCurrentOf(c) ?? true) &&
        TickerMode.valuesOf(c).enabled;
    final ScrollPosition? scroll = Scrollable.maybeOf(c)?.position;
    final GlobalKey line = useMemoized(GlobalKey.new);
    final bool awake = ref.watch(screenVisibleProvider);
    final ObjectRef<bool> previous = useRef(open);
    final Duration motion = c.motion;
    useEffect(() {
      final bool opening = !previous.value && open;
      previous.value = open;
      if (!front || !awake) return null;
      var done = false;
      Timer? opened;
      void look() {
        if (done ||
            (opened?.isActive ?? false) ||
            !ref.read(screenVisibleProvider) ||
            !_inView(line.currentContext, scroll)) {
          return;
        }
        done = true;
        ref.read(notice.notifier).shown();
      }

      // A scroll is told of before the list has moved.
      void moved() =>
          WidgetsBinding.instance.addPostFrameCallback((_) => look());

      // Only a closed-to-open transition animates. A notice that was
      // already open while hidden can be checked on the first visible frame.
      if (opening && motion != Duration.zero) {
        opened = Timer(motion, look);
      } else {
        moved();
      }
      scroll?.addListener(moved);
      return () {
        done = true;
        opened?.cancel();
        scroll?.removeListener(moved);
      };
    }, [front, awake, scroll, notice, motion, open]);
    final ColorScheme s = Theme.of(c).colorScheme;
    return Unfold(
      open: open,
      child: Padding(
        key: line,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Material(
          color: s.secondaryContainer,
          // A stadium while the text fits one line.
          borderRadius: BorderRadius.circular(28),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
            child: Row(
              spacing: 10,
              children: [
                Icon(
                  Symbols.tag_rounded,
                  size: 20,
                  color: s.onSecondaryContainer,
                ),
                Expanded(
                  child: Text(
                    "Some chats are in Channels now. ${c.hold} one to move it back.",
                    style: type(14, FontWeight.w500, s.onSecondaryContainer),
                  ),
                ),
                IconButton(
                  tooltip: "Dismiss",
                  color: s.onSecondaryContainer,
                  onPressed: () => ref.read(notice.notifier).dismiss(),
                  icon: const Icon(Symbols.close_rounded, size: 20),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The toolbar's two windows, at the head of the panel beside the rail.
class _PanelTabs extends StatelessWidget {
  const new({required this.tab, required this.onSelect, required this.agents});
  final String tab;
  final bool agents;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext c) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Align(
      alignment: AlignmentDirectional.centerStart,
      child: Wrap(
        spacing: 8,
        children: [
          for (final t in _Toolbar.tabs.skip(1))
            if (agents || t != "Agents")
              ChoiceChip(
                label: t != "Chats"
                    ? Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Text(t),
                          // In the chip's own padding, past the word.
                          PositionedDirectional(
                            top: -2,
                            end: -10,
                            child: _TabDot(tab: t),
                          ),
                        ],
                      )
                    : Text(t),
                selected: tab == t,
                showCheckmark: false,
                side: BorderSide.none,
                shape: const StadiumBorder(),
                backgroundColor: Theme.of(c).colorScheme.surfaceContainerHigh,
                selectedColor: Theme.of(c).colorScheme.secondaryContainer,
                onSelected: (_) => onSelect(t),
              ),
        ],
      ),
    ),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("tab", tab))
      ..add(FlagProperty("agents", value: agents, ifTrue: "agents"))
      ..add(ObjectFlagProperty<ValueChanged<String>>.has("onSelect", onSelect));
  }
}

/// What a chip of Search narrows it to.
typedef _Narrow = ({String folder, String? account});

/// Search's logins, each with its chip name, in room order.
class _AccountChips extends ConsumerWidget {
  const new({required this.narrow, required this.onNarrow});
  final _Narrow narrow;
  final ValueChanged<_Narrow> onNarrow;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final Map<String, RoomSummary> rooms =
        ref.watch(roomMapProvider(session)).value ?? const {};
    final (:String folder, :String? account) = narrow;
    final IList<({String name, Network network, String scope})> accounts = ref
        .watch(
          controlProvider(session).select((p) {
            final owners = <String, Network>{
              for (final r in rooms.values)
                // A bridge bot's chat sits in the Matrix account whatever
                // it bridges.
                if (p.account(r.id) case final String owner)
                  owner: p.scopeNetwork(owner) ?? networkOf(r.network),
            };
            // Logins on two or more networks of a merge are one chip.
            final merges = <int, Set<Network>>{};
            for (final Network n in owners.values) {
              if (mergeOf(p, n) case final int id) (merges[id] ??= {}).add(n);
            }
            final chips = <String, ({String name, Network network})>{};
            for (final MapEntry(:key, :value) in owners.entries) {
              final int? id = mergeOf(p, value);
              if (id != null && merges[id]!.length > 1) {
                chips[mergeScope(id)] = (
                  name: mergeName(p, id),
                  network: value,
                );
              } else {
                chips[key] = (name: p.scopeName(key, value), network: value);
              }
            }
            return [
              for (final MapEntry(:key, :value) in chips.entries)
                (scope: key, network: value.network, name: value.name),
            ].lock;
          }),
        );
    if (accounts.isEmpty) return const SizedBox.shrink();
    final IMap<int, ISet<Network>> merged = ref.watch(
      controlProvider(session).select(networkMerges),
    );
    final IMap<int, String> icons = ref.watch(
      controlProvider(session).select(
        (p) => IMap({
          for (final int id in networkMerges(p).keys) id: mergeIcon(p, id),
        }),
      ),
    );
    return SizedBox(
      height: 52,
      child: SideScroll(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            for (final x in accounts)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: FilterChip(
                  label: switch (filteredMerge(x.scope)) {
                    final int id => Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 8,
                      children: [
                        MergeMark(
                          networks: merged[id] ?? [x.network],
                          icon: icons[id] ?? "",
                        ),
                        Text(x.name),
                      ],
                    ),
                    null => Text(x.name),
                  },
                  avatar: filteredMerge(x.scope) != null
                      ? null
                      : AccountMark(
                          network: x.network,
                          scope: x.scope,
                          size: 20,
                        ),
                  selected: account == x.scope,
                  onSelected: (on) =>
                      onNarrow((folder: folder, account: on ? x.scope : null)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<_Narrow>("narrow", narrow))
      ..add(
        ObjectFlagProperty<ValueChanged<_Narrow>>.has("onNarrow", onNarrow),
      );
  }
}

/// Search's folders.
class _FolderChips extends StatelessWidget {
  const new({required this.narrow, required this.onNarrow});
  final _Narrow narrow;
  final ValueChanged<_Narrow> onNarrow;

  @override
  Widget build(BuildContext c) => Wrap(
    spacing: 8,
    children: [
      // Archive and Low priority are views of Chats (#242); a search
      // covers them.
      for (final f in ["All", "Bridges"])
        // Segmented like stock3's choices: tonal
        // stadiums, no outlines.
        ChoiceChip(
          label: Text(f),
          selected: narrow.folder == f,
          showCheckmark: false,
          side: BorderSide.none,
          shape: const StadiumBorder(),
          backgroundColor: Theme.of(c).colorScheme.surfaceContainerHigh,
          selectedColor: Theme.of(c).colorScheme.secondaryContainer,
          onSelected: (_) => onNarrow((folder: f, account: narrow.account)),
        ),
    ],
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<_Narrow>("narrow", narrow))
      ..add(
        ObjectFlagProperty<ValueChanged<_Narrow>>.has("onNarrow", onNarrow),
      );
  }
}

/// The page of the inbox's current tab.
@Dependencies([inboxView, InboxFilters, InboxPicks, InboxActions])
class _InboxList extends HookConsumerWidget {
  const new({required this.scroll, required this.stuck, required this.onView});
  final ScrollController scroll;

  /// How far the list has gone under what is above it, from 0 to 1.
  final ValueListenable<double> stuck;

  /// Shows another view of Chats.
  final ValueChanged<ChatsView> onView;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final InboxFilter filter = ref.watch(inboxFiltersProvider);
    final InboxFilter(
      :bool searching,
      :bool channels,
      :bool agents,
      :bool panel,
    ) = filter;
    final (
      :bool loaded,
      :IList<String> visible,
      :bool pins,
      :bool waiting,
      :IList<String> archived,
    ) = ref.watch(
      inboxViewProvider.select(
        (v) => (
          loaded: v.rooms.hasValue,
          visible: v.visible,
          pins: v.pinIds.isNotEmpty,
          waiting: v.waiting.isNotEmpty,
          archived: v.archived,
        ),
      ),
    );
    // Another tab, view, search or login is another list: only a change of
    // the same one moves its rows and pins (#390).
    final Object scope = (loaded, filter);
    // A chip of Search lights up at once, and what is under the chips changes
    // while it does not show. Typing changes it as it is.
    final FadeSwap swap = useFadeSwap();
    final ValueNotifier<_Narrow?> picked = useState<_Narrow?>(null);
    ref.listen(inboxFiltersProvider.select((f) => f.tab), (_, _) {
      swap.cancel();
      picked.value = null;
    });
    final _Narrow narrow =
        picked.value ?? (folder: filter.folder, account: filter.account);
    @Dependencies([InboxFilters])
    void onNarrow(_Narrow to) {
      picked.value = to;
      swap.run(c, () {
        picked.value = null;
        ref.read(inboxFiltersProvider.notifier)
          ..folder(to.folder)
          ..account(to.account);
      });
    }

    return UnfadedScrollbar(
      controller: scroll,
      child: Stack(
        children: [
          CustomScrollView(
            controller: scroll,
            scrollBehavior: UnfadedScrollbar.none(c),
            slivers: [
              if (searching) ...[
                SliverToBoxAdapter(
                  child: _AccountChips(narrow: narrow, onNarrow: onNarrow),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: _FolderChips(narrow: narrow, onNarrow: onNarrow),
                  ),
                ),
              ] else ...[
                SliverToBoxAdapter(child: _ListHeader(onView: onView)),
                const SliverToBoxAdapter(child: NewVersionBar()),
                if (ref.watch(currentSessionProvider) case final LiveSession live)
                  SliverToBoxAdapter(child: UpdateNotice(key: ValueKey(live.userId()))),
                if (filter.chats)
                  const SliverToBoxAdapter(child: _MovedNotice()),
              ],
              if (!channels && !agents)
                SliverFadeTransition(
                  opacity: swap.shown,
                  sliver: _PinGrid(scope: scope),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 12)),
              if (!searching)
                const SliverToBoxAdapter(child: HistoryProgress()),
              if (channels && visible.isEmpty && !waiting)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: _EmptyInbox(),
                )
              else if (channels)
                const _ChannelsView()
              else if (agents && visible.isNotEmpty)
                const _AgentMissions()
              else
                SliverFadeTransition(
                  opacity: swap.shown,
                  sliver: MovingRows(
                    ids: visible.unlockView,
                    scope: scope,
                    padding: const EdgeInsets.symmetric(horizontal: _gutter),
                    empty: pins || archived.isNotEmpty
                        ? null
                        : const _EmptyInbox(),
                    row: (id) => _tile((
                      id: id,
                      prefix: "",
                      tagged: false,
                      compact: panel,
                      hash: false,
                      grouped: false,
                    )),
                  ),
                ),
              if (agents)
                SliverToBoxAdapter(
                  child: _ArchivedAgents(ids: archived, compact: panel),
                ),
              // Every tab's rows scroll on under the toolbar.
              SliverToBoxAdapter(
                child: SizedBox(height: 112 + MediaQuery.paddingOf(c).bottom),
              ),
            ],
          ),
          // Rows slide into the shadow of the thread bar or the panel's
          // controls. The floating toolbar and FAB cast their own at the
          // bottom.
          if (!searching) HeaderShadow(behind: stuck),
        ],
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<ValueListenable<double>>("stuck", stuck))
      ..add(DiagnosticsProperty<ScrollController>("scroll", scroll))
      ..add(ObjectFlagProperty<ValueChanged<ChatsView>>.has("onView", onView));
  }
}

/// The archived chats of agents, folded away at the foot of the Agents tab.
@Dependencies([inboxView, InboxFilters, InboxPicks, InboxActions])
class _ArchivedAgents extends HookWidget {
  const new({required this.ids, required this.compact});
  final IList<String> ids;
  final bool compact;

  @override
  Widget build(BuildContext c) {
    final ValueNotifier<bool> open = useState(false);
    final ColorScheme cs = Theme.of(c).colorScheme;
    return UnfoldSlot(
      child: ids.isEmpty
          ? null
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: _gutter),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    button: true,
                    expanded: open.value,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => open.value = !open.value,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 14,
                        ),
                        child: Row(
                          spacing: 12,
                          children: [
                            Icon(
                              Symbols.archive_rounded,
                              size: 20,
                              color: cs.onSurfaceVariant,
                            ),
                            Expanded(
                              child: Text(
                                "Archived",
                                style: type(14, FontWeight.w600, c.muted),
                              ),
                            ),
                            AnimatedRotation(
                              turns: open.value ? .5 : 0,
                              duration: c.motion,
                              curve: Unfold.curve,
                              child: Icon(
                                Symbols.expand_more_rounded,
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Unfold(
                    open: open.value,
                    child: Column(
                      children: [
                        for (final String id in ids)
                          _tile((
                            id: id,
                            prefix: "archived ",
                            tagged: false,
                            compact: compact,
                            hash: false,
                            grouped: false,
                          )),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IterableProperty<String>("ids", ids))
      ..add(FlagProperty("compact", value: compact, ifTrue: "compact"));
  }
}

/// The heading of Chats: the view switcher and, on Recent while invites wait,
/// an envelope with their count beside it.
@Dependencies([inboxView, InboxFilters])
class _ViewHeading extends ConsumerWidget {
  const new({required this.onView});
  final ValueChanged<ChatsView> onView;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final ChatsView view = ref.watch(
      inboxFiltersProvider.select((f) => f.view),
    );
    final int invites = ref.watch(inboxViewProvider.select((v) => v.invites));
    return Padding(
      padding: const EdgeInsets.only(left: 12),
      child: SizedBox(
        height: 40,
        child: Row(
          spacing: 4,
          children: [
            InboxViewSwitcher(view: view, invites: invites, onPick: onView),
            AnimatedSwitcher(
              duration: c.motion,
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeIn,
              transitionBuilder: (child, shown) => FadeTransition(
                opacity: shown,
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.8, end: 1).animate(shown),
                  child: child,
                ),
              ),
              child: view == ChatsView.recent && invites > 0
                  ? InviteCount(
                      key: const ValueKey("invite count"),
                      count: invites,
                      onTap: () => onView(ChatsView.invites),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(
      ObjectFlagProperty<ValueChanged<ChatsView>>.has("onView", onView),
    );
  }
}

/// What the page says when it lists nothing.
@Dependencies([inboxView, InboxFilters])
class _EmptyInbox extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final AsyncValue<void> rooms = ref.watch(
      inboxViewProvider.select((v) => v.rooms),
    );
    final InboxFilter filter = ref.watch(inboxFiltersProvider);
    if (!rooms.hasValue) return ChatsPending(rooms);
    if (filter.query.isNotEmpty) {
      return const EmptyState(
        Symbols.search_off_rounded,
        "No matches",
        "Try a name, a number or words from a message.",
      );
    }
    if (filter.chats) {
      return switch (filter.view) {
        ChatsView.recent => const EmptyState(
          Symbols.chat_rounded,
          "No chats yet",
          "Start one with +, or connect a network in Settings.",
        ),
        ChatsView.unread => const EmptyState(
          Symbols.done_all_rounded,
          "All caught up",
          "Chats with unread messages show up here.",
        ),
        ChatsView.invites => const EmptyState(
          Symbols.mail_rounded,
          "No invites",
          "When someone invites you to a chat, it waits here until you accept or decline.",
        ),
        ChatsView.codes => const EmptyState(
          Symbols.password_rounded,
          "No codes",
          "Chats that end on a sign-in code are listed here. After a day they leave Recent and wait here; Loom never deletes them.",
        ),
        ChatsView.archive => EmptyState(
          Symbols.archive_rounded,
          "Nothing archived",
          "${c.hold} a chat and pick Archive to tuck it here. New messages bring it back.",
        ),
        ChatsView.low => EmptyState(
          Symbols.low_priority_rounded,
          "Nothing in Low priority",
          "${c.hold} a chat and pick Move to Low to keep it out of the way.",
        ),
      };
    }
    if (filter.agents) {
      return EmptyState(
        Symbols.asterisk_rounded,
        "No agents yet",
        "Chats with your agents show up here. ${c.hold} a chat and pick Mark as agent, or add a rule in Settings.",
      );
    }
    return filter.channels
        ? EmptyState(
            Symbols.tag_rounded,
            "No channels yet",
            "Channels of servers and spaces show up here. ${c.hold} a chat and pick Move to Channels to add one by hand.",
          )
        : const EmptyState(
            Symbols.chat_rounded,
            "No chats yet",
            "Start one with +, or connect a network in Settings.",
          );
  }
}

/// Opens [entry]'s chat. A filter is a property of the inbox only, so this is
/// the complete person and the same initial send route as the unfiltered row.
void _open(BuildContext c, WidgetRef ref, InboxEntry entry) {
  ref.read(preferencesProvider.notifier).tick();
  final AgentRun? mission = c.getInheritedWidgetOfExactType<_MissionLine>()?.run;
  openChat(c, entry.person, room: mission?.event.roomId ?? entry.full.latest.roomId);
}

/// Chat-row long-press (stock1, 4); right-click on desktop and web. [at] is
/// the row, or the pin's tile when not [row].
@Dependencies([InboxActions])
Future<void> _openMenu(
  BuildContext at,
  WidgetRef ref,
  InboxEntry entry,
  Widget lifted, {
  Offset? pointer,
  bool row = true,
}) async {
  final LoomSession session = ref.read(currentSessionProvider);
  final InboxActions actions = ref.read(inboxActionsProvider.notifier);
  final GhostController ghost = ref.read(ghostProvider(session));
  final Map<String, RoomSummary> rooms =
      ref.read(roomMapProvider(session)).value ?? const {};
  final AddressBook book = ref.read(addressBookProvider(session));
  final IMap<String, bool> moves = book.channelMoves;
  final InboxEntry(row: r, :person) = entry;
  // The page, which outlives a row that moves or leaves while its menu is up.
  // Only a person, or a chat already marked, can be marked.
  final bool markable =
      (book.isPerson(person) || person.agent) &&
      !person.routes.any((e) => rooms[e.roomId]?.isBridgeBot ?? false);
  final BuildContext page = Scaffold.of(at).context;
  final box = at.findRenderObject()! as RenderBox;
  final Offset origin = box.localToGlobal(Offset.zero);
  final ChatAction? action = await page.showChatMenu(
    row: r,
    lifted: lifted,
    pointer: pointer,
    // A grid tile lifts as a full-width row at the tile's top.
    from: row
        ? origin & box.size
        : Rect.fromLTWH(
            _gutter,
            origin.dy,
            math.min(384, MediaQuery.sizeOf(page).width) - 2 * _gutter,
            72,
          ),
    canArchive: true,
    // Ghost Mode keeps a chat unread, so its read state can't change.
    canRead: r.contact.routes.any((e) => !ghost.isRoomProtected(e.roomId)),
    ghosted: contactGhosted(ghost, person),
    // People can be combined by hand; group chats cannot.
    canCombine: book.canCombine(r.contact),
    // What the user sent to Channels, or Loom put there itself, can come
    // back (#42). A Discord or Slack server's own channels stay (#426).
    underAgents: person.kind == Kind.agents,
    // Someone who can be marked as an agent is moved there by marking them,
    // so Move to Agents is for a marked one, or a chat that can't be marked.
    toAgents: !book.agentsShown
        ? null
        : person.kind == Kind.agents
        ? false
        : markable && !person.agent
        ? null
        : true,
    agent: markable ? person.agent : null,
    toChannels: switch (person.kind) {
      Kind.chats || Kind.agents => true,
      Kind.channels
          when (moves[person.id] ?? false) ||
              person.routes.every((e) => placedByLoom(rooms[e.roomId])) =>
        false,
      _ => null,
    },
  );
  if (action == null || !page.mounted) return;
  if (action == ChatAction.combine) {
    await page.openPage<void>(contactLinkPage(person));
    return;
  }
  if (action == ChatAction.networks) {
    await page.openPage<void>(combineNetworksPage(person));
    return;
  }
  await actions.apply(entry, action);
}

/// One chat row, under a scope of its own: a new order moves the rows and
/// builds none of them again.
@Dependencies([inboxView, InboxFilters, InboxPicks, InboxActions])
Widget _tile(InboxRowSpec spec) => ProviderScope(
  key: ValueKey("${spec.prefix}${spec.id}"),
  overrides: [inboxRowProvider.overrideWithValue(spec)],
  // Every row's fill stops short of its place, so rows that are both filled,
  // ticked, open or hovered, stay two shapes with a split between them. Edges
  // that only met showed one or not by where they fell between pixels.
  child: const Padding(
    padding: EdgeInsets.symmetric(vertical: _rowSplit / 2),
    child: _InboxTile(),
  ),
);

/// The gap between two rows, which M3 leaves between the items of a segmented
/// list.
const _rowSplit = 2.0;

/// A chat row with its swipe, ghost wash, hover actions and hold menu.
@Dependencies([inboxView, inboxRow, InboxFilters, InboxPicks, InboxActions])
class _InboxTile extends HookConsumerWidget {
  const new();

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final (
      :String id,
      prefix: _,
      :bool tagged,
      :bool compact,
      :bool hash,
      :bool grouped,
    ) = ref.watch(
      inboxRowProvider,
    );
    final LoomSession session = ref.watch(currentSessionProvider);
    // Kept once the chat has gone from the list, for as long as its row takes
    // to close (#390).
    final ObjectRef<InboxEntry?> last = useRef(null);
    final InboxEntry? entry = last.value =
        ref.watch(inboxViewProvider.select((v) => v.entries[id])) ?? last.value;
    if (entry == null) return const SizedBox.shrink();
    final InboxEntry(row: ThreadRow r, :Contact person) = entry;
    final String room = r.latest.roomId;
    final (:SwipeChoice left, :SwipeChoice right, :bool server) = ref.watch(
      controlProvider(session).select(
        (p) => (
          left: swipeChoice(c, "left", p.value<String>("swipe.left", "")),
          right: swipeChoice(c, "right", p.value<String>("swipe.right", "")),
          // Rooms whose rows prefix their preview with the server name.
          server: p.value("servers", false, scope: roomScope(room)),
        ),
      ),
    );
    final (:String query, :bool searching) = ref.watch(
      inboxFiltersProvider.select(
        (f) => (query: f.query, searching: f.searching),
      ),
    );
    // Search says which server a channel is in; elsewhere that is the room's
    // own preference.
    final bool tag =
        !compact &&
        (tagged || server || searching && r.contact.kind == Kind.channels);
    final (:AsyncValue<String> preview, :String? name, :String? under) = ref
        .watch(
          roomMapProvider(session).select((rooms) {
            final RoomSummary? summary = rooms.value?[room];
            return (
              preview: _preview(r, summary),
              name: !tag ? null : summary?.server,
              // A GroupMe topic is named after its group as well.
              under: grouped && summary?.network == "groupme"
                  ? summary?.server
                  : null,
            );
          }),
        );
    final bool ticked = ref.watch(
      inboxPicksProvider.select((p) => p.contains(id)),
    );
    final bool failed = ref.watch(
      inboxActionsProvider.select((bad) => bad == id),
    );
    final String? open = _openChatId(c, ref);
    final bool selected = open != null && (id == open || person.id == open);
    // An invite is not a chat yet (#242): it opens to be answered, and has
    // nothing to swipe, hold, tick or hover for.
    if (r.folder == Folder.invites) {
      return Stack(
        children: [
          Positioned.fill(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: _RowFill(selected: selected, ticked: false),
            ),
          ),
          _InboxRow(
            contact: r.contact,
            roomId: room,
            time: r.latest.time,
            delivery: r.latest.delivery,
            unread: 0,
            preview: AsyncData(r.latest.body),
            query: query,
            failed: false,
            selected: selected,
            invite: true,
            onTap: () => _open(c, ref, entry),
            onMenu: null,
            actions: const [],
            onAction: (_) {},
          ),
        ],
      );
    }
    final InboxActions actions = ref.watch(inboxActionsProvider.notifier);

    void swipe(SwipeChoice action) {
      if (action == SwipeChoice.setup) {
        unawaited(c.openPage<void>(settingsPage(initialPage: "swipes")));
      } else if (action != SwipeChoice.none) {
        unawaited(
          actions.apply(
            entry,
            ChatAction.values.byName(action.name),
            felt: true,
          ),
        );
      }
    }

    // The ghost wash and the row's own fill stay put under the swipe, so
    // the revealed action and the filled row read as one shape (#425).
    return _Pressed(
      // The chat starts loading as the finger lands (#525).
      onPressed: () =>
          ref.read(warmChatsProvider(session).notifier).press(person),
      child: GhostRowEffect(
        contact: person,
        child: SwipeRow(
          left: left,
          right: right,
          archived: r.folder == Folder.archive,
          run: swipe,
          haptics: () => ref.read(preferencesProvider).haptics,
          backdrop: _RowFill(selected: selected, ticked: ticked),
          child: _InboxRow(
            contact: r.contact,
            roomId: room,
            time: r.latest.time,
            delivery: r.latest.delivery,
            unread: r.unread,
            preview: preview.whenData(
              (body) => name == null
                  ? body
                  : body.isEmpty
                  ? name
                  : "$name · $body",
            ),
            media: r.latest.media,
            query: query,
            failed: failed,
            selected: selected,
            compact: compact,
            hashTile: hash,
            under: under,
            ticked: ticked,
            archived: r.folder == Folder.archive,
            onPick: () {
              // Chats waiting under a space are there to browse, not to tick.
              if (!ref.read(inboxViewProvider).visible.contains(id)) return;
              final InboxPicks picks = ref.read(inboxPicksProvider.notifier);
              // Channels are not listed in the order of one run.
              HardwareKeyboard.instance.isShiftPressed &&
                      !ref.read(inboxFiltersProvider).channels
                  ? picks.through(id)
                  : picks.toggle(id);
            },
            onTap: () => _open(c, ref, entry),
            onMenu: (row, lifted, pointer) =>
                unawaited(_openMenu(row, ref, entry, lifted, pointer: pointer)),
            actions: [
              for (final a in {right, left})
                if (a != SwipeChoice.none && a != SwipeChoice.setup) a,
            ],
            onAction: swipe,
          ),
        ),
      ),
    );
  }
}

/// The contact whose chat is open beside the inbox or the rail.
String? _openChatId(BuildContext c, WidgetRef ref) {
  final ({String? personId})? sidebar = SelectedSidebarChat.maybeOf(c);
  if (!c.hasPane) return null;
  return sidebar != null
      ? sidebar.personId
      : ref.watch(selectedChatProvider.select((s) => s?.personId));
}

/// A pin lifts as a full-width row, from a grid tile or a channel chip.
@Dependencies([InboxActions])
Widget _liftedPin(WidgetRef ref, InboxEntry entry) {
  final InboxEntry(full: r, :person) = entry;
  return Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: Row(
      spacing: 16,
      children: [
        Avatar(person, size: 40),
        Expanded(
          child: _RowText(
            roomId: r.latest.roomId,
            contact: person,
            time: r.latest.time,
            preview: _preview(
              r,
              ref
                  .read(roomMapProvider(ref.read(currentSessionProvider)))
                  .value?[r.latest.roomId],
            ),
            unread: r.unread,
            delivery: r.latest.delivery,
            failed: ref.read(inboxActionsProvider) == person.id,
          ),
        ),
      ],
    ),
  );
}

/// Whether a pin shows its newest message: one from someone else, unread.
bool _pinHasMessage(ThreadRow? r) =>
    r != null && r.unread > 0 && r.latest.delivery == Delivery.received;

/// The pins, six of them until expanded, or all while one is dragged. A row
/// where no pin has a line under its name is shorter.
@Dependencies([inboxView, InboxFilters, InboxActions])
class _PinGrid extends HookConsumerWidget {
  const new({required this.scope});

  /// What the pins are of. See [_PinBoard.scope].
  final Object scope;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final IList<String> ids = ref.watch(
      inboxViewProvider.select((v) => v.pinIds),
    );
    // Which pin is being dragged. One that goes meanwhile never says it has
    // been let go.
    final ValueNotifier<String?> dragged = useState(null);
    final bool expanded = ref.watch(
      controlProvider(session).select((p) => p.value("pins.expanded", false)),
    );
    final String? failed = ref.watch(inboxActionsProvider);
    final ISet<String> lined = ref.watch(
      inboxViewProvider.select(
        (v) => {
          for (final id in v.pinIds)
            if (_pinHasMessage(v.pins[id]?.entry?.full)) id,
        }.lock,
      ),
    );
    return _PinBoard(
      ids: ids,
      lined: ids.contains(failed) ? lined.add(failed!) : lined,
      expanded: expanded || ids.contains(dragged.value),
      scope: scope,
      onExpand: () =>
          ref.read(controlProvider(session)).set("pins.expanded", !expanded),
      tile: (id, shown) => _PinTile(
        id,
        key: ValueKey(id),
        shown: shown,
        onDrag: (active) => dragged.value = active ? id : null,
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<Object>("scope", scope));
  }
}

/// One pin of the grid.
@Dependencies([inboxView, InboxFilters, InboxActions])
class _PinTile extends HookConsumerWidget {
  const new(this.id, {required this.onDrag, required this.shown, super.key});
  final String id;

  /// How much of its cell shows.
  final Animation<double> shown;
  final ValueChanged<bool> onDrag;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    // Kept while the tile of a pin that has gone fades away.
    final ObjectRef<InboxPin?> last = useRef(null);
    final InboxPin? pin = last.value =
        ref.watch(inboxViewProvider.select((v) => v.pins[id])) ?? last.value;
    if (pin == null) return const SizedBox.shrink();
    final (:Contact person, :InboxEntry? entry) = pin;
    final ThreadRow? r = entry?.full;
    final int unread = r?.unread ?? 0;
    final bool filtered = ref.watch(
      inboxFiltersProvider.select((f) => f.account != null),
    );
    final String? badge = filtered ? entry?.row.latest.roomId : null;
    final bool failed = ref.watch(
      inboxActionsProvider.select((bad) => bad == id),
    );
    final bool direct = ref.watch(
      addressBookProvider(session).select((book) => book.isPerson(person)),
    );
    @Dependencies([InboxActions])
    void menu(BuildContext pin, Offset? pointer) {
      if (entry != null) {
        unawaited(
          _openMenu(
            pin,
            ref,
            entry,
            _liftedPin(ref, entry),
            pointer: pointer,
            row: false,
          ),
        );
        return;
      }
      final AddressBook book = ref.read(addressBookProvider(session));
      Future<void> unpin() async {
        final bool sure = await c.confirm(
          title: person.name,
          action: "Unpin",
          destructive: false,
        );
        if (sure) await book.pin(id, false);
      }

      unawaited(unpin());
    }

    return _Pressed(
      // As a row does (#525).
      onPressed: () =>
          ref.read(warmChatsProvider(session).notifier).press(person),
      child: PinDrag(
        id: id,
        enabled: !filtered,
        shown: shown,
        selected: _openChatId(c, ref) == id,
        onMove: (id, target) =>
            unawaited(ref.read(inboxActionsProvider.notifier).move(id, target)),
        onDrag: onDrag,
        onMenu: menu,
        onOpen: () => entry != null
            ? _open(c, ref, entry)
            : unawaited(openContactProfile(c, person)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 10, 6, 6),
          child: Column(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  GhostRowEffect(
                    contact: person,
                    radius: 32,
                    child: Hero(
                      tag: id,
                      child: Avatar(
                        person,
                        size: 64,
                        active: r?.latest.roomId,
                        onlyBadge: badge,
                        unread: unread,
                      ),
                    ),
                  ),
                  Positioned(
                    top: 0,
                    left: 0,
                    child: GhostMark(contact: person, size: 18),
                  ),
                  if (unread > 0)
                    Positioned(top: -2, right: -2, child: _Count(unread))
                  else
                    Positioned(
                      top: -2,
                      right: -2,
                      child: ReadWaitingMark(contact: person, onPhoto: true),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                pinLabel(
                  person.name,
                  // The network's name is not a person's, to be cut short.
                  direct:
                      direct &&
                      !person.routes.any(
                        (r) => person.name == namelessChat(r.network),
                      ),
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: type(
                  13,
                  FontWeight.w500,
                  Theme.of(c).colorScheme.onSurface,
                ),
              ),
              if (failed || _pinHasMessage(r))
                Flexible(
                  child: Builder(
                    builder: (c) {
                      if (failed) {
                        return Text(
                          "Couldn’t save",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: type(12, FontWeight.w400, c.muted),
                        );
                      }
                      final PreviewPresentation parsed = previewPresentation(
                        r!.latest.body,
                      );
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 3,
                        children: [
                          if (parsed.icon case final icon?)
                            Icon(icon, size: 13, color: c.muted),
                          Flexible(
                            child: Text(
                              parsed.text,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: type(12, FontWeight.w400, c.muted),
                            ),
                          ),
                        ],
                      );
                    },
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
      ..add(StringProperty("id", id))
      ..add(DiagnosticsProperty<Animation<double>>("shown", shown))
      ..add(ObjectFlagProperty<ValueChanged<bool>>.has("onDrag", onDrag));
  }
}

/// The toolbar, or what the ticked chats can do while there are any: one
/// state for all, so a mixed selection ends up alike.
@Dependencies([inboxView, InboxPicks, InboxActions])
class _SelectionBar extends ConsumerWidget {
  const new({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final ISet<String> picks = ref.watch(inboxPicksProvider);
    final InboxActions actions = ref.watch(inboxActionsProvider.notifier);
    final IList<InboxEntry> chosen = ref.watch(
      inboxViewProvider.select(
        (v) => [
          if (picks.isNotEmpty)
            for (final id in v.visible)
              if (picks.contains(id)) v.entries[id]!,
        ].lock,
      ),
    );
    // Ghost Mode keeps a chat unread, so read state is not the bar's to
    // change there; the chat menu hides it the same way. Watched, so the bar
    // follows a chat ghosted while it is ticked.
    final IList<InboxEntry> readable = ref.watch(
      ghostProvider(session).select(
        (g) => [
          for (final e in chosen)
            if (e.row.contact.routes.any((r) => !g.isRoomProtected(r.roomId)))
              e,
        ].lock,
      ),
    );
    final bool pinned = ref.watch(
      addressBookProvider(session).select(
        (book) => chosen.every((e) => book.pinIds.contains(e.person.id)),
      ),
    );
    // Null while no ticked chat can change: the bar then has no read action
    // at all.
    final bool? read = readable.isEmpty
        ? null
        : readable.any((e) => e.row.unread > 0);
    final bool mute = chosen.any((e) => !e.row.muted);
    final bool archive = chosen.any((e) => e.row.folder != Folder.archive);
    SelectionAction action(
      String tip,
      IconData icon,
      ChatAction a, {
      required bool to,
    }) => (
      tip: tip,
      icon: icon,
      onPressed: () => unawaited(
        actions.applyToAll(a == ChatAction.read ? readable : chosen, a, on: to),
      ),
    );
    return SelectionSwap(
      count: chosen.length,
      actions: [
        if (read != null)
          action(
            read ? "Mark as read" : "Mark as unread",
            read
                ? Symbols.mark_chat_read_rounded
                : Symbols.mark_chat_unread_rounded,
            ChatAction.read,
            to: read,
          ),
        action(
          mute ? "Mute" : "Unmute",
          mute
              ? Symbols.notifications_off_rounded
              : Symbols.notifications_rounded,
          ChatAction.mute,
          to: mute,
        ),
        action(
          pinned ? "Unpin" : "Pin",
          pinned ? Symbols.keep_off_rounded : Symbols.keep_rounded,
          ChatAction.pin,
          to: !pinned,
        ),
        action(
          archive ? "Archive" : "Unarchive",
          archive ? Symbols.archive_rounded : Symbols.unarchive_rounded,
          ChatAction.archive,
          to: archive,
        ),
      ],
      onClear: ref.read(inboxPicksProvider.notifier).clear,
      child: child,
    );
  }
}

/// Calls [onPressed] once a pointer on [child] has stayed put a moment, or
/// lifted: not for one that only starts a scroll or a swipe there.
class _Pressed extends HookWidget {
  const new({required this.onPressed, required this.child});
  final VoidCallback onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ObjectRef<({Timer timer, Offset at})?> down = useRef(null);
    useEffect(() => () => down.value?.timer.cancel(), const []);
    void cancel() {
      down.value?.timer.cancel();
      down.value = null;
    }

    return Listener(
      onPointerDown: (event) {
        cancel();
        down.value = (
          timer: Timer(kPressTimeout, () {
            down.value = null;
            onPressed();
          }),
          at: event.position,
        );
      },
      onPointerMove: (event) {
        if (down.value case final from?
            when (event.position - from.at).distance > kTouchSlop) {
          cancel();
        }
      },
      onPointerUp: (_) {
        if (down.value == null) return;
        cancel();
        onPressed();
      },
      onPointerCancel: (_) => cancel(),
      child: child,
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(ObjectFlagProperty<VoidCallback>.has("onPressed", onPressed));
  }
}

class UpdateNotice extends HookConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);

    final FirstRun progress = ref.watch(
      firstRunProvider(session.userId()).notifier,
    );
    final List<UpdateNote> notes = useMemoized(
      () => progress.unseen(updatesFor(session)),
      [progress, session],
    );
    final ValueNotifier<bool> closed = useState(false);
    final GlobalKey line = useMemoized(GlobalKey.new);
    final ScrollPosition? scroll = Scrollable.maybeOf(c)?.position;
    final AppLifecycleState? activity = useAppLifecycleState();
    final bool visible =
        !closed.value &&
        notes.isNotEmpty &&
        (activity == null ||
            activity == AppLifecycleState.resumed ||
            activity == AppLifecycleState.inactive) &&
        (ModalRoute.isCurrentOf(c) ?? true) &&
        TickerMode.valuesOf(c).enabled;
    final VoidCallback dismiss = useCallback(() {
      progress.acknowledge(notes);
      closed.value = true;
    }, [progress, notes]);

    final bool accessible = MediaQuery.accessibleNavigationOf(c);
    useEffect(() {
      if (!visible || accessible) return null;
      Timer? timer;
      var disposed = false;
      void look() {
        if (disposed) return;
        if (!_inView(line.currentContext, scroll)) {
          timer?.cancel();
          timer = null;
        } else {
          timer ??= Timer(const Duration(seconds: 12), dismiss);
        }
      }

      void moved() =>
          WidgetsBinding.instance.addPostFrameCallback((_) => look());
      scroll?.addListener(moved);
      moved();
      return () {
        disposed = true;
        timer?.cancel();
        scroll?.removeListener(moved);
      };
    }, [visible, accessible, scroll, dismiss]);
    if (notes.isEmpty || closed.value) return const SizedBox.shrink();
    final ColorScheme colors = Theme.of(c).colorScheme;
    return Padding(
      key: line,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Material(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(24),
        child: Row(
          children: [
            Expanded(
              child: ListTile(
                title: const Text("Loom updated"),
                subtitle: Text(notes.first.summary),
                onTap: () {
                  dismiss();
                  unawaited(showUpdates(c, notes));
                },
              ),
            ),
            IconButton(
              tooltip: "Dismiss update",
              onPressed: dismiss,
              icon: const Icon(Symbols.close_rounded),
            ),
          ],
        ),
      ),
    );
  }
}
