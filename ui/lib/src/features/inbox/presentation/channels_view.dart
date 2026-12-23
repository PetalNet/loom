part of "inbox_page.dart";

/// Where standalone channels and chats moved to Channels by hand sit.
const _communities = "Communities";

/// A server or workspace with its channels, newest first. `server` is false
/// for [_communities], whose channels each keep their own avatar.
typedef _Group = ({
  String name,
  bool server,
  List<ThreadRow> rows,
  Endpoint route,
  int unread,
  bool quiet,
});

/// "3 channels · Discord". Communities spans networks, so it names none.
String _detail(_Group g, String label) {
  final count = g.rows.length == 1 ? "1 channel" : "${g.rows.length} channels";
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
    required this.rooms,
    required this.pins,
    required this.selectedId,
    required this.row,
    required this.onOpen,
    required this.onPinMenu,
  });
  final LoomSession session;

  /// Every channel in the inbox, pinned ones included.
  final List<ThreadRow> rows;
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
  final void Function(BuildContext, ThreadRow) onPinMenu;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    // Null is All. A server that has gone falls back to it below.
    final picked = useState<String?>(null);

    final byName = <String, List<ThreadRow>>{};
    for (final r in rows) {
      (byName[rooms[r.latest.roomId]?.server ?? _communities] ??= []).add(r);
    }
    final groups = <_Group>[
      for (final MapEntry(:key, :value) in byName.entries)
        (
          name: key,
          server: key != _communities,
          rows: value..sort((a, b) => b.latest.time.compareTo(a.latest.time)),
          route: value.first.contact.routes.firstWhere(
            (e) => e.roomId == value.first.latest.roomId,
            orElse: () => value.first.contact.routes.first,
          ),
          unread: value
              .where((r) => !r.muted)
              .fold(0, (sum, r) => sum + r.unread),
          quiet: value.every((r) => r.muted),
        ),
    ];
    // Servers with something unread lead, then the most recently active;
    // Communities is always last.
    int rank(_Group g) => !g.server
        ? 2
        : g.unread > 0
        ? 0
        : 1;
    groups.sort((a, b) {
      final by = rank(a) - rank(b);
      return by != 0
          ? by
          : b.rows.first.latest.time.compareTo(a.rows.first.latest.time);
    });
    final (:labels, :folds) = ref.watch(
      controlProvider(session).select(
        (p) => (
          labels: [
            for (final g in groups)
              p.label(g.route.roomId, g.route.network.label),
          ].lock,
          // A server whose channels are all muted starts folded.
          folds: [
            for (final g in groups) p.value("channels.fold/${g.name}", g.quiet),
          ].lock,
        ),
      ),
    );
    final at = groups.indexWhere((g) => g.name == picked.value);
    final active = [
      for (final r in rows)
        if (r.unread > 0 && !r.muted) r,
    ]..sort((a, b) => b.latest.time.compareTo(a.latest.time));

    Widget card(List<Widget> children) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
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
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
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
                    selected: g.name == picked.value,
                    unread: g.unread,
                    onTap: () => picked.value = g.name,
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
            const SliverToBoxAdapter(child: Section("Muted")),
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
        ] else ...[
          if (pins.isNotEmpty)
            SliverToBoxAdapter(
              child: SingleChildScrollView(
                key: const ValueKey("channel pins"),
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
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
                        onMenu: (chip) => onPinMenu(chip, pin.row),
                      ),
                  ],
                ),
              ),
            ),
          if (active.isNotEmpty) ...[
            const SliverToBoxAdapter(child: Section("Active now")),
            SliverList.builder(
              itemCount: active.length,
              itemBuilder: (_, i) => row(
                active[i],
                prefix: "active ",
                tag: rooms[active[i].latest.roomId]?.server,
              ),
            ),
          ],
          const SliverToBoxAdapter(child: Section("Servers & communities")),
          SliverList.builder(
            itemCount: groups.length,
            itemBuilder: (c, i) {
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
                          .set("channels.fold/${g.name}", !folded),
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
                            curve: Curves.easeOutCubic,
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
                AnimatedSize(
                  duration: c.motion,
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: folded
                      ? const SizedBox(width: double.infinity)
                      : Column(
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
                key: ValueKey("server ${g.name}"),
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
        ObjectFlagProperty<void Function(BuildContext, ThreadRow)>.has(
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
              child: Container(
                padding: const EdgeInsets.all(1.5),
                decoration: BoxDecoration(
                  color: Theme.of(c).scaffoldBackgroundColor,
                  borderRadius: BorderRadius.circular(14 * .35 + 1.5),
                ),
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
                        size: 52,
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

  /// Opens the hold menu from the chip's [BuildContext].
  final ValueChanged<BuildContext> onMenu;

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
          builder: (chip) => InkWell(
            onTap: onTap,
            onLongPress: () => onMenu(chip),
            onSecondaryTap: () => onMenu(chip),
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
        ObjectFlagProperty<ValueChanged<BuildContext>>.has("onMenu", onMenu),
      );
  }
}
