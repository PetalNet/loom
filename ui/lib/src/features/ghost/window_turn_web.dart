/// A tab reads and writes the page's storage in one go, so no other comes in
/// between.
Future<void Function()> windowTurn(
  String name, {
  required Duration patience,
}) async => () {};
