// Inbox ListTile adapted from OpenBubbles / BlueBubbles CupertinoConversationTile
// (Apache-2.0). Loom supplies merged rows, badge fan and unread tint; see third_party/openbubbles/NOTICE.
import "dart:async";
import "dart:collection";
import "dart:math" as math;

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        EnumProperty,
        FlagProperty,
        IntProperty,
        IterableProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:flutter/gestures.dart" show PointerDeviceKind;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:go_router/go_router.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/build_info.dart";
import "../../../app/shell.dart";
import "../../../app/theme.dart";
import "../../../components/ago.dart";
import "../../../components/avatar.dart";
import "../../../components/empty_state.dart";
import "../../../components/history_progress.dart";
import "../../../components/identity.dart";
import "../../../components/knot_loader.dart";
import "../../../components/photo.dart";
import "../../../components/preview_label.dart";
import "../../../components/scroll_edge_fade.dart";
import "../../../components/section.dart";
import "../../conversation/presentation/body_text.dart";
import "../../conversation/presentation/conversation_page.dart";
import "../../conversation/presentation/message_parts.dart" show QuoteThumb;
import "../../ghost/ghost_ui.dart";
import "../../networks/registry.dart";
import "../../people/application/address_book.dart";
import "../../people/application/people.dart";
import "../../people/presentation/contact_link_page.dart";
import "../../people/presentation/contact_profile.dart";
import "../../people/presentation/directory_page.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../../settings/application/preferences.dart";
import "../../settings/presentation/chat_preferences.dart";
import "../../settings/presentation/open_settings.dart";
import "../../settings/presentation/settings_page.dart";
import "../application/inbox_rows.dart";
import "../application/room_actions.dart";
import "../application/room_reads.dart";
import "chat_menu.dart";
import "pin_drag.dart";
import "swipe_row.dart";

/// A pin's short label: a person's first name, but a whole group name
/// ("diddyblud, 26096" must not become "diddyblud,").
/// A pin tile's label, as Beeper's pins row has it: a DM shows its
/// person's first name ("Theo" for "Theo Ellis", even when the room's
/// computed name lists a bridge user after a comma); a group or a named
/// room ("Notes to self") shows its whole name. The chat list and header
/// keep the full name.
String pinLabel(String name, {required bool direct}) {
  final n = name.trim();
  if (!direct) return n;
  final first = n.split(",").first.trim().split(RegExp(r"\s+")).first;
  return first.length < 2 ? n : first;
}

class Inbox extends HookConsumerWidget {
  const new({
    required this.session,
    super.key,
    this.search = false,
    this.initialFilter,
  });
  final LoomSession session;
  final bool search;

  /// The search folder to open on, such as "Archive"; "All" when null.
  final String? initialFilter;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final registry = ref.watch(networkRegistryProvider(session));
    // The inbox selects the few preferences it draws instead of watching
    // Control whole: a chat setting saved elsewhere must not rebuild every
    // row. Actions read Control when they run.
    Control prefs() => ref.read(controlProvider(session));
    final book = ref.watch(addressBookProvider(session));
    final dragging = useState(false);
    GhostController ghost() => ref.read(ghostProvider(session));
    final (:expanded, :left, :right) = ref.watch(
      controlProvider(session).select(
        (p) => (
          expanded: p.value("pins.expanded", false),
          left: p.value<String>("swipe.left", ""),
          right: p.value<String>("swipe.right", ""),
        ),
      ),
    );
    final accountFilter = useState<String?>(null);
    final filter = useState(search ? initialFilter ?? "All" : "Chats");
    final query = useState("");
    final sidebarSelection = SelectedSidebarChat.maybeOf(c);
    final selectedPersonId = !c.isWide
        ? null
        : sidebarSelection != null
        ? sidebarSelection.personId
        : ref.watch(selectedChatProvider.select((s) => s?.personId));
    // The chat whose last menu action failed: its row says so in place of
    // its preview until the next action (no snackbars, Eli).
    final failed = useState<String?>(null);
    final scroll = useScrollController();
    void open(Contact p, {String? room}) {
      ref.read(preferencesProvider.notifier).tick();
      if (GoRouter.maybeOf(c) case final router?) {
        router.go(
          Uri(pathSegments: ["", "room", room ?? p.routes.first.roomId])
              .toString(),
        );
        return;
      }
      // Phones select too, so widening the window keeps this chat open.
      ref.read(selectedChatProvider.notifier).open((
        personId: p.id,
        roomId: room,
      ));
      if (c.isWide) return;
      unawaited(
        c.openPage<void>(
          Conversation(
            session: session,
            person: p,
            initialRoom: room,
            tick: ref.read(preferencesProvider.notifier).tick,
          ),
        ),
      );
    }

    void directory(String title) {
      unawaited(
        c.openPage<void>(
          DirectoryPage(
            title: title,
            session: session,
            settings: SettingsPage(session: session),
            onOpen: open,
          ),
        ),
      );
    }

