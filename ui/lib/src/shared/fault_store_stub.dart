import "kept_faults.dart";

/// The web has no such files: see fault_store.dart.
class FaultStore implements KeptFaults {
  const new();

  @override
  Future<List<String>> take() async => const [];

  @override
  Future<void> mark({required bool on}) async {}
}
