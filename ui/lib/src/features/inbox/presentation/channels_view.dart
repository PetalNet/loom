part of "inbox_page.dart";

/// Where standalone channels and chats moved to Channels by hand sit. A
/// moved Matrix room that is in a space sits under its space instead, and a
/// moved group from a bridged community under that community.
const _communities = "Communities";

/// A server, workspace, space or community with its channels, newest first.
/// `server` is false for [_communities], whose channels each keep their own
/// avatar.
///
/// `waiting` are its chats that are still in Chats: a Matrix space's rooms
/// and a bridged community's groups are never moved for you, so the space
/// lists them here to browse, and to send over by hand (#248, #42).
///
/// `id` tells groups apart: the network with the name, since a Matrix space
/// and a Discord server may share a name. It is the bare name while only one
/// group has it, which is also what the fold preference was first stored
/// under.
typedef _Group = ({
  String id,
  String name,
  bool server,
  List<ThreadRow> rows,
  List<ThreadRow> waiting,
  Endpoint route,
  int unread,
  bool quiet,
});

/// "3 channels · Discord". Communities spans networks, so it names none. A
/// space with nothing sent to Channels yet counts its chats instead.
String _detail(_Group g, String label) {
  final count = switch ((g.rows.length, g.waiting.length)) {
    (0, 1) => "1 chat",
    (0, final n) => "$n chats",
    (1, _) => "1 channel",
    (final n, _) => "$n channels",
  };
  return g.server ? "$count · $label" : count;
}

/// The Channels tab (#436): a strip of servers to filter by, then either
/// everything (pinned chips, unread channels, a folding card per server) or
/// one server's channels with its muted ones last.
///
/// The rows are the inbox's own, built by [row], so swipes, the hold menu
/// and the selected highlight are the same code as in Chats.
class _ChannelsView extends HookConsumerWidget {
  const new({
    required this.session,
    required this.rows,
    required this.waiting,
    required this.rooms,
    required this.pins,
    required this.selectedId,
    required this.row,
    required this.onOpen,
    required this.onPinMenu,
    required this.onMoveAll,
  });
  final LoomSession session;

  /// Every channel in the inbox, pinned ones included.
  final List<ThreadRow> rows;

  /// Chats in a Matrix space or a bridged community that are still in
  /// Chats, to list under that space.
  final List<ThreadRow> waiting;
  final Map<String, RoomSummary> rooms;
  final List<({ThreadRow row, Contact contact})> pins;

  /// The chat open in the wide layout's other pane.
  final String? selectedId;
  final Widget Function(
    ThreadRow r, {
    String prefix,
    String? tag,
    bool compact,
    bool hash,
  })
  row;
  final ValueChanged<ThreadRow> onOpen;

  /// Opens the hold menu for a pinned chip at [BuildContext].
  final void Function(BuildContext, ThreadRow, Offset? pointer) onPinMenu;

  /// Sends every one of these chats to Channels.
  final ValueChanged<List<ThreadRow>> onMoveAll;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    // Null is All. A server that has gone falls back to it below.
    final picked = useState<String?>(null);

    Endpoint routeOf(ThreadRow r) => r.contact.routes.firstWhere(
      (e) => e.roomId == r.latest.roomId,
      orElse: () => r.contact.routes.first,
    );
    // Null is Communities. A server is its network and its name, so a
    // Matrix space and a Discord server of one name stay two groups.
    final sorted =
        <
          (Network, String)?,
          ({List<ThreadRow> rows, List<ThreadRow> waiting})
        >{};
    for (final (list, moved) in [(rows, true), (waiting, false)]) {
      for (final r in list) {
        final server = rooms[r.latest.roomId]?.server;
        // A chat without a server has nowhere to wait.
        if (server == null && !moved) continue;
        final g =
            sorted[server == null ? null : (routeOf(r).network, server)] ??= (
              rows: [],
              waiting: [],
            );
        (moved ? g.rows : g.waiting).add(r);
      }
    }
    final named = <String, int>{_communities: 1};
    for (final key in sorted.keys) {
      if (key case (_, final name)) named[name] = (named[name] ?? 0) + 1;
    }
    int newest(ThreadRow a, ThreadRow b) =>
        b.latest.time.compareTo(a.latest.time);
    final groups = <_Group>[
      for (final MapEntry(:key, :value) in sorted.entries)
        (
          id: switch (key) {
            null => _communities,
            (_, final name) when named[name] == 1 => name,
            (final network, final name) => "${network.name}/$name",
          },
          name: key?.$2 ?? _communities,
          server: key != null,
          rows: value.rows..sort(newest),
          waiting: value.waiting..sort(newest),
          route: routeOf((value.rows.firstOrNull ?? value.waiting.first)),
          unread: value.rows
              .where((r) => !r.muted)
              .fold(0, (sum, r) => sum + r.unread),
          quiet: value.rows.every((r) => r.muted),
        ),
    ];
    // Servers with something unread lead, then the most recently active,
    // then spaces with nothing in Channels yet; Communities is always last.
    int rank(_Group g) => !g.server
        ? 3
        : g.rows.isEmpty
        ? 2
        : g.unread > 0
        ? 0
        : 1;
    DateTime latest(_Group g) =>
        (g.rows.firstOrNull ?? g.waiting.first).latest.time;
    groups.sort((a, b) {
      final by = rank(a) - rank(b);
      return by != 0 ? by : latest(b).compareTo(latest(a));
    });
    // All lists what is in Channels: a space still waiting has only a tile.
    final listed = [
      for (final (i, g) in groups.indexed)
        if (g.rows.isNotEmpty) i,
    ];
    final (:labels, :folds) = ref.watch(
      controlProvider(session).select(
        (p) => (
          labels: [
            for (final g in groups)
              p.label(g.route.roomId, g.route.network.label),
          ].lock,
          // A server whose channels are all muted starts folded.
          folds: [
            for (final g in groups) p.value("channels.fold/${g.id}", g.quiet),
          ].lock,
        ),
      ),
    );
    final at = groups.indexWhere((g) => g.id == picked.value);
    final active = [
      for (final r in rows)
        if (r.unread > 0 && !r.muted) r,
    ]..sort((a, b) => b.latest.time.compareTo(a.latest.time));