    final s = ref.watch(
      inboxRowsProvider(
        session,
        all: !search && filter.value == "Chats",
        account: accountFilter.value,
      ),
    );
    final rooms = ref.watch(roomMapProvider(session));
    // Rows the first sync left without a preview stay loading until this
    // fill reaches their room (#330); more rooms make it go round again.
    final roomIds = rooms.keys.toISet();
    useEffect(() {
      if (roomIds.isNotEmpty) unawaited(registry.fillPreviews(roomIds));
      return null;
    }, [registry, roomIds]);
    final data = s.value?.unlock ?? <ThreadRow>[];
    // Each login with its chip name, in room order, for the search filter.
    final accounts = ref.watch(
      controlProvider(session).select((p) {
        final owners = <String, Network>{
          for (final r in rooms.values)
            if (p.account(r.id) case final String owner)
              owner: networkOf(r.network),
        };
        return [
          for (final MapEntry(:key, :value) in owners.entries)
            (
              scope: key,
              network: value,
              name: p.value("name", value.label, scope: key),
            ),
        ].lock;
      }),
    );
    final archived = data.where((r) => r.folder == Folder.archive).length;
    final visible = data
        .where(
          (r) =>
              (search && filter.value == "All" ||
                  r.folder ==
                      (filter.value == "Archive"
                          ? Folder.archive
                          : filter.value == "Low"
                          ? Folder.low
                          : filter.value == "Bridges"
                          ? Folder.bridges
                          : Folder.inbox)) &&
              (search || r.contact.kind.name == filter.value.toLowerCase()) &&
              (r.contact.name.toLowerCase().contains(
                    query.value.toLowerCase(),
                  ) ||
                  _flat(previewOf(r.latest.body))
                      .toLowerCase()
                      .contains(query.value.toLowerCase())),
        )
        .toList();
    // Search ranks name matches above message matches (review 12-03); the
    // sort is stable, so each group keeps its recency order.
    if (query.value.isNotEmpty) {
      final q = query.value.toLowerCase();
      final order = {for (final (i, r) in visible.indexed) r: i};
      int rank(ThreadRow r) =>
          (r.contact.name.toLowerCase().contains(q) ? 0 : 1 << 20) + order[r]!;
      visible.sort((a, b) => rank(a) - rank(b));
    }
    // A filter narrows the inbox. A pin still opens the full contact.
    final complete = search || accountFilter.value != null
        ? ref.watch(inboxRowsProvider(session)).value ?? const <ThreadRow>[]
        : data;
    final fullByRoom = {
      for (final row in complete)
        for (final route in row.contact.routes) route.roomId: row,
    };
    final byContact = {
      for (final row in visible)
        (fullByRoom[row.latest.roomId] ?? row).contact.id: row,
    };
    // Pins belong to contacts of either kind, so Chats and Channels each
    // lead with their own; the Archive, Low and Bridges folders list theirs
    // as rows.
    final showPins =
        !search && (filter.value == "Chats" || filter.value == "Channels") ||
        search &&
            accountFilter.value != null &&
            filter.value == "All" &&
            query.value.isEmpty;
    // A contact without a chat yet is a person, so it pins in Chats.
    final cards = {
      if (showPins && accountFilter.value == null && filter.value == "Chats")
        for (final card in book.cards)
          if (card.routes.isEmpty) card.id: card,
    };
    final ids = <String>{
      if (showPins)
        ...book.pinIds.where(
          (id) => byContact.containsKey(id) || cards.containsKey(id),
        ),
      // Also display sample pins in the offline preview.
      if (showPins)
        for (final entry in byContact.entries)
          if (entry.value.pinned) entry.key,
    };
    final pins = ids.take(expanded || dragging.value ? ids.length : 6).toList();
    if (showPins) {
      visible.removeWhere(
        (r) => ids.contains((fullByRoom[r.latest.roomId] ?? r).contact.id),
      );
    }
    void move(String id, String target) {
      final index = book.pinIds.indexOf(target);
      if (index < 0 || id == target) return;
      unawaited(
        book.move(id, index).catchError((Object _) {
          if (c.mounted) failed.value = id;
        }),
      );
    }

    // Channels sit under their server or workspace, else their network
    // (#103, #42): the most recently active group first, each in recency
    // order. Maps the row index that starts a group to its heading.
    final headers = <int, String>{};
    if (!search && filter.value == "Channels") {
      // A copy: the selector reruns after [visible] is regrouped below.
      final channels = [...visible];
      final routes = [
        for (final r in channels)
          r.contact.routes.firstWhere(
            (e) => e.roomId == r.latest.roomId,
            orElse: () => r.contact.routes.first,
          ),
      ];
      // A heading falls back to the chat name only without a server.
      final names = ref.watch(
        controlProvider(session).select(
          (p) => [
            for (final (i, r) in channels.indexed)
              rooms[r.latest.roomId]?.server ??
                  p.label(routes[i].roomId, routes[i].network.label),
          ].lock,
        ),
      );
      final groups = <String, List<ThreadRow>>{};
      for (final (i, r) in channels.indexed) {
        (groups[names[i]] ??= []).add(r);
      }
      visible
        ..clear()
        ..addAll(groups.values.expand((g) => g));
      var at = 0;
      for (final MapEntry(:key, :value) in groups.entries) {
        headers[at] = key;
        at += value.length;
      }
    }
    // Rooms whose rows prefix their preview with the server name.
    final shown = [...visible];
    final servers = ref.watch(
      controlProvider(session).select(
        (p) => {
          for (final r in shown)
            if (r.contact.routes.any(
              (e) =>
                  e.roomId == r.latest.roomId &&
                  p.value("servers", false, scope: roomScope(e.roomId)),
            ))
              r.latest.roomId,
        }.lock,
      ),
    );
    // Filtering is a property of the inbox only. Resolve the complete
    // person and the same initial send route as the unfiltered row.
    void pick(ThreadRow row) {
      final full = fullByRoom[row.latest.roomId] ?? row;
      open(full.contact, room: full.latest.roomId);
    }

    // People can be combined by hand; group chats cannot.

    final direct = {
      for (final room in rooms.values)
        if (room.isDirect) room.id,
    };

