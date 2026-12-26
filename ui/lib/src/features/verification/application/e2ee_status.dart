import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart"
    show FutureProviderFamily, StreamProviderFamily;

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

/// Whether every message key of this device is in its key backup, as it
/// stands. What is not there yet is uploaded meanwhile, for a limited time:
/// nothing waits for it.
final StreamProviderFamily<KeyUpload, LoomSession> keyUploadProvider =
    StreamProvider.autoDispose.family<KeyUpload, LoomSession>(
      (_, session) => session.keyUpload(),
      retry: (_, _) => null,
    );

extension LatestKeyUpload on AsyncValue<KeyUpload> {
  /// Unfinished while it can't be told: that must not read as a yes.
  KeyUpload get latest => switch (this) {
    AsyncValue(hasError: true) => const KeyUpload(
      state: KeyUploadState.unfinished,
    ),
    AsyncValue(:final value?) => value,
    _ => const KeyUpload(state: KeyUploadState.uploading),
  };
}

/// This device's key backup and recovery, in words. The SDK's status only
/// knows of a backup this device uses. Whether the server still has that one,
/// or the account another, is known from the [KeyUpload], so without one that
/// says so neither does this.
extension E2eeWords on E2eeStatus {
  String words(KeyUpload upload) => "${backupWords(upload)} · $recoveryWords";

  /// That a backup is on doesn't mean that every key is in it: only [upload]
  /// says so.
  String backupWords(KeyUpload upload) => switch (backup) {
    // Asked of the server, and [backup] may be older or already off by now.
    _ when upload.state == KeyUploadState.gone =>
      "The key backup is gone from the server",
    _ when upload.state == KeyUploadState.replaced =>
      "Your account has another key backup, which this device doesn’t use",
    "Enabled" => switch (upload) {
      KeyUpload(state: KeyUploadState.done) => "Key backup is up to date",
      KeyUpload(state: KeyUploadState.off) =>
        "Key backup isn’t on for this device",
      KeyUpload(state: KeyUploadState.unchecked) =>
        "Key backup couldn’t be checked",
      KeyUpload(state: KeyUploadState.uploading, :final int left?) =>
        "Backing up message keys: $left to go",
      KeyUpload(state: KeyUploadState.uploading) =>
        "Checking that every message key is backed up…",
      KeyUpload(left: 1) => "1 message key isn’t backed up yet",
      KeyUpload(:final int left?) => "$left message keys aren’t backed up yet",
      _ => "Some message keys may not be backed up yet",
    },
    "Creating" ||
    "Enabling" ||
    "Resuming" ||
    "Downloading" => "Key backup is being turned on",
    "Disabling" => "Key backup is being turned off",
    _ => "Key backup isn’t on for this device",
  };

  String get recoveryWords => switch (recovery) {
    "Enabled" => "Recovery is set up",
    "Disabled" => "Recovery isn’t set up",
    "Incomplete" => "Recovery isn’t finished on this device",
    _ => "Recovery couldn’t be checked",
  };

  /// What signing out may do, or null when every key is known to be in the
  /// backup. A backup that isn't on is no exception, whether it was turned off
  /// or never on: this can't tell whether the account has encrypted chats.
  String? signOutRisk(KeyUpload upload) => switch (upload.state) {
    // [backup] isn't on, whatever was uploaded, so there's nothing to wait for.
    _ when backup != "Enabled" => riskNow,
    KeyUploadState.done => null,
    KeyUploadState.uploading || KeyUploadState.unfinished =>
      "If you sign out before that’s done, some messages may never be "
          "readable again.",
    KeyUploadState.off ||
    KeyUploadState.gone ||
    KeyUploadState.replaced ||
    KeyUploadState.unchecked => riskNow,
  };

  /// Also for when the status itself couldn't be had.
  static const riskNow =
      "If you sign out now, some messages may never be readable again.";
}
