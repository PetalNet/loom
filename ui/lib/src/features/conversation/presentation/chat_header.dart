import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        ValueListenable;
import "package:flutter/services.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";

import "../../../app/screens.dart";
import "../../../app/theme.dart";
import "../../../components/ago.dart";
import "../../../components/avatar.dart";
import "../../../components/rounded_menu_item.dart";
import "../../ghost/ghost_ui.dart";
import "../../inbox/application/room_reads.dart";
import "../../inbox/data/room_list.dart" show roomsFromCacheProvider;
import "../../media/presentation/shared_media.dart";
import "../../networks/chat_adapter.dart";
import "../../networks/registry.dart";
import "../../people/application/address_book.dart";
import "../../people/application/people.dart";
import "../../people/presentation/call_menu.dart";
import "../../people/presentation/contact_profile.dart";
import "../../people/presentation/room_details.dart" show showPrivateChatName;
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../../settings/application/network_merges.dart";
import "../../settings/application/preferences.dart";
import "../../settings/application/sender_labels.dart";
import "../application/chat.dart";
import "../application/composer.dart";
import "../application/derived.dart";
import "../application/members.dart";
import "../application/offline.dart";
import "../application/presence.dart";
import "../domain/agent_run.dart";
import "../domain/piece_history.dart";
import "chat_history.dart";
import "chat_visuals.dart";
import "network_chips.dart";
import "trust_lock.dart";
import "typing.dart";

/// Per the mocks: 64 dp, the avatar with its badges, the chat's lock in the
/// lower right corner, the name, and a status line ("Active on X · 2m", from their latest message here).
@Dependencies([
  currentChat,
  chatRoute,
  shownRooms,
  chatRooms,
  chatConnection,
  networkNames,
  heard,
  Composer,
  ChatHistory,
])
class ChatHeader extends ConsumerWidget implements PreferredSizeWidget {
  const new({required this.behind, super.key, this.compact = false});

  /// How far messages have gone under the header, from 0 to 1.
  final ValueListenable<double> behind;

  /// Beside the rail, in a window with little height to spare: 56 dp, with
  /// the person's networks in it.
  final bool compact;

  double get _height => compact ? 56 : 64;

