import "package:flutter/widgets.dart";
import "package:go_router/go_router.dart";

/// [router], with the steps between the inbox and a channel left out of the
/// browser's history (#466).
///
/// Safari goes back through history on a swipe from the screen's edge as soon
/// as there is any, and nothing turns that off, so it would fight the swipe
/// that leaves a channel. The address still changes, so a channel's link can
/// be copied and a reload stays in it. Every step that has a chat in it keeps
/// its history entry.
RouterConfig<Object> withoutChannelHistory(
  GoRouter router, {
  required bool Function(String room) isChannel,

  /// False while the window is one that shows the inbox beside the channel,
  /// where nothing is swiped away.
  required bool Function() when,
}) => RouterConfig(
  routerDelegate: router.routerDelegate,
  routeInformationParser: router.routeInformationParser,
  backButtonDispatcher: router.backButtonDispatcher,
  routeInformationProvider: _ChannelHistory(
    router.routeInformationProvider,
    // The page in front, which the address doesn't name when a chat was
    // opened over another.
    top: () => router
        .routerDelegate
        .currentConfiguration
        .matches
        .lastOrNull
        ?.matchedLocation,
    isChannel: isChannel,
    when: when,
  ),
);

class _ChannelHistory extends RouteInformationProvider {
  new(
    this._inner, {
    required this.top,
    required this.isChannel,
    required this.when,
  });
  final RouteInformationProvider _inner;
  final String? Function() top;
  final bool Function(String room) isChannel;
  final bool Function() when;

  /// The page in front at the last report.
  String? _last;

  bool _channel(String? location) =>
      location != null &&
      switch (Uri.parse(location).pathSegments) {
        ["room", final String room] => isChannel(room),
        _ => false,
      };

  @override
  void routerReportsNewRouteInformation(
    RouteInformation routeInformation, {
    RouteInformationReportingType type = RouteInformationReportingType.none,
  }) {
    final String? from = _last;
    final String? to = _last = top();
    final bool skip =
        from != null &&
        from != to &&
        (from == "/" || _channel(from)) &&
        (to == "/" || _channel(to)) &&
        when();
    _inner.routerReportsNewRouteInformation(
      routeInformation,
      type: skip ? RouteInformationReportingType.neglect : type,
    );
  }

  @override
  RouteInformation get value => _inner.value;

  @override
  void addListener(VoidCallback listener) => _inner.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _inner.removeListener(listener);
}
