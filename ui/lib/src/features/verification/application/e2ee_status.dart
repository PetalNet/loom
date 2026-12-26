import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show FutureProviderFamily;

import "../../session/domain/session.dart";

/// What the SDK says of this device's verification, key backup and recovery:
/// one answer for the Settings list and the Security page behind it, so they
/// never disagree. It is asked again when the Security page opens and when
/// the verification page closes. A failure is shown, not retried unseen.
final FutureProviderFamily<E2eeStatus, LoomSession> e2eeStatusProvider =
    FutureProvider.autoDispose.family<E2eeStatus, LoomSession>(
      (_, session) => session.e2EeStatus(),
      retry: (_, _) => null,
    );
