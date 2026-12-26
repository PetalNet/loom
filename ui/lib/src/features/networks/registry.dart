import "dart:async";
import "dart:convert";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/widgets.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show ProviderFamily;

import "../conversation/domain/room_events.dart";
import "../inbox/data/room_list.dart";
import "../openbubbles/application/alerts.dart";
import "../openbubbles/application/contacts.dart";
import "../openbubbles/application/network.dart";
import "../openbubbles/application/rooms.dart";
import "../session/application/account.dart";
import "../session/application/sync.dart";
import "../session/domain/session.dart";
import "../settings/application/control.dart";
import "chat_adapter.dart";
import "matrix_chat.dart";

part "imessage_adapter.dart";
part "matrix_adapter.dart";

typedef ReceiptPreference = ({String key, String label, bool fallback});

/// A transport owns a disjoint room namespace. The app asks for Loom events,
/// capabilities and commands, never for native protocol objects.
abstract interface class NetworkAdapter {
  bool owns(String id);

  /// The device's own network, not one of the login's server.
  bool get deviceOnly;
  ChatAdapter get chat;
  String? senderLabel(String id);
  ReceiptPreference get receiptPreference;
  AsyncValue<IList<RoomSummary>> rooms(Ref ref);
  Future<void> fillPreviews();
  Stream<IList<Event>> timeline(Ref ref, String id);
  Stream<List<Typer>> typing(Ref ref, String id);
  Future<List<Typer>> members(String id);

  /// Everyone in the room, whom a mention in a message can name (#239).
  Future<List<Typer>> people(String id);

  /// Whether "@room" can be offered in the room (#239).
  Future<bool> canMentionRoom(String id);
  Future<void> sendTyping(String id, bool active);

  /// Reads [room] up to the event [upTo], or the newest.
  Future<void> markRead(String id, RoomSummary? room, {String? upTo});
  Future<void> markUnread(String id);
  Future<void> setMuted(String id, bool on);
  Future<void> setArchived(String id, bool on);
  Future<void> setLowPriority(String id, bool on);
}

/// A provider can offer a new chat without the profile depending on its UI.
typedef NewChatTarget = ({
  Network service,
  String sender,
  String recipient,
  Future<String?> Function() begin,
  void Function() release,
});

abstract interface class DirectChatProvider {
  Iterable<NewChatTarget> destinations(List<String> handles);
}

class NetworkRegistry {
  new(Iterable<NetworkAdapter> registered)
    : adapters = List.unmodifiable(registered);
  final List<NetworkAdapter> adapters;
  Iterable<NewChatTarget> destinations(List<String> handles) => adapters
      .whereType<DirectChatProvider>()
      .expand((a) => a.destinations(handles));

  /// Never fall back to another provider for a stale or ambiguous address.
  NetworkAdapter forRoom(String id) => adapters.singleWhere((a) => a.owns(id));

  /// How to talk to a room, or to the thread in it under the message
  /// [thread]. A thread is never answered in the chat instead.
  ChatAdapter chatIn(String room, String? thread) {
    final ChatAdapter chat = forRoom(room).chat;
    return thread == null
        ? chat
        : chat.inThread(thread) ??
              (throw StateError("This network has no threads"));
  }

  Future<void> fillPreviews(Iterable<String> ids) async {
    final Set<NetworkAdapter> owners = ids.map(forRoom).toSet();
    await Future.wait(owners.map((a) => a.fillPreviews()));
  }

  AsyncValue<IList<RoomSummary>> rooms(Ref ref) {
    final List<AsyncValue<IList<RoomSummary>>> sources = [
      for (final a in adapters) a.rooms(ref),
    ];
    // Reject a route from the wrong source before it can become selectable.
    for (final (index, source) in sources.indexed) {
      if (source.value?.any(
            (r) => !identical(forRoom(r.id), adapters[index]),
          ) ??
          false) {
        throw StateError("Unexpected room namespace");
      }
    }
    final Iterable<AsyncValue<IList<RoomSummary>>> available = sources.where(
      (s) => s.hasValue && s.requireValue.isNotEmpty,
    );
    if (available.isEmpty) return sources.first;
    if (available.length == 1) return available.single;
    final List<RoomSummary> rows = [
      for (final s in available) ...s.requireValue,
    ];
    final Map<String, int> rank = {for (final (i, r) in rows.indexed) r.id: i};
    rows.sort((a, b) {
      final int order = (b.lastTs ?? BigInt.zero).compareTo(
        a.lastTs ?? BigInt.zero,
      );
      return order != 0 ? order : rank[a.id]!.compareTo(rank[b.id]!);
    });
    return AsyncData(rows.lockUnsafe);
  }
}

/// The sole registration site. A Matrix bridge shares its login's adapter;
/// a network that runs on this device adds only what differs from it.
final ProviderFamily<NetworkRegistry, LoomSession> networkRegistryProvider =
    Provider.autoDispose.family<NetworkRegistry, LoomSession>((ref, session) {
      ref.retainSession(session);
      final Control prefs = ref.watch(
        controlProvider(session).select((p) => p),
      );
      return NetworkRegistry([
        MatrixAdapter(session, prefs),
        if (ref.watch(localIMessageProvider))
          ImessageAdapter(
            session,
            prefs,
            ref.watch(openBubblesProvider),
            ref.watch(imessageRoomsProvider(session)),
          ),
      ]);
    });

/// Every chat of the account. With none to show, a sync that has stopped is
/// the reason they are missing, so this fails with it.
final ProviderFamily<AsyncValue<IList<RoomSummary>>, LoomSession>
unifiedRoomsProvider = Provider.autoDispose
    .family<AsyncValue<IList<RoomSummary>>, LoomSession>((ref, session) {
      final AsyncValue<IList<RoomSummary>> rooms = ref
          .watch(networkRegistryProvider(session))
          .rooms(ref);
      if (rooms.hasValue) return rooms;
      final AsyncValue<String> status = ref.watch(syncStatusProvider(session));
      if (status.hasError ||
          status.value == "terminated" ||
          (status.value?.startsWith("error:") ?? false)) {
        return AsyncError(
          status.error ?? StateError(status.requireValue),
          status.stackTrace ?? StackTrace.current,
        );
      }
      return rooms;
    });

/// All timeline, avatar and inbox lookups share one index for this snapshot.
final ProviderFamily<AsyncValue<Map<String, RoomSummary>>, LoomSession>
roomMapProvider = Provider.autoDispose
    .family<AsyncValue<Map<String, RoomSummary>>, LoomSession>(
      (ref, session) => ref
          .watch(unifiedRoomsProvider(session))
          .derive(
            (rooms) => Map.unmodifiable({for (final r in rooms) r.id: r}),
          ),
    );

extension DeriveAsync<T> on AsyncValue<T> {
  /// `whenData` that keeps a cached value: Riverpod restores a
  /// persisted stream as AsyncLoading holding one, which whenData drops until
  /// the first live snapshot arrives.
  AsyncValue<R> derive<R>(R Function(T) convert) =>
      hasValue ? AsyncData(convert(requireValue)) : whenData(convert);
}

extension RoomFeatures on AsyncValue<Map<String, RoomSummary>> {
  /// Whether [room]'s network carries a feature, as its bridge reports it
  /// (#402). What it cannot carry is left out of the chat, not disabled.
  bool carries(String room, bool Function(RoomSummary) feature) =>
      switch (value?[room]) {
        // Nothing can be done in saved history.
        final RoomSummary r? => !r.readOnly && feature(r),
        null => true,
      };
}
