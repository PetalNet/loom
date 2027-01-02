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
  final String subtitle =
      (working
          ? run?.step
          : waiting
          ? run?.label
          : run?.result) ??
      run?.label ??
      preview.replaceAll("`", "").replaceAll(RegExp(r"\s+"), " ").trim();
  return Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    child: Row(
      spacing: 12,
      children: [
        pickable(Avatar(contact, size: 42), 42, live: live),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                contact.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: type(
                  16,
                  unread > 0 || waiting ? FontWeight.w600 : FontWeight.w500,
                  cs.onSurface,
                ),
              ),
              if (subtitle.isNotEmpty && subtitle != contact.name) ...[
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: type(
                    13,
                    run == null ? FontWeight.w400 : FontWeight.w500,
                    waiting || run?.state == RunState.failed
                        ? cs.error
                        : working
                        ? cs.primary
                        : cs.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (!covered)
          if (waiting)
            Semantics(
              label: "Needs you",
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: cs.error,
                ),
                child: const SizedBox.square(dimension: 10),
              ),
            )
          else if (unread > 0)
            _Count(unread)
          else if (working)
            const RunDots()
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
    final List<UsagePool> pools = ref.watch(usagePoolsProvider);
    final int now = pools.isEmpty
        ? 0
        : ref.watch(wall.nowProvider(wall.Tick.minute)).millisecondsSinceEpoch;
    final bool warning = pools.any((p) => p.quota.warn(now));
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
    // Resolve only when a label is visible. A room title can be a task
    // name and is never the identity of a group member.
    final owners = <String, _Mission>{for (final m in missions) m.owner: m};
    final String? chosen = owners.containsKey(scope.value) ? scope.value : null;
    Widget label(String id, {TextStyle? style}) {
      final _Mission? m = owners[id];
      if (m == null) return Text("All agents", style: style);
      final String? room =
          m.run?.event.roomId ??
          m.row.contact.routes
              .where(
                (r) => rooms[r.roomId]?.agentMembers?.contains(id) ?? false,
              )
              .firstOrNull
              ?.roomId;
      return Consumer(
        builder: (_, ref, _) {
          final String? saved = ref.watch(
            addressBookProvider(session)
                .select((book) => book.cardOf(id)?.name),
          );
          final String? member =
              (saved == null || saved.trim().isEmpty || saved == id) &&
                  room != null &&
                  id.startsWith("@")
              ? ref.watch(mentionNamesProvider((session, room)))(id)?.name
              : null;
          final String name = !id.startsWith("@")
              ? m.row.contact.name
              : [saved, member, m.run?.event.senderName].nonNulls
                        .where((n) => n.trim().isNotEmpty && n != id)
                        .firstOrNull ??
                    id;
          return Text(
            name,
            style: style,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          );
        },
      );
    }

    Future<void> choose() async {
      final String? id = await pickOne(
        c,
        title: "Choose agent",
        choices: ["", ...owners.keys],
        current: chosen ?? "",
        label: (id) => id,
        titleFor: label,
        detail: (id) => id.startsWith("@") ? id : null,
      );
      if (c.mounted && id != null) scope.value = id.isEmpty ? null : id;
    }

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
                child: Tooltip(
                  message: "Choose agent",
                  child: TextButton.icon(
                    onPressed: choose,
                    iconAlignment: IconAlignment.end,
                    icon: const Icon(Symbols.expand_more_rounded, size: 16),
                    label: label(chosen ?? ""),
                    style: TextButton.styleFrom(
                      backgroundColor: cs.surfaceContainerHigh,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Row(
              spacing: 2,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (i, title, icon, selected, press)
                    in <(int, String, IconData, bool, VoidCallback)>[
                      (
                        0,
                        "Needs you",
                        Symbols.filter_list_rounded,
                        needs.value,
                        () => needs.value = !needs.value,
                      ),
                      (
                        1,
                        grouped.value ? "Group by status" : "Group by agent",
                        grouped.value
                            ? Symbols.folder_open_rounded
                            : Symbols.folder_rounded,
                        grouped.value,
                        () => grouped.value = !grouped.value,
                      ),
                      if (pools.isNotEmpty)
                        (
                          3,
                          "Usage",
                          Symbols.donut_large_rounded,
                          false,
                          () => unawaited(c.openPage<void>(const UsagePage())),
                        ),
                      (
                        2,
                        "Gallery",
                        Symbols.layers_rounded,
                        false,
                        () => unawaited(
                          Navigator.of(
                            c,
                            rootNavigator: true,
                          ).context.openPage<void>(const _AgentGallery()),
                        ),
                      ),
                    ])
                  IconButton.filledTonal(
                    tooltip: title,
                    isSelected: selected,
                    onPressed: press,
                    style: IconButton.styleFrom(
                      minimumSize: const Size(44, 48),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadiusDirectional.horizontal(
                          start: Radius.circular(i == 0 ? 24 : 5),
                          end: Radius.circular(i == 2 ? 24 : 5),
                        ),
                      ),
                    ),
                    icon: Badge(
                      isLabelVisible: i == 0 && count > 0 || i == 3 && warning,
                      label: i == 3 ? null : Text("$count"),
                      child: Icon(icon, size: 20),
                    ),
                  ),
              ],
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
                  child: grouped.value
                      ? label(
                          group,
                          style: type(13, FontWeight.w500, cs.onSurfaceVariant),
                        )
                      : Text(
                          group,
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
