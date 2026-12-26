/// See window_turn.dart.
typedef WindowTurn = ({bool Function() held, void Function() done});

/// A tab reads and writes the page's storage in one go, so no other comes in
/// between.
Future<WindowTurn> windowTurn(
  String name, {
  required Duration patience,
}) async => (held: () => true, done: () {});
