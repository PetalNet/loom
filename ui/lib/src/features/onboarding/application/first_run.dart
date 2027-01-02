import "dart:async";

import "package:flutter/foundation.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show NotifierProviderFamily;
import "package:shared_preferences/shared_preferences.dart";

import "../../../shared/storage.dart";
import "../../session/domain/session.dart";

/// Whether an account is still to be shown the choices that follow its first
/// sign-in on this device (#446).
///
/// Only a sign-in starts them, so an account that was already open when Loom
/// gained them is never stopped for them. Kept on the device: closing Loom
/// halfway brings them back, and once finished or skipped they never return.
final NotifierProviderFamily<FirstRun, bool, String> firstRunProvider =
    NotifierProvider.family<FirstRun, bool, String>(FirstRun.new);

/// [session] has just been signed in to.
void beginFirstRun(WidgetRef ref, LoomSession session) =>
    ref.read(firstRunProvider(session.userId()).notifier).begin();

class FirstRun extends Notifier<bool> {
  new(this.user);
  final String user;

  static const _pending = "pending";
  static const _done = "done";

  String get _key => "onboarding.choices.$user";
  SharedPreferences? get _store => ref.read(deviceSettingsProvider);

  @override
  bool build() =>
      ref.watch(deviceSettingsProvider)?.getString(_key) == _pending;

  /// The account has just signed in.
  void begin() {
    final SharedPreferences? store = _store;
    if (store == null || store.getString(_key) == _done) return;
    // An account from before Loom had these choices, back after a sign-out:
    // its encryption step was finished or skipped here already.
    if (store.getString(_key) == null &&
        store.getKeys().any((k) => k.startsWith("onboarding.verify.$user."))) {
      return;
    }
    _save(_pending);
    state = true;
  }

  String get _position => "onboarding.step.$user";
  String get _seen => "onboarding.seen.$user";

  String? savedStep() => _store?.getString(_position);

  void resumeAt(String id) => _write(_store?.setString(_position, id));

  List<UpdateNote> unseen(Iterable<UpdateNote> notes) {
    final SharedPreferences? store = _store;
    if (store == null || state) return [];
    final List<String> seen = store.getStringList(_seen) ?? [];
    return notes.where((n) => !seen.contains(n.name)).toList();
  }

  void acknowledge(Iterable<UpdateNote> notes) {
    final SharedPreferences? store = _store;
    if (store == null) return;
    final Set<String> ids = {
      ...?store.getStringList(_seen),
      for (final note in notes) note.name,
    };
    _write(store.setStringList(_seen, ids.toList()));
  }

  /// Finished or skipped.
  void end() {
    acknowledge(UpdateNote.values);
    _write(_store?.remove(_position));
    _save(_done);
    state = false;
  }

  void _save(String value) => _write(_store?.setString(_key, value));

  void _write(Future<bool>? write) => unawaited(
    write?.then<void>(
      (_) {},
      onError: (Object e) => debugPrint("Could not save onboarding: $e"),
    ),
  );
}

// Append stable identifiers for user-facing changes. A routine build or
// rollback must never replay a setup step this account already saw.
enum UpdateNote {
  delivery("Background alerts", "Choose how this phone gets Matrix alerts."),
  agents("Agents", "The agent picker now shows names and Matrix IDs.");

  new(this.title, this.summary);
  final String title;
  final String summary;
}
