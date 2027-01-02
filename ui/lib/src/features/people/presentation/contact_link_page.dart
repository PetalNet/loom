import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        IterableProperty,
        StringProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/ago.dart";
import "../../../components/avatar.dart";
import "../../../components/merge_mark.dart";
import "../../../components/network_mark.dart";
import "../../../components/photo.dart";
import "../../../shared/shown_id.dart";
import "../../conversation/presentation/message_parts.dart" show Face;
import "../../networks/registry.dart"
    show
        NetworkRegistry,
        networkRegistryProvider,
        roomMapProvider,
        unifiedRoomsProvider;
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../../settings/application/network_merges.dart";
import "../application/address_book.dart";
import "../domain/group_people.dart";
import "../domain/people_book.dart";
import "contact_backdrop.dart";

/// Full-screen Networks / Linking flow ("+ Link" & "Manage networks").
///
/// Linked accounts sit checked at the top (unchecking marks them for unlink),
/// followed by heuristic-matched suggestions and other direct chats. A live
/// floating dock previews the resulting contact + network marks before saving.
class ContactLinkPage extends ConsumerStatefulWidget {
  const new({required this.contact, super.key});

  final Contact contact;

  @override
  ConsumerState<ContactLinkPage> createState() => _ContactLinkPageState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<Contact>("contact", contact));
  }
}

class _ContactLinkPageState extends ConsumerState<ContactLinkPage> {
  final _search = TextEditingController();
  String _query = "";

  /// The networks shown, one or a merge's, or null for all.
  ISet<Network>? _networkFilter;

  /// Existing route roomIds that the user unchecked (pending unlink).
  final Set<String> _unlinkedRooms = {};

  /// Candidate contact IDs the user checked (pending link).
  final Set<String> _selectedCandidates = {};

  /// Accounts linked by hand that the user unchecked, by store entry.
  final Set<String> _unlinkedAccounts = {};

  /// People known only from group chats the user checked, by user ID.
  final Map<String, Typer> _selectedPeople = {};

  /// Room members by room, loaded only while this page is open: smallest
  /// rooms first, and big rooms once asked for.
  final Map<String, List<Typer>> _rosters = {};
  final Set<String> _asked = {};
  final List<String> _queue = [];
  int _loading = 0;

  /// Whether a room's members could not be loaded.
  bool _failed = false;
  bool _bigRooms = false;
  Timer? _redraw;

  bool _saving = false;

  static const _atOnce = 6;
  static const _maxPeople = 50;

  @override
  void initState() {
    super.initState();
    final LoomSession session = ref.read(currentSessionProvider);
    // Rooms may still be arriving when the page opens.
    ref.listenManual(
      unifiedRoomsProvider(session),
      (_, _) => _findPeople(),
      fireImmediately: true,
    );
  }

  void _findPeople() {
    final LoomSession session = ref.read(currentSessionProvider);
    final NetworkRegistry registry = ref.read(networkRegistryProvider(session));
    final IList<RoomSummary>? rooms = ref
        .read(unifiedRoomsProvider(session))
        .value;
    for (final RoomSummary r in groupRooms(rooms ?? const [], big: _bigRooms)) {
      if (!registry.forRoom(r.id).deviceOnly && _asked.add(r.id)) {
        _queue.add(r.id);
      }
    }
    while (_loading < _atOnce && _queue.isNotEmpty) {
      unawaited(_load(registry, _queue.removeAt(0)));
    }
  }

