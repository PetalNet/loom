import "dart:async";
import "dart:ui" show ImageFilter;

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        IntProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:flutter/services.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:url_launcher/url_launcher.dart";

import "../../../app/theme.dart";
import "../../../components/ago.dart";
import "../../../components/avatar.dart";
import "../../../components/identity.dart";
import "../../../components/network_mark.dart";
import "../../conversation/application/members.dart";
import "../../conversation/application/timeline.dart";
import "../../conversation/presentation/conversation_page.dart"
    show Conversation;
import "../../conversation/presentation/message_parts.dart";
import "../../ghost/ghost_ui.dart";
import "../../media/presentation/shared_media.dart";
import "../../networks/registry.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../../settings/application/preferences.dart";
import "../../settings/presentation/route_settings_page.dart";
import "../application/address_book.dart";
import "../application/people.dart";
import "../domain/people_book.dart";
import "contact_edit_page.dart";
import "contact_link_page.dart";
import "contact_media_viewer.dart";

Future<void> openContactProfile(
  BuildContext context,
  LoomSession session,
  Contact contact,
) async {
  await context.openPage<void>(_Profile(session, contact));
}

enum _TopAction {
  editDetails,
  editBanner,
  manageChannels,
  shareContact,
  toggleSaved,
  sharedMedia,
  chatSettings,
}

enum _ChannelKind { phone, handle, email }

typedef _ChannelRoute = ({Endpoint route, String label, DateTime? lastTime});

typedef _ChannelCard = ({
  String key,
  _ChannelKind kind,
  String displayValue,
  String rawValue,
  String subtitle,
  List<_ChannelRoute> routes,
});

class _Profile extends ConsumerStatefulWidget {
  const new(this.session, this.initial);
  final LoomSession session;
  final Contact initial;

  @override
  ConsumerState<_Profile> createState() => _ProfileState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<Contact>("initial", initial));
  }
}

class _ProfileState extends ConsumerState<_Profile> {
  final _scroll = ScrollController();
  String? _copiedKey;
  Timer? _copyTimer;
  String? _pillMessage;
  Timer? _pillTimer;

  @override
  void dispose() {
    _scroll.dispose();
    _copyTimer?.cancel();
    _pillTimer?.cancel();
    super.dispose();
  }

