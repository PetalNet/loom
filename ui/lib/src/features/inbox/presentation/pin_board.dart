part of "inbox_page.dart";

/// How many pins to a row, how many rows show until the grid is expanded, and
/// the space between two tiles.
const _pinColumns = 3;
const _pinRows = 2;
const _pinGap = 4.0;

/// Where a pin's tile is in the grid. `line` is how much of a message's line
/// it has room for, as in [_pinHeight]. `open` is how much of its height it
/// has, and `shown` how much of it can be seen.
typedef _Cell = ({
  double column,
  double top,
  double line,
  double open,
  double shown,
});

/// The whole grid: its tiles by contact, how much of the page it takes, and
/// how far its rows and its button have come out.
typedef _Pins = ({
  Map<String, _Cell> cells,
  double extent,
  double expanded,
  double button,
});

_Pins _between(_Pins a, _Pins b, double t) {
  double mix(double from, double to) => from + (to - from) * t;
  return (
    cells: {
      for (final MapEntry(key: id, value: to) in b.cells.entries)
        id: switch (a.cells[id]) {
          null => to,
          final _Cell from => (
            column: mix(from.column, to.column),
            top: mix(from.top, to.top),
            line: mix(from.line, to.line),
            open: mix(from.open, to.open),
            shown: mix(from.shown, to.shown),
          ),
        },
    },
    extent: mix(a.extent, b.extent),
    expanded: mix(a.expanded, b.expanded),
    button: mix(a.button, b.button),
  );
}

/// The pins' tiles, three to a row, with the button that shows the rest.
///
/// One value runs every change (#390): the rows that come out or go in, their
/// button and all that is under it move on the same frames, as do the pins
/// that change places and a row that gets room for a message.
class _PinBoard extends StatefulWidget {
  const new({
    required this.ids,
    required this.lined,
    required this.expanded,
    required this.scope,
    required this.tile,
    required this.onExpand,
  });
  final IList<String> ids;

  /// The pins with something under their name.
  final ISet<String> lined;
  final bool expanded;

  /// What the pins are of: another view's show at once.
  final Object scope;

  /// Builds a pin, given how much of its cell shows. It is built once: the
  /// pin draws its own changes, and what it was while it leaves.
  final Widget Function(String id, Animation<double> shown) tile;
  final VoidCallback onExpand;

  @override
  State<_PinBoard> createState() => _PinBoardState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(IterableProperty<String>("ids", ids))
      ..add(IterableProperty<String>("lined", lined))
      ..add(FlagProperty("expanded", value: expanded, ifTrue: "expanded"))
      ..add(DiagnosticsProperty<Object>("scope", scope))
      ..add(
        ObjectFlagProperty<Widget Function(String, Animation<double>)>.has(
          "tile",
          tile,
        ),
      )
      ..add(ObjectFlagProperty<VoidCallback>.has("onExpand", onExpand));
  }
}

