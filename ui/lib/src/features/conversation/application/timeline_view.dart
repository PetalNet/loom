import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../session/domain/session.dart";

part "timeline_view.g.dart";

/// A timeline row: its room and item ID.
typedef RowKey = (String roomId, String id);

/// What the timeline shows besides the snapshot: the bubble flashing after a
/// jump, and those hidden here at once (the core drops them from later
/// snapshots).
typedef TimelineViewState = ({
  RowKey? flash,
  ISet<RowKey> hidden,
  ({bool up, int count}) jump,
});

@riverpod
class TimelineView extends _$TimelineView {
  @override
  TimelineViewState build(LoomSession session, String personId) => (
    flash: null,
    hidden: const ISetConst({}),
    jump: (up: false, count: 0),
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
  );

  void flash(RowKey? key) => state = (
    jump: state.jump,
    flash: key,
    hidden: state.hidden,
  );

  void hide(RowKey key, {bool hidden = true}) => state = (
    jump: state.jump,
    flash: state.flash,
    hidden: hidden ? state.hidden.add(key) : state.hidden.remove(key),
  );
}
