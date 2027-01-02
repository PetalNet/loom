part of "registry.dart";

/// Live and cached timelines share this decision. Both Matrix chats and
/// bridge portals use the Matrix adapter, so check the individual room.
bool showRoomChanges(Ref ref, LoomSession session, String id) {
  final (bool enabled, bool matrixOnly) = ref.watch(
    controlProvider(session).select(
      (p) => (
        p.value(roomChangesKey, false, scope: roomScope(id)),
        p.value(matrixOnlyKey, false),
      ),
    ),
  );
  if (!enabled || !matrixOnly) return enabled;
  return ref.watch(
    roomMapProvider(session).select((rooms) {
      final RoomSummary? room = rooms.value?[id];
      return room != null &&
          !room.isBridgeBot &&
          !room.onOtherDevice &&
          room.bridgeAccount == null &&
          networkOf(room.network) == Network.matrix;
    }),
  );
}

class MatrixAdapter implements NetworkAdapter {
  new(this.session, this.prefs);
  final LoomSession session;
  final Control prefs;
  @override
  bool owns(String id) => !isLocalRoom(id);
  @override
  bool get deviceOnly => false;
  @override
  ChatAdapter get chat => _matrixChat;
  late final _matrixChat = MatrixChatAdapter(session);
  @override
  String? senderLabel(String id) {
    final String? account = prefs.account(id);
    if (account == null || !account.startsWith("account:")) return null;
    final String raw = account.split(":").skip(2).join(":");
    if (raw.startsWith("manual-")) return null;
    try {
      final Object? pair = jsonDecode(raw);
      if (pair is List && pair.isNotEmpty) return pair.last.toString();
    } on FormatException {
      return raw.isEmpty ? null : raw;
    }
    return null;
  }

  @override
  ReceiptPreference get receiptPreference => (
    key: "privateReceipts",
    label: "Private Matrix receipts",
    fallback: false,
  );
  @override
  Future<void> fillPreviews() => session.fillPreviews();
  @override
  AsyncValue<IList<RoomSummary>> rooms(Ref ref) => ref
      .watch(roomListProvider(session))
      .derive(
        (rooms) => rooms.every((r) => owns(r.id))
            ? rooms
            : rooms.where((r) => owns(r.id)).toIList(),
      );
  @override
  Stream<IList<Event>> timeline(Ref ref, String id) {
    final bool roomChanges = showRoomChanges(ref, session, id);
    final events = RoomEvents(session.userId(), id, roomChanges: roomChanges);
    return session
        .timeline(roomId: id)
        .map((entries) => events(entries).lockUnsafe);
  }

  @override
  Stream<List<Typer>> typing(Ref ref, String id) => session.typing(roomId: id);
  @override
  Future<List<Typer>> members(String id) =>
      session.mentionCandidates(roomId: id);
  @override
  Future<List<Typer>> people(String id) => session.roomPeople(roomId: id);
  @override
  Future<bool> canMentionRoom(String id) => session.canMentionRoom(roomId: id);
  @override
  Future<void> sendTyping(String id, bool active) =>
      session.sendTyping(roomId: id, typing: active);
  @override
  Future<void> markRead(String id, RoomSummary? room, {String? upTo}) =>
      session.markRead(
        roomId: id,
        private: prefs.value("privateReceipts", false, scope: roomScope(id)),
        upTo: upTo,
      );
  @override
  Future<void> markUnread(String id) => session.markUnread(roomId: id);
  @override
  Future<void> setMuted(String id, bool on) =>
      session.setMuted(roomId: id, on: on);
  @override
  Future<void> setLowPriority(String id, bool on) =>
      session.setLowPriority(roomId: id, on: on);
  @override
  Future<void> setArchived(String id, bool on) =>
      session.setArchived(roomId: id, on: on);
}
