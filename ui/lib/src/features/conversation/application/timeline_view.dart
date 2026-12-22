import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../session/domain/session.dart";

part "timeline_view.g.dart";

/// A timeline row: its room and item ID.
typedef RowKey = (String roomId, String id);

/// What the timeline shows besides the snapshot: the bubble whose time is
/// open, the one flashing after a jump, and those hidden here at once (the
/// core drops them from later snapshots).
typedef TimelineViewState = ({
  RowKey? expanded,
  RowKey? flash,
  ISet<RowKey> hidden,
  ({bool up, int count}) jump,
});

@riverpod
class TimelineView extends _$TimelineView {
  @override
  TimelineViewState build(LoomSession session, String personId) => (
    expanded: null,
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
    expanded: state.expanded,
    flash: state.flash,
    hidden: state.hidden,
    jump: (up: up, count: count),
  );

  /// Shows or hides [key]'s time.
  void toggle(RowKey key) => state = (
    jump: state.jump,
    expanded: state.expanded == key ? null : key,
    flash: state.flash,
    hidden: state.hidden,
  );

  void flash(RowKey? key) => state = (
    jump: state.jump,
    expanded: state.expanded,
    flash: key,
    hidden: state.hidden,
  );

  void hide(RowKey key, {bool hidden = true}) => state = (
    jump: state.jump,
    expanded: state.expanded,
    flash: state.flash,
    hidden: hidden ? state.hidden.add(key) : state.hidden.remove(key),
  );
}
