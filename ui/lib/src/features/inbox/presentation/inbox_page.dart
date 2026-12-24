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
        DoubleProperty,
        EnumProperty,
        FlagProperty,
        IntProperty,
        IterableProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:flutter/gestures.dart" show PointerDeviceKind;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/build_info.dart";
import "../../../app/screens.dart";
import "../../../app/shell.dart";
import "../../../app/theme.dart";
import "../../../components/ago.dart";
import "../../../components/avatar.dart";
import "../../../components/empty_state.dart";
import "../../../components/history_progress.dart";
import "../../../components/identity.dart";
import "../../../components/knot_loader.dart";
import "../../../components/network_mark.dart";
import "../../../components/photo.dart";
import "../../../components/preview_label.dart";
import "../../../components/scroll_edge_fade.dart";
import "../../../components/section.dart";
import "../../../components/touch_hold.dart";
import "../../../components/unfold.dart";
import "../../../shared/browser_menu.dart";
import "../../conversation/presentation/body_text.dart";
import "../../conversation/presentation/message_parts.dart" show QuoteThumb;
import "../../conversation/presentation/open_chat.dart";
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
import "../application/inbox_rows.dart";
import "../application/room_actions.dart";
import "../application/room_reads.dart";
import "chat_menu.dart";
import "pin_drag.dart";
import "swipe_row.dart";

