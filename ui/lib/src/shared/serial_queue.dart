/// Runs async work one at a time, in the order it was asked for.
class SerialQueue {
  // Made on first use, so that in a widget test it belongs to that test's clock.
  late Future<void> _tail = Future.value();

  /// Runs [action] once everything asked for before it has ended. Its failure
  /// goes to whoever awaits it, and does not hold up what comes after.
  Future<T> run<T>(Future<T> Function() action) {
    final Future<T> result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}