    Widget card(List<Widget> children) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: _gutter),
      child: Material(
        color: Theme.of(c).colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: children,
        ),
      ),
    );
    List<Widget> channels(_Group g, Iterable<ThreadRow> of) => [
      for (final r in of)
        row(r, prefix: "card ", compact: true, hash: g.server),
    ];

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: SingleChildScrollView(
            key: const ValueKey("channel servers"),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(_gutter, 8, _gutter, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _StripTile(
                  name: "All",
                  selected: at < 0,
                  unread: groups.fold(0, (sum, g) => sum + g.unread),
                  onTap: () => picked.value = null,
                ),
                for (final g in groups)
                  _StripTile(
                    name: g.name,
                    network: g.server ? g.route.network : null,
                    selected: g.id == picked.value,
                    unread: g.unread,
                    onTap: () => picked.value = g.id,
                  ),
              ],
            ),
          ),
        ),
        if (at >= 0) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: card([
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: _GroupTitle(
                          name: groups[at].name,
                          network: groups[at].server
                              ? groups[at].route.network
                              : null,
                          detail: _detail(groups[at], labels[at]),
                        ),
                      ),
                      IconButton(
                        tooltip: "Back to all channels",
                        onPressed: () => picked.value = null,
                        icon: const Icon(Symbols.close_rounded, size: 22),
                      ),
                    ],
                  ),
                ),
              ]),
            ),
          ),
          if (groups[at].rows.any((r) => !r.muted))
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: card([
                  const SizedBox(height: 6),
                  ...channels(
                    groups[at],
                    groups[at].rows.where((r) => !r.muted),
                  ),
                  const SizedBox(height: 6),
                ]),
              ),
            ),
          // Muted channels wait at the bottom, dimmed.
          if (groups[at].rows.any((r) => r.muted)) ...[
            const SliverToBoxAdapter(
              child: Section("Muted", inset: _gutter + 12),
            ),
            SliverToBoxAdapter(
              child: Opacity(
                opacity: .56,
                child: card([
                  const SizedBox(height: 6),
                  ...channels(
                    groups[at],
                    groups[at].rows.where((r) => r.muted),
                  ),
                  const SizedBox(height: 6),
                ]),
              ),
            ),
          ],
          // Never moved for you: the space's chats that are still in Chats,
          // to open from here or to send over together.
          if (groups[at].waiting.isNotEmpty) ...[
            const SliverToBoxAdapter(
              child: Section("Still in Chats", inset: _gutter + 12),
            ),
            SliverToBoxAdapter(
              child: card([
                const SizedBox(height: 6),
                for (final r in groups[at].waiting)
                  row(r, prefix: "waiting ", compact: true),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
                    child: TextButton.icon(
                      onPressed: () => onMoveAll(groups[at].waiting),
                      icon: const Icon(Symbols.tag_rounded, size: 18),
                      label: Text(
                        groups[at].waiting.length == 1
                            ? "Move to Channels"
                            : "Move all to Channels",
                      ),
                    ),
                  ),
                ),
              ]),
            ),
          ],
        ] else ...[
          if (pins.isNotEmpty)
            SliverToBoxAdapter(
              child: SingleChildScrollView(
                key: const ValueKey("channel pins"),
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(_gutter, 12, _gutter, 0),
                child: Row(
                  spacing: 8,
                  children: [
                    for (final pin in pins)
                      _PinChip(
                        key: ValueKey("pin ${pin.contact.id}"),
                        contact: pin.contact,
                        unread: pin.row.unread > 0,
                        selected: selectedId == pin.contact.id,
                        onTap: () => onOpen(pin.row),
                        onMenu: (chip, pointer) =>
                            onPinMenu(chip, pin.row, pointer),
                      ),
                  ],
                ),
              ),
            ),
          if (active.isNotEmpty) ...[
            const SliverToBoxAdapter(
              child: Section("Active now", inset: _gutter + 12),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: _gutter),
              sliver: SliverList.builder(
                itemCount: active.length,
                findChildIndexCallback: _rowIndex(active, prefix: "active "),
                itemBuilder: (_, i) => row(
                  active[i],
                  prefix: "active ",
                  tag: rooms[active[i].latest.roomId]?.server,
                ),
              ),
            ),
          ],
          if (listed.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                Symbols.tag_rounded,
                "No channels yet",
                "Pick a space above to see its chats and move them here.",
              ),
            )
          else
            const SliverToBoxAdapter(
              child: Section("Servers & communities", inset: _gutter + 12),
            ),
          SliverList.builder(
            itemCount: listed.length,
            itemBuilder: (c, at) {
              final i = listed[at];
              final g = groups[i];
              final folded = folds[i];
              final body = card([
                Semantics(
                  button: true,
                  expanded: !folded,
                  child: InkWell(
                    onTap: () => unawaited(
                      ref
                          .read(controlProvider(session))
                          .set("channels.fold/${g.id}", !folded),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
                      child: Row(
                        spacing: 8,
                        children: [
                          Expanded(
                            child: _GroupTitle(
                              name: g.name,
                              network: g.server ? g.route.network : null,
                              detail: _detail(g, labels[i]),
                            ),
                          ),
                          if (g.unread > 0) _Count(g.unread),
                          AnimatedRotation(
                            turns: folded ? 0 : .5,
                            duration: c.motion,
                            curve: Unfold.curve,
                            child: Icon(
                              Symbols.expand_more_rounded,
                              size: 22,
                              color: c.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                // The channels stay while the card closes over them (#390).
                Unfold(
                  open: !folded,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ...channels(g, g.rows),
                      const SizedBox(height: 6),
                    ],
                  ),
                ),
              ]);
              return Padding(
                key: ValueKey("server ${g.id}"),
                padding: const EdgeInsets.only(bottom: 8),
                child: g.quiet ? Opacity(opacity: .56, child: body) : body,
              );
            },
          ),
        ],
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(IterableProperty<ThreadRow>("rows", rows))
      ..add(IterableProperty<ThreadRow>("waiting", waiting))
      ..add(
        ObjectFlagProperty<ValueChanged<List<ThreadRow>>>.has(
          "onMoveAll",
          onMoveAll,
        ),
      )
      ..add(DiagnosticsProperty<Map<String, RoomSummary>>("rooms", rooms))
      ..add(IterableProperty<({ThreadRow row, Contact contact})>("pins", pins))
      ..add(StringProperty("selectedId", selectedId))
      ..add(
        ObjectFlagProperty<
          Widget Function(
            ThreadRow r, {
            String prefix,
            String? tag,
            bool compact,
            bool hash,
          })
        >.has("row", row),
      )
      ..add(ObjectFlagProperty<ValueChanged<ThreadRow>>.has("onOpen", onOpen))
      ..add(
        ObjectFlagProperty<void Function(BuildContext, ThreadRow, Offset?)>.has(
          "onPinMenu",
          onPinMenu,
        ),
      );
  }
}

/// A server's square: its initials on a tonal fill, since servers carry no
/// picture, with its network's mark cut into the lower right like an
/// avatar's. Without a [network] it stands for All or Communities.
class _ServerMark extends StatelessWidget {
  const new({
    required this.name,
    required this.size,
    this.network,
    this.selected = false,
  });
  final String name;
  final double size;
  final Network? network;
  final bool selected;

  @override
  Widget build(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    final ink = selected ? cs.onSecondaryContainer : cs.onSurfaceVariant;
    // One letter where two would run under the network mark.
    final letters = network == null ? null : initials(name, size >= 48 ? 2 : 1);
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          AnimatedContainer(
            duration: c.motion,
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? cs.secondaryContainer : cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(channelRadius(size)),
              border: Border.all(
                color: selected ? cs.primary : Colors.transparent,
                width: 2,
              ),
            ),
            child: letters != null
                ? Text(
                    letters,
                    // The square is a fixed size, and the name is beside it.
                    textScaler: TextScaler.noScaling,
                    style: type(
                      size * .34,
                      FontWeight.w600,
                      ink,
                    ).copyWith(height: 1),
                  )
                : Icon(
                    name == "All"
                        ? Symbols.grid_view_rounded
                        : network == null
                        ? Symbols.groups_rounded
                        : Symbols.dns_rounded,
                    size: size * .46,
                    color: ink,
                  ),
          ),
          if (network case final net?)
            Positioned(
              right: 0,
              bottom: 0,
              child: MarkWrap(
                size: 14,
                ring: 1.5,
                child: Mark(net, size: 14),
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
      ..add(StringProperty("name", name))
      ..add(DoubleProperty("size", size))
      ..add(EnumProperty<Network?>("network", network))
      ..add(FlagProperty("selected", value: selected, ifTrue: "selected"));
  }
}

/// One choice in the server strip: the square, its unread count and a
/// one-line name.
class _StripTile extends StatelessWidget {
  const new({
    required this.name,
    required this.selected,
    required this.unread,
    required this.onTap,
    this.network,
  });
  final String name;
  final bool selected;
  final int unread;
  final VoidCallback onTap;
  final Network? network;

  @override
  Widget build(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: name,
      value: unread > 0 ? "$unread unread" : null,
      onTap: onTap,
      excludeSemantics: true,
      child: Tooltip(
        message: name,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: SizedBox(
            width: 84,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                spacing: 6,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      _ServerMark(
                        name: name,
                        // Leaves 12 dp on each side, as in a chat row.
                        size: 60,
                        network: network,
                        selected: selected,
                      ),
                      if (unread > 0)
                        Positioned(top: -4, right: -6, child: _Count(unread)),
                    ],
                  ),
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: type(
                      12,
                      selected ? FontWeight.w600 : FontWeight.w500,
                      selected ? cs.onSurface : cs.onSurfaceVariant,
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
    properties
      ..add(StringProperty("name", name))
      ..add(FlagProperty("selected", value: selected, ifTrue: "selected"))
      ..add(IntProperty("unread", unread))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap))
      ..add(EnumProperty<Network?>("network", network));
  }
}

/// A card's heading: the server's square, its name, and how many channels
/// it has on which network.
class _GroupTitle extends StatelessWidget {
  const new({required this.name, required this.detail, this.network});
  final String name;
  final String detail;
  final Network? network;

  @override
  Widget build(BuildContext c) => Row(
    spacing: 12,
    children: [
      _ServerMark(name: name, size: 40, network: network),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: type(
                16,
                FontWeight.w600,
                Theme.of(c).colorScheme.onSurface,
              ),
            ),
            Text(
              detail,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: type(13, FontWeight.w400, c.muted),
            ),
          ],
        ),
      ),
    ],
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("name", name))
      ..add(StringProperty("detail", detail))
      ..add(EnumProperty<Network?>("network", network));
  }
}

