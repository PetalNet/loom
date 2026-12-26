/// What the tabs of a browser tell each other of signing out. Elsewhere there
/// is one app, which knows by itself.
class SignOuts {
  const new();

  /// Names the login that is saved now, or null if there is none.
  String? login() => null;

  /// Names the last sign-out of [login], or null if there was none.
  String? last(String? login) => null;
  void note(String? login) {}
}

SignOuts signOuts = const SignOuts();
