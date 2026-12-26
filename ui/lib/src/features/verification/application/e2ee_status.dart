import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show FutureProviderFamily;

import "../../session/domain/session.dart";

/// What the SDK says of this device's verification, key backup and recovery:
/// one answer for the Settings list and the Security page behind it, so they
/// never disagree. It is asked again when the Security page opens, when the
/// verification page closes and before signing out. A failure is shown, not retried unseen.
final FutureProviderFamily<E2eeStatus, LoomSession> e2eeStatusProvider =
    FutureProvider.autoDispose.family<E2eeStatus, LoomSession>(
      (_, session) => session.e2EeStatus(),
      retry: (_, _) => null,
    );

extension LatestE2eeStatus on AsyncValue<E2eeStatus> {
  /// What the latest check answered. Null while it is out and when it failed:
  /// an earlier answer may no longer be true.
  E2eeStatus? get latest => isLoading || hasError ? null : value;
}

extension E2eeWords on E2eeStatus {
  /// The key backup and recovery of this device, in words. The SDK only knows
  /// of a backup this device uses: whether the account has another it can't
  /// say, so neither does this.
  String get words {
    final String keys = switch (backup) {
      "Enabled" => "Key backup is on",
      "Creating" ||
      "Enabling" ||
      "Resuming" ||
      "Downloading" => "Key backup is being turned on",
      "Disabling" => "Key backup is being turned off",
      _ => "Key backup isn’t on for this device",
    };
    final String key = switch (recovery) {
      "Enabled" => "Recovery is set up",
      "Disabled" => "Recovery isn’t set up",
      "Incomplete" => "Recovery isn’t finished on this device",
      _ => "Recovery couldn’t be checked",
    };
    return "$keys · $key";
  }
}
