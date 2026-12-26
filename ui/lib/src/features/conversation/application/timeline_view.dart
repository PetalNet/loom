import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../session/domain/session.dart";
import "../presentation/message_arrival.dart" show Arrival;

part "timeline_view.g.dart";

/// A timeline row: its room and item ID.
typedef RowKey = (String roomId, String id);

/// The "New" line (#250): the row it sits above, and whether it still
/// shows. A cleared line keeps its row, so the line folds away in place.
/// `opens` is set when it was placed in a chat already on screen.
typedef NewLine = ({RowKey above, bool shown, Arrival? opens});

/// What the timeline shows besides the snapshot: the bubble lit up after a
/// jump, those hidden here at once (the core drops them from later
/// snapshots), and the line above what came in since the chat was last read.
typedef TimelineViewState = ({
  RowKey? flash,
  ISet<RowKey> hidden,
  ({bool up, int count}) jump,
  NewLine? newLine,
});

@riverpod
class TimelineView extends _$TimelineView {
  @override
  TimelineViewState build(
    LoomSession session,
    String personId, {
    ThreadRef? thread,
  }) => (
    flash: null,
    hidden: const ISetConst({}),
    jump: (up: false, count: 0),
    newLine: null,
  );

  void scroll({required bool up}) {
    if (up != state.jump.up) _jump(up: up, count: 0);
  }

  void received(int count) {
    if (state.jump.up && count > 0) {
      _jump(up: true, count: state.jump.count + count);
    }
  }

  void clearCount() {
    if (state.jump.count > 0) _jump(up: state.jump.up, count: 0);
  }

  void _jump({required bool up, required int count}) => state = (
    flash: state.flash,
    hidden: state.hidden,
    jump: (up: up, count: count),
    newLine: state.newLine,
  );

  /// Lights up a row, or none.
  void flash(RowKey? key) => state = (
    jump: state.jump,
    flash: key,
    hidden: state.hidden,
    newLine: state.newLine,
  );

  void hide(RowKey key, {bool hidden = true}) => state = (
    jump: state.jump,
    flash: state.flash,
    hidden: hidden ? state.hidden.add(key) : state.hidden.remove(key),
    newLine: state.newLine,
  );

  /// Draws the "New" line above [key]: what follows came in since the
  /// account last read this chat, on any device.
  void markNew(RowKey key, {Arrival? opens}) => state = (
    jump: state.jump,
    flash: state.flash,
    hidden: state.hidden,
    newLine: (above: key, shown: true, opens: opens),
  );

  /// Sending, or leaving the chat, makes everything in it read.
  void clearNew() {
    final NewLine? line = state.newLine;
    if (line == null || !line.shown) return;
    state = (
      jump: state.jump,
      flash: state.flash,
      hidden: state.hidden,
      newLine: (above: line.above, shown: false, opens: line.opens),
    );
  }
}
