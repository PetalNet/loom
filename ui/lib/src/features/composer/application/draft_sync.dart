import "dart:async";

import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show ProviderFamily;

import "../../../shared/storage.dart";
import "../../session/application/account.dart";
import "../../session/application/sync.dart";
import "../../session/domain/session.dart";
import "room_drafts.dart";

/// Keeps this device's drafts and the account's in step while the session is
/// open (#413): what a sync brings goes to the open chat, and what couldn't be
/// sent goes out once there is a connection again or this device is verified.
/// The stream has each room the account has a new draft for, or null for any.
final ProviderFamily<Stream<String?>, LoomSession> draftSyncProvider = Provider
    .autoDispose
    .family<Stream<String?>, LoomSession>((ref, session) {
      ref.retainSession(session);
      final drafts = RoomDrafts(
        ref.read(deviceSettingsProvider),
        session.userId(),
        session,
      );
      final news = StreamController<String?>.broadcast();
      void look(String? room) {
        unawaited(drafts.sync(session, room));
        news.add(room);
      }

      final StreamSubscription<String?> changes = session.draftChanges().listen(
        look,
        onError: (Object _) {},
      );
      ref
        ..listen(syncStatusProvider(session), fireImmediately: true, (
          before,
          now,
        ) {
          if (now.value == "synced" && before?.value != "synced") look(null);
        })
        ..onDispose(() {
          unawaited(changes.cancel());
          unawaited(news.close());
        });
      return news.stream;
    });