class _PinBoardState extends State<_PinBoard>
    with SingleTickerProviderStateMixin {
  late final _at = AnimationController(vsync: this, value: 1);
  late _Pins _from = _place();
  late _Pins _to = _from;

  /// The pins as they were built, so a frame of a change builds none.
  final _tiles = <String, Widget>{};

  /// How many pins the button last had to show.
  late int _more = widget.ids.length - _pinColumns * _pinRows;

  _Pins get _now => _at.isCompleted ? _to : _between(_from, _to, _at.value);

  /// Where everything goes.
  _Pins _place() {
    final IList<String> ids = widget.ids;
    final cells = <String, _Cell>{};
    double top = 16;
    double extent = ids.isEmpty ? 0 : top;
    for (var row = 0; row * _pinColumns < ids.length; row++) {
      final int first = row * _pinColumns;
      final IList<String> tiles = ids.sublist(
        first,
        math.min(first + _pinColumns, ids.length),
      );
      final bool out = widget.expanded || row < _pinRows;
      final double line = tiles.any(widget.lined.contains) ? 1 : 0;
      for (final (column, id) in tiles.indexed) {
        cells[id] = (
          column: column.toDouble(),
          top: out ? top : extent,
          line: line,
          open: out ? 1 : 0,
          shown: out ? 1 : 0,
        );
      }
      if (!out) continue;
      extent = top + _pinHeight(context, line: line);
      top = extent + _pinGap;
    }
    return (
      cells: cells,
      extent: extent,
      expanded: widget.expanded ? 1 : 0,
      button: ids.length > _pinColumns * _pinRows ? 1 : 0,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Larger text makes taller tiles, at once.
    _snap(_place());
  }

  void _snap(_Pins to) {
    _at.value = 1;
    _from = _to = to;
  }

  @override
  void didUpdateWidget(_PinBoard old) {
    super.didUpdateWidget(old);
    final int more = widget.ids.length - _pinColumns * _pinRows;
    if (more > 0) _more = more;
    final _Pins to = _place();
    if (widget.scope != old.scope || context.motion == Duration.zero) {
      return _snap(to);
    }
    final Map<String, _Cell> goal = {
      for (final MapEntry(:key, :value) in _to.cells.entries)
        if (value.shown > 0 || to.cells.containsKey(key)) key: value,
    };
    if (to.extent == _to.extent &&
        to.expanded == _to.expanded &&
        to.button == _to.button &&
        mapEquals(goal, to.cells)) {
      return;
    }
    final _Pins from = _now;
    final turned = widget.expanded != old.expanded;
    final Set<String> stay = {
      for (final String id in from.cells.keys)
        if (to.cells.containsKey(id)) id,
    };
    _from = (
      cells: {
        ...from.cells,
        // A new pin fades in where it goes, with its row if that is new too.
        for (final MapEntry(key: id, value: cell) in to.cells.entries)
          if (!stay.contains(id))
            id: (
              column: cell.column,
              top: math.min(cell.top, from.extent),
              line: cell.line,
              open: cell.top < from.extent ? cell.open : 0,
              shown: 0,
            ),
      },
      extent: from.extent,
      expanded: from.expanded,
      button: from.button,
    );
    _to = (
      cells: {
        ...to.cells,
        // One that goes fades where it is, while the others close up.
        for (final MapEntry(key: id, value: cell) in from.cells.entries)
          if (!stay.contains(id) && cell.shown > 0)
            id: (
              column: cell.column,
              top: cell.top,
              line: cell.line,
              open: cell.open,
              shown: 0,
            ),
      },
      extent: to.extent,
      expanded: to.expanded,
      button: to.button,
    );
    _at.value = 0;
    _at
        .animateTo(
          1,
          duration: context.motion,
          curve: turned ? Unfold.curve : swift,
        )
        .whenCompleteOrCancel(() {
          if (!mounted || !_at.isCompleted) return;
          setState(() => _from = _to = _place());
          _tiles.removeWhere((id, _) => !_to.cells.containsKey(id));
        });
  }

  @override
  void dispose() {
    _at.dispose();
    super.dispose();
  }

  /// How much of [id]'s cell shows, on every frame.
  Animation<double> _open(String id) =>
      _at.drive(Animatable.fromCallback((_) => _now.cells[id]?.open ?? 0));

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _at,
    builder: (c, _) {
      final _Pins now = _now;
      final List<String> ids = [
        for (final String id in _to.cells.keys)
          if (_from.cells[id]!.shown > 0 || _to.cells[id]!.shown > 0) id,
        // Nothing, at the end of the grid. What is below goes by the last
        // tile, and the last row may be on its way up.
        "",
      ];
      return SliverMainAxisGroup(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: _gutter),
            sliver: SliverGrid.builder(
              gridDelegate: _PinLayout(
                cells: [for (final id in ids) ?now.cells[id]],
                extent: now.extent,
                height: (line) => _pinHeight(c, line: line),
              ),
              itemCount: ids.length,
              findChildIndexCallback: _rowIndex(ids, prefix: "cell "),
              itemBuilder: (_, i) {
                final String id = ids[i];
                final _Cell? cell = now.cells[id];
                if (cell == null) return SizedBox(key: ValueKey("cell $id"));
                final bool leaving = !widget.ids.contains(id);
                final double height = _pinHeight(c, line: cell.line);
                // The same widgets at rest, so a tile keeps its state, and
                // a drag that opens the grid goes on.
                return IgnorePointer(
                  key: ValueKey("cell $id"),
                  ignoring: leaving,
                  child: ExcludeFocus(
                    excluding: leaving,
                    child: ExcludeSemantics(
                      excluding: leaving,
                      child: HeroMode(
                        enabled: !leaving,
                        child: Opacity(
                          opacity: cell.shown,
                          child: ClipRect(
                            clipBehavior: cell.open == 1
                                ? Clip.none
                                : Clip.hardEdge,
                            child: OverflowBox(
                              alignment: Alignment.topCenter,
                              minHeight: height,
                              maxHeight: height,
                              child: _tiles[id] ??= widget.tile(id, _open(id)),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          SliverToBoxAdapter(
            child: UnfoldTransition(
              open: AlwaysStoppedAnimation(now.button),
              child: Center(
                child: TextButton.icon(
                  onPressed: widget.onExpand,
                  icon: Transform.rotate(
                    angle: math.pi * now.expanded,
                    child: const Icon(Symbols.expand_more_rounded),
                  ),
                  label: _TurningLabel(
                    from: "Expand (+$_more)",
                    to: "Collapse",
                    at: now.expanded,
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// Two labels in one place: [from] turns into [to] as [at] goes from 0 to 1,
/// and the width goes from the one's to the other's with it.
class _TurningLabel extends StatelessWidget {
  const new({required this.from, required this.to, required this.at});
  final String from;
  final String to;
  final double at;

  @override
  Widget build(BuildContext c) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (at < 1)
        Align(
          alignment: AlignmentDirectional.centerStart,
          widthFactor: 1 - at,
          child: Opacity(opacity: 1 - at, child: Text(from)),
        ),
      if (at > 0)
        Align(
          alignment: AlignmentDirectional.centerEnd,
          widthFactor: at,
          child: Opacity(opacity: at, child: Text(to)),
        ),
    ],
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("from", from))
      ..add(StringProperty("to", to))
      ..add(DoubleProperty("at", at));
  }
}

/// Puts the tiles of a [SliverGrid] in the [cells] a [_PinBoard] has for them,
/// between two places while they move.
class _PinLayout extends SliverGridDelegate {
  const new({required this.cells, required this.extent, required this.height});
  final List<_Cell> cells;
  final double extent;
  final double Function(double line) height;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) => _PinTiles(
    this,
    width: math.max(
      0,
      (constraints.crossAxisExtent - _pinGap * (_pinColumns - 1)) / _pinColumns,
    ),
    reversed: axisDirectionIsReversed(constraints.crossAxisDirection),
  );

  @override
  bool shouldRelayout(_PinLayout old) => true;
}

class _PinTiles extends SliverGridLayout {
  const new(this.grid, {required this.width, required this.reversed});
  final _PinLayout grid;
  final double width;
  final bool reversed;

  // A handful of tiles, on the move past one another: all are laid out.
  @override
  int getMinChildIndexForScrollOffset(double scrollOffset) => 0;
  @override
  int getMaxChildIndexForScrollOffset(double scrollOffset) => grid.cells.length;
  @override
  double computeMaxScrollOffset(int childCount) => grid.extent;

  @override
  SliverGridGeometry getGeometryForChildIndex(int index) {
    final _Cell? cell = grid.cells.elementAtOrNull(index);
    if (cell == null) {
      return SliverGridGeometry(
        scrollOffset: grid.extent,
        crossAxisOffset: 0,
        mainAxisExtent: 0,
        crossAxisExtent: width,
      );
    }
    final double column = reversed
        ? _pinColumns - 1 - cell.column
        : cell.column;
    final double top = math.min(cell.top, grid.extent);
    return SliverGridGeometry(
      scrollOffset: top,
      crossAxisOffset: column * (width + _pinGap),
      // Never past the end of the grid, which what is below it goes by.
      mainAxisExtent: math.min(
        grid.height(cell.line) * cell.open,
        grid.extent - top,
      ),
      crossAxisExtent: width,
    );
  }
}
