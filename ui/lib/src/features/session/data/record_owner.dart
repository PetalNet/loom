import "dart:convert";

// The generated FRB binding lives in the sibling package, as in
// live_session.dart.
// ignore: implementation_imports
import "package:loom_spike/src/rust/api/loom.dart" as rust;

/// Whose the saved session record is. Another tab, or a push, can have a
/// session open that a later sign-in has replaced: it must neither write its
/// own record over the new one, nor remove that or the store it names. The user
/// alone does not tell them apart.
rust.SavedAs recordOwner(String record) {
  final map = jsonDecode(record) as Map<String, Object?>;
  return rust.SavedAs(
    user: map["user_id"]! as String,
    device: map["device_id"]! as String,
    // As the core reads one from before each sign-in had a store of its own.
    store: map["store"] as String? ?? "store",
  );
}

/// Whether [record] may take the place of [saved]: only that of the same
/// sign-in, with its tokens renewed.
bool renews(String? saved, String record) =>
    saved != null && recordOwner(saved) == recordOwner(record);

/// The web's databases to delete when the session [own] is signed out, of the
/// [present] ones. [saved] is the record that is there now, if any.
///
/// While it is another sign-in's, only [own]'s go. Without a record, one that
/// a sign-in made within the last hour stays as well: another tab may be about
/// to save the record that names it.
Set<String> databasesToDelete({
  required rust.SavedAs own,
  required String? saved,
  required Iterable<String> present,
  required DateTime now,
}) {
  final store = RegExp(r"^(loom-([0-9]+))(::.*)?$");
  final bool replaced = saved != null && recordOwner(saved) != own;
  bool goes(String name) {
    final RegExpMatch? match = store.firstMatch(name);
    if (match == null) return false;
    if (match[1] == own.store) return true;
    if (replaced) return false;
    if (saved != null) return true;
    final int? made = int.tryParse(match[2]!);
    return made != null &&
        now.millisecondsSinceEpoch - made > Duration.millisecondsPerHour;
  }

  return {
    // A browser that can't list them still deletes this session's own.
    if (store.hasMatch(own.store))
      for (final suffix in [
        "",
        "::matrix-sdk-state",
        "::matrix-sdk-crypto",
        "::matrix-sdk-crypto-meta",
        "::event_cache",
        "::media",
      ])
        "${own.store}$suffix",
    ...present.where(goes),
  };
}
