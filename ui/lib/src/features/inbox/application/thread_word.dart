import "dart:async";
import "dart:convert";

import "package:clock/clock.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart" show visibleForTesting;
import "package:flutter/widgets.dart" show AppLifecycleListener;
import "package:riverpod_annotation/riverpod_annotation.dart";
import "package:shared_preferences/shared_preferences.dart";

import "../../../shared/storage.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/account_service.dart";
import "../domain/thread_dice.dart";
import "../domain/thread_lines.dart";

part "thread_word.g.dart";

/// What the thread ties, and what it does then. With `knots` it ties a knot
/// for each of those networks, which are down, in place of a word.
typedef ThreadSaying = ({
  String text,
  Act act,
  String? then,
  IList<Network> knots,
});

/// What the Loom thread says. It changes as Loom opens and as someone comes
/// back to it after [_awayFor], and never while they are looking, except that
/// a network going down ties a knot until it is back.
@riverpod
class ThreadWord extends _$ThreadWord {
  static const _awayFor = Duration(hours: 1);
  static const _key = "thread_line";

  /// The most knots there is room for.
  static const _mostKnots = 3;
  static const _noKnots = IListConst<Network>([]);

  late ThreadDice _dice;
  SharedPreferences? _prefs;

  /// When Loom was last left, the networks it had, and whether there has been
  /// a new one since the last line.
  DateTime? _left;
  Set<String> _known = {};
  bool _grown = false;

  /// Goes up with each new saying, so a late name does not undo one.
  int _turn = 0;

  @override
  ThreadSaying? build(LoomSession session) {
    ref.retainSession(session);
    _prefs = ref.watch(deviceSettingsProvider);
    final Object? saved = decoded(_prefs?.getString(_key));
    _dice = ThreadDice()..restore(saved);
    var torn = const <Object?>[];
    if (saved case {
      "left": final int left,
      "known": final List<Object?> known,
      "grown": final bool grown,
      "torn": final List<Object?> names,
    }) {
      _left = DateTime.fromMillisecondsSinceEpoch(left);
      _known = known.whereType<String>().toSet();
      _grown = grown;
      torn = names;
    }
    final life = AppLifecycleListener(
      onHide: () {
        _left = clock.now();
        _save();
      },
      onShow: () {
        if (_away >= _awayFor && (state?.knots.isEmpty ?? true)) {
          state = _roll();
        }
      },
    );
    ref.onDispose(life.dispose);
    // What was down when Loom was closed is, until it is heard to be back.
    final IList<Network> knots = [
      for (final n in Network.values)
        if (torn.contains(n.name)) n,
    ].lock;
    return knots.isEmpty ? _roll() : _knotted(knots);
  }

  Duration get _away {
    final DateTime? left = _left;
    return left == null ? Duration.zero : clock.now().difference(left);
  }

  ThreadSaying? _roll() {
    final DateTime now = clock.now();
    final DateTime? first = _dice.first;
    final Line line = _dice.roll(
      Moment(
        now,
        away: _away,
        age: first == null ? null : now.difference(first),
        grown: _grown,
      ),
    );
    _left = now;
    if (line.when != null) _grown = false;
    final ThreadSaying? next = _said(line, now);
    unawaited(Future.microtask(_save));
    return next;
  }

  /// [line] as it is said, or null while it waits for a name.
  ThreadSaying? _said(Line line, DateTime at) {
    final int turn = ++_turn;
    ThreadSaying say(String? name) => (
      text: spoken(line.text, at: at, name: name),
      act: line.act,
      then: line.then,
      knots: _noKnots,
    );
    if (line.text != hello) return say(null);
    unawaited(() async {
      Object? name;
      try {
        final AccountRow? profile = await ref
            .read(accountServiceProvider(session))
            ?.profile()
            .timeout(const Duration(seconds: 3));
        name = profile?["name"];
      } on Object {
        // Greeted without it.
      }
      if (ref.mounted && turn == _turn) {
        state = say(name is String ? name : null);
      }
    }());
    return null;
  }

  ThreadSaying _knotted(IList<Network> knots) {
    _turn++;
    return (text: "", act: Act.knot, then: null, knots: knots);
  }

  /// The networks that are down now.
  void torn(IList<Network> down) {
    final IList<Network> knots = down.take(_mostKnots).toIList();
    final IList<Network> before = state?.knots ?? _noKnots;
    if (knots == before) return;
    state = knots.isEmpty
        ? _said(const Line(mended), clock.now())
        : _knotted(knots);
    _save();
  }

  /// The networks this account has. One more than ever gets a line of its own
  /// next time.
  void networks(Iterable<Network> now) {
    final Set<String> fresh = {
      for (final n in now)
        if (!_known.contains(n.name)) n.name,
    };
    if (fresh.isEmpty) return;
    _grown = _grown || _known.isNotEmpty;
    _known = {..._known, ...fresh};
    _save();
  }

  @visibleForTesting
  void say(Line line) => state = _said(line, clock.now());

  void _save() {
    final SharedPreferences? prefs = _prefs;
    if (prefs == null || !ref.mounted) return;
    unawaited(
      savePref(
        prefs,
        _key,
        jsonEncode({
          ..._dice.toJson(),
          "left": (_left ?? clock.now()).millisecondsSinceEpoch,
          "known": [..._known],
          "grown": _grown,
          "torn": [for (final n in state?.knots ?? _noKnots) n.name],
        }),
      ),
    );
  }
}