  Future<void> _load(NetworkRegistry registry, String room) async {
    _loading++;
    try {
      _rosters[room] = await registry.forRoom(room).members(room);
    } on Object {
      // The other rooms still list their people.
      _failed = true;
    }
    _loading--;
    if (!mounted) return;
    if (_queue.isNotEmpty) {
      unawaited(_load(registry, _queue.removeAt(0)));
    }
    // Rosters land in bursts; draw a burst once.
    _redraw ??= Timer(const Duration(milliseconds: 100), () {
      _redraw = null;
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _redraw?.cancel();
    _search.dispose();
    super.dispose();
  }

  static String _displayHandle(String handle) {
    final int i = handle.indexOf(":");
    if (handle.startsWith("tel:") || handle.startsWith("mailto:")) {
      return handle.substring(i + 1);
    }
    return handle;
  }

  bool _isSuggested(
    Set<String> targetTokens,
    Set<String> targetMergeKeys,
    Contact candidate,
    AddressBook book,
  ) {
    final List<String> candHandles = [
      ...book.handles(candidate.id),
      ...candidate.routes.map((r) => r.handle),
    ];
    for (final h in candHandles) {
      final String? mk = mergeKey(h);
      if (mk != null && targetMergeKeys.contains(mk)) return true;
    }
    final Set<String> candTokens = _nameTokens(candidate.name);
    if (candTokens.any(targetTokens.contains)) return true;
    for (final h in candHandles) {
      final String lower = _displayHandle(h).toLowerCase();
      for (final tok in targetTokens) {
        if (tok.length >= 3 && lower.contains(tok)) return true;
      }
    }
    return false;
  }

  static Set<String> _nameTokens(String name) => name
      .toLowerCase()
      .split(RegExp(r"[^\p{L}\p{N}]+", unicode: true))
      .where((w) => w.length >= 3)
      .toSet();

  Future<void> _commit(
    AddressBook book,
    String id,
    List<Contact> candidates,
  ) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final List<Contact> toAdd = candidates
          .where((c) => _selectedCandidates.contains(c.id))
          .toList();
      for (final other in toAdd) {
        book.join(id, other.id);
      }
      for (final String roomId in _unlinkedRooms) {
        final String? source = book.sources[roomId];
        if (source != null) {
          book.detach(id, source);
        }
      }
      for (final Typer a in _selectedPeople.values) {
        book.linkAccount(id, a.userId, a.name);
      }
      _unlinkedAccounts.forEach(book.store.unlink);
      if (toAdd.isNotEmpty ||
          _selectedPeople.isNotEmpty ||
          _unlinkedAccounts.isNotEmpty) {
        await book.commit();
      }
      if (mounted) Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final ColorScheme cs = Theme.of(context).colorScheme;
    final AddressBook book = ref.watch(addressBookProvider(session));
    final AsyncValue<Map<String, RoomSummary>> chats = ref.watch(
      roomMapProvider(session),
    );
    final Map<String, RoomSummary> rooms = chats.value ?? const {};
    // Whether the groups' members are all here, still coming, or can't be.
    final bool missed = _failed || !chats.hasValue && chats.hasError;
    final bool looking = _loading > 0 || !chats.hasValue && !missed;
    final Control policy = ref.watch(controlProvider(session));
    // The offline preview names people by room, so look the card up by route.
    final String id = book.store.root(
      book.sources[widget.contact.routes.firstOrNull?.roomId] ??
          widget.contact.id,
    );
    final Contact p =
        book.cards.where((c) => c.id == id).firstOrNull ?? widget.contact;
    final Set<String> invites = {
      for (final r in book.rooms)
        if (r.invite) r.id,
    };

    final List<Contact> candidates = [
      for (final c in book.cards)
        if (c.id != id &&
            c.kind != Kind.channels &&
            !c.routes.any((r) => invites.contains(r.roomId)) &&
            book.canCombine(c))
          c,
    ];

    final List<RoomSummary> groups = groupRooms(book.rooms, big: _bigRooms);
    final List<LinkedAccount> accounts =
        book.accounts[id] ?? const <LinkedAccount>[];
    final List<GroupPerson> met = groupPeople(
      groups,
      _rosters,
      known: {
        session.userId(),
        for (final r in book.rooms)
          if (r.isDirect) ?r.dmUser,
        for (final c in book.cards)
          if (book.isPerson(c))
            for (final r in c.routes) ?rooms[r.roomId]?.partner,
        for (final all in book.accounts.values)
          for (final a in all) a.userId,
      },
    );

    final List<Network> allNetworks = <Network>{
      for (final r in p.routes) r.network,
      for (final c in candidates)
        for (final r in c.routes) r.network,
      for (final m in met) networkOf(m.room.network),
    }.toList();

    // One pill for each network, but one for those merged.
    final filters =
        <String, ({String label, ISet<Network> networks, String? icon})>{};
    for (final n in allNetworks) {
      final int? merge = mergeOf(policy, n);
      final ISet<Network> networks = {
        for (final other in allNetworks)
          if (merge != null && mergeOf(policy, other) == merge) other,
      }.lock;
      if (networks.length > 1) {
        filters[mergeScope(merge!)] = (
          label: mergeName(policy, merge),
          networks: networks,
          icon: mergeIcon(policy, merge),
        );
      } else {
        filters[n.name] = (label: n.label, networks: ISet({n}), icon: null);
      }
    }

    final String needle = _query.trim().toLowerCase();

    bool routeMatches(Endpoint r) {
      if (!(_networkFilter?.contains(r.network) ?? true)) return false;
      if (needle.isEmpty) return true;
      final String label = policy
          .label(r.roomId, r.network.label)
          .toLowerCase();
      final String msg = (rooms[r.roomId]?.lastMessage ?? "").toLowerCase();
      return label.contains(needle) ||
          r.handle.toLowerCase().contains(needle) ||
          msg.contains(needle) ||
          p.name.toLowerCase().contains(needle);
    }

    bool candidateMatches(Contact c) {
      if (_networkFilter case final only?
          when !c.routes.any((r) => only.contains(r.network))) {
        return false;
      }
      if (needle.isEmpty) return true;
      final List<String> fields = [
        c.name,
        ...book.handles(c.id),
        for (final r in c.routes) ...[
          r.handle,
          policy.label(r.roomId, r.network.label),
          rooms[r.roomId]?.lastMessage ?? "",
        ],
      ];
      return fields.any((s) => s.toLowerCase().contains(needle));
    }

    final List<GroupPerson> metFiltered = [
      for (final m in met)
        if ((_networkFilter?.contains(networkOf(m.room.network)) ?? true) &&
            [
              m.person.name,
              m.person.userId,
              m.room.name,
            ].any((s) => s.toLowerCase().contains(needle)))
          m,
    ];
    final List<LinkedAccount> accountsFiltered = [
      for (final a in accounts)
        if (_networkFilter == null &&
            [
              a.name,
              a.userId,
              p.name,
            ].any((s) => s.toLowerCase().contains(needle)))
          a,
    ];
    final bool skipsHuge =
        _bigRooms && book.rooms.any((r) => (r.memberCount ?? 0) > hugeRoom);

    final Set<String> targetTokens = _nameTokens(p.name);
    final Set<String> targetMergeKeys = {
      for (final h in [...book.handles(id), ...p.routes.map((r) => r.handle)])
        ?mergeKey(h),
    };

    final List<Endpoint> linkedFiltered = p.routes.where(routeMatches).toList();
    final List<Contact> availFiltered = candidates
        .where(candidateMatches)
        .toList();
    final suggested = <Contact>[];
    final others = <Contact>[];
    // Saved contacts nobody has messaged yet, such as phone contacts.
    final contacts = <Contact>[];
    for (final c in availFiltered) {
      if (_isSuggested(targetTokens, targetMergeKeys, c, book)) {
        suggested.add(c);
      } else if (c.routes.isEmpty) {
        contacts.add(c);
      } else {
        others.add(c);
      }
    }

    final int addCount =
        _selectedCandidates
            .where((cid) => candidates.any((c) => c.id == cid))
            .length +
        _selectedPeople.length;
    final int removeCount =
        _unlinkedRooms
            .where((rid) => p.routes.any((r) => r.roomId == rid))
            .length +
        _unlinkedAccounts.length;
    final bool hasChanges = addCount > 0 || removeCount > 0;
    final bool canUnlinkAny =
        (book.members[id]?.length ?? 0) >= 2 || addCount > 0;

    final resultNetworks = <Network>[
      for (final r in p.routes)
        if (!_unlinkedRooms.contains(r.roomId)) r.network,
      for (final c in candidates)
        if (_selectedCandidates.contains(c.id))
          for (final r in c.routes) r.network,
    ];

    final String dockLabel = switch ((addCount > 0, removeCount > 0)) {
      (true, false) => "Link ($addCount)",
      (false, true) => "Unlink ($removeCount)",
      (true, true) => "Save changes",
      _ => "Save",
    };

    final page = Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: cs.surface.withValues(alpha: 0),
        scrolledUnderElevation: 0,
        title: Text(
          "Networks for ${p.name}",
          style: type(17, FontWeight.w600, cs.onSurface),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Stack(
          children: [
            Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 660),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                      child: Column(
                        spacing: 10,
                        children: [
                          Container(
                            height: 46,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(23),
                            ),
                            child: Row(
                              spacing: 10,
                              children: [
                                Icon(
                                  Symbols.search_rounded,
                                  size: 20,
                                  color: cs.onSurfaceVariant,
                                ),
                                Expanded(
                                  child: TextField(
                                    controller: _search,
                                    onChanged: (v) =>
                                        setState(() => _query = v),
                                    style: type(
                                      15,
                                      FontWeight.w400,
                                      cs.onSurface,
                                    ),
                                    decoration: InputDecoration(
                                      filled: false,
                                      hintText:
                                          "Search name, handle, or message…",
                                      hintStyle: type(
                                        15,
                                        FontWeight.w400,
                                        cs.onSurfaceVariant,
                                      ),
                                      border: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      isDense: true,
                                      contentPadding: EdgeInsets.zero,
                                    ),
                                  ),
                                ),
                                if (_query.isNotEmpty)
                                  InkWell(
                                    customBorder: const CircleBorder(),
                                    onTap: () {
                                      _search.clear();
                                      setState(() => _query = "");
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.all(4),
                                      child: Icon(
                                        Symbols.close_rounded,
                                        size: 18,
                                        color: cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (filters.length > 1)
                            SizedBox(
                              height: 34,
                              child: ListView(
                                scrollDirection: Axis.horizontal,
                                children: [
                                  _FilterChipPill(
                                    label: "All",
                                    selected: _networkFilter == null,
                                    onTap: () =>
                                        setState(() => _networkFilter = null),
                                  ),
                                  for (final f in filters.values) ...[
                                    const SizedBox(width: 6),
                                    _FilterChipPill(
                                      label: f.label,
                                      networks: f.networks,
                                      icon: f.icon,
                                      selected: _networkFilter == f.networks,
                                      onTap: () => setState(
                                        () => _networkFilter = f.networks,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ListView(
                        padding: EdgeInsets.fromLTRB(
                          16,
                          4,
                          16,
                          hasChanges ? 112 : 32,
                        ),
                        children: [
                          if (linkedFiltered.isNotEmpty ||
                              accountsFiltered.isNotEmpty) ...[
                            const _SectionLabel("Linked"),
                            const SizedBox(height: 8),
                            _StackedRows(
                              children: [
                                for (final route in linkedFiltered)
                                  _LinkedRouteRow(
                                    person: p,
                                    route: route,
                                    room: rooms[route.roomId],
                                    label: policy.label(
                                      route.roomId,
                                      route.network.label,
                                    ),
                                    checked: !_unlinkedRooms.contains(
                                      route.roomId,
                                    ),
                                    canToggle:
                                        canUnlinkAny &&
                                        book.sources[route.roomId] != null,
                                    onToggle: () {
                                      if (!canUnlinkAny ||
                                          book.sources[route.roomId] == null) {
                                        return;
                                      }
                                      setState(() {
                                        if (_unlinkedRooms.contains(
                                          route.roomId,
                                        )) {
                                          _unlinkedRooms.remove(route.roomId);
                                        } else {
                                          _unlinkedRooms.add(route.roomId);
                                        }
                                      });
                                    },
                                  ),
                                for (final a in accountsFiltered)
                                  _PersonRow(
                                    userId: a.userId,
                                    name: a.name,
                                    detail: shownId(a.userId),
                                    checked: !_unlinkedAccounts.contains(
                                      a.source,
                                    ),
                                    onToggle: () => setState(() {
                                      if (!_unlinkedAccounts.add(a.source)) {
                                        _unlinkedAccounts.remove(a.source);
                                      }
                                    }),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 16),
                          ],
                          for (final (title, people) in [
                            ("Suggested", suggested),
                            ("From chats", others),
                            ("Contacts", contacts),
                          ])
                            if (people.isNotEmpty) ...[
                              _SectionLabel(title),
                              const SizedBox(height: 8),
                              _StackedRows(
                                children: [
                                  for (final c in people)
                                    _CandidateRow(
                                      candidate: c,
                                      handle: switch (book
                                          .handles(c.id)
                                          .firstOrNull) {
                                        final String h? => _displayHandle(h),
                                        null => null,
                                      },
                                      rooms: rooms,
                                      policy: policy,
                                      checked: _selectedCandidates.contains(
                                        c.id,
                                      ),
                                      onToggle: () => setState(() {
                                        if (!_selectedCandidates.add(c.id)) {
                                          _selectedCandidates.remove(c.id);
                                        }
                                      }),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 16),
                            ],
                          const _SectionLabel("From groups"),
                          const SizedBox(height: 8),
                          if (metFiltered.isNotEmpty)
                            _StackedRows(
                              children: [
                                for (final m in metFiltered.take(_maxPeople))
                                  _PersonRow(
                                    userId: m.person.userId,
                                    name: m.person.name,
                                    avatar: m.person.avatar,
                                    network: networkOf(m.room.network),
                                    detail:
                                        "${m.room.name} · ${_people(m.size)}",
                                    checked: _selectedPeople.containsKey(
                                      m.person.userId,
                                    ),
                                    onToggle: () => setState(() {
                                      final String user = m.person.userId;
                                      if (_selectedPeople.remove(user) ==
                                          null) {
                                        _selectedPeople[user] = m.person;
                                      }
                                    }),
                                  ),
                              ],
                            ),
                          if (switch ((
                                looking,
                                metFiltered.length > _maxPeople,
                                met.isEmpty && !missed,
                              )) {
                                (true, _, _) => "Looking through your groups…",
                                (_, true, _) =>
                                  "${metFiltered.length - _maxPeople} more. "
                                      "Search to narrow it down.",
                                (_, _, true) => "No one else found",
                                _ => null,
                              }
                              case final note?)
                            _Note(note),
                          if (missed && !looking)
                            const _Note(
                              "Couldn’t load everyone in your groups. Check "
                              "your connection and open this page again.",
                            ),
                          if (skipsHuge)
                            const _Note(
                              "Rooms with more than 5,000 people "
                              "aren't searched.",
                            ),
                          SwitchListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 6,
                            ),
                            title: Text(
                              "Show people from big rooms",
                              style: type(14, FontWeight.w500, cs.onSurface),
                            ),
                            subtitle: Text(
                              "Rooms with $bigRoom or more people",
                              style: type(
                                12.5,
                                FontWeight.w400,
                                cs.onSurfaceVariant,
                              ),
                            ),
                            value: _bigRooms,
                            onChanged: (on) {
                              setState(() => _bigRooms = on);
                              _findPeople();
                            },
                          ),
                          if (linkedFiltered.isEmpty &&
                              accountsFiltered.isEmpty &&
                              metFiltered.isEmpty &&
                              !looking &&
                              !missed &&
                              suggested.isEmpty &&
                              others.isEmpty &&
                              contacts.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 44,
                              ),
                              child: Text(
                                "No matching accounts",
                                textAlign: TextAlign.center,
                                style: type(
                                  14,
                                  FontWeight.w400,
                                  cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (hasChanges)
              Positioned(
                left: 12,
                right: 12,
                bottom: 16,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 620),
                    child: Material(
                      color: cs.surfaceContainerHigh,
                      elevation: 6,
                      shadowColor: Colors.black.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(26),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                        child: Row(
                          spacing: 12,
                          children: [
                            Avatar(p, size: 42, badges: false),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                spacing: 4,
                                children: [
                                  Text(
                                    p.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: type(
                                      14,
                                      FontWeight.w600,
                                      cs.onSurface,
                                    ),
                                  ),
                                  if (resultNetworks.isNotEmpty)
                                    Wrap(
                                      spacing: 4,
                                      children: [
                                        for (final net in resultNetworks.take(
                                          6,
                                        ))
                                          Mark(net, size: 16),
                                      ],
                                    ),
                                ],
                              ),
                            ),
                            FilledButton(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 44),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                ),
                              ),
                              onPressed: _saving
                                  ? null
                                  : () => unawaited(
                                      _commit(book, id, candidates),
                                    ),
                              child: Text(dockLabel),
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
    );
    return ContactBackdrop(contact: p, child: page);
  }
}

String _people(int n) => n == 1 ? "1 person" : "$n people";

class _Note extends StatelessWidget {
  const new(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 8, 6, 0),
    child: Text(
      text,
      style: type(
        12.5,
        FontWeight.w400,
        Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("text", text));
  }
}

/// An account with no chat of its own: someone from a group.
class _PersonRow extends StatelessWidget {
  const new({
    required this.name,
    required this.detail,
    required this.userId,
    required this.checked,
    required this.onToggle,
    this.avatar,
    this.network,
  });

  final String name;

  final String userId;

  /// The room you share, or the user ID once linked.
  final String detail;
  final String? avatar;
  final Network? network;
  final bool checked;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Material(
      color: checked
          ? cs.secondaryContainer.withValues(alpha: 0.55)
          : cs.surfaceContainer,
      child: InkWell(
        onTap: onToggle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            spacing: 12,
            children: [
              ClipOval(
                child: MatrixPhoto(
                  source: avatar,
                  size: 44,
                  fallback: Face(name, userId: userId, size: 44),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Row(
                      spacing: 6,
                      children: [
                        Flexible(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: type(15, FontWeight.w600, cs.onSurface),
                          ),
                        ),
                        if (network case final net?) Mark(net, size: 14),
                      ],
                    ),
                    Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: type(12.5, FontWeight.w400, cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              _CheckCircle(checked: checked, enabled: true),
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
      ..add(StringProperty("userId", userId))
      ..add(StringProperty("name", name))
      ..add(StringProperty("detail", detail))
      ..add(StringProperty("avatar", avatar))
      ..add(DiagnosticsProperty<Network?>("network", network))
      ..add(FlagProperty("checked", value: checked, ifTrue: "checked"))
      ..add(DiagnosticsProperty<VoidCallback>("onToggle", onToggle));
  }
}

class _SectionLabel extends StatelessWidget {
  const new(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Text(text, style: type(13.5, FontWeight.w600, cs.primary)),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("text", text));
  }
}

class _FilterChipPill extends StatelessWidget {
  const new({
    required this.label,
    required this.selected,
    required this.onTap,
    this.networks,
    this.icon,
  });

  final String label;
  final ISet<Network>? networks;

  /// A merge's own icon, empty when it has none. Null for one network.
  final String? icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Material(
      color: selected ? cs.secondaryContainer : cs.surfaceContainer,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 6,
            children: [
              if (networks case final of?)
                MergeMark(networks: of, icon: icon ?? "", size: 16),
              Text(
                label,
                style: type(
                  12.5,
                  selected ? FontWeight.w600 : FontWeight.w500,
                  selected ? cs.onSecondaryContainer : cs.onSurfaceVariant,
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
      ..add(StringProperty("label", label))
      ..add(IterableProperty<Network>("networks", networks))
      ..add(StringProperty("icon", icon))
      ..add(FlagProperty("selected", value: selected, ifTrue: "selected"))
      ..add(DiagnosticsProperty<VoidCallback>("onTap", onTap));
  }
}

class _StackedRows extends StatelessWidget {
  const new({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    spacing: 3,
    children: [
      for (var i = 0; i < children.length; i++)
        ClipRRect(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(i == 0 ? 22 : 8),
            bottom: Radius.circular(i == children.length - 1 ? 22 : 8),
          ),
          child: children[i],
        ),
    ],
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<List<Widget>>("children", children));
  }
}

class _LinkedRouteRow extends StatelessWidget {
  const new({
    required this.person,
    required this.route,
    required this.room,
    required this.label,
    required this.checked,
    required this.canToggle,
    required this.onToggle,
  });

  final Contact person;
  final Endpoint route;
  final RoomSummary? room;
  final String label;
  final bool checked;
  final bool canToggle;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final String displayHandle =
        route.handle.startsWith("tel:") || route.handle.startsWith("mailto:")
        ? route.handle.substring(route.handle.indexOf(":") + 1)
        : shownHandle(route.handle);
    final int? ts = room?.lastTs?.toInt();
    final DateTime? time = ts != null && ts > 0
        ? DateTime.fromMillisecondsSinceEpoch(ts)
        : null;

    return Material(
      color: checked
          ? cs.secondaryContainer.withValues(alpha: 0.55)
          : cs.surfaceContainer,
      child: InkWell(
        onTap: canToggle ? onToggle : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            spacing: 12,
            children: [
              Avatar(person, size: 44, onlyBadge: route.roomId),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: type(15, FontWeight.w600, cs.onSurface),
                    ),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            displayHandle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: type(
                              12.5,
                              FontWeight.w400,
                              cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                        if (time != null)
                          Ago(
                            time,
                            prefix: " · ",
                            style: type(
                              12.5,
                              FontWeight.w400,
                              cs.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              _CheckCircle(checked: checked, enabled: canToggle),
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
      ..add(DiagnosticsProperty<Contact>("person", person))
      ..add(DiagnosticsProperty<Endpoint>("route", route))
      ..add(DiagnosticsProperty<RoomSummary?>("room", room))
      ..add(StringProperty("label", label))
      ..add(FlagProperty("checked", value: checked, ifTrue: "checked"))
      ..add(FlagProperty("canToggle", value: canToggle, ifTrue: "toggleable"))
      ..add(DiagnosticsProperty<VoidCallback>("onToggle", onToggle));
  }
}

class _CandidateRow extends StatelessWidget {
  const new({
    required this.candidate,
    required this.rooms,
    required this.policy,
    required this.checked,
    required this.onToggle,
    this.handle,
  });

  final Contact candidate;

  /// A phone number or email, shown when there is no chat to preview.
  final String? handle;
  final Map<String, RoomSummary> rooms;
  final Control policy;
  final bool checked;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final Endpoint? primary = candidate.routes.firstOrNull;
    final String? netLabel = primary == null
        ? null
        : policy.label(primary.roomId, primary.network.label);
    final String? message = rooms[primary?.roomId]?.lastMessage;
    final String preview = message != null
        ? plain(message)
        : shownHandle(primary?.handle ?? handle ?? "No chats yet");

    return Material(
      color: checked
          ? cs.secondaryContainer.withValues(alpha: 0.55)
          : cs.surfaceContainer,
      child: InkWell(
        onTap: onToggle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            spacing: 12,
            children: [
              Avatar(candidate, size: 44),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Row(
                      spacing: 6,
                      children: [
                        Flexible(
                          child: Text(
                            candidate.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: type(15, FontWeight.w600, cs.onSurface),
                          ),
                        ),
                        if (netLabel != null)
                          Text(
                            "· $netLabel",
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: type(
                              12,
                              FontWeight.w400,
                              cs.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                    Text(
                      preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: type(12.5, FontWeight.w400, cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              _CheckCircle(checked: checked, enabled: true),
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
      ..add(DiagnosticsProperty<Contact>("candidate", candidate))
      ..add(StringProperty("handle", handle))
      ..add(DiagnosticsProperty<Map<String, RoomSummary>>("rooms", rooms))
      ..add(DiagnosticsProperty<Control>("policy", policy))
      ..add(FlagProperty("checked", value: checked, ifTrue: "checked"))
      ..add(DiagnosticsProperty<VoidCallback>("onToggle", onToggle));
  }
}

class _CheckCircle extends StatelessWidget {
  const new({required this.checked, required this.enabled});
  final bool checked;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return AnimatedContainer(
      duration: context.withTheme(const Duration(milliseconds: 150)),
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: checked
            ? (enabled ? cs.primary : cs.primary.withValues(alpha: 0.45))
            : Colors.transparent,
        border: Border.all(
          color: checked
              ? Colors.transparent
              : cs.outline.withValues(alpha: 0.7),
          width: 2,
        ),
      ),
      alignment: Alignment.center,
      child: checked
          ? Icon(Symbols.check_rounded, size: 16, color: cs.onPrimary)
          : null,
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(FlagProperty("checked", value: checked, ifTrue: "checked"))
      ..add(FlagProperty("enabled", value: enabled, ifTrue: "enabled"));
  }
}
