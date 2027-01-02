import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/widgets.dart";
import "package:hooks_riverpod/experimental/mutation.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";

import "../../shared/console.dart";
import "../composer/application/room_drafts.dart";
import "../composer/application/send.dart";
import "../conversation/domain/room_events.dart";
import "../media/data/media_thumbnail.dart";
import "../session/application/sync.dart";
import "../session/domain/session.dart";
import "../settings/application/control.dart";
import "chat_adapter.dart";
import "reaction_catalog.dart";

base class MatrixChatAdapter extends ChatAdapter {
  const new(this.session);
  final LoomSession session;

  /// Where messages are sent and acted on: the chats, or one thread.
  RoomMessages get messages => session;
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
      messages.paginateBack(roomId: room, count: 30);
  @override
  ChatDraft load(RoomDrafts cache, String room) => cache.read(room);

  // The account's copy waits on the session, which on a cold start is still
  // restoring long after the chat has opened from the cache.
  @override
  Future<void> newerDraft(RoomDrafts cache, String room) async {
    await cache.pull(session, room);
    // A draft that couldn't reach the account earlier gets another try.
    unawaited(syncDraft(cache, room).catchError((Object _) {}));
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

  // What has been sent, and says something that can be said again: not a
  // poll, a call, a room change or a message that is gone or unreadable.
  @override
  bool canForward(Event event) =>
      messages is Forwarding &&
      event.delivery != Delivery.queued &&
      event.delivery != Delivery.failed &&
      const {
        "text",
        "notice",
        "emote",
        "image",
        "video",
        "audio",
        "file",
        "sticker",
        "location",
      }.contains(event.kind);
  @override
  Future<void> forward(Event event, String toRoom) => (messages as Forwarding)
      .forward(roomId: event.roomId, itemId: event.id, toRoom: toRoom);

  // A thread is under an event the server has.
  @override
  bool canThread(Event event, RoomSummary? room) =>
      session is Threads && event.eventId != null && (room?.threads ?? true);
  @override
  ThreadAdapter? inThread(String root) => switch (session) {
    final Threads threads => _MatrixThread(
      session,
      root,
      threads.inThread(root),
    ),
    _ => null,
  };
  @override
  Future<String?> threadOf(String room, String event) async =>
      switch (session) {
        final Threads threads => await threads.threadOf(
          roomId: room,
          eventId: event,
        ),
        _ => null,
      };

  /// The root of the thread this is within, if it is.
  String? get thread => null;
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
      messages.react(roomId: event.roomId, itemId: event.id, key: emoji);
  @override
  Future<void> vote(Event event, List<String> answers) =>
      messages.vote(roomId: event.roomId, itemId: event.id, answers: answers);
  @override
  bool canPoll(RoomSummary? room) =>
      // Nothing sent to an on-device bridge's room arrives (#146).
      room != null && room.polls && !room.onOtherDevice;
  @override
  Future<void> poll(String room, PollDraft poll) =>
      messages.sendPoll(roomId: room, poll: poll);
  @override
  Future<void> endPoll(Event event) =>
      messages.endPoll(roomId: event.roomId, itemId: event.id);
  @override
  Future<void> retry(Event event, {String? reaction}) => reaction == null
      ? messages.retry(roomId: event.roomId, itemId: event.id)
      : messages.retryReaction(
          roomId: event.roomId,
          itemId: event.id,
          key: reaction,
        );
  @override
  Future<void> hide(Control prefs, Event event) =>
      messages.hideForMe(roomId: event.roomId, itemId: event.id);
  @override
  Future<void> remove(Event event) =>
      messages.redact(roomId: event.roomId, itemId: event.id);
  @override
  Future<bool> edit(
    MutationTarget ref,
    Event event,
    String plain,
    String markdown,
  ) => submitEdit(ref, session, event, markdown, to: messages);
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
        await messages.reply(
          roomId: room,
          itemId: reply.eventId ?? reply.id,
          body: markdown,
        );
        return null;
      } on Object {
        return "Reply not sent.";
      }
    }
    return await submitText(
          ref,
          session,
          room,
          markdown,
          to: messages,
          thread: thread,
        )
        ? null
        : "Send not confirmed. Check the conversation before trying again.";
  }

  @override
  Future<String?> location(String room, String body, String geo) async {
    await messages.sendLocation(roomId: room, body: body, geoUri: geo);
    return null;
  }

  @override
  String? mediaIssue(String room, Event? reply) =>
      reply != null && reply.roomId != room
      ? "Choose the original network to reply."
      : null;
  @override
  Future<String?> media(String room, ChatAttachment item, Event? reply) async {
    await messages.sendMedia(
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

/// A Matrix chat within one thread (#236).
final class _MatrixThread extends MatrixChatAdapter implements ThreadAdapter {
  const new(super.session, this.thread, this.messages);
  @override
  final String thread;
  @override
  final RoomMessages messages;

  // Threads do not nest.
  @override
  bool canThread(Event event, RoomSummary? room) => false;

  @override
  Stream<IList<Event>> timeline(String room) {
    final events = RoomEvents(session.userId(), room);
    return messages
        .timeline(roomId: room)
        .map((entries) => events(entries).lockUnsafe);
  }

  @override
  Future<void> markRead(String room, {required bool private}) =>
      messages.markRead(roomId: room, private: private);

  // A thread's draft stays on this device: the account holds one per room,
  // and that is the chat's.
  @override
  Future<void> newerDraft(RoomDrafts cache, String room) async {}
  @override
  Future<void> syncDraft(RoomDrafts cache, String room) async {}
}