part "channels_view.dart";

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
  const new({required this.session, super.key, this.search = false});
  final LoomSession session;
  final bool search;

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
    // Search, Chats and Channels are the bar's three destinations (#386);
    // Search has folders of its own.
    final tab = useState(search ? "Search" : "Chats");
    final folder = useState("All");
    final searching = tab.value == "Search";
    final filter = searching ? folder.value : tab.value;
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
    // The chats ticked by their photos (#423), by contact id.
    final picked = useState(const ISet<String>.empty());
    final scroll = useScrollController();
    // Where the bar's marker sits, in tabs: it follows a finger on the bar
    // and eases to the tab it lands on.
    final position = useAnimationController(
      upperBound: _Toolbar.tabs.length - 1,
      initialValue: _Toolbar.tabs.indexOf(tab.value).toDouble(),
    );
    // How much of the page is shown, and which side it leaves or enters
    // by. One page is ever on screen: it fades out along the way to the
    // next tab, the tab changes while nothing shows, and the new page fades
    // in from the other side (M3 shared axis, #386). A finger on the bar
    // scrubs the same change: the page is gone halfway between two tabs,
    // and the tab under the marker is the one that shows.
    final reveal = useAnimationController(initialValue: 1);
    final side = useRef<double>(0);
    final tracking = useRef(false);
    // The window to go back to from Search.
    final window = useRef("Chats");
    // Swaps the page. Only ever called while nothing shows.
    void change(String name) {
      ref.read(preferencesProvider.notifier).tick();
      if (scroll.hasClients) scroll.jumpTo(0);
      // The ticks belong to the page that is leaving.
      picked.value = const ISet.empty();
      if (tab.value == "Search") {
        query.value = "";
        accountFilter.value = null;
        folder.value = "All";
      } else {
        window.value = tab.value;
      }
      tab.value = name;
    }

    void go(String name) {
      final to = _Toolbar.tabs.indexOf(name);
      final leaving = name != tab.value;
      final out = leaving ? c.motion * (0.5 * reveal.value) : Duration.zero;
      final enter = c.motion * (1.2 * (leaving ? 1 : 1 - reveal.value));
      // The marker and the page arrive on the same frame.
      position.animateTo(
        to.toDouble(),
        duration: out + enter,
        curve: Curves.easeOutCubic,
      );
      unawaited(() async {
        if (leaving) {
          final from = _Toolbar.tabs.indexOf(tab.value);
          // A page caught on its way in leaves by the side it came from.
          if (reveal.value == 1) side.value = to > from ? -1 : 1;
          await reveal.animateTo(0, duration: out, curve: Curves.easeIn);
          if (!c.mounted) return;
          side.value = to > from ? 1 : -1;
          change(name);
        }
        await reveal.animateTo(1, duration: enter, curve: Curves.easeOutCubic);
      }());
    }

    void select(String name) {
      if (name == tab.value && reveal.value == 1) {
        // The tab you are on rolls its list back to the top (#390).
        if (!scroll.hasClients) return;
        if (c.motion == Duration.zero) {
          scroll.jumpTo(0);
        } else {
          scroll.animateTo(
            0,
            duration: c.springMotion,
            curve: Curves.easeOutCubic,
          );
        }
        return;
      }
      go(name);
    }

    void open(Contact p, {String? room}) {
      ref.read(preferencesProvider.notifier).tick();
      openChat(c, session, p, room: room);
    }

    void directory(String title) {
      unawaited(
        c.openPage<void>(
          DirectoryPage(
            title: title,
            session: session,
            settings: settingsPage(session: session),
            onOpen: open,
          ),
        ),
      );
    }

    final s = ref.watch(
      inboxRowsProvider(
        session,
        all: !searching && filter == "Chats",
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
              name: p.scopeName(key, value),
            ),
        ].lock;
      }),
    );
    final visible = data
        .where(
          (r) =>
              (searching && filter == "All" ||
                  r.folder ==
                      (filter == "Archive"
                          ? Folder.archive
                          : filter == "Low"
                          ? Folder.low
                          : filter == "Bridges"
                          ? Folder.bridges
                          : Folder.inbox)) &&
              (searching || r.contact.kind.name == filter.toLowerCase()) &&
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
    final complete = searching || accountFilter.value != null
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
    final channelsTab = !searching && filter == "Channels";
    // A Matrix space's rooms and a bridged community's groups stay in Chats
    // until they are sent to Channels by hand. Channels lists them under
    // their space so it can be browsed, and sent over in one go (#248).
    final waiting = [
      if (channelsTab)
        for (final r in data)
          if (r.folder == Folder.inbox &&
              r.contact.kind == Kind.chats &&
              rooms[r.latest.roomId]?.server != null)
            r,
    ];
    // Pins belong to contacts of either kind, so Chats and Channels each
    // lead with their own; the Archive, Low and Bridges folders list theirs
    // as rows.
    final showPins =
        !searching && (filter == "Chats" || filter == "Channels") ||
        searching &&
            accountFilter.value != null &&
            filter == "All" &&
            query.value.isEmpty;
    // A contact without a chat yet is a person, so it pins in Chats.
    final cards = {
      if (showPins && accountFilter.value == null && filter == "Chats")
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
    // A pinned channel also stays listed in its server's card (#436).
    if (showPins && !channelsTab) {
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

    // [on] sets the action's state outright, as a selection does for all
    // its chats at once; without it the action flips this chat's own.
    Future<void> applyChatAction(
      ThreadRow r,
      ChatAction picked, {
      bool? on,
    }) async {
      failed.value = null;
      final people = ref.read(manualPeopleProvider(session).notifier);
      try {
        final person = (fullByRoom[r.latest.roomId] ?? r).contact;
        if (picked == ChatAction.pin) {
          return await book.pin(
            person.id,
            on ?? !book.pinIds.contains(person.id),
          );
        }
        if (picked == ChatAction.moveChannel) {
          return await book.setChannel(
            person.id,
            on: person.kind != Kind.channels,
          );
        }
        if (picked == ChatAction.split) return await people.split(r.contact);
        if (picked == ChatAction.ghost) return await toggleGhost(r);
        if (picked == ChatAction.combine) {
          if (!c.mounted) return;
          return await c.openPage<void>(
            ContactLinkPage(session: session, contact: person),
          );
        }
        final toRead = on ?? r.unread > 0;
        final markUnread = picked == ChatAction.read && !toRead;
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

        final ok = await applyRoomAction(r, (id) {
          final adapter = registry.forRoom(id);
          return switch (picked) {
            ChatAction.pin => throw StateError("Pins belong to contacts"),
            ChatAction.mute => adapter.setMuted(id, on ?? !r.muted),
            ChatAction.low => adapter.setLowPriority(
              id,
              on ?? r.folder != Folder.low,
            ),
            ChatAction.archive => adapter.setArchived(
              id,
              on ?? r.folder != Folder.archive,
            ),
            ChatAction.read => toRead ? read(id) : adapter.markUnread(id),
            ChatAction.combine ||
            ChatAction.split ||
            ChatAction.moveChannel ||
            ChatAction.ghost => Future<void>.value(),
          };
        }, markUnread: markUnread);
        if (ok &&
            picked == ChatAction.archive &&
            (on ?? r.folder != Folder.archive) &&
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
          settingsPage(session: session, initialPage: "swipes"),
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

    // The ticked chats still listed here, and what the selection bar would
    // do to them: one state for all, so a mixed selection ends up alike.
    // Only rows on screen count: a search, folder or account filter that
    // hides a ticked chat also lets go of its tick, so the bar never acts
    // on a chat that cannot be seen.
    final chosen = picked.value.isEmpty
        ? const <ThreadRow>[]
        : [
            for (final r in visible)
              if (picked.value.contains(r.contact.id)) r,
          ];
    final onScreen = {for (final r in chosen) r.contact.id}.lock;
    useEffect(() {
      if (onScreen.length != picked.value.length) picked.value = onScreen;
      return null;
    }, [onScreen, picked.value]);
    // Ghost Mode keeps a chat unread, so read state is not the bar's to
    // change there; the chat menu hides it the same way.
    bool canRead(ThreadRow r) => r.contact.routes.any(
      (route) => !ghost().isRoomProtected(route.roomId),
    );
    // Watched, so the bar follows a chat ghosted while it is ticked.
    final unghosted = chosen.isEmpty
        ? const ISet<String>.empty()
        : ref.watch(
            ghostProvider(session).select(
              (g) => {
                for (final r in chosen)
                  if (r.contact.routes.any(
                    (route) => !g.isRoomProtected(route.roomId),
                  ))
                    r.contact.id,
              }.lock,
            ),
          );
    final readable = [
      for (final r in chosen)
        if (unghosted.contains(r.contact.id)) r,
    ];
    bool pinnedRow(ThreadRow r) => book.pinIds.contains(
      (fullByRoom[r.latest.roomId] ?? r).contact.id,
    );
    final batch = (
      // Null while no ticked chat can change: the bar then has no read
      // action at all.
      read: readable.isEmpty ? null : readable.any((r) => r.unread > 0),
      mute: chosen.any((r) => !r.muted),
      pin: chosen.any((r) => !pinnedRow(r)),
      archive: chosen.any((r) => r.folder != Folder.archive),
    );
    Future<void> applyToChosen(ChatAction action, {required bool on}) async {
      final rows = action == ChatAction.read ? readable : chosen;
      picked.value = const ISet.empty();
      String? bad;
      for (final r in rows) {
        await applyChatAction(r, action, on: on);
        if (!c.mounted) return;
        bad ??= failed.value;
      }
      failed.value = bad;
    }

    // Chat-row long-press (stock1, 4); right-click on desktop and web.
    Future<void> rowMenu(
      BuildContext at,
      ThreadRow r,
      Widget lifted, {
      Offset? pointer,
      bool row = true,
    }) async {
      final box = at.findRenderObject()! as RenderBox;
      final origin = box.localToGlobal(Offset.zero);
      final picked = await c.showChatMenu(
        row: r,
        lifted: lifted,
        pointer: pointer,
        // A grid tile lifts as a full-width row at the tile's top.
        from: row
            ? origin & box.size
            : Rect.fromLTWH(
                _gutter,
                origin.dy,
                math.min(384, MediaQuery.sizeOf(c).width) - 2 * _gutter,
                72,
              ),
        canArchive: true,
        canRead: canRead(r),
        ghosted: contactGhosted(
          ghost(),
          (fullByRoom[r.latest.roomId] ?? r).contact,
        ),
        canCombine: r.contact.routes.every((e) => direct.contains(e.roomId)),
        // Only by hand, and only undone by hand: a server's own channels
        // stay in Channels (#426).
        toChannels: switch ((fullByRoom[r.latest.roomId] ?? r).contact) {
          Contact(kind: Kind.chats, id: _, name: _, routes: _) => true,
          Contact(kind: Kind.channels, :final id, name: _, routes: _)
              when book.channelMoves[id] ?? false =>
            false,
          _ => null,
        },
      );
      if (picked == null || !c.mounted) return;
      await applyChatAction(r, picked);
    }

    // A pin lifts as a full-width row, from a grid tile or a channel chip.
    Widget liftedPin(ThreadRow r, Contact person) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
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
              unread: r.unread,
              delivery: r.latest.delivery,
              failed: failed.value == person.id,
            ),
          ),
        ],
      ),
    );

    // One chat row with its swipe, ghost wash, hover actions and hold menu.
    // Channels draws a channel under Active now and again in its server's
    // card (#436), so [prefix] keeps the two keys apart.
    Widget tile(
      ThreadRow r, {
      String prefix = "",
      String? tag,
      bool compact = false,
      bool hash = false,
    }) {
      final fullContact = (fullByRoom[r.latest.roomId] ?? r).contact;
      // The ghost wash and the row's own fill stay put under the swipe, so
      // the revealed action and the filled row read as one shape (#425).
      final ticked = picked.value.contains(r.contact.id);
      final selected =
          selectedPersonId != null &&
          (r.contact.id == selectedPersonId ||
              fullContact.id == selectedPersonId);
      return GhostRowEffect(
        key: ValueKey("$prefix${r.contact.id}"),
        session: session,
        contact: fullContact,
        child: SwipeRow(
          left: leftSwipe,
          right: rightSwipe,
          archived: r.folder == Folder.archive,
          run: (action) => unawaited(swipe(r, action)),
          backdrop: _RowFill(selected: selected, ticked: ticked),
          child: _InboxRow(
            session: session,
            contact: r.contact,
            roomId: r.latest.roomId,
            time: r.latest.time,
            delivery: r.latest.delivery,
            unread: r.unread,
            preview: _preview(r, rooms).whenData(
              (body) => tag == null
                  ? body
                  : body.isEmpty
                  ? tag
                  : "$tag · $body",
            ),
            media: r.latest.media,
            query: query.value,
            failed: failed.value == r.contact.id,
            selected: selected,
            compact: compact,
            hashTile: hash,
            ticked: ticked,
            onPick: () => picked.value = picked.value.toggle(r.contact.id),
            onTap: () => pick(r),
            onMenu: (row, lifted, pointer) =>
                unawaited(rowMenu(row, r, lifted, pointer: pointer)),
            actions: hoverActions,
            onAction: (a) => unawaited(swipe(r, a)),
          ),
        ),
      );
    }

    return Scaffold(
      // Back from Search is the window it was opened over.
      body: PopScope<void>(
        canPop: !searching && chosen.isEmpty,
        onPopInvokedWithResult: (popped, _) {
          if (popped) return;
          // Back first lets go of the ticked chats.
          if (chosen.isNotEmpty) {
            picked.value = const ISet.empty();
          } else {
            go(window.value);
          }
        },
        child: SafeArea(
          child: Stack(
            children: [
              Positioned.fill(
                child: FadeTransition(
                  opacity: reveal,
                  child: AnimatedBuilder(
                    animation: reveal,
                    // A page that does not show takes no taps either.
                    builder: (_, page) => IgnorePointer(
                      ignoring: reveal.value == 0,
                      child: Transform.translate(
                        offset: Offset(
                          side.value * 30 * (1 - reveal.value),
                          0,
                        ),
                        child: page,
                      ),
                    ),
                    child: Column(
                      children: [
                        // Search (stock1, 3 search pill): one 48 dp pill
                        // holding back, the field and the account button.
                        if (searching)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                            child: Container(
                              height: 48,
                              decoration: BoxDecoration(
                                color: Theme.of(c)
                                    .colorScheme
                                    .surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(24),
                              ),
                              child: Row(
                                children: [
                                  IconButton(
                                    tooltip: "Back",
                                    onPressed: () => go(window.value),
                                    icon: const Icon(
                                      Symbols.arrow_back_rounded,
                                      size: 22,
                                    ),
                                  ),
                                  Expanded(
                                    child: TextField(
                                      autofocus: true,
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
                                        contentPadding: EdgeInsets.symmetric(
                                          vertical: 12,
                                        ),
                                        border: InputBorder.none,
                                        enabledBorder: InputBorder.none,
                                        focusedBorder: InputBorder.none,
                                      ),
                                    ),
                                  ),
                                  // Not mocked yet: the toolbar has no avatar
                                  // (o.png), so account and settings sit in
                                  // the search pill. Ringed so it reads as
                                  // a button (#408).
                                  AccountButton(
                                    session: session,
                                    onPressed: () => c.openSettings(
                                      settingsPage(session: session),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        Expanded(
                          child: UnfadedScrollbar(
                            controller: scroll,
                            child: Stack(
                              children: [
                                CustomScrollView(
                                  controller: scroll,
                                  scrollBehavior: UnfadedScrollbar.none(c),
                                  slivers: [
                                    if (searching && accounts.isNotEmpty)
                                      SliverToBoxAdapter(
                                        child: SizedBox(
                                          height: 52,
                                          child: ListView(
                                            scrollDirection: Axis.horizontal,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 16,
                                            ),
                                            children: [
                                              for (final x in accounts)
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                        right: 8,
                                                      ),
                                                  child: FilterChip(
                                                    label: Text(x.name),
                                                    avatar: AccountMark(
                                                      session: session,
                                                      network: x.network,
                                                      scope: x.scope,
                                                      size: 20,
                                                    ),
                                                    selected:
                                                        accountFilter.value ==
                                                        x.scope,
                                                    onSelected: (on) =>
                                                        accountFilter.value = on
                                                        ? x.scope
                                                        : null,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      ),

                                    if (!searching)
                                      const SliverToBoxAdapter(
                                        child: NewVersionBar(),
                                      ),
                                    if (searching)
                                      SliverToBoxAdapter(
                                        child: Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                            16,
                                            12,
                                            16,
                                            0,
                                          ),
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
                                                  selected: filter == f,
                                                  showCheckmark: false,
                                                  side: BorderSide.none,
                                                  shape: const StadiumBorder(),
                                                  backgroundColor: Theme.of(c)
                                                      .colorScheme
                                                      .surfaceContainerHigh,
                                                  selectedColor: Theme.of(c)
                                                      .colorScheme
                                                      .secondaryContainer,
                                                  onSelected: (_) =>
                                                      folder.value = f,
                                                ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    if (pins.isNotEmpty && !channelsTab) ...[
                                      SliverPadding(
                                        padding: const EdgeInsets.fromLTRB(
                                          _gutter,
                                          16,
                                          _gutter,
                                          0,
                                        ),
                                        sliver: SliverGrid.builder(
                                          gridDelegate:
                                              SliverGridDelegateWithFixedCrossAxisCount(
                                                crossAxisCount: 3,
                                                mainAxisExtent: _pinHeight(c),
                                              ),
                                          itemCount: pins.length,
                                          itemBuilder: (c, i) {
                                            final id = pins[i];
                                            final filtered = byContact[id];
                                            final r = filtered == null
                                                ? null
                                                : fullByRoom[filtered
                                                          .latest
                                                          .roomId] ??
                                                      filtered;
                                            final person =
                                                r?.contact ?? cards[id]!;
                                            final unread = r?.unread ?? 0;
                                            final badge =
                                                accountFilter.value == null
                                                ? null
                                                : filtered?.latest.roomId;
                                            void menu(
                                              BuildContext pin,
                                              Offset? pointer,
                                            ) {
                                              if (r == null) {
                                                showDialog<void>(
                                                  context: c,
                                                  builder: (d) => AlertDialog(
                                                    title: Text(person.name),
                                                    actions: [
                                                      TextButton(
                                                        onPressed: () =>
                                                            Navigator.pop(d),
                                                        child: const Text(
                                                          "Cancel",
                                                        ),
                                                      ),
                                                      TextButton(
                                                        onPressed: () {
                                                          Navigator.pop(d);
                                                          unawaited(
                                                            book.pin(id, false),
                                                          );
                                                        },
                                                        child: const Text(
                                                          "Unpin",
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                );
                                                return;
                                              }
                                              final lifted = liftedPin(
                                                r,
                                                person,
                                              );
                                              unawaited(
                                                rowMenu(
                                                  pin,
                                                  filtered!,
                                                  lifted,
                                                  pointer: pointer,
                                                  row: false,
                                                ),
                                              );
                                            }

                                            return PinDrag(
                                              key: ValueKey(id),
                                              id: id,
                                              enabled:
                                                  accountFilter.value == null,
                                              selected: selectedPersonId == id,
                                              onMove: move,
                                              onDrag: (active) =>
                                                  dragging.value = active,
                                              onMenu: menu,
                                              onOpen: () {
                                                if (r != null) {
                                                  pick(r);
                                                } else {
                                                  unawaited(
                                                    openContactProfile(
                                                      c,
                                                      session,
                                                      person,
                                                    ),
                                                  );
                                                }
                                              },
                                              child: Padding(
                                                padding: const EdgeInsets.all(
                                                  4,
                                                ),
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
                                                              active: r
                                                                  ?.latest
                                                                  .roomId,
                                                              onlyBadge: badge,
                                                              unread: unread,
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
                                                            child: _Count(
                                                              unread,
                                                            ),
                                                          )
                                                        else
                                                          Positioned(
                                                            top: -2,
                                                            right: -2,
                                                            child:
                                                                ReadWaitingMark(
                                                                  session:
                                                                      session,
                                                                  contact:
                                                                      person,
                                                                  onPhoto: true,
                                                                ),
                                                          ),
                                                      ],
                                                    ),
                                                    const SizedBox(height: 8),
                                                    Text(
                                                      pinLabel(
                                                        person.name,
                                                        direct: person.routes.every(
                                                          (e) =>
                                                              rooms[e.roomId]
                                                                  ?.isDirect ??
                                                              false,
                                                        ),
                                                      ),
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: type(
                                                        13,
                                                        FontWeight.w500,
                                                        Theme.of(c)
                                                            .colorScheme
                                                            .onSurface,
                                                      ),
                                                    ),
                                                    if (failed.value == id ||
                                                        unread > 0 &&
                                                            r
                                                                    ?.latest
                                                                    .delivery ==
                                                                Delivery
                                                                    .received)
                                                      Flexible(
                                                        child: Builder(
                                                          builder: (c) {
                                                            if (failed.value ==
                                                                id) {
                                                              return Text(
                                                                "Couldn’t save",
                                                                maxLines: 1,
                                                                overflow:
                                                                    TextOverflow
                                                                        .ellipsis,
                                                                textAlign:
                                                                    TextAlign
                                                                        .center,
                                                                style: type(
                                                                  12,
                                                                  FontWeight
                                                                      .w400,
                                                                  c.muted,
                                                                ),
                                                              );
                                                            }
                                                            final parsed =
                                                                previewPresentation(
                                                                  r!
                                                                      .latest
                                                                      .body,
                                                                );
                                                            return Row(
                                                              mainAxisSize:
                                                                  MainAxisSize
                                                                      .min,
                                                              spacing: 3,
                                                              children: [
                                                                if (parsed.icon
                                                                    case final icon?)
                                                                  Icon(
                                                                    icon,
                                                                    size: 13,
                                                                    color:
                                                                        c.muted,
                                                                  ),
                                                                Flexible(
                                                                  child: Text(
                                                                    parsed.text,
                                                                    maxLines: 1,
                                                                    overflow:
                                                                        TextOverflow
                                                                            .ellipsis,
                                                                    textAlign:
                                                                        TextAlign
                                                                            .center,
                                                                    style: type(
                                                                      12,
                                                                      FontWeight
                                                                          .w400,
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
                                              onPressed: () => prefs().set(
                                                "pins.expanded",
                                                !expanded,
                                              ),
                                              icon: Icon(
                                                expanded
                                                    ? Symbols
                                                          .expand_less_rounded
                                                    : Symbols
                                                          .expand_more_rounded,
                                              ),
                                              label: Text(
                                                expanded
                                                    ? "Collapse"
                                                    : "Expand (+${ids.length - 6})",
                                              ),
                                            ),
                                          ),
                                        ),
                                      if (visible.isNotEmpty)
                                        SliverToBoxAdapter(
                                          child: Padding(
                                            padding: const EdgeInsets.fromLTRB(
                                              _gutter + 12,
                                              12,
                                              _gutter + 12,
                                              0,
                                            ),
                                            child: Text(
                                              "Recent",
                                              style: type(
                                                14,
                                                FontWeight.w500,
                                                c.muted,
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                    const SliverToBoxAdapter(
                                      child: SizedBox(height: 12),
                                    ),
                                    if (!searching)
                                      SliverToBoxAdapter(
                                        child: HistoryProgress(session),
                                      ),
                                    if (visible.isEmpty &&
                                        (channelsTab
                                            ? waiting.isEmpty
                                            : pins.isEmpty))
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
                                            : filter == "Archive"
                                            ? const EmptyState(
                                                Symbols.archive_rounded,
                                                "Nothing archived",
                                                "Long-press a chat and pick Archive to tuck it here. New messages bring it back.",
                                              )
                                            : channelsTab
                                            ? const EmptyState(
                                                Symbols.tag_rounded,
                                                "No channels yet",
                                                "Server channels show up here. Long-press a chat and pick Move to Channels to add one by hand.",
                                              )
                                            : const EmptyState(
                                                Symbols.chat_rounded,
                                                "No chats yet",
                                                "Start one with +, or connect a network in Settings.",
                                              ),
                                      ),
                                    if (channelsTab &&
                                        (visible.isNotEmpty ||
                                            waiting.isNotEmpty))
                                      _ChannelsView(
                                        session: session,
                                        rows: visible,
                                        waiting: waiting,
                                        onMoveAll: (rows) => unawaited(
                                          book
                                              .setChannels({
                                                for (final r in rows)
                                                  (fullByRoom[r
                                                              .latest
                                                              .roomId] ??
                                                          r)
                                                      .contact
                                                      .id,
                                              })
                                              .catchError((Object _) {
                                                if (c.mounted) {
                                                  failed.value =
                                                      rows.first.contact.id;
                                                }
                                              }),
                                        ),
                                        rooms: rooms,
                                        pins: [
                                          for (final id in ids)
                                            if (byContact[id] case final row?)
                                              (
                                                row: row,
                                                contact:
                                                    (fullByRoom[row
                                                                .latest
                                                                .roomId] ??
                                                            row)
                                                        .contact,
                                              ),
                                        ],
                                        selectedId: selectedPersonId,
                                        row: tile,
                                        onOpen: pick,
                                        onPinMenu: (at, row, pointer) =>
                                            unawaited(
                                              rowMenu(
                                                at,
                                                row,
                                                liftedPin(
                                                  fullByRoom[row
                                                          .latest
                                                          .roomId] ??
                                                      row,
                                                  (fullByRoom[row
                                                              .latest
                                                              .roomId] ??
                                                          row)
                                                      .contact,
                                                ),
                                                pointer: pointer,
                                                row: false,
                                              ),
                                            ),
                                      )
                                    else if (!channelsTab)
                                      SliverPadding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: _gutter,
                                        ),
                                        sliver: SliverList.builder(
                                          itemCount: visible.length,
                                          findChildIndexCallback: _rowIndex(
                                            visible,
                                          ),
                                          itemBuilder: (c, i) {
                                            final r = visible[i];
                                            // Search says which server a channel is in; elsewhere
                                            // that is the room's own preference.
                                            final tagged =
                                                servers.contains(
                                                  r.latest.roomId,
                                                ) ||
                                                searching &&
                                                    r.contact.kind ==
                                                        Kind.channels;
                                            return tile(
                                              r,
                                              tag: tagged
                                                  ? rooms[r.latest.roomId]
                                                        ?.server
                                                  : null,
                                            );
                                          },
                                        ),
                                      ),
                                    // Every tab's rows scroll on under the toolbar.
                                    const SliverToBoxAdapter(
                                      child: SizedBox(height: 112),
                                    ),
                                  ],
                                ),
                                if (!searching) ...[
                                  // Rows fade under both edges and scroll on under the floating
                                  // toolbar and FAB, which keep their elevation (M3 FAB and
                                  // floating toolbar guidelines; Eli 12-05, #155): no solid band
                                  // hides them above it.
                                  const ScrollEdgeFade(extent: 16),
                                  const ScrollEdgeFade(
                                    extent: 48,
                                    bottom: true,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              // The toolbar stays put while the page under it changes, so
              // Search is one swipe away and one swipe back (#386).
              Positioned(
                left: 16,
                right: 16,
                bottom: 18,
                child: _SelectionSwap(
                  count: chosen.length,
                  batch: batch,
                  onClear: () => picked.value = const ISet.empty(),
                  onAction: (action, {required on}) =>
                      unawaited(applyToChosen(action, on: on)),
                  child: _Toolbar(
                    position: position,
                    onSelect: select,
                    onDragStart: () {
                      position.stop();
                      // The page follows the finger only from rest; caught
                      // mid-change it finishes on release.
                      tracking.value =
                          reveal.value == 1 && c.motion > Duration.zero;
                    },
                    onDrag: (tabs) {
                      position.value += tabs;
                      if (!tracking.value) return;
                      // The tab under the marker shows, so a held finger
                      // never leaves the screen empty: its page fades out
                      // toward the halfway point and the next one fades in
                      // from there.
                      final near = position.value.round();
                      final away = position.value - near;
                      if (_Toolbar.tabs[near] != tab.value) {
                        change(_Toolbar.tabs[near]);
                      }
                      if (away != 0) side.value = away > 0 ? -1 : 1;
                      reveal.value = 1 - (2 * away.abs()).clamp(0, 1);
                    },
                    onDragEnd: (speed) {
                      tracking.value = false;
                      final at = position.value;
                      final to = speed.abs() < 300
                          ? at.round()
                          : speed > 0
                          ? at.ceil()
                          : at.floor();
                      go(_Toolbar.tabs[to]);
                    },
                    onNewChat: () => directory("New chat"),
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
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<bool>("search", search));
  }
}

/// Between the inbox's edges and the fills inside it, so pins, chat
/// rows and server cards line up.
const _gutter = 12.0;

/// A pinned chat's tile: 120 dp, plus what large text adds to its 13 sp name
/// and 12 sp message.
double _pinHeight(BuildContext c) {
  final scaler = MediaQuery.textScalerOf(c);
  final added = scaler.scale(13) - 13 + scaler.scale(12) - 12;
  return 120 + math.max(0, added * type(13).height!);
}

/// Unread count: a 20 dp primary pill (desktop9 rows and grid), taller with
/// large text.
/// Where each of [rows] is in its list now, by its row's key ([prefix] and
/// the contact's ID). A list built on demand only moves a row whose place
/// changed when told where it went; otherwise it builds the row again from
/// nothing, and what the row was doing (the swell of its marks when a
/// message arrives unread and lifts it to the top, #99) is lost.
int? Function(Key) _rowIndex(List<ThreadRow> rows, {String prefix = ""}) {
  Map<String, int>? at;
  return (key) => key is ValueKey<String>
      ? (at ??= {
          for (final (i, r) in rows.indexed) "$prefix${r.contact.id}": i,
        })[key.value]
      : null;
}

class _Count extends StatelessWidget {
  const new(this.n);
  final int n;

  @override
  Widget build(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    return Container(
      constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: ShapeDecoration(
        color: cs.primary,
        shape: const StadiumBorder(),
      ),
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: Text(
          "$n",
          style: type(12, FontWeight.w700, cs.onPrimary).merge(figures),
        ),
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

/// One chat in the inbox list. It keeps its own hover state, so hovering a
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
    this.compact = false,
    this.hashTile = false,
    this.ticked = false,
    this.onPick,
    super.key,
  });
  final LoomSession session;
  final Contact contact;
  final String roomId;

  /// Whether the chat is ticked for the selection bar (#423).
  final bool ticked;

  /// Ticks or unticks the chat. The photo is its checkbox: a tap there
  /// selects and never opens the chat; the rest of the row still opens it.
  final VoidCallback? onPick;
  final DateTime time;
  final Delivery delivery;
  final int unread;
  final AsyncValue<String> preview;
  final MediaInfo? media;
  final String query;
  final bool failed;
  final bool selected;

  /// A row in a Channels card (#436): 56 dp with a 36 dp leading and no
  /// hero, since the same channel may also be listed under Active now.
  final bool compact;

  /// In a compact row, lead with a tonal # tile in place of the avatar:
  /// the card's header already shows whose channel it is.
  final bool hashTile;
  final VoidCallback onTap;

  /// Opens the row menu from [BuildContext]: at a right-click's global
  /// position, or null for a hold, which lifts the row.
  final void Function(BuildContext, Widget lifted, Offset? pointer)? onMenu;

  /// The swipe actions, offered as buttons while a mouse hovers the row.
  final List<SwipeChoice> actions;
  final ValueChanged<SwipeChoice> onAction;

  @override
  Widget build(BuildContext c) {
    final hovered = useState(false);
    final overPhoto = useState(false);

    final cs = Theme.of(c).colorScheme;
    // The photo as a checkbox. Both faces sit over the photo and fade with
    // it in place, so nothing moves: the empty box while a mouse is over an
    // unticked photo, the tick once it is chosen.
    Widget pickable(Widget photo, double size, {required bool live}) {
      if (onPick == null) return photo;
      Widget face(Color fill, Color ink, IconData icon, {required bool on}) =>
          AnimatedOpacity(
            opacity: on ? 1 : 0,
            duration: c.motion,
            curve: Curves.easeOutCubic,
            child: AnimatedScale(
              scale: on ? 1 : 0.8,
              duration: c.motion,
              curve: Curves.easeOutCubic,
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
                child: Icon(icon, size: size * 0.55, color: ink),
              ),
            ),
          );
      final stack = Stack(
        alignment: Alignment.center,
        children: [
          photo,
          IgnorePointer(
            child: face(
              cs.surfaceContainerHighest,
              cs.onSurfaceVariant,
              Symbols.check_box_outline_blank_rounded,
              on: live && overPhoto.value && !ticked,
            ),
          ),
          IgnorePointer(
            child: face(
              cs.primary,
              cs.onPrimary,
              Symbols.check_rounded,
              on: ticked,
            ),
          ),
        ],
      );
      if (!live) return stack;
      return Semantics(
        checked: ticked,
        label: "Select ${contact.name}",
        child: InkWell(
          key: ValueKey("pick ${contact.id}"),
          customBorder: const CircleBorder(),
          onTap: onPick,
          onHover: (over) => overPhoto.value = over,
          child: stack,
        ),
      );
    }

    Widget content({required bool hero}) => Padding(
      padding: compact
          ? const EdgeInsets.fromLTRB(12, 8, 16, 8)
          : const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          if (compact && hashTile)
            pickable(
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: unread > 0
                      ? cs.secondaryContainer
                      : cs.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Symbols.tag_rounded,
                  size: 20,
                  color: unread > 0 ? cs.primary : cs.onSurfaceVariant,
                ),
              ),
              36,
              live: hero,
            )
          else if (compact)
            pickable(
              Avatar(
                contact,
                size: 36,
                active: roomId,
                unread: unread,
              ),
              36,
              live: hero,
            )
          else
            pickable(
              HeroMode(
                enabled: hero,
                child: Hero(
                  tag: contact.id,
                  child: Avatar(
                    contact,
                    size: 40,
                    active: roomId,
                    unread: unread,
                  ),
                ),
              ),
              40,
              live: hero,
            ),
          SizedBox(width: compact ? 12 : 16),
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
              covered: hero && hovered.value && actions.isNotEmpty,
            ),
          ),
        ],
      ),
    );
    return MouseRegion(
      onEnter: (e) => hovered.value = e.kind == PointerDeviceKind.mouse,
      onExit: (_) => hovered.value = false,
      // M3 two-line list item: 72 dp, 40 dp avatar, 12 dp insets inside the
      // gutter; unread is a bold name, a primary time and a primary count
      // badge.
      child: Semantics(
        selected: selected,
        // The row has no fill of its own: [_RowFill] sits still under
        // the swipe, so a swiped row never shows a second rounded edge.
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: Builder(
            builder: (row) => Stack(
              children: [
                TouchHold(
                  onHold: onMenu == null
                      ? null
                      : () => onMenu!(row, content(hero: false), null),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: onTap,
                    onSecondaryTapDown: onMenu == null
                        ? null
                        : (_) => skipBrowserMenu(),
                    onSecondaryTapUp: onMenu == null
                        ? null
                        : (d) => onMenu!(
                            row,
                            content(hero: false),
                            d.globalPosition,
                          ),
                    // Large text makes the row taller.
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: compact ? 56 : 72),
                      child: content(hero: true),
                    ),
                  ),
                ),
                // A mouse gets the swipe actions as buttons over the row's
                // time and badge, since it cannot swipe. They fade in
                // over the time and badge, which fade out under them on
                // the same frames (#390).
                if (onMenu != null && actions.isNotEmpty)
                  Positioned(
                    top: 0,
                    bottom: 0,
                    right: 12,
                    child: Center(
                      child: AnimatedSwitcher(
                        duration: c.motion,
                        child: !hovered.value
                            ? const SizedBox.shrink()
                            : Material(
                                key: const ValueKey("hover actions"),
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
      ..add(FlagProperty("compact", value: compact, ifTrue: "compact"))
      ..add(FlagProperty("hashTile", value: hashTile, ifTrue: "hashTile"))
      ..add(FlagProperty("ticked", value: ticked, ifTrue: "ticked"))
      ..add(ObjectFlagProperty<VoidCallback?>.has("onPick", onPick))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap))
      ..add(
        ObjectFlagProperty<void Function(BuildContext, Widget, Offset?)>.has(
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

/// A chat row's fill: the open chat's highlight in the two-pane layout and
/// the wash of a ticked row (#423). It is drawn under the swipe, not on the
/// row that slides, so the row and its revealed action stay one rounded
/// shape (#425).
class _RowFill extends StatelessWidget {
  const new({required this.selected, required this.ticked});
  final bool selected;
  final bool ticked;

  @override
  Widget build(BuildContext c) => ColoredBox(
    key: const ValueKey("row fill"),
    color: selected ? Theme.of(c).hoverColor : Colors.transparent,
    child: AnimatedOpacity(
      opacity: ticked ? 0.5 : 0,
      duration: c.motion,
      curve: Curves.easeOutCubic,
      child: ColoredBox(
        color: Theme.of(c).colorScheme.secondaryContainer,
        child: const SizedBox.expand(),
      ),
    ),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(FlagProperty("selected", value: selected, ifTrue: "selected"))
      ..add(FlagProperty("ticked", value: ticked, ifTrue: "ticked"));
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
            AnimatedOpacity(
              opacity: covered ? 0 : 1,
              duration: c.motion,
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
                AnimatedOpacity(
                  opacity: covered ? 0 : 1,
                  duration: c.motion,
                  child: _Count(unread),
                ),
              ] else
                AnimatedOpacity(
                  opacity: covered ? 0 : 1,
                  duration: c.motion,
                  child: ReadWaitingMark(session: session, contact: contact),
                ),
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

/// In the unread count's place on a chat read here whose receipt still waits
/// for a connection (#462).
class ReadWaitingMark extends ConsumerWidget {
  const new({
    required this.session,
    required this.contact,
    this.onPhoto = false,
    super.key,
  });
  final LoomSession session;
  final Contact contact;

  /// Over a pin's photo, it needs a fill of its own.
  final bool onPhoto;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final waiting = ref.watch(
      roomReadsProvider(session).select(
        (reads) =>
            contact.routes.any((r) => reads[r.roomId] == PendingRead.waiting),
      ),
    );
    if (!waiting) return const SizedBox.shrink();
    const label = "Read here. Waiting for a connection to sync";
    final cs = Theme.of(c).colorScheme;
    final icon = Icon(
      Symbols.cloud_off_rounded,
      size: onPhoto ? 14 : 16,
      color: cs.onSurfaceVariant,
    );
    return Tooltip(
      message: label,
      child: onPhoto
          ? Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest,
                shape: BoxShape.circle,
              ),
              child: icon,
            )
          : Padding(
              padding: const EdgeInsetsDirectional.only(start: 8),
              child: icon,
            ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<Contact>("contact", contact))
      ..add(FlagProperty("onPhoto", value: onPhoto, ifTrue: "on photo"));
  }
}

/// What the selection bar would do to the ticked chats: true where at least
/// one of them is still unread, unmuted, unpinned or out of the archive.
typedef _Batch = ({bool? read, bool mute, bool pin, bool archive});

/// The bottom bar's two faces (#423). While chats are ticked the selection
/// bar stands where the toolbar was, in the same 52 dp, and the two trade
/// places in one fade, so neither pops in. The selection bar is built only
/// while some of it shows.
class _SelectionSwap extends HookWidget {
  const new({
    required this.count,
    required this.batch,
    required this.onClear,
    required this.onAction,
    required this.child,
  });
  final int count;
  final _Batch batch;
  final VoidCallback onClear;
  final void Function(ChatAction, {required bool on}) onAction;

  /// The toolbar shown while nothing is ticked.
  final Widget child;

  @override
  Widget build(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    // The bar keeps its last count and actions while it fades away.
    final last = useRef((count: count, batch: batch));
    if (count > 0) last.value = (count: count, batch: batch);
    final (count: n, batch: b) = last.value;
    final on = count > 0;
    final fade = useAnimationController(initialValue: on ? 1 : 0);
    final motion = c.motion;
    useEffect(() {
      fade.animateTo(on ? 1 : 0, duration: motion);
      return null;
    }, [on, motion]);
    final shown = Curves.easeOutCubic.transform(useAnimation(fade));
    Widget action(
      String tip,
      IconData icon,
      ChatAction a, {
      required bool to,
    }) => IconButton(
      tooltip: tip,
      onPressed: () => onAction(a, on: to),
      iconSize: 22,
      visualDensity: VisualDensity.compact,
      color: cs.onSurfaceVariant,
      icon: Icon(icon),
    );
    Widget face(double opacity, Widget bar, {required bool live}) =>
        IgnorePointer(
          ignoring: !live,
          child: ExcludeSemantics(
            excluding: !live,
            child: ExcludeFocus(
              excluding: !live,
              child: Opacity(opacity: opacity, child: bar),
            ),
          ),
        );
    return Stack(
      children: [
        face(1 - shown, child, live: !on),
        if (shown > 0)
          Positioned.fill(
            child: face(
              shown,
              live: on,
              DecoratedBox(
                key: const ValueKey("selection bar"),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(26),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x99000000),
                      blurRadius: 8,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
                child: Material(
                  color: cs.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(26),
                  clipBehavior: Clip.antiAlias,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: "Clear selection",
                          onPressed: onClear,
                          iconSize: 22,
                          visualDensity: VisualDensity.compact,
                          color: cs.onSurfaceVariant,
                          icon: const Icon(Symbols.close_rounded),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              "$n selected",
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: type(
                                14,
                                FontWeight.w600,
                                cs.onSurface,
                              ).merge(figures),
                            ),
                          ),
                        ),
                        if (b.read case final read?)
                          action(
                            read ? "Mark as read" : "Mark as unread",
                            read
                                ? Symbols.mark_chat_read_rounded
                                : Symbols.mark_chat_unread_rounded,
                            ChatAction.read,
                            to: read,
                          ),
                        action(
                          b.mute ? "Mute" : "Unmute",
                          b.mute
                              ? Symbols.notifications_off_rounded
                              : Symbols.notifications_rounded,
                          ChatAction.mute,
                          to: b.mute,
                        ),
                        action(
                          b.pin ? "Pin" : "Unpin",
                          b.pin
                              ? Symbols.keep_rounded
                              : Symbols.keep_off_rounded,
                          ChatAction.pin,
                          to: b.pin,
                        ),
                        action(
                          b.archive ? "Archive" : "Unarchive",
                          b.archive
                              ? Symbols.archive_rounded
                              : Symbols.unarchive_rounded,
                          ChatAction.archive,
                          to: b.archive,
                        ),
                      ],
                    ),
                  ),
                ),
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
      ..add(IntProperty("count", count))
      ..add(DiagnosticsProperty<_Batch>("batch", batch))
      ..add(ObjectFlagProperty<VoidCallback>.has("onClear", onClear))
      ..add(
        ObjectFlagProperty<void Function(ChatAction, {required bool on})>.has(
          "onAction",
          onAction,
        ),
      );
  }
}

/// The inbox's M3 floating toolbar (locked 12-02 18:41, mock o.png): Search,
/// a divider, then the windows, and a separate 52 dp New chat FAB. The
/// selected slot is as wide as its label and the others are 38 dp. Agents is
/// off by default.
///
/// One marker shows the selection. It sits at [position], counted in tabs,
/// so it follows a finger dragged along the bar and every slot's width, icon
/// and label move with it on the same frame (#386).
class _Toolbar extends StatelessWidget {
  const new({
    required this.position,
    required this.onSelect,
    required this.onDragStart,
    required this.onDrag,
    required this.onDragEnd,
    required this.onNewChat,
  });
  final Animation<double> position;
  final ValueChanged<String> onSelect;
  final VoidCallback onDragStart;

  /// A drag along the bar, in tabs.
  final ValueChanged<double> onDrag;

  /// The drag's end, with its speed in dp a second.
  final ValueChanged<double> onDragEnd;
  final VoidCallback onNewChat;

  static const List<String> tabs = ["Search", "Chats", "Channels"];
  static const List<IconData> _icons = [
    Symbols.search_rounded,
    Symbols.chat_bubble_rounded,
    Symbols.tag_rounded,
  ];

  /// The finger's travel for one tab.
  static const double _reach = 64;

  @override
  Widget build(BuildContext c) {
    final cs = Theme.of(c).colorScheme;
    const shadow = [
      BoxShadow(color: Color(0x99000000), blurRadius: 8, offset: Offset(0, 2)),
    ];
    final label = DefaultTextStyle.of(c).style
        .merge(type(14, FontWeight.w600, cs.onSecondaryContainer));
    // A selected slot fits its label: 14 dp, the icon, 7 dp, the label and
    // 14 dp.
    final chips = [
      for (final name in tabs)
        () {
          final painter = TextPainter(
            text: TextSpan(text: name, style: label),
            textDirection: Directionality.of(c),
            textScaler: MediaQuery.textScalerOf(c),
            maxLines: 1,
          )..layout();
          final width = (56 + painter.width).ceilToDouble();
          painter.dispose();
          return width;
        }(),
    ];
    return LayoutBuilder(
      builder: (c, limits) {
        // Everything but the selected slot takes 159 dp: the pill's 7 dp
        // edges, two bare slots, the divider, the windows' gaps and the New
        // chat button. Labels show only where the widest one fits, so the
        // bar never changes kind between tabs.
        final labelled = limits.maxWidth >= 159 + chips.reduce(math.max);
        return SizedBox(
          height: 52,
          child: Row(
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(26),
                  boxShadow: shadow,
                ),
                child: Material(
                  color: cs.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(26),
                  clipBehavior: Clip.antiAlias,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragStart: (_) => onDragStart(),
                    onHorizontalDragUpdate: (d) =>
                        onDrag(d.primaryDelta! / _reach),
                    onHorizontalDragEnd: (d) => onDragEnd(d.primaryVelocity!),
                    child: Padding(
                      // 7 dp all round: a 52 dp pill like the FAB, per
                      // desktop9.
                      padding: const EdgeInsets.all(7),
                      child: AnimatedBuilder(
                        animation: position,
                        builder: (c, _) {
                          final at = position.value;
                          // How selected each slot is, from 0 to 1.
                          final on = [
                            for (var i = 0; i < tabs.length; i++)
                              (1 - (at - i).abs()).clamp(0.0, 1.0),
                          ];
                          final widths = [
                            for (var i = 0; i < tabs.length; i++)
                              if (labelled)
                                38 + (chips[i] - 38) * on[i]
                              else
                                38.0,
                          ];
                          // Search, the 11 dp divider, then the windows 3 dp
                          // apart.
                          final lefts = [
                            0.0,
                            widths[0] + 11,
                            widths[0] + 11 + widths[1] + 3,
                          ];
                          // The marker runs straight from one slot's
                          // resting place to the next, so it never doubles
                          // back while the slots change width under it.
                          (double, double) rest(int i) {
                            final w = [
                              for (var j = 0; j < tabs.length; j++)
                                if (labelled && j == i) chips[j] else 38.0,
                            ];
                            final left = switch (i) {
                              0 => 0.0,
                              1 => w[0] + 11,
                              _ => w[0] + 11 + w[1] + 3,
                            };
                            return (left, left + w[i]);
                          }

                          final from = at.floor().clamp(0, tabs.length - 2);
                          final part = at - from;
                          final (fromStart, fromEnd) = rest(from);
                          final (toStart, toEnd) = rest(from + 1);
                          final start =
                              fromStart + (toStart - fromStart) * part;
                          final end = fromEnd + (toEnd - fromEnd) * part;
                          return SizedBox(
                            width: lefts[2] + widths[2] + 3,
                            height: 38,
                            child: Stack(
                              children: [
                                Positioned(
                                  left: start,
                                  width: end - start,
                                  top: 0,
                                  bottom: 0,
                                  child: DecoratedBox(
                                    key: const ValueKey("tab marker"),
                                    decoration: BoxDecoration(
                                      color: cs.secondaryContainer,
                                      borderRadius: BorderRadius.circular(19),
                                    ),
                                  ),
                                ),
                                // The divider gives way while the marker
                                // crosses it.
                                Positioned(
                                  left: widths[0] + 5,
                                  top: 7,
                                  child: Opacity(
                                    opacity: at >= 1
                                        ? 1
                                        : ((at - 0.5).abs() * 2).clamp(0, 1),
                                    child: SizedBox(
                                      width: 1,
                                      height: 24,
                                      child: ColoredBox(
                                        color: cs.outlineVariant,
                                      ),
                                    ),
                                  ),
                                ),
                                for (var i = 0; i < tabs.length; i++)
                                  Positioned(
                                    left: lefts[i],
                                    width: widths[i],
                                    top: 0,
                                    bottom: 0,
                                    child: _slot(
                                      cs,
                                      label,
                                      i,
                                      on[i],
                                      selected: at.round() == i,
                                      labelled: labelled,
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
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

  /// One destination: its icon, and its label as far as it is selected.
  Widget _slot(
    ColorScheme cs,
    TextStyle label,
    int i,
    double on, {
    required bool selected,
    required bool labelled,
  }) {
    // The icon is centred in a bare slot and 14 dp in under a label.
    final inset = labelled ? 8.5 + 5.5 * on : 8.5;
    return Semantics(
      button: true,
      selected: selected,
      label: tabs[i],
      child: Tooltip(
        message: tabs[i],
        child: InkWell(
          borderRadius: BorderRadius.circular(19),
          onTap: () => onSelect(tabs[i]),
          child: ClipRect(
            child: Stack(
              children: [
                Positioned(
                  left: inset,
                  top: 0,
                  bottom: 0,
                  child: Icon(
                    _icons[i],
                    size: 21,
                    fill: on,
                    color: Color.lerp(
                      cs.onSurfaceVariant,
                      cs.onSecondaryContainer,
                      on,
                    ),
                  ),
                ),
                // The label comes in over the second half, once the slot
                // has room for most of it.
                if (labelled && on > 0.5)
                  Positioned(
                    left: inset + 28,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: Opacity(
                        opacity: (on - 0.5) * 2,
                        child: ExcludeSemantics(
                          child: Text(
                            tabs[i],
                            maxLines: 1,
                            softWrap: false,
                            style: label,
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
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Animation<double>>("position", position))
      ..add(ObjectFlagProperty<ValueChanged<String>>.has("onSelect", onSelect))
      ..add(ObjectFlagProperty<VoidCallback>.has("onDragStart", onDragStart))
      ..add(ObjectFlagProperty<ValueChanged<double>>.has("onDrag", onDrag))
      ..add(
        ObjectFlagProperty<ValueChanged<double>>.has("onDragEnd", onDragEnd),
      )
      ..add(ObjectFlagProperty<VoidCallback>.has("onNewChat", onNewChat));
  }
}
