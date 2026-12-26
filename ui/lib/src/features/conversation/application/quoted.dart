import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../../shared/provider_utils.dart";
import "../../people/application/address_book.dart";
import "../../people/domain/app_profile.dart";
import "../../session/domain/session.dart";
import "timeline.dart";

part "quoted.g.dart";

/// The message [id] a draft from another device replies to, as this device
/// knows it (#465): in the chat, or looked up. It has no value until it is
/// found, and may never be. The homeserver may be asked for it, so only once.
@Riverpod(retry: noRetry)
Future<Event?> quoted(
  Ref ref,
  LoomSession session,
  String room,
  String id,
) async {
  final Profiles profiles = ref.watch(profilesProvider(session));
  final Event? loaded = ref.watch(
    timelineProvider(session, room).select(
      (events) => events.value?.where((e) => e.eventId == id).firstOrNull,
    ),
  );
  if (loaded != null) return profiles.event(loaded);
  final ReplyQuote? found = await session.quotedMessage(
    roomId: room,
    eventId: id,
  );
  return found == null
      ? null
      : profiles.event(
          Event(
            id: id,
            eventId: id,
            roomId: room,
            body: found.body ?? "…",
            time: .fromMillisecondsSinceEpoch(0),
            delivery: found.sender == session.userId() ? .sent : .received,
            sender: found.sender,
            senderName: found.senderName,
            media: found.media,
          ),
        );
}
