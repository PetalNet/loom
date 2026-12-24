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
import "../../../components/confirm_dialog.dart";
import "../../../components/context_menu.dart";
import "../../../components/identity.dart";
import "../../../components/rounded_menu_item.dart";
import "../../../components/touch_hold.dart";
import "../../../shared/browser_menu.dart";
import "../../../shared/shown_id.dart";
import "../../conversation/application/members.dart";
import "../../conversation/application/room_details.dart";
import "../../conversation/application/timeline.dart";
import "../../conversation/presentation/message_parts.dart";
import "../../conversation/presentation/open_chat.dart";
import "../../conversation/presentation/reaction_people.dart";
import "../../ghost/ghost_ui.dart";
import "../../media/presentation/shared_media.dart";
import "../../networks/registry.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../../settings/application/preferences.dart";
import "../../settings/presentation/route_settings_page.dart";
import "../../verification/presentation/verify_person.dart";
import "../application/address_book.dart";
import "../application/ignored.dart";
import "../application/people.dart";
import "../application/room_admin.dart";
import "../domain/people_book.dart";
import "call_menu.dart";
import "contact_backdrop.dart";
import "contact_edit_page.dart";
import "contact_link_page.dart";
import "contact_media_viewer.dart";
import "contact_search_page.dart";
import "room_details.dart";
import "room_settings_page.dart";
import "start_chat_card.dart";

Future<void> openContactProfile(
  BuildContext context,
  LoomSession session,
  Contact contact,
) async {
  await context.openPage<void>(
    _Profile(session, contact),
    screen: Screen("profile", screenIds(contact)),
  );
}

/// Opens the profile of the account [userId], as tapped in a list of people
/// (reactions, "Seen by"): their contact card when Loom knows whose account
/// it is or has a chat with them, the same page their chat's header opens,
/// and otherwise a page about the account itself, so a person who is not a
/// saved contact still opens (#401).
Future<void> openAccountProfile(
  BuildContext context,
  LoomSession session, {
  required String userId,
  required String name,
  String? avatar,
}) async {
  final ProviderContainer scope = ProviderScope.containerOf(
    context,
    listen: false,
  );
  final AddressBook book = scope.read(addressBookProvider(session));
  final String? owner = scope
      .read(profilesProvider(session))[userId]
      ?.contactId;
  Contact? card = owner == null
      ? null
      : book.cards.where((c) => c.id == owner).firstOrNull;
  if (card == null && userId != session.userId()) {
    // The profiles leave out a card with no name of its own to give, such
    // as an unsaved number. The chat with them is still their card.
    final Set<String> chats = {
      for (final r in book.rooms)
        if (r.isDirect && !r.isBridgeBot && r.dmUser == userId) r.id,
    };
    card = book.cards
        .where(
          (c) =>
              c.kind == Kind.chats &&
              c.routes.any((r) => chats.contains(r.roomId)),
        )
        .firstOrNull;
  }
  await context.openPage<void>(
    card != null
        ? _Profile(session, card)
        : _Profile(
            session,
            Contact(id: userId, name: name, routes: const [], kind: Kind.chats),
            account: (userId: userId, avatar: avatar),
          ),
    screen: Screen("profile", card != null ? screenIds(card) : {userId}),
  );
}

enum _TopAction {
  editDetails,
  editBanner,
  manageChannels,
  shareContact,
  toggleSaved,

  /// Ignore this person's Matrix account, or stop (#252).
  toggleIgnored,

  /// Everyone in a group, each with their own menu (#252).
  people,

  /// A Matrix room's access settings and bans (#245).
  roomSettings,
  sharedMedia,

  /// Changes to a Matrix group that reach everyone in it, each offered only
  /// when this account may make it, and leaving it (#244).
  renameRoom,
  changeRoomPhoto,
  inviteToRoom,
  leaveRoom,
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
  const new(this.session, this.initial, {this.account});
  final LoomSession session;
  final Contact initial;

  /// Set when the page shows an account that is on no contact card: its ID
  /// stands in for the handles and its room photo for the picture.
  final ({String userId, String? avatar})? account;