  @override
  Size get preferredSize => Size.fromHeight(_height);

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final (person: Contact p, room: _, :ThreadRef? thread) = ref.watch(
      currentChatProvider,
    );
    final Endpoint route = ref.watch(chatRouteProvider);
    // A local room can be named by a bare handle. Follow the same live
    // contact as the inbox, including renames while this page stays open.
    final String? contactName = ref.watch(
      contactByIdProvider((session, p.id)).select(
        (card) =>
            card != null && card.routes.any((r) => r.roomId == route.roomId)
            ? card.name
            : null,
      ),
    );
    final ChatAdapter chat = ref
        .watch(networkRegistryProvider(session))
        .forRoom(route.roomId)
        .chat;
    final ISet<String>? shown = ref.watch(shownRoomsProvider);
    final List<String> onScreen = [
      for (final r in p.routes)
        if (shown?.contains(r.roomId) ?? true) r.roomId,
    ];
    final ConversationPiecesProvider source = conversationPiecesProvider(
      session,
      p.id,
      thread: thread,
    );
    final PieceIndex index = ref.watch(source);
    final pieces = <({PieceLocation home, String title, String detail})>[
      for (final piece in index.histories.values.toList().reversed)
        if (onScreen.contains(piece.home.room))
          (
            home: piece.home,
            title: piece.current.title,
            detail: "${piece.kind} · v${piece.current.rev}",
          ),
      for (final change in index.changes.reversed)
        if (onScreen.contains(change.home.room))
          (
            home: change.home,
            title: change.file.file,
            detail: "Review changes",
          ),
      for (final item in index.artifacts.values.toList().reversed)
        if (onScreen.contains(item.home.room) &&
            !index.links.containsKey(item.home) &&
            !index.changes.any((v) => v.home == item.home))
          (
            home: item.home,
            title: item.tag.title,
            detail: "${item.tag.kind} · v${item.tag.rev}",
          ),
    ];
    @Dependencies([ChatHistory])
    Future<void> openPieces() async {
      final PieceLocation? result = await showModalBottomSheet<PieceLocation>(
        context: c,
        showDragHandle: true,
        builder: (sheet) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 8,
                ),
                child: Text(
                  "Generated widgets",
                  style: Theme.of(sheet).textTheme.titleLarge,
                ),
              ),
              for (final piece in pieces)
                ListTile(
                  leading: const Icon(Symbols.layers_rounded),
                  title: Text(piece.title),
                  subtitle: Text(piece.detail),
                  onTap: () => Navigator.pop(sheet, piece.home),
                  trailing: TextButton(
                    onPressed: () => Navigator.pop(sheet, piece.home),
                    child: const Text("Jump"),
                  ),
                ),
            ],
          ),
        ),
      );
      if (result == null ||
          !c.mounted ||
          !pieces.any((piece) => piece.home == result)) {
        return;
      }
      await ref
          .read(chatHistoryProvider.notifier)
          .openMessage(room: result.room, id: result.event);
    }

    final bool direct = ref.watch(chatRoomsProvider.select((r) => r.direct));
    final bool switchable = ref.watch(
      chipOrderProvider(session, p.id).select((r) => r.length > 1),
    );
    final double face = compact ? 36 : 44;
    final double badge = compact ? 18 : 20;
    return ValueListenableBuilder(
      valueListenable: behind,
      builder: (c, behind, _) => AppBar(
        toolbarHeight: _height,
        backgroundColor: headerSurface(c, behind),
        flexibleSpace: GhostHeaderTint(target: p.id, rooms: onScreen),
        actions: [
          if (ChatNetworks.inHeader(c) && switchable)
            ConstrainedBox(
              constraints: BoxConstraints(
                // Beside the rail, the face, 80 dp of the name and the two
                // buttons after this.
                maxWidth:
                    (MediaQuery.sizeOf(c).width - (pieces.isEmpty ? 320 : 368))
                        .clamp(0.0, double.infinity),
              ),
              child: const ChatNetworks(compact: true),
            ),
          GhostHeaderPill(target: p.id, rooms: onScreen),
          if (direct) _CallButton(person: p, current: route),
          if (pieces.isNotEmpty)
            IconButton(
              tooltip: "Generated widgets",
              onPressed: openPieces,
              icon: Badge.count(
                count: pieces.length,
                child: const Icon(Symbols.layers_rounded),
              ),
            ),
          PopupMenuButton<_MenuAction>(
            tooltip: "More options",
            icon: const Icon(Symbols.more_vert_rounded),
            onSelected: (action) {
              switch (action) {
                case _MenuAction.rename:
                  unawaited(
                    showPrivateChatName(
                      c,
                      ref.read(addressBookProvider(session)),
                      p,
                    ),
                  );
                case _MenuAction.widgets:
                  unawaited(openPieces());
                case _MenuAction.media:
                  unawaited(c.openPage<void>(SharedMediaPage(p)));
                case _MenuAction.ghost:
                  ref.read(preferencesProvider.notifier).tick();
                  final GhostController ghost = ref.read(
                    ghostProvider(session),
                  );
                  final bool chatOn = contactGhosted(ghost, p);
                  unawaited(
                    ghost
                        .setChat(
                          p.id,
                          chatOn ? null : ghostForever,
                          rooms: [for (final r in p.routes) r.roomId],
                        )
                        .catchError((Object _) {}),
                  );
                case _MenuAction.networks:
                  unawaited(c.openPage<void>(combineNetworksPage(p)));
                case _MenuAction.settings:
                  unawaited(
                    c.openPage<void>(
                      routeSettingsPage(person: p, selected: route.roomId),
                    ),
                  );
              }
            },
            itemBuilder: (menuCtx) {
              final ColorScheme cs = Theme.of(menuCtx).colorScheme;
              final GhostController ghost = ref.read(ghostProvider(session));
              final bool chatOn = contactGhosted(ghost, p);
              final bool globalOn = ghost.isGlobalActive;
              final bool active = chatOn || globalOn;
              return [
                RoundedMenuItem.icon(
                  Symbols.photo_library_rounded,
                  "Shared media",
                  value: _MenuAction.media,
                  first: true,
                ),
                RoundedMenuItem.icon(
                  Symbols.edit_rounded,
                  "Rename for me",
                  value: _MenuAction.rename,
                ),
                if (pieces.isNotEmpty)
                  RoundedMenuItem.icon(
                    Symbols.layers_rounded,
                    "Generated widgets",
                    value: _MenuAction.widgets,
                  ),
                RoundedMenuItem(
                  value: _MenuAction.ghost,
                  child: Row(
                    spacing: 8,
                    children: [
                      Icon(
                        Symbols.visibility_off_rounded,
                        size: 20,
                        fill: active ? 1 : 0,
                        color: active ? cs.primary : null,
                      ),
                      const Expanded(child: Text("Ghost Mode")),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: active
                              ? cs.secondaryContainer
                              : cs.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          chatOn
                              ? "On"
                              : globalOn
                              ? "Global"
                              : "Off",
                          style: type(
                            11.5,
                            FontWeight.w600,
                            active
                                ? cs.onSecondaryContainer
                                : cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (switchable)
                  RoundedMenuItem.icon(
                    Symbols.call_merge_rounded,
                    "Combine networks",
                    value: _MenuAction.networks,
                  ),
                RoundedMenuItem.icon(
                  Symbols.tune_rounded,
                  "Chat settings",
                  value: _MenuAction.settings,
                  last: true,
                ),
              ];
            },
          ),
          const SizedBox(width: 4),
        ],
        titleSpacing: compact ? 14 : 0,
        title: SizedBox(
          height: _height,
          child: Stack(
            alignment: AlignmentDirectional.centerStart,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => unawaited(openContactProfile(c, p)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 4,
                    horizontal: 2,
                  ),
                  child: Row(
                    children: [
                      Hero(
                        tag: p.id,
                        flightShuttleBuilder: _flight,
                        // Drop overlapping badges on the header avatar when the
                        // multi-network switcher chip bar is shown below.
                        child: Avatar(
                          p,
                          size: face,
                          active: route.roomId,
                          // Rooms often lack an avatar while the partner has one.
                          photoSource: direct
                              ? ref.watch(
                                  heardProvider.select((e) => e?.senderAvatar),
                                )
                              : null,
                          badges:
                              p.routes.length == 1 &&
                              !(direct && !chat.showBadge(route.network)),
                          // The lock has the lower right corner.
                          raised: 1,
                        ),
                      ),
                      // The lock's target ends where the name starts.
                      SizedBox(width: TrustLock.target + 2 - face / 2),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              contactName ??
                                  ref.watch(
                                    roomNameProvider(session, route.roomId),
                                  ) ??
                                  p.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: compact
                                  ? type(17, FontWeight.w500)
                                  : type(20),
                            ),
                            const _HeaderStatus(),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // What protects the chat on show: the network in use, not the
              // person as a whole (#414). Over the face's lower right
              // quarter, so the middle of the face is still the profile's.
              PositionedDirectional(
                start: face / 2 + 4,
                bottom: 0,
                child: TrustLock(
                  room: roomMapProvider(session)
                      .select((rooms) => rooms.value?[route.roomId]),
                  cached: roomsFromCacheProvider(session),
                  badge: badge,
                  inset: EdgeInsetsDirectional.only(
                    start: face / 2 - badge,
                    bottom: (_height - face) / 2 - 2,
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
      ..add(DiagnosticsProperty<ValueListenable<double>>("behind", behind))
      ..add(FlagProperty("compact", value: compact, ifTrue: "compact"));
  }
}

/// The face's flight between the header and a chat's row, its marks crossing
/// from one corner to the other on the way. To or from anything else it flies
/// as Flutter's own would.
Widget _flight(
  BuildContext _,
  Animation<double> animation,
  HeroFlightDirection direction,
  BuildContext from,
  BuildContext to,
) {
  final Widget there = (to.widget as Hero).child;
  final bool arriving = there is Avatar && there.raised == 1;
  final Widget here = ((arriving ? to : from).widget as Hero).child;
  final Widget other = ((arriving ? from : to).widget as Hero).child;
  if (here is! Avatar || other is! Avatar || !here.badges) return there;
  // The route's value is 1 once the upper of the two pages shows.
  final upper = (direction == HeroFlightDirection.push) == arriving;
  return AnimatedBuilder(
    animation: animation,
    builder: (_, _) => Avatar(
      here.p,
      size: here.size,
      active: here.active,
      photoSource: here.photoSource,
      raised: upper ? animation.value : 1 - animation.value,
    ),
  );
}

/// The person's networks, to pick the one to send on.
@Dependencies([
  currentChat,
  chatRoute,
  shownRooms,
  chatRooms,
  networkNames,
  Composer,
])
class ChatNetworks extends ConsumerWidget {
  const new({this.compact = false, super.key});

  /// In the header of a window with a rail.
  final bool compact;

  /// Whether the header has them: beside the rail, unless the window is so
  /// narrow that they would leave the person no room for a name.
  static bool inHeader(BuildContext c) =>
      c.hasRail && MediaQuery.sizeOf(c).width >= 480;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final (:Contact person, room: _, thread: _) = ref.watch(
      currentChatProvider,
    );
    final List<Endpoint> routes = ref
        .watch(chipOrderProvider(session, person.id))
        .unlockView;
    final Endpoint current = ref.watch(chatRouteProvider);
    // Each chip by the network it sends on: the one in use for its group, or
    // the group's first, which has the newest message.
    final Map<String, List<Endpoint>> members = {
      for (final IList<Endpoint> group in ref.watch(
        controlProvider(session).select(
          (prefs) =>
              IList([for (final g in chipGroups(prefs, routes)) IList(g)]),
        ),
      ))
        (group.any((r) => r.roomId == current.roomId) ? current : group.first)
                .roomId:
            group.unlockView,
    };
    final List<Endpoint> chips = [
      for (final String id in members.keys)
        routes.firstWhere((r) => r.roomId == id),
    ];
    final Map<String, ({String name, String icon})> merged = ref
        .watch(
          controlProvider(session).select(
            (prefs) => IMap({
              for (final MapEntry(:key, :value) in members.entries)
                key: ?mergeShown(prefs, value),
            }),
          ),
        )
        .unlockView;
    final ISet<String> unread = ref.watch(
      chatRoomsProvider.select((r) => r.unread),
    );
    final ISet<String> reads = ref.watch(
      roomReadsProvider(session).select(
        (read) =>
            ISet({...routes.map((r) => r.roomId).where(read.containsKey)}),
      ),
    );
    return NetworkChips(
      compact: compact,
      floating: !compact,
      names: ref.watch(networkNamesProvider).unlockView,
      routes: chips,
      members: members,
      merged: merged,
      typing: watchTyping(
        ref,
        person.routes,
        routes,
        ref.watch(shownRoomsProvider),
      ).routes,
      unread: {
        for (final r in routes)
          if (!reads.contains(r.roomId) && unread.contains(r.roomId)) r.roomId,
      },
      current: current,
      // The switcher is felt by itself.
      onPick: (r) =>
          ref.read(composerProvider.notifier).pickRoute(r, tick: false),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(FlagProperty("compact", value: compact, ifTrue: "compact"));
  }
}

/// The header's second line: connection trouble, who is typing, a group's
/// members, or where and when the person was last active.
@Dependencies([
  currentChat,
  chatRoute,
  shownRooms,
  chatRooms,
  chatConnection,
  networkNames,
  heard,
])
class _HeaderStatus extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final (person: Contact p, room: _, :ThreadRef? thread) = ref.watch(
      currentChatProvider,
    );
    final Endpoint route = ref.watch(chatRouteProvider);
    final ISet<String>? shown = ref.watch(shownRoomsProvider);
    final List<Endpoint> chips = ref
        .watch(chipOrderProvider(session, p.id))
        .unlockView;
    final (:bool direct, :bool inGroup) = ref.watch(
      chatRoomsProvider.select((r) => (direct: r.direct, inGroup: r.inGroup)),
    );
    // The line may list the members of a room whose network has them.
    final bool listed = ref
        .watch(networkRegistryProvider(session))
        .forRoom(route.roomId)
        .chat
        .members;
    final ({List<Endpoint> routes, List<Typer> typers}) typing = watchTyping(
      ref,
      p.routes,
      chips,
      shown,
    );
    final List<Typer> typers = typing.typers;
    // The mocks' second line (stock2, msgstates2): who is in a group, else
    // where a DM lives, with when they were last active when known.
    final List<String> members = [
      if (listed)
        for (final m
            in ref.watch(shownMembersProvider((session, route.roomId))) ??
                const IListConst<Typer>([]))
          if (m.userId != session.userId()) m.name,
    ];
    final TextStyle style = type(12, FontWeight.w400, c.muted);
    // Connection trouble lives in the header, in the error colour (stock1,
    // 2), once it has lasted.
    final NetworkConnection connection = ref.watch(chatConnectionProvider);
    if (connection.offline) {
      return Row(
        spacing: 4,
        children: [
          Icon(
            Symbols.cloud_off_rounded,
            size: 14,
            color: Theme.of(c).colorScheme.error,
          ),
          Text(
            connection.reconnecting ? "Reconnecting…" : "Offline",
            style: type(12, FontWeight.w400, Theme.of(c).colorScheme.error),
          ),
        ],
      );
    }
    final AddressBook book = ref.watch(addressBookProvider(session));
    if (book.agentsShown) {
      final IList<Event> events = ref.watch(
        timelineListProvider(session, p.id, rooms: shown, thread: thread),
      );
      final AgentRun? active = activeRun(events.reversed, book.isAgentUser);
      if (active != null) {
        return Text(
          active.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        );
      }
    }
    if (typers.isNotEmpty) {
      return Text(
        direct && p.routes.length > 1 && (shown == null || shown.length > 1)
            ? "Typing on ${ref.watch(networkNamesProvider)[typing.routes.firstWhere((r) => shown?.contains(r.roomId) ?? true).roomId]}…"
            : typingLine([for (final t in typers) t.name]),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }
    // A two-person room flagged as a group would just repeat the name, so
    // it reads like a DM instead.
    if (inGroup && (members.length > 1 || members.any((m) => m != p.name))) {
      return Text(
        members.join(", "),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }
    final Event? heard = ref.watch(heardProvider);
    final Network? heardOn = heard == null
        ? null
        : p.routes.where((r) => r.roomId == heard.roomId).firstOrNull?.network;
    // Only the labels this line shows, not every preference.
    final ({String? heard, String route}) labels = ref.watch(
      controlProvider(session).select(
        (policy) => (
          heard: heard == null || heardOn == null
              ? null
              : policy.label(heard.roomId, heardOn.label),
          route: policy.label(route.roomId, route.network.label),
        ),
      ),
    );
    // Their server's word on them (#251), in a chat with one person on
    // Matrix itself: online now, or when they were last active if that is
    // later than their last message here.
    final ({String roomId, String userId})? who = direct && !inGroup
        ? ref.watch(
            roomMapProvider(session)
                .select((rooms) => presenceOf(p, rooms.value ?? const {})),
          )
        : null;
    final PersonPresence? presence = who == null
        ? null
        : ref.watch(presenceProvider((session, who.userId))).value;
    if (who != null && presence != null) {
      final String on = p.routes.length == 1
          ? labels.route
          : ref.watch(networkNamesProvider)[who.roomId] ?? Network.matrix.label;
      if (presence.online) {
        return Text(
          p.routes.length > 1 ? "Online on $on" : "Online",
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        );
      }
      if (presence.lastActive case final ms?) {
        final at = DateTime.fromMillisecondsSinceEpoch(ms.toInt());
        final DateTime? last = labels.heard == null ? null : heard?.time;
        if (last == null || at.isAfter(last)) {
          return Ago(at, prefix: "Active on $on · ", style: style);
        }
      }
    }
    if (heard != null && labels.heard != null) {
      return Ago(
        heard.time,
        prefix: "Active on ${labels.heard} · ",
        style: style,
      );
    }
    return Text(labels.route, style: style);
  }
}

enum _MenuAction { rename, widgets, media, ghost, networks, settings }

class _CallButton extends ConsumerWidget {
  const new({required this.person, required this.current});
  final Contact person;

  /// The network in use, whose number leads the picker.
  final Endpoint current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final bool dialer = ref.watch(dialerProvider);
    final IList<CallOption> options = ref.watch(
      addressBookProvider(session).select((book) {
        final String id = book.store.root(person.id);
        return callOptions(
          dialer: dialer,
          handles: book.handles(id),
          routes: person.routes,
          labels: book.handleLabels(id),
          current: [
            current.handle,
            ...?book.rooms
                .where((r) => r.id == current.roomId)
                .firstOrNull
                ?.dmIdentifiers,
          ],
        );
      }),
    );
    return CallMenu(
      options: options,
      builder: (_, call) => IconButton(
        tooltip: "Call",
        icon: const Icon(Symbols.call_rounded),
        onPressed: call,
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Contact>("person", person))
      ..add(DiagnosticsProperty<Endpoint>("current", current));
  }
}
