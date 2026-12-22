import "dart:async";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        StringProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/ago.dart";
import "../../../components/avatar.dart";
import "../../../components/network_mark.dart";
import "../../networks/registry.dart" show roomMapProvider;
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../application/address_book.dart";
import "../domain/people_book.dart";

/// Full-screen Channels / Linking flow ("+ Link" & "Manage channels").
///
/// Linked accounts sit checked at the top (unchecking marks them for unlink),
/// followed by heuristic-matched suggestions and other direct chats. A live
/// floating dock previews the resulting contact + network marks before saving.
class ContactLinkPage extends ConsumerStatefulWidget {
  const new({required this.session, required this.contact, super.key});

  final LoomSession session;
  final Contact contact;

  @override
  ConsumerState<ContactLinkPage> createState() => _ContactLinkPageState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<Contact>("contact", contact));
  }
}

class _ContactLinkPageState extends ConsumerState<ContactLinkPage> {
  final _search = TextEditingController();
  String _query = "";
  Network? _networkFilter;

  /// Existing route roomIds that the user unchecked (pending unlink).
  final Set<String> _unlinkedRooms = {};

  /// Candidate contact IDs the user checked (pending link).
  final Set<String> _selectedCandidates = {};

  bool _saving = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  static String _displayHandle(String handle) {
    final i = handle.indexOf(":");
    if (handle.startsWith("tel:") || handle.startsWith("mailto:")) {
      return handle.substring(i + 1);
    }
    return handle;
  }

  bool _isSuggested(
    Contact target,
    Set<String> targetTokens,
    Set<String> targetMergeKeys,
    Contact candidate,
    AddressBook book,
  ) {
    final candHandles = [
      ...book.handles(candidate.id),
      ...candidate.routes.map((r) => r.handle),
    ];
    for (final h in candHandles) {
      final mk = mergeKey(h);
      if (mk != null && targetMergeKeys.contains(mk)) return true;
    }
    final candTokens = _nameTokens(candidate.name);
    if (candTokens.any(targetTokens.contains)) return true;
    for (final h in candHandles) {
      final lower = _displayHandle(h).toLowerCase();
      for (final tok in targetTokens) {
        if (tok.length >= 3 && lower.contains(tok)) return true;
      }
    }
    return false;
  }

  static Set<String> _nameTokens(String name) => name
      .toLowerCase()
      .split(RegExp("[^a-z0-9]+"))
      .where((w) => w.length >= 3)
      .toSet();

  Future<void> _commit(
    AddressBook book,
    Contact p,
    String id,
    List<Contact> candidates,
  ) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final toAdd = candidates
          .where((c) => _selectedCandidates.contains(c.id))
          .toList();
      for (final other in toAdd) {
        book.store.link(id, other.id);
      }
      for (final roomId in _unlinkedRooms) {
        final source = book.sources[roomId];
        if (source != null) {
          book.detach(id, source);
        }
      }
      if (toAdd.isNotEmpty) {
        await book.commit();
      }
      if (mounted) Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final book = ref.watch(addressBookProvider(widget.session));
    final rooms = ref.watch(roomMapProvider(widget.session));
    final policy = ref.watch(controlProvider(widget.session));
    // The offline preview names people by room, so look the card up by route.
    final id = book.store.root(
      book.sources[widget.contact.routes.firstOrNull?.roomId] ??
          widget.contact.id,
    );
    final p = book.cards.where((c) => c.id == id).firstOrNull ?? widget.contact;
    final directRooms = book.rooms
        .where((r) => r.isDirect)
        .map((r) => r.id)
        .toSet();

    final candidates = [
      for (final c in book.cards)
        if (c.id != id &&
            c.kind == Kind.chats &&
            c.routes.every((r) => directRooms.contains(r.roomId)))
          c,
    ];

    final allNetworks = <Network>{
      for (final r in p.routes) r.network,
      for (final c in candidates)
        for (final r in c.routes) r.network,
    }.toList();

    final needle = _query.trim().toLowerCase();

