import "dart:async";

import "package:flutter/widgets.dart";
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../inbox/application/room_reads.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../presentation/message_arrival.dart" show Arrival;
import "../presentation/timeline_divider.dart" show newLineAbove;
import "chat.dart";
import "timeline_view.dart";

part "new_messages.g.dart";

/// Places the open chat's "New" line (#250) above what came in since the
/// account last read it, by the server's fully-read marker, so it is in the
/// same place on every device.
@Riverpod(dependencies: [currentChat, shownTimeline])
class NewMessages extends _$NewMessages {
  /// Where each room was read up to as the chat opened. Null until it has
  /// been asked for.
  Map<String, ReadMarker>? _readTo;

  /// The line has been placed, or there is nothing to place it above.
  bool _placed = false;
  bool _painted = false;
  String? _seen;

  /// The markers, by room. Marking the chat read moves them, so that waits
  /// for this.
  @override
  Future<Map<String, ReadMarker>> build() {
    ref.listen(shownTimelineProvider, _onTimeline);
    _seen = ref.read(shownTimelineProvider).events.lastOrNull?.id;
    WidgetsBinding.instance.addPostFrameCallback((_) => _painted = true);
    return _load();
  }

  /// Changes what the timeline shows, once the snapshot that calls for it is
  /// through: that can come while the page builds, when nothing may change.
  void _change(void Function(TimelineView view) change) =>
      scheduleMicrotask(() {
        if (!ref.mounted) return;
        final LoomSession session = ref.read(currentSessionProvider);
        final (:Contact person, room: _, :ThreadRef? thread) = ref.read(
          currentChatProvider,
        );
        change(
          ref.read(
            timelineViewProvider(session, person.id, thread: thread).notifier,
          ),
        );
      });

  Future<Map<String, ReadMarker>> _load() async {
    final LoomSession session = ref.read(currentSessionProvider);
    final (:Contact person, room: _, :ThreadRef? thread) = ref.read(
      currentChatProvider,
    );
    // The marker is the chat's: it says nothing of where a thread was read to.
    if (thread != null) return const {};
    final markers = <String, ReadMarker>{};
    if (session case final ReadMarkers account) {
      // A read that waits here for a connection is ahead of the server.
      final RoomReads reads = ref.read(roomReadsProvider(session).notifier);
      await Future.wait([
        for (final Endpoint route in person.routes)
          () async {
            try {
              final ReadMarker? marker = switch (reads.waitingUpTo(
                route.roomId,
              )) {
                final String event? => (eventId: event, time: null),
                null => await account.fullyRead(roomId: route.roomId),
              };
              if (marker != null) markers[route.roomId] = marker;
            } on Object {
              // A room that keeps no marker (another network's) has no line.
            }
          }(),
      ]);
    }
    if (!ref.mounted) return markers;
    _readTo = markers;
    _place();
    return markers;
  }

  void _onTimeline(ShownTimeline? prev, ShownTimeline next) {
    final Event? last = next.events.lastOrNull;
    if (last?.id != _seen) {
      // This account's own message at the end, from here or another device,
      // answers what was new.
      if (_seen != null &&
          prev?.rooms == next.rooms &&
          last != null &&
          last.delivery != Delivery.received &&
          last.delivery != Delivery.system) {
        _placed = true;
        _change((view) => view.clearNew());
      }
      _seen = last?.id;
    }
    _place();
  }

  /// Places the line once the marker's place in the loaded history is known.
  /// It then stays where it is while the chat is open: reading on moves the
  /// marker, not the line.
  void _place() {
    final Map<String, ReadMarker>? markers = _readTo;
    if (markers == null || _placed) return;
    final List<Event> events = ref
        .read(shownTimelineProvider)
        .loaded
        .unlockView;
    final ({(String, String)? above})? place = newLineAbove(events, markers);
    if (place == null) return;
    _placed = true;
    final (String, String)? above = place.above;
    if (above == null) return;
    _change((view) {
      // In a chat already on screen its row opens the line, instead of the
      // line appearing all at once.
      final Arrival? opens = _painted ? Arrival() : null;
      if (opens != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => opens.expire());
      }
      view.markNew(above, opens: opens);
    });
  }
}
