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
    final ValueNotifier<bool> grid = useState(true);
    final ValueNotifier<String?> selected = useState<String?>(null);
    final ValueNotifier<String?> kind = useState<String?>(null);
    final TextEditingController query = useTextEditingController();
    final String term = useListenable(query).text.trim().toLowerCase();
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
    final List<String> kinds =
        items.values.map((item) => item.kind).toSet().toList()..sort();
    final String? filter = kinds.contains(kind.value) ? kind.value : null;
    String name(GalleryItem item) => contacts[item.event.roomId]!.name;
    final List<String> shown =
        items.keys.where((key) {
          final GalleryItem item = items[key]!;
          return (filter == null || item.kind == filter) &&
              [
                item.title,
                item.event.body,
                name(item),
              ].any((s) => s.toLowerCase().contains(term));
        }).toList()..sort((a, b) {
          final GalleryItem x = items[a]!;
          final GalleryItem y = items[b]!;
          if (x.pinned != y.pinned) return x.pinned ? -1 : 1;
          return y.event.time.compareTo(x.event.time);
        });
    final ColorScheme cs = Theme.of(c).colorScheme;
    if (items[selected.value] case final item?) {
      final Event event = item.event;
      final Contact person = contacts[event.roomId]!;
      void open({required bool ask}) {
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

      return PopScope<void>(
        canPop: false,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) selected.value = null;
        },
        child: Scaffold(
          appBar: AppBar(
            leading: BackButton(onPressed: () => selected.value = null),
            title: Text(name(item)),
          ),
          body: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(item.title, style: Theme.of(c).textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text(
                item.rev > 0 ? "${item.kind} · v${item.rev}" : "Saved message",
              ),
              const SizedBox(height: 20),
              SelectableText(event.body),
              const SizedBox(height: 24),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: () => open(ask: true),
                    child: const Text("Ask about this"),
                  ),
                  OutlinedButton(
                    onPressed: () => open(ask: false),
                    child: const Text("Jump to message"),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    Widget tile(String key) {
      final GalleryItem item = items[key]!;
      final pin = IconButton(
        tooltip: item.pinned ? "Unpin" : "Pin",
        icon: Icon(
          item.pinned ? Symbols.keep_off_rounded : Symbols.keep_rounded,
        ),
        onPressed: () async {
          book.store.put("galleryPin/$key", item.pinned ? null : true);
          await book.commit();
        },
      );
      void inspect() => selected.value = key;
      final title = Text(
        item.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(c).textTheme.titleMedium,
      );
      final label = Text(
        name(item),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(c).textTheme.bodySmall,
      );
      if (!grid.value) {
        return ListTile(
          onTap: inspect,
          title: title,
          subtitle: label,
          trailing: pin,
        );
      }
      return Card.filled(
        color: cs.surfaceContainerLow,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: inspect,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 8, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.kind.toUpperCase(),
                        style: Theme.of(c).textTheme.labelSmall
                            ?.copyWith(color: cs.primary),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    pin,
                  ],
                ),
                title,
                const Spacer(),
                label,
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text("Gallery"),
        actions: [
          IconButton(
            tooltip: grid.value ? "List view" : "Grid view",
            icon: Icon(
              grid.value
                  ? Symbols.view_list_rounded
                  : Symbols.grid_view_rounded,
            ),
            onPressed: () => grid.value = !grid.value,
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1040),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: TextField(
                    controller: query,
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Symbols.search_rounded),
                      hintText: "Search by title, text or agent",
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                if (kinds.isNotEmpty)
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      spacing: 8,
                      children: [
                        for (final k in <String?>[null, ...kinds])
                          ChoiceChip(
                            label: Text(k ?? "All"),
                            selected: filter == k,
                            onSelected: (_) => kind.value = k,
                          ),
                      ],
                    ),
                  ),
                if (streams.any((s) => s.isLoading))
                  const LinearProgressIndicator(),
                if (streams.any((s) => s.hasError))
                  const Text("Some chats couldn’t load."),
                if (rooms.length > limit.value)
                  TextButton(
                    onPressed: () => limit.value += 20,
                    child: const Text("Load more chats"),
                  ),
                Expanded(
                  child: shown.isEmpty
                      ? const Center(
                          child: Text("No matches in loaded messages"),
                        )
                      : GridView.builder(
                          padding: const EdgeInsets.all(8),
                          itemCount: shown.length,
                          gridDelegate:
                              SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: grid.value ? 280 : 1100,
                                mainAxisExtent:
                                    (grid.value ? 162 : 100) *
                                    MediaQuery.textScalerOf(c).scale(14) /
                                    14,
                              ),
                          itemBuilder: (_, i) => tile(shown[i]),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
