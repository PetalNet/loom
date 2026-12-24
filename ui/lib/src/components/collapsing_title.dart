import "dart:math" as math;
import "dart:ui" show lerpDouble;

import "package:flutter/foundation.dart";
import "package:material_ui/material_ui.dart";

/// A scrolling page under a Material 3 medium top bar whose title is one piece
/// of text: it rides up into the bar as the page scrolls, tied to the scroll
/// position, and is never drawn twice or faded in on a timer.
///
/// The bar collapses the same way whatever is below it. A page too short to
/// scroll still scrolls by the bar's own travel, and a touch scroll that stops
/// part way settles to fully open or fully collapsed, as Material's own top
/// bars do. A mouse wheel or trackpad leaves the page where it put it.
class CollapsingTitleScrollView extends StatefulWidget {
  const new({
    required this.title,
    required this.slivers,
    this.leading,
    this.actions = const [],
    super.key,
  });

  final String title;
  final Widget? leading;
  final List<Widget> actions;
  final List<Widget> slivers;

  /// Bar heights of the Material 3 medium top bar.
  static const double collapsed = 64;
  static const double expanded = 112;
  static const double travel = expanded - collapsed;

  @override
  State<CollapsingTitleScrollView> createState() => _CollapsingTitleState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("title", title));
  }
}

class _CollapsingTitleState extends State<CollapsingTitleScrollView> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  // Whether the scroll under way was started by a finger. A mouse wheel or
  // trackpad ends a scroll with every event it sends, so settling after
  // those would pull the page back between one event and the next.
  bool _touch = false;

  bool _scrolled(ScrollNotification scroll) {
    if (scroll.depth != 0) return false;
    if (scroll is ScrollStartNotification) {
      _touch = scroll.dragDetails != null;
    } else if (scroll is ScrollEndNotification && _touch) {
      _settle(scroll.metrics.pixels);
    }
    return false;
  }

  void _settle(double at) {
    if (at <= 0 || at >= CollapsingTitleScrollView.travel) return;
    final double to = at < CollapsingTitleScrollView.travel / 2
        ? 0.0
        : CollapsingTitleScrollView.travel;
    final bool still = MediaQuery.disableAnimationsOf(context);
    // The scroll that just ended is still being dispatched.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _scroll.offset != at) return;
      if (still) {
        _scroll.jumpTo(to);
      } else {
        _scroll.animateTo(
          to,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
        );
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color? ink = AppBarTheme.of(context).foregroundColor;
    // Material 3's emphasized headline and title: the regular weight reads
    // thin beside the medium-weight rows below it.
    TextStyle? style(TextStyle? base) => base?.copyWith(
      color: ink ?? theme.colorScheme.onSurface,
      fontWeight: FontWeight.w500,
    );
    return NotificationListener<ScrollNotification>(
      onNotification: _scrolled,
      child: CustomScrollView(
        controller: _scroll,
        slivers: [
          SliverPersistentHeader(
            pinned: true,
            delegate: _Bar(
              title: widget.title,
              leading: widget.leading,
              actions: widget.actions,
              open: style(theme.textTheme.headlineSmall)!,
              closed: style(theme.textTheme.titleLarge)!,
              color:
                  AppBarTheme.of(context).backgroundColor ??
                  theme.colorScheme.surface,
              // As the stock bars do, so a large font keeps the bar's shape.
              scaler: MediaQuery.textScalerOf(context)
                  .clamp(maxScaleFactor: 1.34),
              direction: Directionality.of(context),
            ),
          ),
          ...widget.slivers,
          // Room for the bar to finish collapsing on a page of any length.
          SliverLayoutBuilder(
            builder: (_, constraints) => SliverToBoxAdapter(
              child: SizedBox(
                height: math.max(
                  0,
                  constraints.viewportMainAxisExtent +
                      CollapsingTitleScrollView.travel -
                      constraints.precedingScrollExtent,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Bar extends SliverPersistentHeaderDelegate {
  const new({
    required this.title,
    required this.leading,
    required this.actions,
    required this.open,
    required this.closed,
    required this.color,
    required this.scaler,
    required this.direction,
  });

  final String title;
  final Widget? leading;
  final List<Widget> actions;
  final TextStyle open;
  final TextStyle closed;
  final Color color;
  final TextScaler scaler;
  final TextDirection direction;

  @override
  double get minExtent => CollapsingTitleScrollView.collapsed;

  @override
  double get maxExtent => CollapsingTitleScrollView.expanded;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) {
    final double t = (shrinkOffset / CollapsingTitleScrollView.travel).clamp(
      0.0,
      1.0,
    );
    // Open: on the bar's bottom edge at the page margin. Collapsed: where a
    // plain top bar puts its title, so it lines up with the pages inside.
    final double start = lerpDouble(16, leading == null ? 16 : 72, t)!;
    // Clear of the actions once it is level with them.
    final double end = lerpDouble(16, actions.isEmpty ? 16 : 72, t)!;
    return Material(
      color: color,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            right: 0,
            height: minExtent,
            child: AppBar(
              primary: false,
              automaticallyImplyLeading: false,
              forceMaterialTransparency: true,
              toolbarHeight: minExtent,
              leading: leading,
              actions: actions,
            ),
          ),
          Positioned.fill(
            child: Padding(
              padding: EdgeInsetsDirectional.only(
                start: start,
                end: end,
                bottom: lerpDouble(20, 0, t)!,
              ),
              child: Align(
                alignment: AlignmentDirectional(-1, 1 - t),
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    textScaler: scaler,
                    style: TextStyle.lerp(open, closed, t),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  bool shouldRebuild(_Bar old) =>
      title != old.title ||
      leading != old.leading ||
      actions != old.actions ||
      open != old.open ||
      closed != old.closed ||
      color != old.color ||
      scaler != old.scaler ||
      direction != old.direction;
}
