import "dart:async";

/// Follows the session record the tabs of the web app share (#255), for a tab
/// that has its session open.
class SavedRecord {
  /// `listen` calls back for each record another tab saves. `adopt` says
  /// whether one holds newer tokens than this tab has had; it throws for
  /// another session's. `openAgain` starts the tab over from the saved record.
  new({
    required this._listen,
    required this._read,
    required this._adopt,
    required this._openAgain,
  });
  final void Function() Function(void Function(String record) saved) _listen;
  final Future<String?> Function() _read;
  final Future<bool> Function(String record) _adopt;
  final void Function() _openAgain;

  /// Whether the server has refused this tab's tokens for good.
  bool _refused = false;

  /// Starts listening. A record saved between the read that opened this
  /// session and now was never heard of, so the record is read once more after
  /// the listener is in place: in that order nothing falls between the two.
  void Function() follow() {
    final void Function() stop = _listen((record) => unawaited(_heard(record)));
    unawaited(goesOnElsewhere());
    return stop;
  }

  Future<void> _heard(String record) async {
    try {
      // Sync has stopped here, and only a new start picks the tokens up.
      if (await _adopt(record) && _refused) _openAgain();
    } on Object {
      // Another session's.
    }
  }

  /// Whether the saved record holds newer tokens than this tab has, which
  /// makes the server's refusal of this tab's say nothing about the session:
  /// another tab renewed it and goes on with it.
  Future<bool> goesOnElsewhere() async {
    try {
      final String? record = await _read();
      return record != null && await _adopt(record);
    } on Object {
      return false;
    }
  }

  /// The server has refused this tab's tokens. False if the tab starts over
  /// instead; true if the session has ended, as far as is known: a newer record
  /// that comes later still opens it again.
  Future<bool> refused() async {
    _refused = true;
    if (!await goesOnElsewhere()) return true;
    _openAgain();
    return false;
  }

  /// Before the account is signed out: false if the session was thought ended
  /// but goes on, and the tab starts over instead. Signing out would end it for
  /// every tab.
  Future<bool> maySignOut() async => !_refused || await refused();
}