  void _flashPill(String message) {
    _pillTimer?.cancel();
    setState(() => _pillMessage = message);
    _pillTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _pillMessage = null);
    });
  }

  Future<void> _copyValue(String key, String text) async {
    _copyTimer?.cancel();
    setState(() => _copiedKey = key);
    _copyTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted && _copiedKey == key) {
        setState(() => _copiedKey = null);
      }
    });
    await Clipboard.setData(ClipboardData(text: text));
  }

  static String _stripScheme(String handle) {
    if (handle.startsWith("tel:")) return handle.substring(4);
    if (handle.startsWith("mailto:")) return handle.substring(7);
    return handle;
  }

  static String _titleCase(String s) =>
      s.isEmpty ? s : "${s[0].toUpperCase()}${s.substring(1)}";

  static DateTime? _roomTime(RoomSummary? room) {
    final ts = room?.lastTs?.toInt();
    if (ts == null || ts <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(ts);
  }

  List<_ChannelCard> _buildChannels({
    required Contact p,
    required List<String> handles,
    required Map<String, String> savedLabels,
    required IList<String> routeLabels,
    required Map<String, RoomSummary> rooms,
  }) {
    final phoneOrder = <String>[];
    final phoneDisplay = <String, String>{};
    final phoneRaw = <String, String>{};
    final phoneLabel = <String, String>{};
    final phoneRoutes = <String, List<_ChannelRoute>>{};

    final emailOrder = <String>[];
    final emailDisplay = <String, String>{};
    final emailRaw = <String, String>{};
    final emailLabel = <String, String>{};
    final emailRoutes = <String, List<_ChannelRoute>>{};

    final extraHandles = <String>[];

    for (final h in handles) {
      if (h.startsWith("tel:")) {
        final display = h.substring(4).trim();
        final mk = mergeKey(h) ?? h.toLowerCase();
        if (display.isEmpty) continue;
        if (!phoneDisplay.containsKey(mk)) {
          phoneOrder.add(mk);
          phoneDisplay[mk] = display;
          phoneRaw[mk] = h;
          phoneLabel[mk] = _titleCase(
            savedLabels[mk] ?? savedLabels[h] ?? "mobile",
          );
          phoneRoutes[mk] = [];
        }
      } else if (h.startsWith("mailto:")) {
        final display = h.substring(7).trim();
        final mk = mergeKey(h) ?? h.toLowerCase();
        if (display.isEmpty) continue;
        if (!emailDisplay.containsKey(mk)) {
          emailOrder.add(mk);
          emailDisplay[mk] = display;
          emailRaw[mk] = h;
          emailLabel[mk] = _titleCase(
            savedLabels[mk] ?? savedLabels[h] ?? "email",
          );
          emailRoutes[mk] = [];
        }
      } else if (h.trim().isNotEmpty) {
        extraHandles.add(h.trim());
      }
    }

    final handleOrder = <String>[];
    final handleDisplay = <String, String>{};
    final handleRaw = <String, String>{};
    final handleSub = <String, String>{};
    final handleRoutes = <String, List<_ChannelRoute>>{};

    for (final (i, route) in p.routes.indexed) {
      final room = rooms[route.roomId];
      final entry = (
        route: route,
        label: routeLabels[i],
        lastTime: _roomTime(room),
      );
      final routeIdentifiers = [route.handle, ...?room?.dmIdentifiers];
      String? matchedPhone;
      String? matchedEmail;
      for (final ident in routeIdentifiers) {
        final mk = mergeKey(ident);
        if (mk == null) continue;
        if (phoneRoutes.containsKey(mk)) {
          matchedPhone = mk;
          break;
        }
        if (emailRoutes.containsKey(mk)) {
          matchedEmail = mk;
          break;
        }
      }
      if (matchedPhone != null) {
        phoneRoutes[matchedPhone]!.add(entry);
        continue;
      }
      if (matchedEmail != null) {
        emailRoutes[matchedEmail]!.add(entry);
        continue;
      }
      // If a route carries a tel:/mailto: handle that wasn't in book.handles
      // (e.g. preview fixtures), create its phone/email card on the fly.
      final routeMk = mergeKey(route.handle);
      if (routeMk != null && routeMk.startsWith("tel:")) {
        phoneOrder.add(routeMk);
        phoneDisplay[routeMk] = _stripScheme(route.handle);
        phoneRaw[routeMk] = route.handle;
        phoneLabel[routeMk] = _titleCase(savedLabels[routeMk] ?? "mobile");
        phoneRoutes[routeMk] = [entry];
        continue;
      }
      if (routeMk != null && routeMk.startsWith("mailto:")) {
        emailOrder.add(routeMk);
        emailDisplay[routeMk] = _stripScheme(route.handle);
        emailRaw[routeMk] = route.handle;
        emailLabel[routeMk] = _titleCase(savedLabels[routeMk] ?? "email");
        emailRoutes[routeMk] = [entry];
        continue;
      }

      final display = _stripScheme(route.handle);
      final hKey = display.toLowerCase();
      if (!handleDisplay.containsKey(hKey)) {
        handleOrder.add(hKey);
        handleDisplay[hKey] = display;
        handleRaw[hKey] = route.handle;
        handleSub[hKey] = route.network.label;
        handleRoutes[hKey] = [];
      }
      handleRoutes[hKey]!.add(entry);
    }

    for (final extra in extraHandles) {
      final display = _stripScheme(extra);
      final hKey = display.toLowerCase();
      if (handleDisplay.containsKey(hKey)) continue;
      handleOrder.add(hKey);
      handleDisplay[hKey] = display;
      handleRaw[hKey] = extra;
      final prefix = extra.contains(":")
          ? _titleCase(extra.split(":").first)
          : "Handle";
      handleSub[hKey] = prefix;
      handleRoutes[hKey] = [];
    }

    int compareNewest(_ChannelRoute a, _ChannelRoute b) =>
        (b.lastTime?.millisecondsSinceEpoch ?? 0).compareTo(
          a.lastTime?.millisecondsSinceEpoch ?? 0,
        );

    return [
      for (final mk in phoneOrder)
        (
          key: "p:$mk",
          kind: _ChannelKind.phone,
          displayValue: phoneDisplay[mk]!,
          rawValue: phoneRaw[mk]!,
          subtitle: phoneLabel[mk]!,
          routes: [...phoneRoutes[mk]!]..sort(compareNewest),
        ),
      for (final hk in handleOrder)
        (
          key: "h:$hk",
          kind: _ChannelKind.handle,
          displayValue: handleDisplay[hk]!,
          rawValue: handleRaw[hk]!,
          subtitle: handleSub[hk]!,
          routes: [...handleRoutes[hk]!]..sort(compareNewest),
        ),
      for (final mk in emailOrder)
        (
          key: "e:$mk",
          kind: _ChannelKind.email,
          displayValue: emailDisplay[mk]!,
          rawValue: emailRaw[mk]!,
          subtitle: emailLabel[mk]!,
          routes: [...emailRoutes[mk]!]..sort(compareNewest),
        ),
    ];
  }

  List<RoomSummary> _commonGroups({
    required Contact p,
    required AddressBook book,
    required List<String> handles,
  }) {
    final me = widget.session.userId().toLowerCase();
    final targetName = p.name.trim().toLowerCase();
    final targetIds = <String>{
      for (final h in handles) h.trim().toLowerCase(),
      for (final h in handles) _stripScheme(h).trim().toLowerCase(),
      for (final r in p.routes) r.handle.trim().toLowerCase(),
      for (final r in p.routes) _stripScheme(r.handle).trim().toLowerCase(),
      for (final MapEntry(:key, :value) in book.profiles.entries)
        if (value.contactId == p.id) key.toLowerCase(),
    }..removeWhere((s) => s.isEmpty);

    final matches = <RoomSummary>[];
    for (final r in book.rooms) {
      if (r.isDirect || r.isSpace || r.isChannel || r.isBridgeBot) continue;
      final hit = r.faces.any((f) {
        final uid = f.userId.trim().toLowerCase();
        if (uid == me) return false;
        final fname = f.name.trim().toLowerCase();
        if (uid.isNotEmpty && targetIds.contains(uid)) return true;
        if (targetName.isNotEmpty && fname == targetName) return true;
        return false;
      });
      if (hit) matches.add(r);
    }
    return matches;
  }

  Future<void> _confirmUnlink(
    AddressBook book,
    String contactId,
    _ChannelRoute item,
  ) async {
    final source = book.sources[item.route.roomId];
    if (source == null) return;
    final displayHandle = _stripScheme(item.route.handle);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) {
        final cs = Theme.of(c).colorScheme;
        return AlertDialog(
          title: Text("Unlink ${item.label}?"),
          content: Text(
            "${item.label} ($displayHandle) will appear as its own separate chat in your inbox. No messages are deleted.",
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text("Cancel"),
            ),
            FilledButton.tonal(
              style: FilledButton.styleFrom(
                backgroundColor: cs.errorContainer,
                foregroundColor: cs.onErrorContainer,
              ),
              onPressed: () => Navigator.pop(c, true),
              child: const Text("Unlink"),
            ),
          ],
        );
      },
    );
    if (ok != true || !mounted) return;
    book.detach(contactId, source);
    _flashPill("Unlinked ${item.label}");
  }

  Future<void> _confirmRemove(AddressBook book, Contact p, String id) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) {
        final cs = Theme.of(c).colorScheme;
        return AlertDialog(
          title: const Text("Remove from Loom?"),
          content: Text(
            "Removes ${p.name} from your Loom Contacts without deleting your phone contacts or chats.",
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text("Cancel"),
            ),
            FilledButton.tonal(
              style: FilledButton.styleFrom(
                backgroundColor: cs.errorContainer,
                foregroundColor: cs.onErrorContainer,
              ),
              onPressed: () => Navigator.pop(c, true),
              child: const Text("Remove"),
            ),
          ],
        );
      },
    );
    if (ok != true || !mounted) return;
    book.store
      ..pin(id, false)
      ..put("saved/$id", false);
    await book.commit();
    if (mounted) _flashPill("Removed from Loom");
  }

  Future<void> _shareContact(Contact p, List<_ChannelCard> channels) async {
    final lines = <String>[
      p.name,
      for (final ch in channels) "${ch.subtitle}: ${ch.displayValue}",
    ];
    await Clipboard.setData(ClipboardData(text: lines.join("\n")));
    if (mounted) _flashPill("Copied contact card");
  }

  Future<void> _showChipMenu(
    BuildContext chipContext,
    Offset globalPosition, {
    required AddressBook book,
    required String contactId,
    required _ChannelRoute item,
    required bool canUnlink,
    required void Function(Endpoint) onOpenChat,
  }) async {
    final overlay =
        Overlay.of(chipContext).context.findRenderObject()! as RenderBox;
    final cs = Theme.of(chipContext).colorScheme;
    final displayHandle = _stripScheme(item.route.handle);
    final chosen = await showMenu<String>(
      context: chipContext,
      position: RelativeRect.fromRect(
        Rect.fromCenter(center: globalPosition, width: 1, height: 1),
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem<String>(
          value: "open",
          child: Row(
            spacing: 12,
            children: [
              const Icon(Symbols.chat_bubble_rounded, size: 19),
              Flexible(
                child: Text(
                  "Open ${item.label}",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: "copy",
          child: Row(
            spacing: 12,
            children: [
              const Icon(Symbols.content_copy_rounded, size: 19),
              Flexible(
                child: Text(
                  "Copy $displayHandle",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        if (canUnlink) ...[
          const PopupMenuDivider(),
          PopupMenuItem<String>(
            value: "unlink",
            child: Row(
              spacing: 12,
              children: [
                Icon(Symbols.link_off_rounded, size: 19, color: cs.error),
                Flexible(
                  child: Text(
                    "Unlink ${item.label}",
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: cs.error),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
    if (!mounted || chosen == null) return;
    switch (chosen) {
      case "open":
        onOpenChat(item.route);
      case "copy":
        await _copyValue("chip:${item.route.roomId}", displayHandle);
        if (mounted) _flashPill("Copied $displayHandle");
      case "unlink":
        await _confirmUnlink(book, contactId, item);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final book = ref.watch(addressBookProvider(widget.session));
    final rooms = ref.watch(roomMapProvider(widget.session));
    final id = book.store.root(widget.initial.id);
    final p =
        book.cards.where((card) => card.id == id).firstOrNull ?? widget.initial;
    final labels = ref.watch(
      controlProvider(widget.session).select(
        (policy) => [
          for (final route in p.routes)
            policy.label(route.roomId, route.network.label),
        ].lock,
      ),
    );
    final handles = book.handles(id);
    final pinned = book.pinIds.contains(id);
    final saved = book.store.saved(id);
    final bannerBytes = book.banner(id);
    final hasBanner = bannerBytes != null;
    final targets = ref
        .watch(networkRegistryProvider(widget.session))
        .destinations(handles)
        .toList();

    final direct = book.rooms.where((r) => r.isDirect).map((r) => r.id).toSet();
    final person =
        p.routes.isEmpty || p.routes.every((r) => direct.contains(r.roomId));
    final canUnlink = person && (book.members[id]?.length ?? 0) >= 2;

    final channels = _buildChannels(
      p: p,
      handles: handles,
      savedLabels: book.handleLabels(id),
      routeLabels: labels,
      rooms: rooms,
    );

    final phone = channels
        .where((c) => c.kind == _ChannelKind.phone)
        .map((c) => c.rawValue)
        .firstOrNull;

    final sortedRoutes =
        [
          for (final (i, route) in p.routes.indexed)
            (
              route: route,
              label: labels[i],
              lastTime: _roomTime(rooms[route.roomId]),
            ),
        ]..sort(
          (a, b) => (b.lastTime?.millisecondsSinceEpoch ?? 0).compareTo(
            a.lastTime?.millisecondsSinceEpoch ?? 0,
          ),
        );
    final newestRoute = sortedRoutes.firstOrNull;

    void openChat(Endpoint route) {
      unawaited(
        context.openPage<void>(
          Conversation(
            session: widget.session,
            person: p,
            initialRoom: route.roomId,
            tick: ref.read(preferencesProvider.notifier).tick,
          ),
        ),
      );
    }

    Future<void> startTarget(NewChatTarget target) async {
      final room = target.begin();
      if (room == null) return;
      try {
        await WidgetsBinding.instance.endOfFrame;
        if (!context.mounted) return;
        final created = ref
            .read(contactsProvider(widget.session))
            .where((card) => card.routes.any((r) => r.roomId == room))
            .firstOrNull;
        if (created == null) return;
        await context.openPage<void>(
          Conversation(
            session: widget.session,
            person: created,
            initialRoom: room,
            tick: ref.read(preferencesProvider.notifier).tick,
          ),
        );
      } finally {
        target.release();
      }
    }

    void openEdit() {
      unawaited(
        context.openPage<void>(
          ContactEditPage(session: widget.session, contact: p),
        ),
      );
    }

    void openLink() {
      unawaited(
        context.openPage<void>(
          ContactLinkPage(session: widget.session, contact: p),
        ),
      );
    }

    void openAvatarViewer({bool startEditing = false}) {
      unawaited(
        context.openPage<void>(
          ContactMediaViewer.avatar(
            session: widget.session,
            contact: p,
            startEditing: startEditing,
          ),
        ),
      );
    }

    void openBannerViewer({bool startEditing = false}) {
      unawaited(
        context.openPage<void>(
          ContactMediaViewer.banner(
            session: widget.session,
            contact: p,
            startEditing: startEditing,
          ),
        ),
      );
    }

    final commonGroups = person
        ? _commonGroups(p: p, book: book, handles: handles)
        : const <RoomSummary>[];

    final groupMemberCount = !person && newestRoute != null
        ? ref
              .watch(
                roomMembersProvider(widget.session, newestRoute.route.roomId),
              )
              .value
              ?.length
        : null;

    final topInset = MediaQuery.paddingOf(context).top;
    final hue = nameHue(p.id);

    Widget frostedCircle(Widget child) {
      if (!hasBanner) return child;
      return ClipOval(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: ColoredBox(
            color: cs.surface.withValues(alpha: 0.46),
            child: child,
          ),
        ),
      );
    }

    return Scaffold(
      body: Stack(
        children: [
          // Top ambient radial gradient (when no custom banner is set).
          if (!hasBanner)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 240 + topInset,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0, -0.82),
                      radius: 1.05,
                      colors: [
                        hue.withValues(alpha: 0.22),
                        cs.surface.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // Full-bleed banner with gentle parallax & fade on scroll.
          if (hasBanner)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 256 + topInset,
              child: AnimatedBuilder(
                animation: _scroll,
                builder: (context, child) {
                  final y = _scroll.hasClients
                      ? _scroll.offset.clamp(0.0, 260.0)
                      : 0.0;
                  final opacity = (1.0 - y / 150.0).clamp(0.0, 1.0);
                  return Opacity(
                    opacity: opacity,
                    child: Transform.translate(
                      offset: Offset(0, -y * 0.45),
                      child: child,
                    ),
                  );
                },
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.memory(
                      bannerBytes,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: const [0.0, 0.34, 0.66, 0.88, 1.0],
                          colors: [
                            cs.surface.withValues(alpha: 0.48),
                            cs.surface.withValues(alpha: 0.14),
                            cs.surface.withValues(alpha: 0.52),
                            cs.surface.withValues(alpha: 0.92),
                            cs.surface,
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

          // Main scrollable content.
          Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: ListView(
                controller: _scroll,
                padding: EdgeInsets.fromLTRB(
                  16,
                  topInset + 56,
                  16,
                  MediaQuery.paddingOf(context).bottom + 32,
                ),
                children: [
                  // Hero section (tapping banner backdrop opens Banner Viewer).
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      if (hasBanner)
                        Positioned(
                          top: -16,
                          left: -16,
                          right: -16,
                          height: 92,
                          child: GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onTap: openBannerViewer,
                          ),
                        ),
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          4,
                          hasBanner ? 24 : 4,
                          4,
                          4,
                        ),
                        child: Row(
                          spacing: 16,
                          children: [
                            GestureDetector(
                              onTap: openAvatarViewer,
                              child: Hero(
                                tag: p.id,
                                child: Container(
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(
                                          alpha: 0.34,
                                        ),
                                        blurRadius: 24,
                                        offset: const Offset(0, 10),
                                      ),
                                    ],
                                  ),
                                  child: Avatar(p, size: 86, badges: false),
                                ),
                              ),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                spacing: 6,
                                children: [
                                  Text(
                                    p.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        type(
                                          28,
                                          FontWeight.w700,
                                          cs.onSurface,
                                        ).copyWith(
                                          letterSpacing: -0.6,
                                          height: 1.08,
                                          shadows: hasBanner
                                              ? [
                                                  Shadow(
                                                    color: Colors.black
                                                        .withValues(
                                                          alpha: 0.45,
                                                        ),
                                                    blurRadius: 14,
                                                    offset: const Offset(0, 2),
                                                  ),
                                                ]
                                              : null,
                                        ),
                                  ),
                                  _HeroSubtitle(
                                    person: person,
                                    newest: newestRoute,
                                    groupMemberCount: groupMemberCount,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // 3-Button Action Dock (Call, Chat, Pin).
                  Row(
                    spacing: 8,
                    children: [
                      Expanded(
                        flex: 13,
                        child: Tooltip(
                          message: phone != null ? "Call" : "No phone number",
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 50),
                              shape: const StadiumBorder(),
                            ),
                            onPressed: phone == null
                                ? null
                                : () => unawaited(launchUrl(Uri.parse(phone))),
                            icon: const Icon(
                              Symbols.call_rounded,
                              size: 19,
                              fill: 1,
                            ),
                            label: const Text("Call"),
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 13,
                        child: FilledButton.tonalIcon(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 50),
                            shape: const StadiumBorder(),
                            backgroundColor: cs.surfaceContainerHigh,
                            foregroundColor: cs.onSurface,
                          ),
                          onPressed: newestRoute != null
                              ? () => openChat(newestRoute.route)
                              : targets.isNotEmpty
                              ? () => unawaited(startTarget(targets.first))
                              : null,
                          icon: const Icon(
                            Symbols.chat_bubble_rounded,
                            size: 19,
                          ),
                          label: const Text("Chat"),
                        ),
                      ),
                      SizedBox(
                        width: 52,
                        height: 50,
                        child: Tooltip(
                          message: pinned ? "Unpin" : "Pin",
                          child: Material(
                            color: pinned
                                ? cs.secondaryContainer
                                : cs.surfaceContainer,
                            borderRadius: BorderRadius.circular(25),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () {
                                ref.read(preferencesProvider.notifier).tick();
                                unawaited(book.pin(id, !pinned));
                              },
                              child: Center(
                                child: Icon(
                                  Symbols.keep_rounded,
                                  size: 20,
                                  fill: pinned ? 1 : 0,
                                  color: pinned
                                      ? cs.onSecondaryContainer
                                      : cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Unified Channels section.
                  if (channels.isNotEmpty || person) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(6, 2, 2, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              "Channels",
                              style: type(13.5, FontWeight.w600, cs.primary),
                            ),
                          ),
                          if (person)
                            Material(
                              color: cs.secondaryContainer,
                              borderRadius: BorderRadius.circular(99),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: openLink,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 5,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    spacing: 5,
                                    children: [
                                      Icon(
                                        Symbols.add_link_rounded,
                                        size: 16,
                                        color: cs.onSecondaryContainer,
                                      ),
                                      Text(
                                        "Link",
                                        style: type(
                                          12.5,
                                          FontWeight.w600,
                                          cs.onSecondaryContainer,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (channels.isNotEmpty)
                      Column(
                        spacing: 3,
                        children: [
                          for (var i = 0; i < channels.length; i++)
                            _ChannelCardWidget(
                              card: channels[i],
                              isFirst: i == 0,
                              isLast: i == channels.length - 1,
                              copied: _copiedKey == channels[i].key,
                              canUnlink: canUnlink,
                              onCopy: () => unawaited(
                                _copyValue(
                                  channels[i].key,
                                  channels[i].displayValue,
                                ),
                              ),
                              onOpenRoute: openChat,
                              onEdit: openEdit,
                              onUnlinkRoute: (item) =>
                                  unawaited(_confirmUnlink(book, id, item)),
                              onChipContextMenu: (chipCtx, pos, item) =>
                                  unawaited(
                                    _showChipMenu(
                                      chipCtx,
                                      pos,
                                      book: book,
                                      contactId: id,
                                      item: item,
                                      canUnlink:
                                          canUnlink &&
                                          book.sources[item.route.roomId] !=
                                              null,
                                      onOpenChat: openChat,
                                    ),
                                  ),
                            ),
                        ],
                      )
                    else
                      Material(
                        color: cs.surfaceContainer,
                        borderRadius: BorderRadius.circular(22),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          child: Text(
                            "No handles or linked channels yet",
                            style: type(
                              13.5,
                              FontWeight.w400,
                              cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                  ],

                  // Start a chat on additional connected networks.
                  if (person && targets.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Material(
                      color: cs.surfaceContainer,
                      borderRadius: BorderRadius.circular(22),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(15, 12, 15, 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 10,
                          children: [
                            Text(
                              "Start a chat",
                              style: type(
                                12.5,
                                FontWeight.w600,
                                cs.onSurfaceVariant,
                              ),
                            ),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final target in targets)
                                  Material(
                                    color: cs.surfaceContainerHigh,
                                    borderRadius: BorderRadius.circular(16),
                                    clipBehavior: Clip.antiAlias,
                                    child: InkWell(
                                      onTap: () =>
                                          unawaited(startTarget(target)),
                                      child: Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                          8,
                                          6,
                                          12,
                                          6,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          spacing: 7,
                                          children: [
                                            Mark(target.service, size: 18),
                                            Text(
                                              target.service.label,
                                              style: type(
                                                12.5,
                                                FontWeight.w500,
                                                cs.onSurface,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],

                  // Asymmetric M3 Bento Grid (Media | Ghost + Chat).
                  if (p.routes.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    _ContactBentoGrid(
                      session: widget.session,
                      person: p,
                      newestRoute: newestRoute!.route,
                    ),
                  ],

                  // Groups in common (only shown when > 0 real groups match).
                  if (commonGroups.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(6, 2, 2, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              "Groups in common",
                              style: type(13.5, FontWeight.w600, cs.primary),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              "${commonGroups.length}",
                              style: type(
                                12,
                                FontWeight.w600,
                                cs.primary,
                              ).merge(figures),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      spacing: 3,
                      children: [
                        for (var i = 0; i < commonGroups.length; i++)
                          _CommonGroupCard(
                            session: widget.session,
                            room: commonGroups[i],
                            isFirst: i == 0,
                            isLast: i == commonGroups.length - 1,
                            onTap: () {
                              final g = commonGroups[i];
                              final groupContact =
                                  book.cards
                                      .where(
                                        (c) => c.routes.any(
                                          (r) => r.roomId == g.id,
                                        ),
                                      )
                                      .firstOrNull ??
                                  (
                                    id: g.id,
                                    name: g.name,
                                    kind: g.isChannel
                                        ? Kind.channels
                                        : Kind.chats,
                                    routes: [
                                      (
                                        roomId: g.id,
                                        network: networkOf(g.network),
                                        handle: g.id,
                                      ),
                                    ],
                                  );
                              unawaited(
                                context.openPage<void>(
                                  Conversation(
                                    session: widget.session,
                                    person: groupContact,
                                    initialRoom: g.id,
                                    tick: ref
                                        .read(preferencesProvider.notifier)
                                        .tick,
                                  ),
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),

          // Floating top bar (Back + top-right ⋮ PopupMenuButton).
          Positioned(
            top: topInset + 4,
            left: 8,
            right: 8,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                frostedCircle(
                  IconButton(
                    tooltip: "Back",
                    icon: const Icon(Symbols.arrow_back_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ),
                frostedCircle(
                  PopupMenuButton<_TopAction>(
                    tooltip: "More options",
                    icon: const Icon(Symbols.more_vert_rounded),
                    onSelected: (action) {
                      switch (action) {
                        case _TopAction.editDetails:
                          openEdit();
                        case _TopAction.editBanner:
                          openBannerViewer(startEditing: true);
                        case _TopAction.manageChannels:
                          openLink();
                        case _TopAction.shareContact:
                          unawaited(_shareContact(p, channels));
                        case _TopAction.toggleSaved:
                          if (saved) {
                            unawaited(_confirmRemove(book, p, id));
                          } else {
                            book.store.save(id);
                            unawaited(book.commit());
                            _flashPill("Saved to Loom");
                          }
                        case _TopAction.sharedMedia:
                          unawaited(
                            context.openPage<void>(
                              SharedMediaPage(p, widget.session),
                            ),
                          );
                        case _TopAction.chatSettings:
                          if (newestRoute != null) {
                            unawaited(
                              context.openPage<void>(
                                RouteSettingsPage(
                                  session: widget.session,
                                  person: p,
                                  selected: newestRoute.route.roomId,
                                ),
                              ),
                            );
                          }
                      }
                    },
                    itemBuilder: (c) {
                      final menuCs = Theme.of(c).colorScheme;
                      if (!person) {
                        return [
                          PopupMenuItem(
                            value: _TopAction.editBanner,
                            child: Row(
                              spacing: 12,
                              children: [
                                const Icon(Symbols.panorama_rounded, size: 19),
                                Text(hasBanner ? "Edit banner" : "Add banner"),
                              ],
                            ),
                          ),
                          if (p.routes.isNotEmpty) ...[
                            const PopupMenuItem(
                              value: _TopAction.sharedMedia,
                              child: Row(
                                spacing: 12,
                                children: [
                                  Icon(Symbols.photo_library_rounded, size: 19),
                                  Text("Shared media"),
                                ],
                              ),
                            ),
                            const PopupMenuItem(
                              value: _TopAction.chatSettings,
                              child: Row(
                                spacing: 12,
                                children: [
                                  Icon(Symbols.tune_rounded, size: 19),
                                  Text("Chat settings"),
                                ],
                              ),
                            ),
                          ],
                        ];
                      }
                      return [
                        const PopupMenuItem(
                          value: _TopAction.editDetails,
                          child: Row(
                            spacing: 12,
                            children: [
                              Icon(Symbols.edit_rounded, size: 19),
                              Text("Edit details"),
                            ],
                          ),
                        ),
                        PopupMenuItem(
                          value: _TopAction.editBanner,
                          child: Row(
                            spacing: 12,
                            children: [
                              const Icon(Symbols.panorama_rounded, size: 19),
                              Text(hasBanner ? "Edit banner" : "Add banner"),
                            ],
                          ),
                        ),
                        const PopupMenuItem(
                          value: _TopAction.manageChannels,
                          child: Row(
                            spacing: 12,
                            children: [
                              Icon(Symbols.add_link_rounded, size: 19),
                              Text("Manage channels"),
                            ],
                          ),
                        ),
                        const PopupMenuItem(
                          value: _TopAction.shareContact,
                          child: Row(
                            spacing: 12,
                            children: [
                              Icon(Symbols.share_rounded, size: 19),
                              Text("Share contact"),
                            ],
                          ),
                        ),
                        const PopupMenuDivider(),
                        if (saved)
                          PopupMenuItem(
                            value: _TopAction.toggleSaved,
                            child: Row(
                              spacing: 12,
                              children: [
                                Icon(
                                  Symbols.person_remove_rounded,
                                  size: 19,
                                  color: menuCs.error,
                                ),
                                Text(
                                  "Remove from Loom",
                                  style: TextStyle(color: menuCs.error),
                                ),
                              ],
                            ),
                          )
                        else
                          const PopupMenuItem(
                            value: _TopAction.toggleSaved,
                            child: Row(
                              spacing: 12,
                              children: [
                                Icon(Symbols.person_add_rounded, size: 19),
                                Text("Save to Loom"),
                              ],
                            ),
                          ),
                      ];
                    },
                  ),
                ),
              ],
            ),
          ),

          // Subtle top status pill (never used for Ghost Mode!).
          if (_pillMessage case final msg?)
            Positioned(
              top: topInset + 58,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Center(
                  child: Material(
                    color: cs.surfaceContainerHighest,
                    elevation: 4,
                    shadowColor: Colors.black.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(99),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      child: Text(
                        msg,
                        style: type(12.5, FontWeight.w500, cs.onSurface),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _HeroSubtitle extends StatelessWidget {
  const new({
    required this.person,
    required this.newest,
    required this.groupMemberCount,
  });

  final bool person;
  final _ChannelRoute? newest;
  final int? groupMemberCount;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final style = type(13, FontWeight.w400, cs.onSurfaceVariant);

    if (!person) {
      final net = newest?.label ?? "Group";
      final suffix = groupMemberCount != null && groupMemberCount! > 0
          ? "$groupMemberCount people"
          : "Group";
      return Text("$net · $suffix", style: style);
    }

    final latest = newest;
    if (latest == null) {
      return Text("In Contacts", style: style);
    }
    if (latest.lastTime case final time?) {
      return Ago(time, prefix: "Active on ${latest.label} · ", style: style);
    }
    return Text("Active on ${latest.label}", style: style);
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(FlagProperty("person", value: person, ifTrue: "person"))
      ..add(StringProperty("newestLabel", newest?.label))
      ..add(IntProperty("groupMemberCount", groupMemberCount));
  }
}

class _ChannelCardWidget extends StatelessWidget {
  const new({
    required this.card,
    required this.isFirst,
    required this.isLast,
    required this.copied,
    required this.canUnlink,
    required this.onCopy,
    required this.onOpenRoute,
    required this.onEdit,
    required this.onUnlinkRoute,
    required this.onChipContextMenu,
  });

  final _ChannelCard card;
  final bool isFirst;
  final bool isLast;
  final bool copied;
  final bool canUnlink;
  final VoidCallback onCopy;
  final ValueChanged<Endpoint> onOpenRoute;
  final VoidCallback onEdit;
  final ValueChanged<_ChannelRoute> onUnlinkRoute;
  final void Function(BuildContext, Offset, _ChannelRoute) onChipContextMenu;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final radius = BorderRadius.vertical(
      top: Radius.circular(isFirst ? 22 : 8),
      bottom: Radius.circular(isLast ? 22 : 8),
    );
    return Material(
      color: cs.surfaceContainer,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(15, 12, 8, 13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: onCopy,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 2,
                        children: [
                          Text(
                            card.displayValue,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: type(
                              15.5,
                              FontWeight.w500,
                              cs.onSurface,
                            ).merge(figures),
                          ),
                          Text(
                            copied ? "Copied" : card.subtitle,
                            style: type(
                              12,
                              copied ? FontWeight.w600 : FontWeight.w400,
                              copied ? cs.primary : cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: "Channel options",
                  icon: Icon(
                    Symbols.more_vert_rounded,
                    size: 19,
                    color: cs.onSurfaceVariant,
                  ),
                  onSelected: (value) {
                    if (value == "copy") {
                      onCopy();
                    } else if (value == "call" &&
                        card.kind == _ChannelKind.phone) {
                      unawaited(launchUrl(Uri.parse(card.rawValue)));
                    } else if (value == "email" &&
                        card.kind == _ChannelKind.email) {
                      unawaited(launchUrl(Uri.parse(card.rawValue)));
                    } else if (value == "open" && card.routes.isNotEmpty) {
                      onOpenRoute(card.routes.first.route);
                    } else if (value == "edit") {
                      onEdit();
                    } else if (value.startsWith("unlink:")) {
                      final roomId = value.substring(7);
                      final match = card.routes
                          .where((r) => r.route.roomId == roomId)
                          .firstOrNull;
                      if (match != null) onUnlinkRoute(match);
                    }
                  },
                  itemBuilder: (c) {
                    final menuCs = Theme.of(c).colorScheme;
                    final copyLabel = switch (card.kind) {
                      _ChannelKind.phone => "Copy number",
                      _ChannelKind.email => "Copy email",
                      _ChannelKind.handle => "Copy ${card.displayValue}",
                    };
                    return [
                      PopupMenuItem<String>(
                        value: "copy",
                        child: Row(
                          spacing: 12,
                          children: [
                            const Icon(Symbols.content_copy_rounded, size: 19),
                            Flexible(
                              child: Text(
                                copyLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (card.kind == _ChannelKind.phone)
                        const PopupMenuItem<String>(
                          value: "call",
                          child: Row(
                            spacing: 12,
                            children: [
                              Icon(Symbols.call_rounded, size: 19),
                              Text("Call"),
                            ],
                          ),
                        ),
                      if (card.kind == _ChannelKind.email)
                        const PopupMenuItem<String>(
                          value: "email",
                          child: Row(
                            spacing: 12,
                            children: [
                              Icon(Symbols.mail_rounded, size: 19),
                              Text("Send email"),
                            ],
                          ),
                        ),
                      if (card.kind == _ChannelKind.handle &&
                          card.routes.isNotEmpty)
                        const PopupMenuItem<String>(
                          value: "open",
                          child: Row(
                            spacing: 12,
                            children: [
                              Icon(Symbols.chat_bubble_rounded, size: 19),
                              Text("Open chat"),
                            ],
                          ),
                        ),
                      if (card.kind != _ChannelKind.handle)
                        PopupMenuItem<String>(
                          value: "edit",
                          child: Row(
                            spacing: 12,
                            children: [
                              const Icon(Symbols.edit_rounded, size: 19),
                              Text(
                                card.kind == _ChannelKind.phone
                                    ? "Edit number"
                                    : "Edit email",
                              ),
                            ],
                          ),
                        ),
                      if (canUnlink && card.routes.isNotEmpty) ...[
                        const PopupMenuDivider(),
                        for (final r in card.routes)
                          PopupMenuItem<String>(
                            value: "unlink:${r.route.roomId}",
                            child: Row(
                              spacing: 12,
                              children: [
                                Icon(
                                  Symbols.link_off_rounded,
                                  size: 19,
                                  color: menuCs.error,
                                ),
                                Flexible(
                                  child: Text(
                                    "Unlink ${r.label}",
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: menuCs.error),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ];
                  },
                ),
              ],
            ),
            if (card.routes.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(right: 7),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final item in card.routes)
                      _NetworkRouteChip(
                        item: item,
                        onTap: () => onOpenRoute(item.route),
                        onContextMenu: (ctx, pos) =>
                            onChipContextMenu(ctx, pos, item),
                      ),
                  ],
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
      ..add(StringProperty("key", card.key))
      ..add(FlagProperty("isFirst", value: isFirst, ifTrue: "first"))
      ..add(FlagProperty("isLast", value: isLast, ifTrue: "last"))
      ..add(FlagProperty("copied", value: copied, ifTrue: "copied"))
      ..add(FlagProperty("canUnlink", value: canUnlink, ifTrue: "unlinkable"))
      ..add(ObjectFlagProperty<VoidCallback>.has("onCopy", onCopy))
      ..add(
        ObjectFlagProperty<ValueChanged<Endpoint>>.has(
          "onOpenRoute",
          onOpenRoute,
        ),
      )
      ..add(ObjectFlagProperty<VoidCallback>.has("onEdit", onEdit))
      ..add(
        ObjectFlagProperty<ValueChanged<_ChannelRoute>>.has(
          "onUnlinkRoute",
          onUnlinkRoute,
        ),
      )
      ..add(
        ObjectFlagProperty<
          void Function(BuildContext, Offset, _ChannelRoute)
        >.has("onChipContextMenu", onChipContextMenu),
      );
  }
}

class _NetworkRouteChip extends StatelessWidget {
  const new({
    required this.item,
    required this.onTap,
    required this.onContextMenu,
  });

  final _ChannelRoute item;
  final VoidCallback onTap;
  final void Function(BuildContext, Offset) onContextMenu;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Offset chipAnchor(BuildContext ctx) {
      final box = ctx.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return Offset.zero;
      return box.localToGlobal(Offset(box.size.width / 2, box.size.height));
    }

    return Builder(
      builder: (chipCtx) => GestureDetector(
        onSecondaryTapDown: (d) => onContextMenu(chipCtx, d.globalPosition),
        child: Material(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            onLongPress: () => onContextMenu(chipCtx, chipAnchor(chipCtx)),
            child: SizedBox(
              height: 32,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 11, 0),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 7,
                  children: [
                    routeMark(chipCtx, item.route, 18),
                    Text(
                      item.label,
                      style: type(12.5, FontWeight.w500, cs.onSurface),
                    ),
                    if (item.lastTime case final time?)
                      Ago(
                        time,
                        style: type(
                          11.5,
                          FontWeight.w400,
                          cs.onSurfaceVariant,
                        ).merge(figures),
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
      ..add(StringProperty("label", item.label))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap))
      ..add(
        ObjectFlagProperty<void Function(BuildContext, Offset)>.has(
          "onContextMenu",
          onContextMenu,
        ),
      );
  }
}

class _ContactBentoGrid extends ConsumerWidget {
  const new({
    required this.session,
    required this.person,
    required this.newestRoute,
  });

  final LoomSession session;
  final Contact person;
  final Endpoint newestRoute;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final previewPhotos = ref
        .watch(sharedPhotosProvider(person.id))
        ?.entries
        .toList();
    final timeline = previewPhotos == null
        ? ref.watch(mergedConversationProvider(session, person.id))
        : null;
    final liveMedia = [
      for (final e in timeline?.value?.unlockView.reversed ?? const <Event>[])
        if (e.media case final m? when (m.mimetype ?? "").startsWith("image/"))
          m,
    ];
    final mediaCount = previewPhotos?.length ?? liveMedia.length;

    final (:chatGhost, :globalGhost) = ref.watch(
      ghostProvider(session).select(
        (g) => (
          chatGhost: contactGhosted(g, person),
          globalGhost: g.isGlobalActive,
        ),
      ),
    );
    final ghostHighlight = chatGhost || globalGhost;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          // Left: Media mosaic tile.
          Expanded(
            flex: 115,
            child: Material(
              color: cs.surfaceContainer,
              borderRadius: BorderRadius.circular(24),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => unawaited(
                  context.openPage<void>(SharedMediaPage(person, session)),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(13),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    spacing: 10,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            "Media",
                            style: type(14.5, FontWeight.w600, cs.onSurface),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              "$mediaCount",
                              style: type(
                                12,
                                FontWeight.w600,
                                cs.primary,
                              ).merge(figures),
                            ),
                          ),
                        ],
                      ),
                      if (mediaCount > 0)
                        _MediaMosaic(
                          session: session,
                          previewIds: previewPhotos
                              ?.take(4)
                              .map((e) => e.key)
                              .toList(),
                          liveMedia: liveMedia.take(4).toList(),
                        )
                      else
                        Expanded(
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 116),
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            alignment: Alignment.center,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 6,
                              children: [
                                Icon(
                                  Symbols.photo_library_rounded,
                                  size: 26,
                                  color: cs.onSurfaceVariant,
                                ),
                                Text(
                                  "No media yet",
                                  style: type(
                                    12,
                                    FontWeight.w500,
                                    cs.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // Right: Ghost toggle (top) + Chat settings (bottom).
          Expanded(
            flex: 100,
            child: Column(
              spacing: 8,
              children: [
                Expanded(
                  child: Builder(
                    builder: (tileCtx) => AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      decoration: BoxDecoration(
                        color: ghostHighlight
                            ? cs.secondaryContainer
                            : cs.surfaceContainer,
                        borderRadius: BorderRadius.circular(22),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Material(
                        type: MaterialType.transparency,
                        child: InkWell(
                          onTap: () {
                            ref.read(preferencesProvider.notifier).tick();
                            unawaited(
                              ref
                                  .read(ghostProvider(session))
                                  .setChat(
                                    person.id,
                                    chatGhost ? null : ghostForever,
                                    rooms: [
                                      for (final r in person.routes) r.roomId,
                                    ],
                                  )
                                  .catchError((Object _) {}),
                            );
                          },
                          onLongPress: () => unawaited(
                            showGhostPopover(
                              tileCtx,
                              session,
                              target: person.id,
                              rooms: [for (final r in person.routes) r.roomId],
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 13,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              spacing: 8,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Icon(
                                      Symbols.visibility_off_rounded,
                                      size: 21,
                                      fill: ghostHighlight ? 1 : 0,
                                      color: ghostHighlight
                                          ? cs.onSecondaryContainer
                                          : cs.onSurfaceVariant,
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 9,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: ghostHighlight
                                            ? cs.primary
                                            : cs.surfaceContainerHigh,
                                        borderRadius: BorderRadius.circular(99),
                                      ),
                                      child: Text(
                                        chatGhost
                                            ? "On"
                                            : globalGhost
                                            ? "Global"
                                            : "Off",
                                        style: type(
                                          11.5,
                                          FontWeight.w600,
                                          ghostHighlight
                                              ? cs.onPrimary
                                              : cs.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  spacing: 2,
                                  children: [
                                    Text(
                                      "Ghost",
                                      style: type(
                                        14.5,
                                        FontWeight.w600,
                                        ghostHighlight
                                            ? cs.onSecondaryContainer
                                            : cs.onSurface,
                                      ),
                                    ),
                                    Text(
                                      "Silent reads & typing",
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: type(
                                        12,
                                        FontWeight.w400,
                                        ghostHighlight
                                            ? cs.onSecondaryContainer
                                                  .withValues(alpha: 0.85)
                                            : cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Material(
                    color: cs.surfaceContainer,
                    borderRadius: BorderRadius.circular(22),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => unawaited(
                        context.openPage<void>(
                          RouteSettingsPage(
                            session: session,
                            person: person,
                            selected: newestRoute.roomId,
                          ),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 13,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          spacing: 8,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Icon(
                                  Symbols.tune_rounded,
                                  size: 21,
                                  color: cs.tertiary,
                                ),
                                Icon(
                                  Symbols.chevron_right_rounded,
                                  size: 18,
                                  color: cs.onSurfaceVariant,
                                ),
                              ],
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 2,
                              children: [
                                Text(
                                  "Chat",
                                  style: type(
                                    14.5,
                                    FontWeight.w600,
                                    cs.onSurface,
                                  ),
                                ),
                                Text(
                                  "Alerts & mute",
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
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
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
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<Contact>("person", person))
      ..add(DiagnosticsProperty<Endpoint>("newestRoute", newestRoute));
  }
}

class _MediaMosaic extends StatelessWidget {
  const new({
    required this.session,
    required this.previewIds,
    required this.liveMedia,
  });

  final LoomSession session;
  final List<String>? previewIds;
  final List<MediaInfo> liveMedia;

  Widget _slot(BuildContext context, int index) {
    final cs = Theme.of(context).colorScheme;
    Widget child;
    if (previewIds != null) {
      if (index < previewIds!.length) {
        child = Image.asset(
          "assets/media/${previewIds![index]}.jpg",
          fit: BoxFit.cover,
          excludeFromSemantics: true,
        );
      } else {
        child = ColoredBox(color: cs.surfaceContainerHigh);
      }
    } else if (index < liveMedia.length) {
      child = IgnorePointer(
        child: MediaView(session: session, media: liveMedia[index], radius: 0),
      );
    } else {
      child = ColoredBox(color: cs.surfaceContainerHigh);
    }
    return AspectRatio(
      aspectRatio: 1,
      child: ClipRRect(borderRadius: BorderRadius.circular(12), child: child),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    spacing: 6,
    children: [
      Row(
        spacing: 6,
        children: [
          Expanded(child: _slot(context, 0)),
          Expanded(child: _slot(context, 1)),
        ],
      ),
      Row(
        spacing: 6,
        children: [
          Expanded(child: _slot(context, 2)),
          Expanded(child: _slot(context, 3)),
        ],
      ),
    ],
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<List<String>?>("previewIds", previewIds))
      ..add(DiagnosticsProperty<List<MediaInfo>>("liveMedia", liveMedia));
  }
}

class _CommonGroupCard extends StatelessWidget {
  const new({
    required this.session,
    required this.room,
    required this.isFirst,
    required this.isLast,
    required this.onTap,
  });

  final LoomSession session;
  final RoomSummary room;
  final bool isFirst;
  final bool isLast;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final net = networkOf(room.network);
    final groupContact = (
      id: room.id,
      name: room.name,
      kind: room.isChannel ? Kind.channels : Kind.chats,
      routes: [(roomId: room.id, network: net, handle: room.id)],
    );
    return Material(
      color: cs.surfaceContainer,
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(isFirst ? 22 : 8),
        bottom: Radius.circular(isLast ? 22 : 8),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
          child: Row(
            spacing: 12,
            children: [
              Avatar(groupContact, size: 36, badges: false),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      room.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: type(14.5, FontWeight.w500, cs.onSurface),
                    ),
                    Text(
                      net.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: type(12, FontWeight.w400, cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              Icon(
                Symbols.chevron_right_rounded,
                size: 19,
                color: cs.onSurfaceVariant,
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
      ..add(DiagnosticsProperty<RoomSummary>("room", room))
      ..add(FlagProperty("isFirst", value: isFirst, ifTrue: "first"))
      ..add(FlagProperty("isLast", value: isLast, ifTrue: "last"))
      ..add(ObjectFlagProperty<VoidCallback>.has("onTap", onTap));
  }
}