  @override
  ConsumerState<_Profile> createState() => _ProfileState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<Contact>("initial", initial))
      ..add(
        DiagnosticsProperty<({String userId, String? avatar})?>(
          "account",
          account,
        ),
      );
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

  /// Puts the person's Matrix account on the ignore list after asking, or
  /// takes it off. The menu row changes once the account's list has.
  Future<void> _setIgnored(String user, String name, {required bool on}) async {
    if (on && !await context.confirmIgnore(name)) return;
    try {
      await widget.session.setIgnored(userId: user, on: on);
    } on Object {
      if (mounted) {
        _flashPill(on ? "Could not ignore $name" : "$name is still ignored");
      }
    }
  }

  /// Leaves a room after asking, then the screens that were only about it:
  /// the chat is gone from every device.
  Future<void> _leaveRoom(
    RoomControl control,
    Contact person,
    String roomId,
    String name,
  ) async {
    final bool sure = await context.confirm(
      title: "Leave $name?",
      action: "Leave",
      icon: Symbols.logout_rounded,
      network: Network.matrix,
      note:
          "You stop getting its messages, and it leaves your chats on all "
          "your devices. The people in it see that you left.",
    );
    if (!sure) return;
    try {
      await control.leaveRoom(roomId: roomId);
    } on Object {
      if (mounted) _flashPill("Could not leave $name");
      return;
    }
    if (mounted) closeLeft(context, person, roomId);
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
    final int? ts = room?.lastTs?.toInt();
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
        final String display = h.substring(4).trim();
        final String mk = mergeKey(h) ?? h.toLowerCase();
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
        final String display = h.substring(7).trim();
        final String mk = mergeKey(h) ?? h.toLowerCase();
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
      final RoomSummary? room = rooms[route.roomId];
      final ({String label, DateTime? lastTime, Endpoint route}) entry = (
        route: route,
        label: routeLabels[i],
        lastTime: _roomTime(room),
      );
      final List<String> routeIdentifiers = [
        route.handle,
        ...?room?.dmIdentifiers,
      ];
      String? matchedPhone;
      String? matchedEmail;
      for (final ident in routeIdentifiers) {
        final String? mk = mergeKey(ident);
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
      final String? routeMk = mergeKey(route.handle);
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

      final String display = shownHandle(_stripScheme(route.handle));
      final String hKey = display.toLowerCase();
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
      final String display = shownHandle(_stripScheme(extra));
      final String hKey = display.toLowerCase();
      if (handleDisplay.containsKey(hKey)) continue;
      handleOrder.add(hKey);
      handleDisplay[hKey] = display;
      handleRaw[hKey] = extra;
      // A Matrix ID is "@name:server", not a "scheme:value" handle.
      final String prefix = extra.startsWith("@")
          ? "Matrix"
          : extra.contains(":")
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
    final String me = widget.session.userId().toLowerCase();
    final String targetName = p.name.trim().toLowerCase();
    final targetIds = <String>{
      for (final h in handles) h.trim().toLowerCase(),
      for (final h in handles) _stripScheme(h).trim().toLowerCase(),
      for (final r in p.routes) r.handle.trim().toLowerCase(),
      for (final r in p.routes) _stripScheme(r.handle).trim().toLowerCase(),
      for (final MapEntry(:key, :value) in book.profiles.entries)
        if (value.contactId == p.id) key.toLowerCase(),
    }..removeWhere((s) => s.isEmpty);

    final matches = <RoomSummary>[];
    for (final RoomSummary r in book.rooms) {
      if (r.isDirect || r.isSpace || r.isChannel || r.isBridgeBot) continue;
      final bool hit = r.faces.any((f) {
        final String uid = f.userId.trim().toLowerCase();
        if (uid == me) return false;
        final String fname = f.name.trim().toLowerCase();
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
    final String? source = book.sources[item.route.roomId];
    if (source == null) return;
    final String displayHandle = shownHandle(_stripScheme(item.route.handle));
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (c) {
        final ColorScheme cs = Theme.of(c).colorScheme;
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
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (c) {
        final ColorScheme cs = Theme.of(c).colorScheme;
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

  /// A network chip's menu: at a right-click's [pointer] as a context menu, or
  /// for a hold, null, under the chip.
  Future<void> _showChipMenu(
    BuildContext chipContext,
    Offset? pointer, {
    required AddressBook book,
    required String contactId,
    required _ChannelRoute item,
    required bool canUnlink,
    required void Function(Endpoint) onOpenChat,
  }) async {
    final String displayHandle = shownHandle(_stripScheme(item.route.handle));
    final List<MenuEntry<String>> entries = [
      MenuEntry(Symbols.chat_bubble_rounded, "Open ${item.label}", "open"),
      MenuEntry(Symbols.content_copy_rounded, "Copy $displayHandle", "copy"),
      if (canUnlink)
        MenuEntry(
          Symbols.link_off_rounded,
          "Unlink ${item.label}",
          "unlink",
          danger: true,
        ),
    ];
    final String? chosen;
    if (pointer != null) {
      chosen = await showContextMenu(
        chipContext,
        label: "Network menu",
        at: pointer & Size.zero,
        entries: entries,
      );
    } else {
      final overlay =
          Overlay.of(chipContext).context.findRenderObject()! as RenderBox;
      final chip = chipContext.findRenderObject()! as RenderBox;
      chosen = await showMenu<String>(
        context: chipContext,
        position: RelativeRect.fromRect(
          Rect.fromCenter(
            center: chip.localToGlobal(chip.size.bottomCenter(Offset.zero)),
            width: 1,
            height: 1,
          ),
          Offset.zero & overlay.size,
        ),
        items: [
          for (final (i, e) in entries.indexed) ...[
            if (e.danger) roundedMenuDivider,
            RoundedMenuItem.icon(
              e.icon,
              e.label,
              value: e.value,
              danger: e.danger,
              first: i == 0,
              last: i == entries.length - 1,
            ),
          ],
        ],
      );
    }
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
    final ColorScheme cs = Theme.of(context).colorScheme;
    final AddressBook book = ref.watch(addressBookProvider(widget.session));
    final Map<String, RoomSummary> rooms = ref.watch(
      roomMapProvider(widget.session),
    );
    final String id = book.store.root(widget.initial.id);
    final Contact p =
        book.cards.where((card) => card.id == id).firstOrNull ?? widget.initial;
    final IList<String> labels = ref.watch(
      controlProvider(widget.session).select(
        (policy) => [
          for (final route in p.routes)
            policy.label(route.roomId, route.network.label),
        ].lock,
      ),
    );
    final List<String> stored = book.handles(id);
    final List<String> handles = stored.isEmpty && widget.account != null
        ? [widget.account!.userId]
        : stored;
    // An account on no card has nothing to pin, edit, link or save: the
    // page shows what is known and only the controls that work (#401).
    final bool bare =
        widget.account != null && !book.cards.any((card) => card.id == id);
    final bool pinned = book.pinIds.contains(id);
    final bool saved = book.store.saved(id);
    final Uint8List? bannerBytes = book.banner(id);
    final hasBanner = bannerBytes != null;
    final List<NewChatTarget> targets = ref
        .watch(networkRegistryProvider(widget.session))
        .destinations(handles)
        .toList();

    final Set<String> direct = book.rooms
        .where((r) => r.isDirect)
        .map((r) => r.id)
        .toSet();
    final bool person =
        p.routes.isEmpty || p.routes.every((r) => direct.contains(r.roomId));
    final bool canUnlink = person && (book.members[id]?.length ?? 0) >= 2;
    // Only someone on Matrix itself has keys to compare, and only their own
    // Matrix account can go on the ignore list; a bridged person's account
    // belongs to the bridge.
    final String? matrixUser = person ? matrixUserOf(p, rooms) : null;

    final bool canChat = p.routes.isNotEmpty || targets.isNotEmpty;

    final List<_ChannelCard> channels = _buildChannels(
      p: p,
      handles: handles,
      savedLabels: book.handleLabels(id),
      routeLabels: labels,
      rooms: rooms,
    );

    final IList<CallOption> calls = callOptions(
      dialer: ref.watch(dialerProvider),
      handles: handles,
      routes: p.routes,
      labels: book.handleLabels(id),
    );

    final List<({String label, DateTime? lastTime, Endpoint route})>
    sortedRoutes =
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
    final ({String label, DateTime? lastTime, Endpoint route})? newestRoute =
        sortedRoutes.firstOrNull;

    void openRoute(Endpoint route) {
      openChat(context, widget.session, p, room: route.roomId);
    }

    Future<void> startTarget(NewChatTarget target) async {
      final String? room = target.begin();
      if (room == null) return;
      try {
        await WidgetsBinding.instance.endOfFrame;
        if (!context.mounted) return;
        final Contact? created = ref
            .read(contactsProvider(widget.session))
            .where((card) => card.routes.any((r) => r.roomId == room))
            .firstOrNull;
        if (created == null) return;
        openChat(context, widget.session, created, room: room);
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

    void openAvatarViewer() {
      unawaited(
        context.openPage<void>(
          ContactMediaViewer.avatar(session: widget.session, contact: p),
        ),
      );
    }

    void openBannerViewer() {
      unawaited(
        context.openPage<void>(
          ContactMediaViewer.banner(session: widget.session, contact: p),
        ),
      );
    }

    final bool isIgnored =
        matrixUser != null &&
        (ref
                .watch(ignoredUsersProvider(widget.session))
                .value
                ?.contains(matrixUser) ??
            false);

    final List<RoomSummary> commonGroups = person
        ? _commonGroups(p: p, book: book, handles: handles)
        : const <RoomSummary>[];

    // A Matrix group this account can run has settings (#245); a bridged
    // one, or one it has no power in, shows no way in. Whether it is
    // Matrix's own is the core's answer, from room state a member can't
    // make up, not the network the inbox lists it under.
    final RoomPowers? powers = person || newestRoute == null
        ? null
        : ref
              .watch(
                roomPowersProvider((widget.session, newestRoute.route.roomId)),
              )
              .value;
    final bool roomSettings = hasRoomSettings(powers);
    final int? groupMemberCount = !person && newestRoute != null
        ? ref
              .watch(
                roomMembersProvider(widget.session, newestRoute.route.roomId),
              )
              .value
              ?.length
        : null;

    // The Matrix room behind this page (#244): a group's own room, or a
    // person's direct Matrix chat. Only a room on Matrix itself says
    // whether it is encrypted and can be renamed, invited to or left from
    // here; a bridged group still shows its topic.
    final Endpoint? groupRoute = person ? null : newestRoute?.route;
    // The network it is listed under only stands in until the core has said,
    // or where it can't: a member's profile can change that listing.
    final bool matrixGroup =
        groupRoute != null &&
        (powers?.native ?? groupRoute.network == Network.matrix);
    final Endpoint? directRoute = !person
        ? null
        : p.routes
              .where(
                (r) =>
                    r.network == Network.matrix &&
                    (rooms[r.roomId]?.isDirect ?? false),
              )
              .firstOrNull;
    final Object live = widget.session;
    final RoomControl? control = live is RoomControl ? live : null;
    final RoomSummary? groupRow = groupRoute == null
        ? null
        : rooms[groupRoute.roomId];
    final RoomDetails? roomDetails = groupRoute == null
        ? null
        : ref
              .watch(roomDetailsProvider((widget.session, groupRoute.roomId)))
              .value;
    final bool ownGroup =
        control != null && matrixGroup && groupRow != null && !groupRow.invite;
    final bool canRename = ownGroup && (roomDetails?.canRename ?? false);
    final bool canSetPhoto = ownGroup && (roomDetails?.canSetAvatar ?? false);
    final bool canInvite = ownGroup && (roomDetails?.canInvite ?? false);
    // A direct Matrix chat can be left too; it has nothing else to change.
    final RoomSummary? directRow = directRoute == null
        ? null
        : rooms[directRoute.roomId];
    final bool canLeaveDirect =
        control != null && directRow != null && !directRow.invite;

    final double topInset = MediaQuery.paddingOf(context).top;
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

    final page = Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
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
                              onTap: bare ? null : openAvatarViewer,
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
                                  child: Avatar(
                                    p,
                                    size: 86,
                                    badges: false,
                                    photoSource: widget.account?.avatar,
                                  ),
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

                  // Action dock (Call, Chat, Pin). Call is left out when
                  // the person has no number to call, or the device has
                  // nothing to call with (#397).
                  if (!bare || calls.isNotEmpty || canChat) ...[
                    Row(
                      spacing: 8,
                      children: [
                        if (calls.isNotEmpty)
                          Expanded(
                            flex: 13,
                            child: CallMenu(
                              options: calls,
                              builder: (_, call) => FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(0, 50),
                                  shape: const StadiumBorder(),
                                ),
                                onPressed: call,
                                icon: const Icon(
                                  Symbols.call_rounded,
                                  size: 19,
                                  fill: 1,
                                ),
                                label: const Text("Call"),
                              ),
                            ),
                          ),
                        if (!bare || canChat)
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
                                  ? () => openRoute(newestRoute.route)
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
                        if (!bare)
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
                                    ref
                                        .read(preferencesProvider.notifier)
                                        .tick();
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
                  ],

                  // What kind of room a group is, before anything else
                  // about it (#244).
                  if (groupRoute != null)
                    RoomAboutCard(
                      session: widget.session,
                      roomId: groupRoute.roomId,
                      encryption: matrixGroup,
                      padding: const EdgeInsets.only(bottom: 16),
                    ),

                  // Unified Networks section.
                  if (channels.isNotEmpty || person) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(6, 2, 2, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              "Networks",
                              style: type(13.5, FontWeight.w600, cs.primary),
                            ),
                          ),
                          if (person && !bare)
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
                              onOpenRoute: openRoute,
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
                                      onOpenChat: openRoute,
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
                            "No handles or linked networks yet",
                            style: type(
                              13.5,
                              FontWeight.w400,
                              cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                  ],

                  // Their Matrix chat's encryption, above whether they are
                  // verified.
                  if (directRoute != null)
                    RoomAboutCard(
                      session: widget.session,
                      roomId: directRoute.roomId,
                      encryption: true,
                      padding: const EdgeInsets.only(top: 12),
                    ),

                  VerifyPersonCard(
                    key: ValueKey(matrixUser),
                    session: widget.session,
                    person: matrixUser == null
                        ? null
                        : (userId: matrixUser, name: p.name),
                  ),

                  // Start a chat on additional connected networks.
                  if (person && targets.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    StartChatCard(
                      targets: targets,
                      onStart: (target) => unawaited(startTarget(target)),
                    ),
                  ],

                  // Media beside the Ghost toggle. Chat settings is the gear up top.
                  if (p.routes.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    _ContactBentoGrid(session: widget.session, person: p),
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
                              final RoomSummary g = commonGroups[i];
                              final Contact groupContact =
                                  book.cards
                                      .where(
                                        (c) => c.routes.any(
                                          (r) => r.roomId == g.id,
                                        ),
                                      )
                                      .firstOrNull ??
                                  Contact(
                                    id: g.id,
                                    name: g.name,
                                    kind: g.isChannel
                                        ? Kind.channels
                                        : Kind.chats,
                                    routes: [
                                      Endpoint(
                                        roomId: g.id,
                                        network: networkOf(g.network),
                                        handle: g.id,
                                      ),
                                    ],
                                  );
                              openChat(
                                context,
                                widget.session,
                                groupContact,
                                room: g.id,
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
              children: [
                frostedCircle(
                  IconButton(
                    tooltip: "Back",
                    icon: const Icon(Symbols.arrow_back_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ),
                const Spacer(),
                // Search within this person's messages (#256). Only with a
                // chat to search.
                if (p.routes.isNotEmpty) ...[
                  frostedCircle(
                    IconButton(
                      tooltip: "Search messages",
                      icon: const Icon(Symbols.search_rounded),
                      onPressed: () => unawaited(
                        context.openPage<void>(
                          ContactSearchPage(session: widget.session, person: p),
                          screen: Screen("search", screenIds(p)),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                // Every setting of this chat, where it is seen at a glance.
                if (newestRoute != null) ...[
                  frostedCircle(
                    IconButton(
                      tooltip: "Chat settings",
                      icon: const Icon(Symbols.settings_rounded),
                      onPressed: () => unawaited(
                        context.openPage<void>(
                          RouteSettingsPage(
                            session: widget.session,
                            person: p,
                            selected: newestRoute.route.roomId,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                frostedCircle(
                  PopupMenuButton<_TopAction>(
                    tooltip: "More options",
                    icon: const Icon(Symbols.more_vert_rounded),
                    onSelected: (action) {
                      switch (action) {
                        case _TopAction.editDetails:
                          openEdit();
                        case _TopAction.editBanner:
                          openBannerViewer();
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
                        case _TopAction.toggleIgnored:
                          if (matrixUser != null) {
                            unawaited(
                              _setIgnored(matrixUser, p.name, on: !isIgnored),
                            );
                          }
                        case _TopAction.people:
                          if (newestRoute != null) {
                            unawaited(
                              showRoomPeople(
                                context,
                                session: widget.session,
                                room: newestRoute.route.roomId,
                                matrix: matrixGroup,
                              ),
                            );
                          }
                        case _TopAction.roomSettings:
                          if (newestRoute != null) {
                            unawaited(
                              context.openPage<void>(
                                RoomSettingsPage(
                                  session: widget.session,
                                  room: newestRoute.route.roomId,
                                  name: p.name,
                                ),
                              ),
                            );
                          }
                        case _TopAction.sharedMedia:
                          unawaited(
                            context.openPage<void>(
                              SharedMediaPage(p, widget.session),
                            ),
                          );
                        case _TopAction.renameRoom:
                          if (control != null && groupRoute != null) {
                            unawaited(
                              showRenameRoom(
                                context,
                                control: control,
                                roomId: groupRoute.roomId,
                                current: groupRow?.name ?? p.name,
                              ),
                            );
                          }
                        case _TopAction.changeRoomPhoto:
                          if (control != null && groupRoute != null) {
                            unawaited(
                              changeRoomPhoto(
                                context,
                                control: control,
                                roomId: groupRoute.roomId,
                              ).then((wrong) {
                                if (wrong != null && mounted) {
                                  _flashPill(wrong);
                                }
                              }),
                            );
                          }
                        case _TopAction.inviteToRoom:
                          if (control != null && groupRoute != null) {
                            unawaited(
                              showInviteToRoom(
                                context,
                                control: control,
                                roomId: groupRoute.roomId,
                                encrypted: groupRow?.encrypted ?? true,
                              ),
                            );
                          }
                        case _TopAction.leaveRoom:
                          if (control != null && canLeaveDirect) {
                            unawaited(
                              _leaveRoom(
                                control,
                                p,
                                directRoute!.roomId,
                                "the Matrix chat with ${p.name}",
                              ),
                            );
                          } else if (control != null && groupRoute != null) {
                            unawaited(
                              _leaveRoom(
                                control,
                                p,
                                groupRoute.roomId,
                                groupRow?.name ?? p.name,
                              ),
                            );
                          }
                      }
                    },
                    itemBuilder: (_) {
                      final banner = hasBanner ? "Edit banner" : "Add banner";
                      if (!person) {
                        // Only what this account can do here is listed.
                        final List<(IconData, String, _TopAction)> rows = [
                          (
                            Symbols.panorama_rounded,
                            banner,
                            _TopAction.editBanner,
                          ),
                          if ((groupMemberCount ?? 0) > 0)
                            (
                              Symbols.group_rounded,
                              "People",
                              _TopAction.people,
                            ),
                          if (roomSettings)
                            (
                              Symbols.admin_panel_settings_rounded,
                              "Room settings",
                              _TopAction.roomSettings,
                            ),
                          if (p.routes.isNotEmpty)
                            (
                              Symbols.photo_library_rounded,
                              "Shared media",
                              _TopAction.sharedMedia,
                            ),
                          if (canRename)
                            (
                              Symbols.edit_rounded,
                              "Rename chat",
                              _TopAction.renameRoom,
                            ),
                          if (canSetPhoto)
                            (
                              Symbols.add_a_photo_rounded,
                              "Change chat photo",
                              _TopAction.changeRoomPhoto,
                            ),
                          if (canInvite)
                            (
                              Symbols.person_add_rounded,
                              "Invite people",
                              _TopAction.inviteToRoom,
                            ),
                        ];
                        return [
                          for (final (i, (icon, label, action)) in rows.indexed)
                            RoundedMenuItem.icon(
                              icon,
                              label,
                              value: action,
                              first: i == 0,
                              last: !ownGroup && i == rows.length - 1,
                            ),
                          if (ownGroup) ...[
                            roundedMenuDivider,
                            RoundedMenuItem.icon(
                              Symbols.logout_rounded,
                              "Leave chat",
                              value: _TopAction.leaveRoom,
                              danger: true,
                              last: true,
                            ),
                          ],
                        ];
                      }
                      // An account on no card can only be shared (#401).
                      if (bare) {
                        return [
                          RoundedMenuItem.icon(
                            Symbols.share_rounded,
                            "Share contact",
                            value: _TopAction.shareContact,
                            first: true,
                            last: true,
                          ),
                        ];
                      }
                      return [
                        RoundedMenuItem.icon(
                          Symbols.edit_rounded,
                          "Edit details",
                          value: _TopAction.editDetails,
                          first: true,
                        ),
                        RoundedMenuItem.icon(
                          Symbols.panorama_rounded,
                          banner,
                          value: _TopAction.editBanner,
                        ),
                        RoundedMenuItem.icon(
                          Symbols.add_link_rounded,
                          "Manage networks",
                          value: _TopAction.manageChannels,
                        ),
                        RoundedMenuItem.icon(
                          Symbols.share_rounded,
                          "Share contact",
                          value: _TopAction.shareContact,
                        ),
                        roundedMenuDivider,
                        if (matrixUser != null)
                          RoundedMenuItem.icon(
                            isIgnored
                                ? Symbols.undo_rounded
                                : Symbols.block_rounded,
                            isIgnored ? "Stop ignoring" : "Ignore on Matrix",
                            value: _TopAction.toggleIgnored,
                            danger: !isIgnored,
                          ),
                        if (canLeaveDirect)
                          RoundedMenuItem.icon(
                            Symbols.logout_rounded,
                            "Leave Matrix chat",
                            value: _TopAction.leaveRoom,
                            danger: true,
                          ),
                        RoundedMenuItem.icon(
                          saved
                              ? Symbols.person_remove_rounded
                              : Symbols.person_add_rounded,
                          saved ? "Remove from Loom" : "Save to Loom",
                          value: _TopAction.toggleSaved,
                          danger: saved,
                          last: true,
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
    return ContactBackdrop(session: widget.session, contact: p, child: page);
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
    final ColorScheme cs = Theme.of(context).colorScheme;
    final TextStyle style = type(13, FontWeight.w400, cs.onSurfaceVariant);

    if (!person) {
      final String net = newest?.label ?? "Group";
      final suffix = groupMemberCount != null && groupMemberCount! > 0
          ? "$groupMemberCount people"
          : "Group";
      return Text("$net · $suffix", style: style);
    }

    final _ChannelRoute? latest = newest;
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
  final void Function(BuildContext, Offset?, _ChannelRoute) onChipContextMenu;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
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
                      final String roomId = value.substring(7);
                      final _ChannelRoute? match = card.routes
                          .where((r) => r.route.roomId == roomId)
                          .firstOrNull;
                      if (match != null) onUnlinkRoute(match);
                    }
                  },
                  itemBuilder: (_) {
                    final List<_ChannelRoute> unlinks = canUnlink
                        ? card.routes
                        : const <_ChannelRoute>[];
                    final (IconData, String, String) action =
                        switch (card.kind) {
                          _ChannelKind.phone => (
                            Symbols.call_rounded,
                            "Call",
                            "call",
                          ),
                          _ChannelKind.email => (
                            Symbols.mail_rounded,
                            "Send email",
                            "email",
                          ),
                          _ChannelKind.handle => (
                            Symbols.chat_bubble_rounded,
                            "Open chat",
                            "open",
                          ),
                        };
                    final List<(IconData, String, String)> entries = [
                      (
                        Symbols.content_copy_rounded,
                        switch (card.kind) {
                          _ChannelKind.phone => "Copy number",
                          _ChannelKind.email => "Copy email",
                          _ChannelKind.handle => "Copy ${card.displayValue}",
                        },
                        "copy",
                      ),
                      if (card.kind != _ChannelKind.handle ||
                          card.routes.isNotEmpty)
                        action,
                      if (card.kind != _ChannelKind.handle)
                        (
                          Symbols.edit_rounded,
                          card.kind == _ChannelKind.phone
                              ? "Edit number"
                              : "Edit email",
                          "edit",
                        ),
                    ];
                    return [
                      for (final (i, (icon, label, value)) in entries.indexed)
                        RoundedMenuItem.icon(
                          icon,
                          label,
                          value: value,
                          first: i == 0,
                          last: unlinks.isEmpty && i == entries.length - 1,
                        ),
                      if (unlinks.isNotEmpty) roundedMenuDivider,
                      for (final (i, r) in unlinks.indexed)
                        RoundedMenuItem.icon(
                          Symbols.link_off_rounded,
                          "Unlink ${r.label}",
                          value: "unlink:${r.route.roomId}",
                          danger: true,
                          last: i == unlinks.length - 1,
                        ),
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
          void Function(BuildContext, Offset?, _ChannelRoute)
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
  final void Function(BuildContext, Offset? pointer) onContextMenu;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Builder(
      builder: (chipCtx) => GestureDetector(
        onSecondaryTapDown: (_) => skipBrowserMenu(),
        onSecondaryTapUp: (d) => onContextMenu(chipCtx, d.globalPosition),
        child: Material(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: TouchHold(
            onHold: () => onContextMenu(chipCtx, null),
            child: InkWell(
              onTap: onTap,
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
  const new({required this.session, required this.person});

  final LoomSession session;
  final Contact person;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final List<MapEntry<String, String>>? previewPhotos = ref
        .watch(sharedPhotosProvider(person.id))
        ?.entries
        .toList();
    final AsyncValue<IList<Event>>? timeline = previewPhotos == null
        ? ref.watch(mergedConversationProvider(session, person.id))
        : null;
    // The same photos and videos the shared media page opens on.
    final List<MediaInfo> liveMedia = [
      for (final e in sharedMedia(timeline?.value?.unlockView)) e.media!,
    ];
    final int mediaCount = previewPhotos?.length ?? liveMedia.length;

    final (:bool chatGhost, :bool globalGhost) = ref.watch(
      ghostProvider(session).select(
        (g) => (
          chatGhost: contactGhosted(g, person),
          globalGhost: g.isGlobalActive,
        ),
      ),
    );
    final bool ghostHighlight = chatGhost || globalGhost;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          // Left: Media mosaic tile, only when there is media to show.
          if (mediaCount > 0)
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
                        _MediaMosaic(
                          session: session,
                          previewIds: previewPhotos
                              ?.take(4)
                              .map((e) => e.key)
                              .toList(),
                          liveMedia: liveMedia.take(4).toList(),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

          // Right: Ghost toggle, the full width when there is no media.
          Expanded(
            flex: 100,
            child: Flex(
              direction: mediaCount > 0 ? Axis.vertical : Axis.horizontal,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                Expanded(
                  child: Builder(
                    builder: (tileCtx) {
                      // Ghost Mode's timers, from a hold or a right-click.
                      void timers() => unawaited(
                        showGhostPopover(
                          tileCtx,
                          session,
                          target: person.id,
                          rooms: [for (final r in person.routes) r.roomId],
                        ),
                      );
                      return AnimatedContainer(
                        duration: context.withTheme(
                          const Duration(milliseconds: 220),
                        ),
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
                          child: TouchHold(
                            onHold: timers,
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
                                          for (final r in person.routes)
                                            r.roomId,
                                        ],
                                      )
                                      .catchError((Object _) {}),
                                );
                              },
                              onSecondaryTapDown: (_) => skipBrowserMenu(),
                              onSecondaryTap: timers,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 13,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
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
                                            borderRadius: BorderRadius.circular(
                                              99,
                                            ),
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
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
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
                      );
                    },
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
      ..add(DiagnosticsProperty<Contact>("person", person));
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
    final ColorScheme cs = Theme.of(context).colorScheme;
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
        child: MediaView(
          session: session,
          media: liveMedia[index],
          radius: 0,
          grid: true,
        ),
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
    final ColorScheme cs = Theme.of(context).colorScheme;
    final Network net = networkOf(room.network);
    final groupContact = Contact(
      id: room.id,
      name: room.name,
      kind: room.isChannel ? Kind.channels : Kind.chats,
      routes: [Endpoint(roomId: room.id, network: net, handle: room.id)],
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
