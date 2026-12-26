part of "registry.dart";

/// This phone's own iMessage. Its chats are Matrix rooms the core keeps on
/// the device, so all but what follows is the login's adapter's.
class ImessageAdapter extends MatrixAdapter implements DirectChatProvider {
  new(super.session, super.prefs, this.network, this.chats);
  final OpenBubblesNetwork network;
  final ImessageRooms? chats;
  @override
  bool owns(String id) => isLocalRoom(id);
  @override
  bool get deviceOnly => true;
  @override
  ChatAdapter get chat => _imessageChat;
  late final _imessageChat = _ImessageChat(session, prefs, network);
  @override
  String? senderLabel(String id) => switch (prefs.ownAddress(id)) {
    final String own => appleHandleLabel(own),
    null => null,
  };
  @override
  ReceiptPreference get receiptPreference => (
    key: "shareAppleReads",
    label: "Share iMessage read receipts",
    fallback: false,
  );

  // The login's adapter has the previews of both filled.
  @override
  Future<void> fillPreviews() async {}
  @override
  Future<void> markRead(String id, RoomSummary? room, {String? upTo}) =>
      session.markRead(
        roomId: id,
        private: !prefs.value("shareAppleReads", false, scope: roomScope(id)),
        upTo: upTo,
      );

  @override
  Iterable<NewChatTarget> destinations(List<String> handles) sync* {
    final ImessageRooms? chats = this.chats;
    final String? scope = network.historyScope;
    if (chats == null || scope == null || !network.connected) return;
    for (final String peer in handles.map(address).nonNulls.toSet()) {
      if (network.handles.contains(peer)) continue;
      for (final String sender in network.handles) {
        final Direct route = (sender: sender, peer: peer);
        if (prefs.present(localRoomId(route, scope))) continue;
        yield (
          service: Network.imessage,
          sender: appleHandleLabel(sender),
          recipient: appleHandleLabel(peer),
          begin: () async =>
              network.historyScope == scope ? await chats.begin(route) : null,
          release: () => unawaited(chats.release(localRoomId(route, scope))),
        );
      }
    }
  }
}

final class _ImessageChat extends MatrixChatAdapter {
  const new(super.session, this.prefs, this.network);
  final Control prefs;
  final OpenBubblesNetwork network;
  @override
  bool get members => false;
  @override
  bool get linkPreviews => false;
  @override
  bool nativeVoice(Network service) => true;

  @override
  String? mediaIssue(String room, Event? reply) =>
      reply == null ? null : "Send the reply by itself, then the file.";

  /// iMessage's own connection, whatever that of the login's server.
  @override
  VoidCallback listenConnection(Ref ref, ValueChanged<Link> report) {
    Link? last;
    void changed() {
      final Link link = network.connected
          ? .connected
          : network.state["lifecycle"] == "connecting"
          ? .reconnecting
          : .offline;
      if (last != link) report(last = link);
    }

    network.addListener(changed);
    changed();
    return () => network.removeListener(changed);
  }

  /// Android's own notifications for a chat stay away while it is open.
  @override
  Widget? visibility(String room) {
    final String? own = prefs.ownAddress(room);
    final String? peer = prefs.peerAddress(room);
    if (own == null || peer == null) return null;
    return HookBuilder(
      key: ValueKey(room),
      builder: (context) {
        useVisibleIMessage(context, own, peer);
        return const SizedBox.shrink();
      },
    );
  }
}
