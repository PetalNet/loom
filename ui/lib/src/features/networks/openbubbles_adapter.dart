part of "registry.dart";

// All live and archive projections subscribe through one listener per
// network. Only replacing the backup invalidates an archive timeline.
final ProviderFamily<Object, OpenBubblesNetwork> _networkSnapshot = Provider
    .autoDispose
    .family<Object, OpenBubblesNetwork>((ref, network) {
      network.addListener(ref.invalidateSelf);
      ref.onDispose(() => network.removeListener(ref.invalidateSelf));
      return Object();
    });

class OpenBubblesAdapter implements NetworkAdapter, DirectChatProvider {
  new(this.session, this.prefs, this.network, {required this.readOnly});
  @override
  Iterable<NewChatTarget> destinations(List<String> handles) sync* {
    if (readOnly || !network.connected) return;
    final String? scope = network.historyScope;
    for (final String recipient in handles.map(address).nonNulls.toSet()) {
      if (network.handles.contains(recipient)) continue;
      for (final String sender in network.handles) {
        final ({String peer, String sender}) route = (
          sender: sender,
          peer: recipient,
        );
        if (network.chats.containsKey(route)) continue;
        yield (
          service: Network.imessage,
          sender: appleHandleLabel(sender),
          recipient: appleHandleLabel(recipient),
          begin: () =>
              network.historyScope == scope && network.beginDirect(route)
              ? localRoomId(route, scope)
              : null,
          release: () => network.releaseDirect(route, scope),
        );
      }
    }
  }

  final LoomSession session;
  final Control prefs;
  final OpenBubblesNetwork network;
  @override
  final bool readOnly;
  @override
  bool owns(String id) => isLocalRoom(id) && isArchive(id) == readOnly;
  @override
  bool get deviceOnly => true;
  @override
  late final ChatAdapter chat = OpenBubblesChatAdapter(
    network,
    session,
    readOnly: readOnly,
  );
  @override
  String? senderLabel(String id) {
    final Direct? d = localDirect(id, network);
    return d == null ? null : appleHandleLabel(d.sender);
  }

  @override
  ReceiptPreference get receiptPreference => (
    key: "shareAppleReads",
    label: "Share iMessage read receipts",
    fallback: false,
  );
  void _listen(Ref ref) {
    final Provider<Object> snapshot = _networkSnapshot(network);
    if (readOnly) {
      ref.watch(snapshot.select((_) => network.backup));
    } else {
      ref.watch(snapshot);
    }
  }

  @override
  Future<void> fillPreviews() async {}
  @override
  AsyncValue<IList<RoomSummary>> rooms(Ref ref) {
    _listen(ref);
    ref.watch(controlProvider(session).select((p) => p.localRoomsRevision));
    final String me = session.userId();
    final List<RoomSummary> rows = readOnly
        ? archiveSummaries(network, me, prefs)
        : localSummaries(network, me, prefs);
    return AsyncData(
      (rows..sort((a, b) => b.lastTs!.compareTo(a.lastTs!))).lockUnsafe,
    );
  }

  @override
  Stream<IList<Event>> timeline(Ref ref, String id) {
    _listen(ref);
    final String me = session.userId();
    if (readOnly) {
      return Stream.value(archiveEvents(network, me, id).lockUnsafe);
    }
    ref.watch(controlProvider(session).select((p) => p.localTimelineRevision));
    final Direct? d = localDirect(id, network);
    return Stream.value(
      d == null
          ? const IListConst<Event>([])
          : localEvents(
              me,
              id,
              d,
              network.chats[d]!,
              replies: backupReplies(network.backup),
              hidden: (guid) =>
                  prefs.local("hidden.$guid", roomScope(id)) == true,
            ).lockUnsafe,
    );
  }

  @override
  Stream<List<Typer>> typing(Ref ref, String id) {
    if (readOnly) return Stream.value(const []);
    _listen(ref);
    final Direct? d = localDirect(id, network);
    return Stream.value([
      if (d != null && network.isTyping(d))
        Typer(userId: d.peer, name: appleHandleLabel(d.peer)),
    ]);
  }

  @override
  Future<List<Typer>> members(String id) => Future.syncValue(const []);
  @override
  Future<List<Typer>> people(String id) => Future.syncValue(const []);
  @override
  Future<bool> canMentionRoom(String id) => Future.syncValue(false);
  @override
  Future<void> sendTyping(String id, bool active) async {
    final Direct? d = localDirect(id, network);
    if (d != null &&
        !(await GhostController.forSession(session)).isRoomProtected(id)) {
      await network.signal(d, typing: active);
    }
  }

  @override
  Future<void> markRead(String id, RoomSummary? room, {String? upTo}) async {
    if (room == null ||
        (await GhostController.forSession(session)).isRoomProtected(id)) {
      return;
    }
    final String scope = roomScope(id);
    if (!readOnly &&
        prefs.value("shareAppleReads", false, scope: scope) &&
        room.unread > BigInt.zero) {
      final Direct? route = localDirect(id, network);
      if (route != null) {
        final Iterable<MapEntry<String, Wire>> rows = network
            .chats[route]!
            .entries
            .where(
              (e) =>
                  e.value["mine"] == false &&
                  e.value["unsent"] != true &&
                  e.value["status"] != "historical" &&
                  prefs.local("hidden.${e.key}", scope) != true &&
                  (e.value["time"]! as int) <= (room.lastTs?.toInt() ?? 0),
            );
        if (rows.isNotEmpty) {
          final MapEntry<String, Wire> newest = rows.reduce(
            (a, b) =>
                (a.value["time"]! as int) > (b.value["time"]! as int) ? a : b,
          );
          unawaited(network.signal(route, read: newest.key));
        }
      }
    }
    await Future.wait([
      prefs.set("readThrough", room.lastTs?.toInt(), scope: scope),
      prefs.set("markedUnread", false, scope: scope),
    ]);
  }

  @override
  Future<void> markUnread(String id) =>
      prefs.set("markedUnread", true, scope: roomScope(id));
  @override
  Future<void> setMuted(String id, bool on) =>
      prefs.set("muted", on, scope: roomScope(id));
  @override
  Future<void> setLowPriority(String id, bool on) =>
      prefs.set("lowPriority", on, scope: roomScope(id));
  @override
  Future<void> setArchived(String id, bool on) async {
    final Direct? d = localDirect(id, network);
    final String scope = roomScope(id);
    if (d != null && on) {
      final int newest = network.chats[d]!.values
          .map((r) => r["time"]! as int)
          .fold<int>(0, (a, b) => a > b ? a : b);
      await prefs.set("archiveThrough", newest, scope: scope);
    }
    await prefs.set("archived", on, scope: scope);
  }
}