/// A pinned channel on the Channels tab: one chip in a single scrolling
/// line, where Chats has its grid.
class _PinChip extends StatelessWidget {
  const new({
    required this.contact,
    required this.unread,
    required this.selected,
    required this.onTap,
    required this.onMenu,
    super.key,
  });
  final Contact contact;
  final bool unread;
  final bool selected;
  final VoidCallback onTap;

  /// Opens the menu from the chip's [BuildContext]: at a right-click's
  /// global position, or null for a hold.
  final void Function(BuildContext, Offset? pointer) onMenu;

  @override
  Widget build(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    return Semantics(
      selected: selected,
      child: Material(
        color: selected ? cs.secondaryContainer : cs.surfaceContainerHigh,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: Builder(
          builder: (chip) => TouchHold(
            onHold: () => onMenu(chip, null),
            child: InkWell(
              onTap: onTap,
              onSecondaryTapDown: (_) => skipBrowserMenu(),
              onSecondaryTapUp: (d) => onMenu(chip, d.globalPosition),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 14, 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: [
                    Avatar(contact, size: 24, badges: false),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 160),
                      child: Text(
                        contact.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: type(
                          14,
                          unread ? FontWeight.w700 : FontWeight.w500,
                          cs.onSurface,
                        ),
                      ),
                    ),
                    if (unread)
                      Semantics(
                        label: "Unread",
                        child: Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: cs.primary,
                            shape: BoxShape.circle,
                          ),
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
      ..add(DiagnosticsProperty<Contact>("contact", contact))
      ..add(FlagProperty("unread", value: unread, ifTrue: "unread"))
      ..add(FlagProperty("selected", value: selected, ifTrue: "selected"))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap))
      ..add(
        ObjectFlagProperty<void Function(BuildContext, Offset?)>.has(
          "onMenu",
          onMenu,
        ),
      );
  }
}