    final leftSwipe = swipeChoice(left);
    final rightSwipe = swipeChoice(right);
    final hoverActions = [
      for (final a in {rightSwipe, leftSwipe})
        if (a != SwipeChoice.none && a != SwipeChoice.setup) a,
    ];
    // Swipe, the chat menu and the chat header all flip this one flag: the
    // contact's (or group's), shown in place on the row. No snackbar.
    Future<void> toggleGhost(ThreadRow r) async {
      final person = (fullByRoom[r.latest.roomId] ?? r).contact;
      final rooms = [for (final e in person.routes) e.roomId];
      final g = ghost();
      ref.read(preferencesProvider.notifier).tick();
      if (!contactGhosted(g, person)) {
        return await g.setChat(person.id, ghostForever, rooms: rooms);
      }
      // Off means off on every linked route, including a room flag kept
      // from before the contact was linked.
      for (final id in [person.id, ...rooms]) {
        if (g.isChatActive(id)) await g.setChat(id, null);
      }
    }

    Future<void> applyChatAction(ThreadRow r, ChatAction picked) async {
      failed.value = null;
      final people = ref.read(manualPeopleProvider(session).notifier);
      try {
        final person = (fullByRoom[r.latest.roomId] ?? r).contact;
        if (picked == ChatAction.pin) {
          return await book.pin(person.id, !book.pinIds.contains(person.id));
        }
        if (picked == ChatAction.split) return await people.split(r.contact);
        if (picked == ChatAction.ghost) return await toggleGhost(r);
        if (picked == ChatAction.combine) {
          if (!c.mounted) return;
          return await c.openPage<void>(
            ContactLinkPage(session: session, contact: person),
          );
        }
        final markUnread = picked == ChatAction.read && r.unread == 0;
        if (markUnread) forgetRoomRead(ref, session, r.latest.roomId);
        Future<void> read(String id) async {
          if (!c.mounted) return;
          // Ghosted routes stay unread; the row's own mark says why.
          if (ghost().isRoomProtected(id)) return;
          if (rooms[id]?.unread == BigInt.zero &&
              rooms[id]?.markedUnread == false) {
            return;
          }
          await markRoomRead(ref, session, id);
        }

        final ok = await applyRoomAction(
          r,
          (id) {
            final adapter = registry.forRoom(id);
            return switch (picked) {
              ChatAction.pin => throw StateError("Pins belong to contacts"),
              ChatAction.mute => adapter.setMuted(id, !r.muted),
              ChatAction.low => adapter.setLowPriority(
                id,
                r.folder != Folder.low,
              ),
              ChatAction.archive => adapter.setArchived(
                id,
                r.folder != Folder.archive,
              ),
              ChatAction.read =>
                r.unread > 0 ? read(id) : adapter.markUnread(id),
              ChatAction.combine ||
              ChatAction.split ||
              ChatAction.ghost => Future<void>.value(),
            };
          },
          markUnread: markUnread,
        );
        if (ok &&
            picked == ChatAction.archive &&
            r.folder != Folder.archive &&
            book.pinIds.contains(person.id)) {
          final archived = {for (final e in r.contact.routes) e.roomId};
          if (person.routes.every(
            (e) =>
                archived.contains(e.roomId) ||
                rooms[e.roomId]?.archived == true,
          )) {
            await book.pin(person.id, false);
          }
        }
        if (!ok && c.mounted) failed.value = r.contact.id;
      } on Object {
        if (c.mounted) failed.value = r.contact.id;
      }
    }

    Future<void> swipe(ThreadRow r, SwipeChoice action) async {
      if (action == SwipeChoice.setup) {
        await c.openPage<void>(
          SettingsPage(session: session, initialPage: "swipes"),
        );
        return;
      }
      if (action == SwipeChoice.none) return;
      if (action == SwipeChoice.ghost) {
        try {
          await toggleGhost(r);
        } on Object {
          if (c.mounted) failed.value = r.contact.id;
        }
        return;
      }
      await applyChatAction(r, ChatAction.values.byName(action.name));
    }

    // Chat-row long-press (stock1, 4); right-click on desktop and web.
    Future<void> rowMenu(
      BuildContext at,
      ThreadRow r,
      Widget lifted, {
      bool row = true,
    }) async {
      final box = at.findRenderObject()! as RenderBox;
      final origin = box.localToGlobal(Offset.zero);
      final picked = await c.showChatMenu(
        row: r,
        lifted: lifted,
        // A grid tile lifts as a full-width row at the tile's top.
        from: row
            ? origin & box.size
            : Rect.fromLTWH(
                0,
                origin.dy,
                math.min(384, MediaQuery.sizeOf(c).width),
                72,
              ),
        canArchive: true,
        canRead: r.contact.routes.any(
          (route) => !ghost().isRoomProtected(route.roomId),
        ),
        ghosted: contactGhosted(
          ghost(),
          (fullByRoom[r.latest.roomId] ?? r).contact,
        ),
        canCombine: r.contact.routes.every((e) => direct.contains(e.roomId)),
      );
      if (picked == null || !c.mounted) return;
      await applyChatAction(r, picked);
    }

