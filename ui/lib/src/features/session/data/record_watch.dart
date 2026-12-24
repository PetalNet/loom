/// Follows the session record other tabs of the web app save (#255), for a tab
/// that has just opened its session from the record it read some time ago.
///
/// [listen] calls back for each record saved from now on. One saved between
/// that read and now was never heard of, so the record is read once more
/// after the listener is in place: in that order nothing falls between the
/// two. [adopt] ignores a record this tab already has.
void Function() followSavedRecord({
  required void Function() Function(void Function(String record) saved) listen,
  required Future<String?> Function() read,
  required Future<bool> Function(String record) adopt,
}) {
  final void Function() stop = listen((record) => adopt(record).ignore());
  read().then((record) async {
    if (record != null) await adopt(record);
  }).ignore();
  return stop;
}

/// Whether the saved record holds newer tokens than this tab has, which makes
/// the server's refusal of this tab's say nothing about the session: another
/// tab renewed it and goes on with it.
Future<bool> goesOnElsewhere({
  required Future<String?> Function() read,
  required Future<bool> Function(String record) adopt,
}) async {
  try {
    final String? record = await read();
    return record != null && await adopt(record);
  } on Object {
    return false;
  }
}
