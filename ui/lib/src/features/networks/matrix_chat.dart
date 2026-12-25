import "dart:async";

import "package:flutter/widgets.dart";
import "package:hooks_riverpod/experimental/mutation.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";

import "../../shared/console.dart";
import "../composer/application/room_drafts.dart";
import "../composer/application/send.dart";
import "../media/data/media_thumbnail.dart";
import "../session/application/sync.dart";
import "../session/domain/session.dart";
import "../settings/application/control.dart";
import "chat_adapter.dart";
import "reaction_catalog.dart";

final class MatrixChatAdapter extends ChatAdapter {
  const new(this.session);
  final LoomSession session;
  @override
  void reportReadError(
    String name,
    String? mime,
    Object error,
    StackTrace stack,
  ) {
    consoleError("Attachment not read: $name ($mime)\n$error\n$stack");
  }

  @override
  bool get readOnly => false;
  @override
  bool get members => true;
  @override
  bool get linkPreviews => true;
  @override
  bool get canRetry => true;
  @override
  bool nativeVoice(Network service) => service == Network.matrix;
  @override
  bool showBadge(Network service) => service != Network.matrix;
  @override
  String removalNotice(Network service) => service == Network.matrix
      ? "Removed for everyone in this chat"
      : "Also removed on ${service.label} for everyone";
  @override
  String get draftOwner => session.userId();
  @override
  Widget? visibility(String room) => null;
  @override
  VoidCallback listenConnection(Ref ref, ValueChanged<Link> report) {
    final ProviderSubscription<AsyncValue<String>> sub = ref.listen(
      syncStatusProvider(session),
      (_, sync) {
        if (sync.value == reconnecting) {
          report(.reconnecting);
        } else if (sync.hasError ||
            sync.value == "terminated" ||
            (sync.value?.startsWith("error") ?? false)) {
          report(.offline);
        } else if (!sync.isLoading) {
          report(.connected);
        }
      },
      fireImmediately: true,
    );
    return sub.close;
  }

  @override
  Future<bool> older(String room) =>
      session.paginateBack(roomId: room, count: 30);
  @override
  ChatDraft load(RoomDrafts cache, String room, {bool orAside = false}) =>
      cache.read(room);

  // The account's copy waits on the session, which on a cold start is still
  // restoring long after the chat has opened from the cache.
  @override
  Future<ChatDraft?> newerDraft(RoomDrafts cache, String room) async {
    final ({Event? reply, String text}) shown = cache.read(room);
    final ({Event? reply, String text}) draft = await cache.pull(session, room);
    // A draft that couldn't reach the account earlier gets another try.
    unawaited(syncDraft(cache, room).catchError((Object _) {}));
    return draft.text == shown.text &&
            draft.reply?.eventId == shown.reply?.eventId
        ? null
        : draft;
  }

  @override
  Future<void> save(RoomDrafts cache, String room, ChatDraft draft) async {
    cache.write(room, draft.text, draft.reply);
  }

  @override
  Future<void> syncDraft(RoomDrafts cache, String room) =>
      cache.push(session, room);

  @override
  bool canReply(Event event) => true;
  @override
  bool canChange(Event event, {required bool unsend}) => true;
  @override
  bool canReact(Event event) => true;

  // A thread is under an event the server has.
  @override
  bool canThread(Event event, RoomSummary? room) =>
      event.eventId != null && (room?.threads ?? true);
  @override
  bool canIgnore(Event event, Network service) =>
      service == Network.matrix &&
      event.delivery == Delivery.received &&
      event.sender != null &&
      event.sender != session.userId();
  @override
  Future<void> ignore(Event event) =>
      session.setIgnored(userId: event.sender!, on: true);
  @override
  Future<void> pin(Event event, {required bool on}) => switch (session) {
    final RoomControl control => control.setPinned(
      roomId: event.roomId,
      eventId: event.eventId!,
      on: on,
    ),
    _ => super.pin(event, on: on),
  };
  @override
  List<String>? reactions(Network service) =>
      reactionCatalog(service)?.values.toList();
  @override
  bool multipleReactions(Network service) => service == Network.matrix;
  @override
  Future<void> react(Event event, String emoji) =>
      session.react(roomId: event.roomId, itemId: event.id, key: emoji);
  @override
  Future<void> vote(Event event, List<String> answers) =>
      session.vote(roomId: event.roomId, itemId: event.id, answers: answers);
  @override
  bool canPoll(RoomSummary? room) =>
      // Nothing sent to an on-device bridge's room arrives (#146).
      room != null && room.polls && !room.localBridge;
  @override
  Future<void> poll(String room, PollDraft poll) =>
      session.sendPoll(roomId: room, poll: poll);
  @override
  Future<void> endPoll(Event event) =>
      session.endPoll(roomId: event.roomId, itemId: event.id);
  @override
  Future<void> retry(Event event, {String? reaction}) => reaction == null
      ? session.retry(roomId: event.roomId, itemId: event.id)
      : session.retryReaction(
          roomId: event.roomId,
          itemId: event.id,
          key: reaction,
        );
  @override
  Future<void> hide(Control prefs, Event event) =>
      session.hideForMe(roomId: event.roomId, itemId: event.id);
  @override
  Future<void> remove(Event event) =>
      session.redact(roomId: event.roomId, itemId: event.id);
  @override
  Future<bool> edit(
    MutationTarget ref,
    Event event,
    String plain,
    String markdown,
  ) => submitEdit(ref, session, event, markdown);
  @override
  Future<String?> send(
    MutationTarget ref,
    String room,
    String plain,
    String markdown,
    Event? reply,
  ) async {
    if (reply != null) {
      if (reply.roomId != room) return "Choose the original network to reply.";
      try {
        await session.reply(
          roomId: room,
          itemId: reply.eventId ?? reply.id,
          body: markdown,
        );
        return null;
      } on Object {
        return "Reply not sent.";
      }
    }
    return await submitText(ref, session, room, markdown)
        ? null
        : "Send not confirmed. Check the conversation before trying again.";
  }

  @override
  Future<String?> location(String room, String body, String geo) async {
    await session.sendLocation(roomId: room, body: body, geoUri: geo);
    return null;
  }

  @override
  String? mediaIssue(String room, Event? reply) =>
      reply != null && reply.roomId != room
      ? "Choose the original network to reply."
      : null;
  @override
  Future<String?> media(String room, ChatAttachment item, Event? reply) async {
    await session.sendMedia(
      roomId: room,
      bytes: item.bytes,
      filename: item.name,
      mimetype: item.mime,
      caption: item.caption.isEmpty ? null : item.caption,
      width: item.width,
      height: item.height,
      durationMs: item.durationMs,
      waveform: item.voice ? item.waveform : null,
      // A poster or small copy other clients show before downloading the
      // file, which they cannot ask the server for in an encrypted room.
      thumbnail: await mediaThumbnail(
        item.bytes,
        item.mime,
        item.name,
        width: item.width,
        height: item.height,
      ),
      replyTo: reply?.eventId ?? reply?.id,
    );
    return null;
  }
}
