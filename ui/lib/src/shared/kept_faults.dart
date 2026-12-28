/// Faults written down on the device for the app to send later: see
/// fault_store.dart.
abstract interface class KeptFaults {
  /// What was written down and not yet sent, which is then deleted.
  Future<List<String>> take();

  /// Says whether reports are on to code that can't read the setting.
  Future<void> mark({required bool on});
}
