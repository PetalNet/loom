part of "inbox_page.dart";

class _MissionLine extends InheritedWidget {
  const new(this.run, {required super.child});
  final AgentRun? run;
  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<AgentRun>("run", run));
  }

  @override
  bool updateShouldNotify(_MissionLine oldWidget) => oldWidget.run != run;
}

class _RunDots extends HookWidget {
  const new();
  @override
  Widget build(BuildContext c) {
    final ValueNotifier<int> phase = useState(0);
    final bool active =
        TickerMode.valuesOf(c).enabled && !MediaQuery.disableAnimationsOf(c);
    useEffect(() {
      if (!active) return null;
      final timer = Timer.periodic(const Duration(milliseconds: 240), (timer) {
        phase.value = timer.tick % 4;
      });
      return timer.cancel;
    }, [active]);
    final Color color = Theme.of(c).colorScheme.primary;
    return Semantics(
      label: "Running",
      child: SizedBox.square(
        dimension: 16,
        child: Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            for (final i in [0, 1, 3, 2])
              DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color.withValues(
                    alpha: !active || i == phase.value ? 1 : .36,
                  ),
                ),
                child: const SizedBox.square(dimension: 6),
              ),
          ],
        ),
      ),
    );
  }
}

Widget _missionContent(
  BuildContext c,
  _MissionLine mission,
  Contact contact,
  String preview,
  int unread,
  DateTime time,
  Widget Function(Widget, double, {required bool live}) pickable,
  bool live,
  bool covered,
) {
  final AgentRun? run = mission.run;
  final ColorScheme cs = Theme.of(c).colorScheme;
  final waiting = run?.state == RunState.waiting;
  final working = run?.state == RunState.working;
  final String title =
      (working
          ? run?.step
          : waiting
          ? null
          : run?.result) ??
      preview;
  final bool named = title.isEmpty || title == contact.name;
  return Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    child: Row(
      spacing: 12,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                named ? contact.name : title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: type(
                  16,
                  unread > 0 || waiting ? FontWeight.w600 : FontWeight.w500,
                  cs.onSurface,
                ),
              ),
              const SizedBox(height: 3),
              Row(
                spacing: 6,
                children: [
                  pickable(
                    Semantics(
                      label: contact.agent ? "Agent" : null,
                      child: Icon(
                        contact.agent
                            ? Symbols.asterisk_rounded
                            : Symbols.forum_rounded,
                        size: 16,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    16,
                    live: live,
                  ),
                  if (!named)
                    Flexible(
                      child: Text(
                        contact.name,
                        style: type(13, FontWeight.w400, cs.onSurfaceVariant),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  if (run != null)
                    Flexible(
                      child: Text(
                        run.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: type(
                          12,
                          FontWeight.w500,
                          waiting || run.state == RunState.failed
                              ? cs.error
                              : cs.primary,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        if (!covered)
          if (waiting || unread > 0)
            Semantics(
              label: waiting ? "Needs you" : "$unread unread",
              child: Icon(
                Symbols.circle_rounded,
                size: 10,
                color: waiting ? cs.error : cs.primary,
              ),
            )
          else if (working)
            const _RunDots()
          else
            Ago(time, style: type(12, FontWeight.w400, cs.onSurfaceVariant)),
      ],
    ),
  );
}

typedef _Mission = ({String id, String owner, AgentRun? run, ThreadRow row});

@Dependencies([inboxView, InboxFilters, InboxPicks, InboxActions])
class _AgentMissions extends HookConsumerWidget {
  const new();
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final AddressBook book = ref.watch(addressBookProvider(session));
    final InboxView view = ref.watch(inboxViewProvider);
    final Map<String, RoomSummary> rooms =
        ref.watch(roomMapProvider(session)).value ?? const {};
    final ValueNotifier<bool> needs = useState(false);
    final ValueNotifier<bool> grouped = useState(false);
    final ValueNotifier<String?> scope = useState(null);
    final ValueNotifier<Set<String>> closed = useState(<String>{});
    final ColorScheme cs = Theme.of(c).colorScheme;
    final missions = <_Mission>[];
    for (final String id in view.visible) {
      final ThreadRow row = view.entries[id]!.row;
      final runs = <AgentRun>[
        for (final route in row.contact.routes)
          if (rooms[route.roomId] case final room?)
            ?roomRun(room, book.isAgentUser),
      ]..sort((a, b) => b.event.time.compareTo(a.event.time));
      final AgentRun? run =
          runs.where((r) => r.state == RunState.waiting).firstOrNull ??
          runs.where((r) => r.state == RunState.working).firstOrNull ??
          runs.firstOrNull;
      final String owner =
          run?.event.sender ??
          [
            for (final route in row.contact.routes)
              for (final sender
                  in rooms[route.roomId]?.agentMembers ?? const <String>[])
                if (book.isAgentUser(sender)) sender,
          ].firstOrNull ??
          row.contact.id;
      missions.add((id: id, owner: owner, run: run, row: row));
    }
    final names = <String, String>{
      for (final m in missions)
        m.owner: m.owner.startsWith("@")
            ? book.cardOf(m.owner)?.name ?? m.owner
            : m.row.contact.name,
    };
    final String? chosen = names.containsKey(scope.value) ? scope.value : null;
    final Iterable<_Mission> shown = missions.where(
      (m) => chosen == null || chosen == m.owner,
    );
    bool waiting(_Mission m) => m.run?.state == RunState.waiting;
    final int count = shown.where(waiting).length;
    final groups = <String, List<_Mission>>{};
    for (final m in shown) {
      if (needs.value && !waiting(m)) continue;
      final String group = grouped.value
          ? m.owner
          : m.row.pinned
          ? "Pinned"
          : waiting(m) || m.row.unread > 0
          ? "Unread"
          : m.run?.state == RunState.working
          ? "Running"
          : "Idle";
      (groups[group] ??= []).add(m);
    }
    final children = <Widget>[
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: PopupMenuButton<String>(
                  tooltip: "Choose agent",
                  onSelected: (id) => scope.value = id.isEmpty ? null : id,
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: "", child: Text("All agents")),
                    for (final entry in names.entries)
                      PopupMenuItem(value: entry.key, child: Text(entry.value)),
                  ],
                  child: Material(
                    color: cs.surfaceContainerHigh,
                    shape: const StadiumBorder(),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 6,
                        children: [
                          Icon(
                            Symbols.asterisk_rounded,
                            size: 16,
                            color: cs.primary,
                          ),
                          Flexible(
                            child: Text(
                              names[chosen] ?? "All agents",
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const Icon(Symbols.expand_more_rounded, size: 16),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Badge(
              isLabelVisible: count > 0,
              label: Text("$count"),
              child: IconButton.filledTonal(
                tooltip: "Needs you",
                isSelected: needs.value,
                onPressed: () => needs.value = !needs.value,
                style: IconButton.styleFrom(
                  shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.horizontal(
                      left: Radius.circular(24),
                      right: Radius.circular(5),
                    ),
                  ),
                ),
                icon: const Icon(Symbols.filter_list_rounded),
              ),
            ),
            const SizedBox(width: 3),
            IconButton.filledTonal(
              tooltip: grouped.value ? "Group by status" : "Group by agent",
              isSelected: grouped.value,
              onPressed: () => grouped.value = !grouped.value,
              style: IconButton.styleFrom(
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.horizontal(
                    right: Radius.circular(24),
                    left: Radius.circular(5),
                  ),
                ),
              ),
              icon: Icon(
                grouped.value
                    ? Symbols.folder_open_rounded
                    : Symbols.folder_rounded,
              ),
            ),
          ],
        ),
      ),
      if (needs.value)
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: 8, top: 8),
            child: InputChip(
              label: Text("Needs you $count"),
              onDeleted: () => needs.value = false,
            ),
          ),
        ),
      if (groups.isEmpty)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Text("No requests waiting"),
        ),
    ];
    for (final String group
        in grouped.value
            ? groups.keys
            : const ["Pinned", "Unread", "Running", "Idle"]) {
      final List<_Mission>? rows = groups[group];
      if (rows == null) continue;
      final bool folded = grouped.value && closed.value.contains(group);
      children.add(
        InkWell(
          onTap: !grouped.value
              ? null
              : () {
                  final Set<String> next = {...closed.value};
                  if (!next.remove(group)) next.add(group);
                  closed.value = next;
                },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 16, 12, 4),
            child: Row(
              children: [
                if (grouped.value)
                  Icon(
                    folded
                        ? Symbols.chevron_right_rounded
                        : Symbols.expand_more_rounded,
                    size: 18,
                  ),
                Expanded(
                  child: Text(
                    grouped.value ? names[group]! : group,
                    style: type(13, FontWeight.w500, cs.onSurfaceVariant),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (!folded) {
        for (final _Mission m in rows) {
          children.add(
            KeyedSubtree(
              key: ValueKey(m.id),
              child: _MissionLine(
                m.run,
                child: _tile((
                  id: m.id,
                  prefix: "",
                  tagged: false,
                  compact: true,
                  hash: false,
                  grouped: false,
                )),
              ),
            ),
          );
        }
      }
    }
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: _gutter),
      sliver: SliverList.list(children: children),
    );
  }
}
