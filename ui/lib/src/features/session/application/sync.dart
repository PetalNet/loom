import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../../shared/provider_utils.dart";
import "../domain/session.dart";
import "account.dart";

part "sync.g.dart";

@Riverpod(retry: noRetry)
Stream<String> syncStatus(Ref ref, LoomSession session) {
  ref.retainSession(session);
  return session.startSync();
}

/// How many chats' history an explicit recovery has decrypted, of how many.
/// The core has no event for it, so this asks each second, and only while a
/// screen that shows it is in front.
@Riverpod(retry: noRetry)
Stream<List<int>?> historyProgress(Ref ref, LoomSession session) =>
    Stream<void>.periodic(
      const Duration(seconds: 1),
    ).asyncMap((_) => session.historyProgress());