    bool routeMatches(Endpoint r) {
      if (_networkFilter != null && r.network != _networkFilter) return false;
      if (needle.isEmpty) return true;
      final label = policy.label(r.roomId, r.network.label).toLowerCase();
      final msg = (rooms[r.roomId]?.lastMessage ?? "").toLowerCase();
      return label.contains(needle) ||
          r.handle.toLowerCase().contains(needle) ||
          msg.contains(needle) ||
          p.name.toLowerCase().contains(needle);
    }

    bool candidateMatches(Contact c) {
      if (_networkFilter != null &&
          !c.routes.any((r) => r.network == _networkFilter)) {
        return false;
      }
      if (needle.isEmpty) return true;
      final fields = [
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

    final targetTokens = _nameTokens(p.name);
    final targetMergeKeys = {
      for (final h in [...book.handles(id), ...p.routes.map((r) => r.handle)])
        ?mergeKey(h),
    };

    final linkedFiltered = p.routes.where(routeMatches).toList();
    final availFiltered = candidates.where(candidateMatches).toList();
    final suggested = <Contact>[];
    final others = <Contact>[];
    // Saved contacts nobody has messaged yet, such as phone contacts.
    final contacts = <Contact>[];
    for (final c in availFiltered) {
      if (_isSuggested(p, targetTokens, targetMergeKeys, c, book)) {
        suggested.add(c);
      } else if (c.routes.isEmpty) {
        contacts.add(c);
      } else {
        others.add(c);
      }
    }

    final addCount = _selectedCandidates
        .where((cid) => candidates.any((c) => c.id == cid))
        .length;
    final removeCount = _unlinkedRooms
        .where((rid) => p.routes.any((r) => r.roomId == rid))
        .length;
    final hasChanges = addCount > 0 || removeCount > 0;
    final canUnlinkAny = (book.members[id]?.length ?? 0) >= 2 || addCount > 0;

    final resultNetworks = <Network>[
      for (final r in p.routes)
        if (!_unlinkedRooms.contains(r.roomId)) r.network,
      for (final c in candidates)
        if (_selectedCandidates.contains(c.id))
          for (final r in c.routes) r.network,
    ];

    final dockLabel = switch ((addCount > 0, removeCount > 0)) {
      (true, false) => "Link ($addCount)",
      (false, true) => "Unlink ($removeCount)",
      (true, true) => "Save changes",
      _ => "Save",
    };

    return Scaffold(
      appBar: AppBar(
        title: Text(
          "Channels for ${p.name}",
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
                          if (allNetworks.length > 1)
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
                                  for (final net in allNetworks) ...[
                                    const SizedBox(width: 6),
                                    _FilterChipPill(
                                      label: net.label,
                                      network: net,
                                      selected: _networkFilter == net,
                                      onTap: () =>
                                          setState(() => _networkFilter = net),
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
                          if (linkedFiltered.isNotEmpty) ...[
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
                                        final h? => _displayHandle(h),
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
                          if (linkedFiltered.isEmpty &&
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
                                      _commit(book, p, id, candidates),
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
  }
}

class _SectionLabel extends StatelessWidget {
  const new(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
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
    this.network,
  });

  final String label;
  final Network? network;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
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
              if (network case final net?) Mark(net, size: 16),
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
      ..add(DiagnosticsProperty<Network?>("network", network))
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
    final cs = Theme.of(context).colorScheme;
    final displayHandle =
        route.handle.startsWith("tel:") || route.handle.startsWith("mailto:")
        ? route.handle.substring(route.handle.indexOf(":") + 1)
        : route.handle;
    final ts = room?.lastTs?.toInt();
    final time = ts != null && ts > 0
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
    final cs = Theme.of(context).colorScheme;
    final primary = candidate.routes.firstOrNull;
    final netLabel = primary == null
        ? null
        : policy.label(primary.roomId, primary.network.label);
    final message = rooms[primary?.roomId]?.lastMessage;
    final preview = message != null
        ? plain(message)
        : primary?.handle ?? handle ?? "No chats yet";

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
    final cs = Theme.of(context).colorScheme;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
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
