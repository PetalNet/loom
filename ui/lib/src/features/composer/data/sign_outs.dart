/// What the tabs of a browser tell each other of signing out. Elsewhere there
/// is one app, which knows by itself.
class SignOuts {
  const new();

  /// Names the last one, or null if there was none.
  String? last() => null;
  void note() {}
}

SignOuts signOuts = const SignOuts();