    return Scaffold(
      // Search (stock1, 3 search pill): one 48 dp pill holding back, the
      // field and the account button, in place of a stock AppBar.
      appBar: search
          ? AppBar(
              automaticallyImplyLeading: false,
              toolbarHeight: 68,
              titleSpacing: 12,
              title: Container(
                height: 48,
                decoration: BoxDecoration(
                  color: Theme.of(c).colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: "Back",
                      onPressed: () => Navigator.maybePop(c),
                      icon: const Icon(Symbols.arrow_back_rounded, size: 22),
                    ),
                    Expanded(
                      child: TextField(
                        // Opened on a folder, the list comes first.
                        autofocus: initialFilter == null,
                        onChanged: (v) => query.value = v.trim(),
                        style: type(
                          16,
                          FontWeight.w400,
                          Theme.of(c).colorScheme.onSurface,
                        ),
                        decoration: const InputDecoration(
                          hintText: "Search conversations",
                          filled: false,
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(vertical: 12),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                        ),
                      ),
                    ),
                    // Not mocked yet: the toolbar has no avatar (o.png), so
                    // account and settings sit in the search pill.
                    IconButton(
                      tooltip: "Account and Settings",
                      onPressed: () =>
                          c.openSettings(SettingsPage(session: session)),
                      icon: AccountPhoto(session: session, size: 24),
                    ),
                  ],
                ),
              ),
            )
          : null,
      body: SafeArea(
        child: UnfadedScrollbar(
          controller: scroll,
          child: Stack(
            children: [
              CustomScrollView(
                controller: scroll,
                scrollBehavior: UnfadedScrollbar.none(c),
                slivers: [
                  if (search && accounts.isNotEmpty)
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: 52,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          children: [
                            for (final x in accounts)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: FilterChip(
                                  label: Text(x.name),
                                  avatar: AccountMark(
                                    session: session,
                                    network: x.network,
                                    scope: x.scope,
                                    size: 20,
                                  ),
                                  selected: accountFilter.value == x.scope,
                                  onSelected: (on) =>
                                      accountFilter.value = on ? x.scope : null,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),

                  if (!search) const SliverToBoxAdapter(child: NewVersionBar()),
                  // Archived chats, one tap from the inbox (#424).
                  if (!search && archived > 0)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                        child: ListTile(
                          dense: true,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          leading: Icon(
                            Symbols.archive_rounded,
                            size: 20,
                            color: c.muted,
                          ),
                          title: const Text("Archived"),
                          trailing: Text(
                            "$archived",
                            style: type(13, FontWeight.w500, c.muted),
                          ),
                          onTap: () => c.openPage<void>(
                            Inbox(
                              session: session,
                              search: true,
                              initialFilter: "Archive",
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (search)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                        child: Wrap(
                          spacing: 8,
                          children: [
                            for (final f in [
                              "All",
                              "Archive",
                              "Low",
                              "Bridges",
                            ])
                              // Segmented like stock3's choices: tonal
                              // stadiums, no outlines.
                              ChoiceChip(
                                label: Text(f),
                                selected: filter.value == f,
                                showCheckmark: false,
                                side: BorderSide.none,
                                shape: const StadiumBorder(),
                                backgroundColor: Theme.of(c)
                                    .colorScheme
                                    .surfaceContainerHigh,
                                selectedColor: Theme.of(c)
                                    .colorScheme
                                    .secondaryContainer,
                                onSelected: (_) => filter.value = f,
                              ),
                          ],
                        ),
                      ),
                    ),
                  if (pins.isNotEmpty) ...[
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(12, 16, 12, 0),
                      sliver: SliverGrid.builder(
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 3,
                              mainAxisExtent: 120,
                            ),
                        itemCount: pins.length,
                        itemBuilder: (c, i) {
                          final id = pins[i];
                          final filtered = byContact[id];
                          final r = filtered == null
                              ? null
                              : fullByRoom[filtered.latest.roomId] ?? filtered;
                          final person = r?.contact ?? cards[id]!;
                          final unread = r?.unread ?? 0;
                          final badge = accountFilter.value == null
                              ? null
                              : filtered?.latest.roomId;
                          void menu() {
                            if (r == null) {
                              showDialog<void>(
                                context: c,
                                builder: (d) => AlertDialog(
                                  title: Text(person.name),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(d),
                                      child: const Text("Cancel"),
                                    ),
                                    TextButton(
                                      onPressed: () {
                                        Navigator.pop(d);
                                        unawaited(book.pin(id, false));
                                      },
                                      child: const Text("Unpin"),
                                    ),
                                  ],
                                ),
                              );
                              return;
                            }
                            final lifted = Padding(
                              padding: const EdgeInsets.only(
                                left: 16,
                                right: 24,
                              ),
                              child: Row(
                                spacing: 16,
                                children: [
                                  Avatar(person, size: 40),
                                  Expanded(
                                    child: _RowText(
                                      session: session,
                                      roomId: r.latest.roomId,
                                      contact: person,
                                      time: r.latest.time,
                                      preview: _preview(r, rooms),
                                      unread: unread,
                                      delivery: r.latest.delivery,
                                      failed: failed.value == id,
                                    ),
                                  ),
                                ],
                              ),
                            );
                            unawaited(
                              rowMenu(c, filtered!, lifted, row: false),
                            );
                          }

                          return PinDrag(
                            key: ValueKey(id),
                            id: id,
                            enabled: accountFilter.value == null,
                            selected: selectedPersonId == id,
                            onMove: move,
                            onDrag: (active) => dragging.value = active,
                            onMenu: menu,
                            onOpen: () {
                              if (r != null) {
                                pick(r);
                              } else {
                                unawaited(
                                  openContactProfile(c, session, person),
                                );
                              }
                            },
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Column(
                                children: [
                                  Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      GhostRowEffect(
                                        session: session,
                                        contact: person,
                                        radius: 32,
                                        child: Hero(
                                          tag: id,
                                          child: Avatar(
                                            person,
                                            size: 64,
                                            active: r?.latest.roomId,
                                            onlyBadge: badge,
                                          ),
                                        ),
                                      ),
                                      Positioned(
                                        top: 0,
                                        left: 0,
                                        child: GhostMark(
                                          session: session,
                                          contact: person,
                                          size: 18,
                                        ),
                                      ),
                                      if (unread > 0)
                                        Positioned(
                                          top: -2,
                                          right: -2,
                                          child: _Count(unread),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    pinLabel(
                                      person.name,
                                      direct: person.routes.every(
                                        (e) =>
                                            rooms[e.roomId]?.isDirect ?? false,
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
                                  if (failed.value == id ||
                                      unread > 0 &&
                                          r?.latest.delivery ==
                                              Delivery.received)
                                    Flexible(
                                      child: Builder(
                                        builder: (c) {
                                          if (failed.value == id) {
                                            return Text(
                                              "Couldn’t save",
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              textAlign: TextAlign.center,
                                              style: type(
                                                12,
                                                FontWeight.w400,
                                                c.muted,
                                              ),
                                            );
                                          }
                                          final parsed = previewPresentation(
                                            r!.latest.body,
                                          );
                                          return Row(
                                            mainAxisSize: MainAxisSize.min,
                                            spacing: 3,
                                            children: [
                                              if (parsed.icon case final icon?)
                                                Icon(
                                                  icon,
                                                  size: 13,
                                                  color: c.muted,
                                                ),
                                              Flexible(
                                                child: Text(
                                                  parsed.text,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  textAlign: TextAlign.center,
                                                  style: type(
                                                    12,
                                                    FontWeight.w400,
                                                    c.muted,
                                                  ),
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
                          );
                        },
                      ),
                    ),
                    if (ids.length > 6)
                      SliverToBoxAdapter(
                        child: Center(
                          child: TextButton.icon(
                            onPressed: () =>
                                prefs().set("pins.expanded", !expanded),
                            icon: Icon(
                              expanded
                                  ? Symbols.expand_less_rounded
                                  : Symbols.expand_more_rounded,
                            ),
                            label: Text(
                              expanded
                                  ? "Collapse"
                                  : "Expand (+${ids.length - 6})",
                            ),
                          ),
                        ),
                      ),
                    // Channels start with their server's heading instead.
                    if (visible.isNotEmpty && headers.isEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                          child: Text(
                            "Recent",
                            style: type(14, FontWeight.w500, c.muted),
                          ),
                        ),
                      ),
                  ],
                  const SliverToBoxAdapter(child: SizedBox(height: 12)),
                  if (!search)
                    SliverToBoxAdapter(child: HistoryProgress(session)),
                  if (visible.isEmpty && pins.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: s.hasError
                          ? const EmptyState(
                              Symbols.error_rounded,
                              "Can't load your chats",
                              "Check the connection; Loom retries on its own.",
                            )
                          : !s.hasValue
                          ? const KnotLoader()
                          : query.value.isNotEmpty
                          ? const EmptyState(
                              Symbols.search_off_rounded,
                              "No matches",
                              "Try a name, a number or words from a message.",
                            )
                          : filter.value == "Archive"
                          ? const EmptyState(
                              Symbols.archive_rounded,
                              "Nothing archived",
                              "Long-press a chat and pick Archive to tuck it here. New messages bring it back.",
                            )
                          : const EmptyState(
                              Symbols.chat_rounded,
                              "No chats yet",
                              "Start one with +, or connect a network in Settings.",
                            ),
                    ),
                  SliverList.builder(
                    itemCount: visible.length,
                    itemBuilder: (c, i) {
                      final r = visible[i];
                      final unread = r.unread;
                      final server = servers.contains(r.latest.roomId)
                          ? rooms[r.latest.roomId]?.server
                          : null;
                      final fullContact =
                          (fullByRoom[r.latest.roomId] ?? r).contact;
                      final row = SwipeRow(
                        key: ValueKey(r.contact.id),
                        left: leftSwipe,
                        right: rightSwipe,
                        run: (action) => unawaited(swipe(r, action)),
                        child: GhostRowEffect(
                          session: session,
                          contact: fullContact,
                          child: _InboxRow(
                            session: session,
                            contact: r.contact,
                            roomId: r.latest.roomId,
                            time: r.latest.time,
                            delivery: r.latest.delivery,
                            unread: unread,
                            preview: _preview(r, rooms).whenData(
                              (body) => server == null
                                  ? body
                                  : body.isEmpty
                                  ? server
                                  : "$server · $body",
                            ),
                            media: r.latest.media,
                            query: query.value,
                            failed: failed.value == r.contact.id,
                            selected:
                                selectedPersonId != null &&
                                (r.contact.id == selectedPersonId ||
                                    fullContact.id == selectedPersonId),
                            onTap: () => pick(r),
                            onMenu: (row, lifted) =>
                                unawaited(rowMenu(row, r, lifted)),
                            actions: hoverActions,
                            onAction: (a) => unawaited(swipe(r, a)),
                          ),
                        ),
                      );
                      final header = headers[i];
                      return header == null
                          ? row
                          : Column(
                              key: ValueKey("group $header"),
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              mainAxisSize: MainAxisSize.min,
                              children: [Section(header), row],
                            );
                    },
                  ),
                  SliverToBoxAdapter(
                    child: SizedBox(height: search ? 16 : 112),
                  ),
                ],
              ),
              if (!search) ...[
                // Rows fade under both edges and scroll on under the floating
                // toolbar and FAB, which keep their elevation (M3 FAB and
                // floating toolbar guidelines; Eli 12-05, #155): no solid band
                // hides them above it.
                const ScrollEdgeFade(extent: 16),
                const ScrollEdgeFade(extent: 48, bottom: true),
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 18,
                  child: _Toolbar(
                    selected: filter.value,
                    onSearch: () =>
                        c.openPage<void>(Inbox(session: session, search: true)),
                    onSelect: (name) {
                      ref.read(preferencesProvider.notifier).tick();
                      if (scroll.hasClients) scroll.jumpTo(0);
                      filter.value = name;
                    },
                    onNewChat: () => directory("New chat"),
                  ),
                ),
              ],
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
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<bool>("search", search))
      ..add(StringProperty("initialFilter", initialFilter));
  }
}

/// Unread count: a 20 dp primary pill (desktop9 rows and grid).
class _Count extends StatelessWidget {
  const new(this.n);
  final int n;

  @override
  Widget build(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    return Container(
      constraints: const BoxConstraints(minWidth: 20),
      height: 20,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: cs.primary,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        "$n",
        style: type(12, FontWeight.w700, cs.onPrimary).merge(figures),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(IntProperty("n", n));
  }
}

/// One line of text: a message body's line breaks would hide everything
/// after them in a one-line preview.
String _flat(String s) => s.replaceAll(RegExp(r"\s+"), " ").trim();

/// A match deep in a long message starts the preview just before it.
String _snippet(String text, String q) {
  final i = q.isEmpty ? -1 : text.toLowerCase().indexOf(q.toLowerCase());
  return i > 24 ? "…${text.substring(i - 16)}" : text;
}

/// [text] with every case-insensitive match of [q] in bold.
TextSpan _hits(String text, String q, TextStyle style, Color hit) {
  if (q.isEmpty) return TextSpan(text: text, style: style);
  final lower = text.toLowerCase();
  final needle = q.toLowerCase();
  final strong = style.copyWith(fontWeight: FontWeight.w800, color: hit);
  final spans = <TextSpan>[];
  var at = 0;
  for (var i = lower.indexOf(needle); i >= 0; i = lower.indexOf(needle, at)) {
    if (i > at) spans.add(TextSpan(text: text.substring(at, i)));
    spans.add(TextSpan(text: text.substring(i, i + q.length), style: strong));
    at = i + q.length;
  }
  if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
  return TextSpan(style: style, children: spans);
}

/// A row's preview as the core knows it: loading until the room's newest
/// message has been looked for, then its text, which is empty in a chat
/// with no messages (#330).
AsyncValue<String> _preview(ThreadRow r, Map<String, RoomSummary> rooms) =>
    r.latest.body.trim().isEmpty &&
        !(rooms[r.latest.roomId]?.previewSettled ?? true)
    ? const AsyncLoading()
    : AsyncData(r.latest.body);

/// One chat in the inbox list. It keeps its own pressed state, so pressing a
/// row rebuilds that row, not the whole inbox (#287).
class _InboxRow extends HookWidget {
  const new({
    required this.session,
    required this.contact,
    required this.roomId,
    required this.time,
    required this.delivery,
    required this.unread,
    required this.preview,
    required this.query,
    required this.failed,
    required this.onTap,
    required this.onMenu,
    required this.actions,
    required this.onAction,
    this.media,
    this.selected = false,
    super.key,
  });
  final LoomSession session;
  final Contact contact;
  final String roomId;
  final DateTime time;
  final Delivery delivery;
  final int unread;
  final AsyncValue<String> preview;
  final MediaInfo? media;
  final String query;
  final bool failed;
  final bool selected;
  final VoidCallback onTap;

  /// Opens the row menu from [BuildContext] with the lifted row.
  final void Function(BuildContext, Widget lifted)? onMenu;

  /// The swipe actions, offered as buttons while a mouse hovers the row.
  final List<SwipeChoice> actions;
  final ValueChanged<SwipeChoice> onAction;

  @override
  Widget build(BuildContext c) {
    final pressed = useState(false);
    final hovered = useState(false);

    Widget content({required bool hero}) => Padding(
      padding: const EdgeInsets.only(left: 16, right: 24),
      child: Row(
        children: [
          HeroMode(
            enabled: hero,
            child: Hero(
              tag: contact.id,
              child: Avatar(contact, size: 40, active: roomId),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: _RowText(
              session: session,
              roomId: roomId,
              contact: contact,
              time: time,
              preview: preview,
              media: media,
              unread: unread,
              delivery: delivery,
              query: query,
              failed: failed,
              covered: hero && hovered.value && onMenu != null,
            ),
          ),
        ],
      ),
    );
    final cs = Theme.of(c).colorScheme;
    return MouseRegion(
      onEnter: (e) => hovered.value = e.kind == PointerDeviceKind.mouse,
      onExit: (_) => hovered.value = false,
      child: Listener(
        onPointerDown: (_) => pressed.value = true,
        onPointerUp: (_) => pressed.value = false,
        onPointerCancel: (_) => pressed.value = false,
        child: AnimatedScale(
          scale: pressed.value && !MediaQuery.disableAnimationsOf(c)
              ? 0.985
              : 1,
          duration: c.motion,
          curve: Curves.easeOutBack,
          // M3 two-line list item, per the mocks: 72 dp, 40 dp avatar, 16/24
          // insets; unread is a bold name, a primary time and a primary count
          // badge.
          child: Semantics(
            selected: selected,
            child: Material(
              color: selected ? Theme.of(c).hoverColor : Colors.transparent,
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: Builder(
                builder: (row) => Stack(
                  children: [
                    InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: onTap,
                      onLongPress: onMenu == null
                          ? null
                          : () => onMenu!(row, content(hero: false)),
                      onSecondaryTap: onMenu == null
                          ? null
                          : () => onMenu!(row, content(hero: false)),
                      child: SizedBox(height: 72, child: content(hero: true)),
                    ),
                    // A mouse gets the swipe actions and the menu as buttons
                    // over the row's time and badge, since it cannot swipe.
                    if (hovered.value && onMenu != null)
                      Positioned(
                        top: 0,
                        bottom: 0,
                        right: 12,
                        child: Center(
                          child: Material(
                            color: cs.surfaceContainerHighest,
                            shape: const StadiumBorder(),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 2,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (final a in actions)
                                    IconButton(
                                      tooltip: a.label,
                                      onPressed: () => onAction(a),
                                      iconSize: 20,
                                      visualDensity: VisualDensity.compact,
                                      color: cs.onSurfaceVariant,
                                      icon: Icon(a.icon),
                                    ),
                                  IconButton(
                                    tooltip: "More",
                                    onPressed: () =>
                                        onMenu!(row, content(hero: false)),
                                    iconSize: 20,
                                    visualDensity: VisualDensity.compact,
                                    color: cs.onSurfaceVariant,
                                    icon: const Icon(
                                      Symbols.more_horiz_rounded,
                                    ),
                                  ),
                                ],
                              ),
                            ),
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
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<Contact>("contact", contact))
      ..add(StringProperty("roomId", roomId))
      ..add(DiagnosticsProperty<DateTime>("time", time))
      ..add(EnumProperty<Delivery>("delivery", delivery))
      ..add(IntProperty("unread", unread))
      ..add(DiagnosticsProperty<AsyncValue<String>>("preview", preview))
      ..add(DiagnosticsProperty<MediaInfo?>("media", media))
      ..add(StringProperty("query", query))
      ..add(FlagProperty("failed", value: failed, ifTrue: "failed"))
      ..add(FlagProperty("selected", value: selected, ifTrue: "selected"))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap))
      ..add(
        ObjectFlagProperty<void Function(BuildContext, Widget)>.has(
          "onMenu",
          onMenu,
        ),
      )
      ..add(IterableProperty<SwipeChoice>("actions", actions))
      ..add(
        ObjectFlagProperty<ValueChanged<SwipeChoice>>.has("onAction", onAction),
      );
  }
}

/// A chat row's name, time and preview. It watches its own room's name, so
/// a rename rebuilds this row, not the inbox.
class _RowText extends ConsumerWidget {
  const new({
    required this.session,
    required this.roomId,
    required this.contact,
    required this.time,
    required this.preview,
    required this.unread,
    this.media,
    this.delivery = Delivery.received,
    this.query = "",
    this.failed = false,
    this.covered = false,
  });
  final LoomSession session;
  final String roomId;

  /// The name shown until the room has its own.
  final Contact contact;
  final DateTime time;

  /// Loading while the core still looks for the room's newest message;
  /// then its text, empty in a chat with no messages yet (#330).
  final AsyncValue<String> preview;
  final MediaInfo? media;
  final int unread;

  /// The latest message's state: yours lead with "You:" and a tick, two
  /// once someone has read it (only networks with receipts send one).
  final Delivery delivery;

  /// Search text: matches in the name and preview are bold, so it is
  /// obvious why a row is listed.
  final String query;

  /// A pin, mute or other menu change didn't save: the preview line says so.
  final bool failed;

  /// The hover actions sit over the time and count, which hide meanwhile.
  final bool covered;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final name = ref.watch(roomNameProvider(session, roomId)) ?? contact.name;
    final cs = Theme.of(c).colorScheme;
    final bold = unread > 0;
    final own = delivery != Delivery.received && delivery != Delivery.system;
    final text = preview.value ?? "";
    final parsed = media != null
        ? mediaPreview(media!)
        : previewPresentation(text);
    final shown = own ? "You: ${parsed.text}" : parsed.text;
    final showThumb = media != null && QuoteThumb.shows(media!);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Expanded(
              child: Text.rich(
                _hits(
                  name,
                  query,
                  type(
                    16,
                    bold ? FontWeight.w700 : FontWeight.w500,
                    cs.onSurface,
                  ).copyWith(letterSpacing: .15),
                  cs.primary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            GhostMark(session: session, contact: contact),
            const SizedBox(width: 8),
            Visibility.maintain(
              visible: !covered,
              child: Ago(
                time,
                style: type(
                  12,
                  bold ? FontWeight.w600 : FontWeight.w400,
                  bold ? cs.primary : cs.onSurfaceVariant,
                ).merge(figures),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        if (failed)
          Row(
            spacing: 4,
            children: [
              Icon(Symbols.error_rounded, size: 16, color: cs.error, fill: 1),
              Expanded(
                child: Text(
                  "Not saved. Check the connection.",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: type(
                    14,
                    FontWeight.w400,
                    cs.error,
                  ).copyWith(letterSpacing: .25),
                ),
              ),
            ],
          )
        else
          Row(
            children: [
              if (own &&
                  delivery != Delivery.failed &&
                  text.trim().isNotEmpty) ...[
                Icon(
                  delivery == Delivery.read
                      ? Symbols.done_all_rounded
                      : Symbols.check_rounded,
                  size: 16,
                  semanticLabel: delivery == Delivery.read ? "Read" : "Sent",
                  color: delivery == Delivery.read
                      ? cs.primary
                      : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 4),
              ],
              if (!preview.isLoading && showThumb) ...[
                QuoteThumb(
                  session: session,
                  media: media!,
                  size: 18,
                  fallback: Icon(
                    QuoteThumb.icon(media!),
                    size: 15,
                    color: bold ? cs.onSurface : cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 4),
              ] else if (!preview.isLoading && parsed.icon != null) ...[
                Icon(
                  parsed.icon,
                  size: 15,
                  color: bold ? cs.onSurface : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 4),
              ],
              Expanded(
                // A row still filling its preview gets a skeleton line; a
                // chat with no messages leaves the line empty (Eli, #330).
                child: preview.isLoading
                    ? Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          width: 160,
                          height: 10,
                          margin: const EdgeInsets.symmetric(vertical: 4),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(5),
                          ),
                        ),
                      )
                    : Text.rich(
                        query.isEmpty
                            ? bodySpan(
                                _flat(shown),
                                type(
                                  14,
                                  FontWeight.w400,
                                  bold ? cs.onSurface : cs.onSurfaceVariant,
                                ).copyWith(letterSpacing: .25),
                                link: bold ? cs.onSurface : cs.onSurfaceVariant,
                              )
                            : _hits(
                                _snippet(_flat(previewOf(shown)), query),
                                query,
                                type(
                                  14,
                                  FontWeight.w400,
                                  bold ? cs.onSurface : cs.onSurfaceVariant,
                                ).copyWith(letterSpacing: .25),
                                cs.primary,
                              ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
              ),
              if (bold) ...[
                const SizedBox(width: 8),
                Visibility.maintain(visible: !covered, child: _Count(unread)),
              ],
            ],
          ),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(StringProperty("roomId", roomId))
      ..add(DiagnosticsProperty<Contact>("contact", contact))
      ..add(DiagnosticsProperty<DateTime>("time", time))
      ..add(DiagnosticsProperty<AsyncValue<String>>("preview", preview))
      ..add(DiagnosticsProperty<MediaInfo?>("media", media))
      ..add(IntProperty("unread", unread))
      ..add(EnumProperty<Delivery>("delivery", delivery))
      ..add(StringProperty("query", query))
      ..add(FlagProperty("failed", value: failed, ifTrue: "failed"))
      ..add(FlagProperty("covered", value: covered, ifTrue: "covered"));
  }
}

/// The inbox's M3 floating toolbar (locked 12-02 18:41, mock o.png): search,
/// a divider, then window slots (the selected one as wide as its label, others
/// 42 dp), and a separate 52 dp New chat FAB. Agents is off by default.
class _Toolbar extends StatelessWidget {
  const new({
    required this.selected,
    required this.onSearch,
    required this.onSelect,
    required this.onNewChat,
  });
  final String selected;
  final VoidCallback onSearch;
  final ValueChanged<String> onSelect;
  final VoidCallback onNewChat;

  static const List<(String, IconData)> _windows = [
    ("Chats", Symbols.chat_bubble_rounded),
    ("Channels", Symbols.tag_rounded),
  ];

  @override
  Widget build(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    const shadow = [
      BoxShadow(color: Color(0x99000000), blurRadius: 8, offset: Offset(0, 2)),
    ];
    final label = DefaultTextStyle.of(
      c,
    ).style.merge(type(14, FontWeight.w600, cs.onSecondaryContainer));
    final painter = TextPainter(
      text: TextSpan(text: selected, style: label),
      textDirection: Directionality.of(c),
      textScaler: MediaQuery.textScalerOf(c),
      maxLines: 1,
    )..layout();
    // The selected window fits its label: 14 dp, the icon, 7 dp, the label
    // and 14 dp. Everything else in the row takes 159 dp: the pill's 7 dp
    // edges, Search, the divider, the other window with its gap, this
    // window's gap and the New chat button.
    final chip = (56 + painter.width).ceilToDouble();
    painter.dispose();
    return LayoutBuilder(
      builder: (c, limits) {
        final labelled = limits.maxWidth >= 159 + chip;
        return SizedBox(
          height: 52,
          child: Row(
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(26),
                  boxShadow: shadow,
                ),
                child: Padding(
                  // 7 dp all round: a 52 dp pill like the FAB, per desktop9.
                  padding: const EdgeInsets.all(7),
                  child: Row(
                    children: [
                      SizedBox.square(
                        dimension: 38,
                        child: IconButton(
                          tooltip: "Search",
                          padding: EdgeInsets.zero,
                          color: cs.onSurfaceVariant,
                          onPressed: onSearch,
                          icon: const Icon(Symbols.search_rounded, size: 21),
                        ),
                      ),
                      Container(
                        width: 1,
                        height: 24,
                        margin: const EdgeInsets.symmetric(horizontal: 5),
                        color: cs.outlineVariant,
                      ),
                      for (final (name, icon) in _windows)
                        Padding(
                          padding: const EdgeInsets.only(right: 3),
                          child: Semantics(
                            button: true,
                            selected: name == selected,
                            label: name,
                            child: Tooltip(
                              message: name,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(19),
                                onTap: () => onSelect(name),
                                child: AnimatedContainer(
                                  duration: c.motion,
                                  curve: Curves.easeOutCubic,
                                  width: name == selected && labelled
                                      ? chip
                                      : 38,
                                  height: 38,
                                  decoration: BoxDecoration(
                                    color: name == selected
                                        ? cs.secondaryContainer
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(19),
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        icon,
                                        size: 21,
                                        fill: name == selected ? 1 : 0,
                                        color: name == selected
                                            ? cs.onSecondaryContainer
                                            : cs.onSurfaceVariant,
                                      ),
                                      if (name == selected && labelled) ...[
                                        const SizedBox(width: 7),
                                        Flexible(
                                          child: Text(
                                            name,
                                            maxLines: 1,
                                            overflow: TextOverflow.clip,
                                            style: label,
                                          ),
                                        ),
                                      ],
                                    ],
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
              const Spacer(),
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(17),
                  boxShadow: shadow,
                ),
                child: SizedBox.square(
                  dimension: 52,
                  child: FloatingActionButton(
                    tooltip: "New chat",
                    heroTag: null,
                    elevation: 0,
                    backgroundColor: cs.primaryContainer,
                    foregroundColor: cs.onPrimaryContainer,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(17),
                    ),
                    onPressed: onNewChat,
                    child: const Icon(Symbols.add_rounded, size: 26),
                  ),
                ),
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
      ..add(StringProperty("selected", selected))
      ..add(ObjectFlagProperty<VoidCallback>.has("onSearch", onSearch))
      ..add(ObjectFlagProperty<ValueChanged<String>>.has("onSelect", onSelect))
      ..add(ObjectFlagProperty<VoidCallback>.has("onNewChat", onNewChat));
  }
}
