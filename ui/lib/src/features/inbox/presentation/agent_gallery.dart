part of "inbox_page.dart";

class _AgentGallery extends HookConsumerWidget {
  const new();

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final AddressBook book = ref.watch(addressBookProvider(session));
    final contacts = <String, Contact>{
      for (final person
          in ref.watch(contactsProvider(session)).value ?? const <Contact>[])
        for (final route in person.routes)
          if (book.agentChats.contains(route.roomId) ||
              person.agent ||
              person.kind == Kind.agents)
            route.roomId: person,
    };
    final ValueNotifier<int> limit = useState(20);
    final List<String> rooms = contacts.keys.toList()..sort();
    final List<AsyncValue<IList<Event>>> streams = [
      for (final room in rooms.take(limit.value))
        ref.watch(timelineProvider(session, room)),
    ];
    final Map<String, GalleryItem> items = galleryItems(
      book,
      streams.expand((s) => s.value ?? const IListConst<Event>([])),
    );
    // Keep search, sorting and selection local. Typing shouldn’t replay every
    // room’s widget patches or decode its messages again.
    return HookConsumer(
      builder: (c, ref, child) {
        final ValueNotifier<bool> grid = useState(true);
        final ValueNotifier<String?> selected = useState<String?>(null);
        final ValueNotifier<String?> kind = useState<String?>(null);
        final TextEditingController query = useTextEditingController();
        final String term = useListenable(query).text.trim().toLowerCase();
        final ValueNotifier<String> sort = useState("Newest");
        final ThemeData theme = Theme.of(c);
        final ColorScheme cs = theme.colorScheme;
        final TextTheme type = theme.textTheme;
        final counts = <String, int>{};
        String name(GalleryItem item) => contacts[item.event.roomId]!.name;
        final shown = <String>[];
        for (final MapEntry<String, GalleryItem> entry in items.entries) {
          final GalleryItem item = entry.value;
          if (![
            item.title,
            item.event.body,
            name(item),
            for (final file in item.diffs) file.file,
          ].any((s) => s.toLowerCase().contains(term))) {
            continue;
          }
          counts.update(item.kind, (n) => n + 1, ifAbsent: () => 1);
          if (kind.value == null || kind.value == item.kind) {
            shown.add(entry.key);
          }
        }
        shown.sort((a, b) {
          final GalleryItem x = items[a]!;
          final GalleryItem y = items[b]!;
          final int order = switch (sort.value) {
            "By agent" => name(
              x,
            ).toLowerCase().compareTo(name(y).toLowerCase()),
            "By kind" => x.kind.compareTo(y.kind),
            _ => 0,
          };
          if (order != 0) return order;
          final int recent = y.event.time.compareTo(x.event.time);
          return recent == 0 ? a.compareTo(b) : recent;
        });
        final List<String> pinned = [
          for (final k in shown)
            if (items[k]!.pinned) k,
        ];
        final List<String> other = [
          for (final k in shown)
            if (!items[k]!.pinned) k,
        ];
        final String? selectedKey = selected.value;
        final GalleryItem? current = items[selectedKey];
        final bool filtering = term.isNotEmpty || kind.value != null;
        final bool loading = streams.any((s) => s.isLoading);
        final List<String> kinds =
            items.values.map((i) => i.kind).toSet().toList()..sort();
        Future<void> pin(String key) async {
          book.store.put("galleryPin/$key", items[key]!.pinned ? null : true);
          await book.commit();
        }

        void open(GalleryItem item, {required bool ask}) {
          final Event event = item.event;
          final Contact person = contacts[event.roomId]!;
          ref
              .read(foundInChatProvider.notifier)
              .show(
                rooms: {event.roomId},
                keys: [(event.roomId, event.eventId!)],
                at: 0,
                ask: ask ? event : null,
              );
          Navigator.pop(c);
          openChat(c, person, room: event.roomId);
        }

        final toggle = _GalleryViewToggle(
          grid: grid.value,
          onSetGrid: (v) => grid.value = v,
        );
        final search = Material(
          color: cs.surfaceContainerHigh,
          shape: const StadiumBorder(),
          child: Row(
            children: [
              const SizedBox(width: 16),
              const Icon(Symbols.search_rounded, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: query,
                  textInputAction: TextInputAction.search,
                  style: type.bodyMedium,
                  decoration: const InputDecoration.collapsed(
                    hintText: "Search outputs or agents",
                  ),
                ),
              ),
              if (query.text.isNotEmpty)
                IconButton(
                  tooltip: "Clear search",
                  icon: const Icon(Symbols.close_rounded),
                  onPressed: query.clear,
                ),
              IconButton(
                tooltip: "Sort outputs",
                icon: const Icon(Symbols.sort_rounded),
                onPressed: () async {
                  final String? choice = await pickOne(
                    c,
                    title: "Sort outputs",
                    current: sort.value,
                    choices: const ["Newest", "By agent", "By kind"],
                    label: (v) => v,
                    detail: (_) => null,
                  );
                  if (c.mounted && choice != null) sort.value = choice;
                },
              ),
            ],
          ),
        );
        Widget chip(String? k) {
          final active = kind.value == k;
          final int count = k == null
              ? counts.values.fold<int>(0, (n, v) => n + v)
              : counts[k] ?? 0;
          return Semantics(
            selected: active,
            button: true,
            child: Material(
              color: active ? cs.secondaryContainer : cs.surfaceContainerHigh,
              shape: active
                  ? const StadiumBorder()
                  : RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => kind.value = k,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 9,
                  ),
                  child: Row(
                    spacing: 6,
                    children: [
                      Text(
                        k == null ? "All" : _galleryLabel(k),
                        style: type.labelLarge?.copyWith(
                          color: active
                              ? cs.onSecondaryContainer
                              : cs.onSurface,
                        ),
                      ),
                      Text("$count", style: type.labelSmall?.merge(figures)),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        Widget section(String heading, List<String> keys) {
          Widget tile(BuildContext context, int i) {
            final String key = keys[i];
            final GalleryItem item = items[key]!;
            return _GalleryTile(
              item: item,
              agent: name(item),
              grid: grid.value,
              first: i == 0,
              last: i == keys.length - 1,
              selected: key == selectedKey,
              inspect: () => selected.value = key,
              pin: () => unawaited(pin(key)),
            );
          }

          return SliverMainAxisGroup(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 20, bottom: 10),
                  child: Text(
                    "$heading  ${keys.length}",
                    style: type.titleSmall,
                  ),
                ),
              ),
              if (grid.value)
                SliverLayoutBuilder(
                  builder: (context, bounds) {
                    final double scale =
                        MediaQuery.textScalerOf(context).scale(14) / 14;
                    return SliverGrid.builder(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount:
                            (bounds.crossAxisExtent /
                                    (155 * math.max(1.0, scale)))
                                .floor()
                                .clamp(1, current == null ? 4 : 2),
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 12,
                        mainAxisExtent: 126 + 92 * math.max(1, scale),
                      ),
                      itemCount: keys.length,
                      itemBuilder: tile,
                    );
                  },
                )
              else
                SliverList.separated(
                  itemCount: keys.length,
                  itemBuilder: tile,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: SettingsSurface.gap),
                ),
            ],
          );
        }

        Widget catalog({required bool wide}) => CustomScrollView(
          key: PageStorageKey(("gallery", grid.value)),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              sliver: SliverMainAxisGroup(
                slivers: [
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!wide) search,
                        if (kinds.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                spacing: 8,
                                children: [
                                  chip(null),
                                  for (final k in kinds) chip(k),
                                ],
                              ),
                            ),
                          ),
                        if (loading) const LinearProgressIndicator(),
                        if (streams.any((s) => s.hasError))
                          const Padding(
                            padding: EdgeInsets.all(12),
                            child: Text("Some chats couldn’t load."),
                          ),
                        if (shown.isEmpty && !loading)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 48),
                            child: Column(
                              spacing: 12,
                              children: [
                                Icon(
                                  Symbols.layers_rounded,
                                  size: 36,
                                  color: cs.onSurfaceVariant,
                                ),
                                Text(
                                  filtering
                                      ? "No matching outputs"
                                      : "No outputs yet",
                                  style: type.titleMedium,
                                ),
                                if (filtering)
                                  TextButton(
                                    onPressed: () {
                                      query.clear();
                                      kind.value = null;
                                    },
                                    child: const Text("Clear filters"),
                                  )
                                else
                                  const Text(
                                    "Agent outputs and saved messages will appear here.",
                                    textAlign: TextAlign.center,
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (pinned.isNotEmpty) section("Pinned", pinned),
                  if (other.isNotEmpty)
                    section(filtering ? "Matches" : "All outputs", other),
                  if (rooms.length > limit.value)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: TextButton(
                          onPressed: () => limit.value += 20,
                          child: const Text("Load more chats"),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
        return LayoutBuilder(
          builder: (context, bounds) {
            final bool wide = bounds.maxWidth >= 840;
            final bool detail = current != null && selectedKey != null;
            final bool showList = wide || !detail;
            void close() => selected.value = null;
            return PopScope<void>(
              canPop: !detail,
              onPopInvokedWithResult: (popped, _) {
                if (!popped) close();
              },
              child: Scaffold(
                appBar: AppBar(
                  leading: BackButton(onPressed: detail ? close : null),
                  title: Row(
                    spacing: 20,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text("Gallery", style: type.titleLarge),
                            Text(
                              "${shown.length} ${shown.length == 1 ? "output" : "outputs"} · ${pinned.length} pinned",
                              style: type.labelSmall?.merge(figures),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      if (wide) Expanded(flex: 2, child: search),
                    ],
                  ),
                  actions: [
                    if (showList)
                      Padding(
                        padding: const EdgeInsets.only(right: 16),
                        child: toggle,
                      ),
                  ],
                ),
                body: SafeArea(
                  child: Row(
                    children: [
                      if (showList) Expanded(child: catalog(wide: wide)),
                      if (detail)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(10, 8, 12, 12),
                            child: Material(
                              color: cs.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(24),
                              clipBehavior: Clip.antiAlias,
                              child: _GalleryInspector(
                                key: ValueKey((
                                  selectedKey,
                                  current.rev,
                                  current.event.eventId,
                                )),
                                item: current,
                                agent: name(current),
                                close: close,
                                pin: () => unawaited(pin(selectedKey)),
                                open: (ask) => open(current, ask: ask),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

String _galleryLabel(String kind) => switch (kind) {
  "doc" => "Docs",
  "diff" => "Diffs",
  "table" => "Tables",
  "form" => "Forms",
  "diagram" => "Diagrams",
  "chart" => "Charts",
  "media" => "Media",
  "message" => "Messages",
  "pitch" => "Pitches",
  "research" => "Research",
  "mock" => "Mockups",
  "piece" => "Widgets",
  "list" => "Lists",
  "questions" => "Questions",
  "choices" => "Choices",
  "cards" => "Cards",
  _ => "Other",
};

class _GalleryViewToggle extends StatelessWidget {
  const new({required this.grid, required this.onSetGrid});
  final bool grid;
  final ValueChanged<bool> onSetGrid;

  @override
  Widget build(BuildContext c) {
    final ColorScheme cs = Theme.of(c).colorScheme;
    Widget seg({
      required IconData icon,
      required String tip,
      required bool active,
      required BorderRadius radius,
      required VoidCallback onTap,
    }) => Tooltip(
      message: tip,
      child: Material(
        color: active ? cs.secondaryContainer : cs.surfaceContainerHigh,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 40,
            height: 38,
            child: Icon(
              icon,
              size: 19,
              color: active ? cs.onSecondaryContainer : cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 2,
      children: [
        seg(
          icon: Symbols.grid_view_rounded,
          tip: "Grid view",
          active: grid,
          radius: const BorderRadius.horizontal(
            left: Radius.circular(20),
            right: Radius.circular(5),
          ),
          onTap: () => onSetGrid(true),
        ),
        seg(
          icon: Symbols.view_list_rounded,
          tip: "List view",
          active: !grid,
          radius: const BorderRadius.horizontal(
            left: Radius.circular(5),
            right: Radius.circular(20),
          ),
          onTap: () => onSetGrid(false),
        ),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<bool>("grid", grid))
      ..add(ObjectFlagProperty<ValueChanged<bool>>.has("onSetGrid", onSetGrid));
  }
}

class _GalleryTile extends StatelessWidget {
  const new({
    required this.item,
    required this.agent,
    required this.grid,
    required this.first,
    required this.last,
    required this.selected,
    required this.inspect,
    required this.pin,
  });
  final GalleryItem item;
  final String agent;
  final bool grid;
  final bool first;
  final bool last;
  final bool selected;
  final VoidCallback inspect;
  final VoidCallback pin;
  @override
  Widget build(BuildContext c) {
    final ThemeData theme = Theme.of(c);
    final ColorScheme cs = theme.colorScheme;
    final TextTheme type = theme.textTheme;
    final preview = Material(
      color: cs.surfaceContainerLow,
      borderRadius: BorderRadius.circular(grid ? 14 : 12),
      clipBehavior: Clip.antiAlias,
      child: _GalleryPreview(item, compact: !grid),
    );
    final title = Text(
      item.title,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: type.titleSmall,
    );
    final mark = IconButton.filledTonal(
      tooltip: "Unpin",
      onPressed: pin,
      style: IconButton.styleFrom(
        backgroundColor: cs.primaryContainer,
        foregroundColor: cs.onPrimaryContainer,
        minimumSize: const Size.square(26),
        padding: const EdgeInsets.all(5),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: const Icon(Symbols.keep_rounded, fill: 1, size: 15),
    );
    final TextStyle? stamp = type.labelSmall
        ?.merge(figures)
        .copyWith(color: cs.onSurfaceVariant);
    final footer = Row(
      spacing: 5,
      children: [
        CircleAvatar(
          radius: 9,
          backgroundColor: cs.secondaryContainer,
          child: Text(
            agent.characters.take(1).toString(),
            style: type.labelSmall,
          ),
        ),
        Expanded(
          child: Text(
            "$agent · ${item.kind[0].toUpperCase()}${item.kind.substring(1)}${item.rev > 0 ? " v${item.rev}" : ""}",
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: stamp,
          ),
        ),
        Ago(item.event.time, style: stamp),
      ],
    );
    return SettingsSurface(
      above: grid || first ? 0 : 1,
      below: grid || last ? 0 : 1,
      selected: selected,
      child: InkWell(
        onTap: inspect,
        onLongPress: pin,
        child: grid
            ? Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: 108,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          preview,
                          if (item.pinned)
                            Positioned(right: 4, top: 4, child: mark),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: title,
                    ),
                    const Spacer(),
                    Padding(padding: const EdgeInsets.all(4), child: footer),
                  ],
                ),
              )
            : Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  spacing: 12,
                  children: [
                    SizedBox(width: 58, height: 48, child: preview),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 5,
                        children: [title, footer],
                      ),
                    ),
                    if (item.pinned) mark,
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
      ..add(
        DiagnosticsProperty<GalleryItem>(
          "item",
          item,
          showName: false,
          description: item.kind,
        ),
      )
      ..add(StringProperty("agent", agent))
      ..add(DiagnosticsProperty<bool>("grid", grid))
      ..add(DiagnosticsProperty<bool>("first", first))
      ..add(DiagnosticsProperty<bool>("last", last))
      ..add(DiagnosticsProperty<bool>("selected", selected))
      ..add(ObjectFlagProperty<VoidCallback>.has("inspect", inspect))
      ..add(ObjectFlagProperty<VoidCallback>.has("pin", pin));
  }
}

class _GalleryInspector extends HookWidget {
  const new({
    required this.item,
    required this.agent,
    required this.close,
    required this.pin,
    required this.open,
    super.key,
  });
  final GalleryItem item;
  final String agent;
  final VoidCallback close;
  final VoidCallback pin;
  final ValueChanged<bool> open;
  @override
  Widget build(BuildContext c) {
    final ThemeData theme = Theme.of(c);
    final ColorScheme cs = theme.colorScheme;
    final TextTheme type = theme.textTheme;
    final List<BodyBlock> blocks = useLinkedBody(
      item.event.body,
      type.bodyMedium!,
      link: cs.primary,
      editorial: true,
    );
    final Widget? piece = item.piece == null ? null : galleryPiece(item.piece!);
    return Column(
      children: [
        Expanded(
          child: SelectionArea(
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.all(16),
                  sliver: SliverList.list(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              "${item.kind.toUpperCase()}${item.rev > 0 ? " · v${item.rev}" : ""}",
                              style: type.labelMedium?.merge(figures),
                            ),
                          ),
                          IconButton(
                            tooltip: item.pinned ? "Unpin" : "Pin",
                            icon: Icon(
                              Symbols.keep_rounded,
                              fill: item.pinned ? 1 : 0,
                            ),
                            onPressed: pin,
                          ),
                          IconButton(
                            tooltip: "Close preview",
                            onPressed: close,
                            icon: const Icon(Symbols.close_rounded),
                          ),
                        ],
                      ),
                      Text(item.title, style: type.headlineSmall),
                      Row(
                        children: [
                          Expanded(child: Text(agent, style: type.bodySmall)),
                          Ago(item.event.time, style: type.bodySmall),
                        ],
                      ),
                      const SizedBox(height: 20),
                      if (item.event.media case final media?)
                        Center(child: QuoteThumb(media: media, size: 200)),
                      if (piece != null &&
                          const {
                            "form",
                            "questions",
                            "choices",
                            "cards",
                            "list",
                          }.contains(item.kind))
                        const Padding(
                          padding: EdgeInsets.only(bottom: 12),
                          child: Text("Open the chat to respond."),
                        ),
                      if (piece != null)
                        piece
                      else if (item.diffs.isEmpty)
                        BodyBlocks(blocks),
                    ],
                  ),
                ),
                for (final file in item.diffs) ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        "${file.file} · ${file.status}",
                        style: type.titleSmall,
                      ),
                    ),
                  ),
                  SliverLayoutBuilder(
                    builder: (context, bounds) {
                      final List<String> lines = diffLines(
                        file.patch,
                        compact: bounds.crossAxisExtent < 600,
                      );
                      return SliverList.builder(
                        itemCount: lines.length,
                        itemBuilder: (context, i) =>
                            diffLine(context, lines[i]),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              FilledButton.tonal(
                onPressed: () => open(false),
                child: const Text("Jump to chat"),
              ),
              FilledButton(
                onPressed: () => open(true),
                child: const Text("Ask about this"),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(
        DiagnosticsProperty<GalleryItem>(
          "item",
          item,
          showName: false,
          description: item.kind,
        ),
      )
      ..add(StringProperty("agent", agent))
      ..add(ObjectFlagProperty<VoidCallback>.has("close", close))
      ..add(ObjectFlagProperty<VoidCallback>.has("pin", pin))
      ..add(ObjectFlagProperty<ValueChanged<bool>>.has("open", open));
  }
}

class _GalleryPreview extends StatelessWidget {
  const new(this.item, {required this.compact});
  final GalleryItem item;
  final bool compact;
  @override
  Widget build(BuildContext c) {
    final ColorScheme cs = Theme.of(c).colorScheme;
    final AgentMap? data = item.piece?.current.data;
    final IconData icon = switch (item.kind) {
      "media" => Symbols.image_rounded,
      "chart" => Symbols.bar_chart_rounded,
      "table" => Symbols.table_chart_rounded,
      "diff" => Symbols.difference_rounded,
      "form" || "choices" || "questions" => Symbols.checklist_rounded,
      "diagram" => Symbols.account_tree_rounded,
      "cards" => Symbols.dashboard_rounded,
      _ => Symbols.description_rounded,
    };
    final fallback = Icon(icon, color: cs.primary, size: compact ? 23 : 32);
    if (item.event.media case final media?) {
      return Center(
        child: QuoteThumb(
          media: media,
          size: compact ? 48 : 108,
          fallback: fallback,
        ),
      );
    }
    if (item.kind == "chart" && data != null) {
      return Padding(
        padding: const EdgeInsets.all(9),
        child: galleryChart(data) ?? fallback,
      );
    }
    final lines = <String>[];
    var adds = 0;
    var removes = 0;
    if (item.diffs.isNotEmpty) {
      for (final AgentDiff file in item.diffs) {
        for (final String line in file.patch.split("\n")) {
          if (line.startsWith("+++ ") || line.startsWith("--- ")) {
            continue;
          }
          if (line.startsWith("+")) {
            adds++;
          } else if (line.startsWith("-")) {
            removes++;
          } else {
            continue;
          }
          if (lines.length < 4) lines.add(line);
        }
      }
    } else if (data != null) {
      final Object? rows =
          data["rows"] ??
          data["fields"] ??
          data["items"] ??
          data["questions"] ??
          data["nodes"];
      if (data["columns"] case final List<Object?> cols) {
        lines.add(cols.take(3).join("    "));
      }
      if (rows is List<Object?>) {
        for (final Object? row in rows.take(4)) {
          if (row is List<Object?>) lines.add(row.take(3).join("    "));
          if (row is Map<String, dynamic>) {
            lines.add(
              (row["label"] ?? row["title"] ?? row["question"] ?? "")
                  .toString(),
            );
          }
        }
      }
    } else if (item.event.body != item.title) {
      lines.addAll(item.event.body.split("\n").take(5));
    }
    if (lines.isEmpty) return fallback;
    return ExcludeSemantics(
      child: Padding(
        padding: EdgeInsets.all(compact ? 6 : 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 3,
          children: [
            if (!compact)
              Padding(
                padding: EdgeInsets.only(right: item.pinned ? 24 : 0),
                child: Row(
                  children: [
                    Icon(icon, size: 16, color: cs.primary),
                    if (item.diffs.isNotEmpty)
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text.rich(
                            TextSpan(
                              style: figures.copyWith(fontSize: 11),
                              children: [
                                TextSpan(
                                  text: "+$adds  ",
                                  style: TextStyle(color: cs.primary),
                                ),
                                TextSpan(
                                  text: "−$removes",
                                  style: TextStyle(color: cs.error),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            for (final line in lines.take(compact ? 3 : 4))
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    color: line.startsWith("+")
                        ? cs.primaryContainer
                        : line.startsWith("-")
                        ? cs.errorContainer
                        : Colors.transparent,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      line,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(
                        fontFamily: item.kind == "diff"
                            ? "IBM Plex Mono"
                            : null,
                        fontSize: compact ? 6 : 10,
                      ),
                    ),
                  ),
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
      ..add(
        DiagnosticsProperty<GalleryItem>(
          "item",
          item,
          showName: false,
          description: item.kind,
        ),
      )
      ..add(DiagnosticsProperty<bool>("compact", compact));
  }
}
