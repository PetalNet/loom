import "dart:async";
import "dart:convert";

import "package:clock/clock.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart" show kIsWeb;
import "package:flutter/services.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show ProviderFamily;
import "package:shared_preferences/shared_preferences.dart";

import "../../../shared/storage.dart";
import "../../networks/registry.dart" show unifiedRoomsProvider;
import "../../people/application/people.dart" show contactsProvider;
import "../../session/domain/session.dart";
import "../domain/verification_code.dart";

/// Whether Loom can copy a code nobody tapped. A browser only lets a page
/// write the clipboard from a tap, so the web has tap to copy alone and its
/// Settings do not offer this.
const bool canAutoCopyCodes = !kIsWeb;

/// Copy a sign-in code to the clipboard as it arrives (#443). Off unless
/// turned on in Settings, on this device only.
final NotifierProvider<AutoCopyCodes, bool> autoCopyCodesProvider =
    NotifierProvider<AutoCopyCodes, bool>(AutoCopyCodes.new);

class AutoCopyCodes extends Notifier<bool> {
  static const _key = "codes.autoCopy";

  @override
  bool build() =>
      canAutoCopyCodes &&
      (ref.watch(deviceSettingsProvider)?.getBool(_key) ?? false);

  Future<void> turn({required bool on}) async {
    state = canAutoCopyCodes && on;
    await ref.read(deviceSettingsProvider)?.setBool(_key, state);
  }
}

/// The name each chat's copied code message gave for its sender, by room,
/// while the question "save the sender as that?" is unanswered. Only names
/// and room IDs are kept, never a code.
final NotifierProvider<CodeSenders, IMap<String, String>> codeSendersProvider =
    NotifierProvider<CodeSenders, IMap<String, String>>(CodeSenders.new);

class CodeSenders extends Notifier<IMap<String, String>> {
  static const _asked = "codes.suggest";
  static const _declined = "codes.declined";

  static const _used = "codes.used";

  /// The chats whose suggestion was turned down.
  final _no = <String>{};

  /// The chats a code was copied from by hand.
  final _known = <String>{};

  /// Whether the user has copied a code from the chat in [roomId] by hand.
  /// Only such a chat's codes are ever copied as they arrive, so nobody who
  /// merely knows the user's number or address can write to the clipboard.
  bool used(String roomId) => _known.contains(roomId);

  @override
  IMap<String, String> build() {
    final SharedPreferences? store = ref.watch(deviceSettingsProvider);
    _no
      ..clear()
      ..addAll(store?.getStringList(_declined) ?? const []);
    _known
      ..clear()
      ..addAll(store?.getStringList(_used) ?? const []);
    final String? raw = store?.getString(_asked);
    if (raw == null) return const IMapConst({});
    try {
      return (jsonDecode(raw) as Map).cast<String, String>().lock;
    } on Object {
      return const IMapConst({});
    }
  }

  /// Puts [code] on the clipboard because the user tapped it. A code from a
  /// message that names its sender leaves a suggestion for the chat in
  /// [roomId]; nothing is saved or renamed until that is answered. A code
  /// copied on arrival never comes through here.
  Future<void> copy(String roomId, VerificationCode code) async {
    await Clipboard.setData(ClipboardData(text: code.code));
    if (_known.add(roomId)) {
      await ref
          .read(deviceSettingsProvider)
          ?.setStringList(_used, _known.toList());
    }
    if (code.service case final name?
        when !_no.contains(roomId) && state[roomId] != name) {
      state = state.add(roomId, name);
      await ref
          .read(deviceSettingsProvider)
          ?.setString(_asked, jsonEncode(state.unlock));
    }
  }

  /// The suggestion for [roomId] was answered. Declined, it is not made
  /// for that chat again.
  Future<void> settle(String roomId, {required bool declined}) async {
    state = state.remove(roomId);
    final SharedPreferences? store = ref.read(deviceSettingsProvider);
    await store?.setString(_asked, jsonEncode(state.unlock));
    if (declined && _no.add(roomId)) {
      await store?.setStringList(_declined, _no.toList());
    }
  }
}

/// While watched, copies a code that has just arrived, if Settings say so.
///
/// What can reach the clipboard this way is 4 to 8 digits and nothing else,
/// from a message that all of these hold for: someone else sent it, in a
/// one-to-one chat that is not an unanswered invite; it reads as a sign-in
/// code ([verificationCode]); it is newer than two minutes, so signing in or
/// catching up never copies an old one; and the user has copied a code from
/// that same chat by hand before ([CodeSenders.used]).
final ProviderFamily<void, LoomSession> codeArrivalsProvider = Provider
    .autoDispose
    .family<void, LoomSession>((ref, session) {
      if (!canAutoCopyCodes) return;
      ref.listen(unifiedRoomsProvider(session), (prev, next) {
        if (!ref.read(autoCopyCodesProvider)) return;
        final IList<RoomSummary>? before = prev?.value;
        final IList<RoomSummary>? rooms = next.value;
        if (before == null || rooms == null) return;
        final Map<String, RoomSummary> old = {for (final r in before) r.id: r};
        final String me = session.userId();
        final CodeSenders senders = ref.read(codeSendersProvider.notifier);
        final int fresh = clock
            .now()
            .subtract(const Duration(minutes: 2))
            .millisecondsSinceEpoch;
        // Several chats can change at once, so the newest code wins, not
        // the newest message.
        ({int ts, String code})? newest;
        for (final RoomSummary r in rooms) {
          final int? ts = r.lastTs?.toInt();
          final String? text = r.lastMessage;
          if (ts == null ||
              text == null ||
              ts < fresh ||
              ts <= (newest?.ts ?? 0) ||
              r.invite ||
              !r.isDirect ||
              r.lastSender == me ||
              !senders.used(r.id)) {
            continue;
          }
          final RoomSummary? was = old[r.id];
          if (was != null &&
              was.lastTs == r.lastTs &&
              was.lastMessage == r.lastMessage) {
            continue;
          }
          final String? name = ref
              .read(contactsProvider(session))
              .value
              ?.where((p) => p.routes.any((e) => e.roomId == r.id))
              .firstOrNull
              ?.name;
          final VerificationCode? code = verificationCode(
            plain(text),
            CodeSource.of(direct: r.isDirect, name: name ?? r.name),
          );
          if (code != null) newest = (ts: ts, code: code.code);
        }
        // Only the clipboard: nobody chose to use this code, so it says
        // nothing about its sender and leaves no "save sender" suggestion.
        if (newest case (ts: _, :final code)) {
          unawaited(Clipboard.setData(ClipboardData(text: code)));
        }
      });
    });
