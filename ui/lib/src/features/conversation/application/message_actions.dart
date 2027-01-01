import "package:flutter/foundation.dart";
import "package:hooks_riverpod/experimental/mutation.dart";
import "package:hooks_riverpod/hooks_riverpod.dart"
    show ProviderListenableSelect;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../media/data/save_attachment.dart";
import "../../networks/chat_adapter.dart";
import "../../networks/reaction_catalog.dart" show tapbacks;
import "../../networks/registry.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../../settings/application/preferences.dart";
import "../../settings/presentation/chat_preferences.dart";
import "chat.dart";
import "composer.dart";
import "derived.dart";
import "pins.dart";
import "timeline_view.dart";

part "message_actions.g.dart";

/// Reactions put on or taken off, keyed by (session, room, item, emoji).
final reactMessage = Mutation<void>();

/// Votes in a poll, keyed by (session, room, item).
final voteInPoll = Mutation<void>();

/// Polls ended for everyone, keyed by (session, room, item).
final endOpenPoll = Mutation<void>();

/// Retries of a failed send, keyed by (session, room, item, null), or of a
/// failed reaction, with its emoji last.
final retryMessage = Mutation<void>();

/// Deletes for everyone, keyed by (session, room, item).
final removeMessage = Mutation<void>();

/// Deletes on this account only, keyed by (session, room, item).
final hideMessage = Mutation<void>();

/// People put on the ignore list, keyed by (session, sender).
final ignoreSender = Mutation<void>();

/// Messages pinned or unpinned for everyone, keyed by (session, room, item).
final pinMessage = Mutation<void>();

/// Attachments saved to disk, keyed by (session, source).
final saveMedia = Mutation<void>();

/// What can be done to a message in the open chat. Each runs as a mutation
/// of that message alone, and a failure shows above the message bar.
@Riverpod(dependencies: [currentChat, chatRoute, Composer])
class MessageActions extends _$MessageActions {
  /// Favorite reactions sent and not yet in the timeline, so a third tap
  /// doesn't take one off again.
  final _favorites = <(String, String, String)>{};

  @override
  void build() {
    final LoomSession session = ref.watch(currentSessionProvider);
    final (String id, ThreadRef? thread) = ref.watch(
      currentChatProvider.select((c) => (c.person.id, c.thread)),
    );
    ref.listen(timelineListProvider(session, id, thread: thread), (_, list) {
      if (_favorites.isEmpty) return;
      for (final e in list) {
        for (final String key in e.myReactions.keys) {
          _favorites.remove((e.roomId, e.id, key));
        }
      }
    });
  }

  LoomSession get _session => ref.read(currentSessionProvider);
  ChatAdapter chat(String room) => ref
      .read(networkRegistryProvider(_session))
      .chatIn(room, ref.read(currentChatProvider).thread?.root);

  Network network(String room) => networkIn(
    ref.read(currentChatProvider).person,
    ref.read(chatRouteProvider),
    room,
  );

  bool carries(String room, bool Function(RoomSummary) feature) =>
      ref.read(roomMapProvider(_session)).carries(room, feature);
  bool reacts(Event e) =>
      chat(e.roomId).canReact(e) && carries(e.roomId, (r) => r.reactions);
  bool replies(Event e) =>
      chat(e.roomId).canReply(e) && carries(e.roomId, (r) => r.replies);

  /// A thread can be started or answered under [e] from here.
  bool threads(Event e) =>
      chat(e.roomId)
          .canThread(e, ref.read(roomMapProvider(_session)).value?[e.roomId]);

  /// Runs [action], and says [failed] above the message bar when it fails.
  Future<bool> _run(
    Mutation<void> mutation,
    String failed,
    Future<void> Function() action,
  ) async {
    try {
      await mutation.run(ref, (_) => action());
      return true;
    } on Object {
      if (ref.mounted) ref.read(composerProvider.notifier).report(failed);
      return false;
    }
  }

  void _tick() => ref.read(preferencesProvider.notifier).tick();

  /// Puts [emoji] on [e], or takes it off.
  Future<void> react(Event e, String emoji) async {
    final bool sent = await sendReaction(e, emoji);
    if (!sent) _favorites.remove((e.roomId, e.id, emoji));
  }

  /// Returns whether the SDK accepted the reaction so the prompt can
  /// lock immediately, before the next timeline snapshot.
  Future<bool> sendReaction(Event e, String emoji) {
    _tick();
    return _run(
      reactMessage((_session, e.roomId, e.id, emoji)),
      "Reaction not confirmed.",
      () => chat(e.roomId).react(e, emoji),
    );
  }

  /// Votes for [answers] in the poll [e]; none takes the vote back (#237).
  Future<void> vote(Event e, List<String> answers) async {
    _tick();
    await _run(
      voteInPoll((_session, e.roomId, e.id)),
      "Vote not sent.",
      () => chat(e.roomId).vote(e, answers),
    );
  }

  /// Whether [e] is a poll still open on a network that lets it be ended.
  bool canEndPoll(Event e) =>
      chat(e.roomId)
          .canEndPoll(e, ref.read(roomMapProvider(_session)).value?[e.roomId]);

  Future<void> endPoll(Event e) => _run(
    endOpenPoll((_session, e.roomId, e.id)),
    "Poll not ended.",
    () => chat(e.roomId).endPoll(e),
  );

  /// Sends [e] again, or the [reaction] of yours on it that failed.
  Future<void> retry(Event e, {String? reaction}) async {
    if (!chat(e.roomId).canRetry) return;
    _tick();
    await _run(
      retryMessage((_session, e.roomId, e.id, reaction)),
      "Retry failed.",
      () => chat(e.roomId).retry(e, reaction: reaction),
    );
  }

  Future<void> remove(Event e) => _run(
    removeMessage((_session, e.roomId, e.id)),
    "Delete not confirmed.",
    () => chat(e.roomId).remove(e),
  );

  Future<void> hide(Event e) async {
    final (String, String) key = (e.roomId, e.id);
    final LoomSession session = ref.read(currentSessionProvider);
    final (:Contact person, room: _, :ThreadRef? thread) = ref.read(
      currentChatProvider,
    );
    final TimelineView view = ref.read(
      timelineViewProvider(session, person.id, thread: thread).notifier,
    )..hide(key);
    final bool hidden = await _run(
      hideMessage((session, e.roomId, e.id)),
      "Could not delete this message for you.",
      () => chat(e.roomId).hide(ref.read(controlProvider(session)), e),
    );
    if (!hidden && ref.mounted) view.hide(key, hidden: false);
  }

  Future<void> ignore(Event e) => _run(
    ignoreSender((_session, e.sender)),
    "Could not ignore this person.",
    () => chat(e.roomId).ignore(e),
  );

  /// Whether [e] is pinned in its room, or null where this account cannot
  /// change that: the room has no pins to give, its power level does not
  /// allow it, or the message has not reached the server yet.
  bool? pinned(Event e) {
    final RoomPins? pins = ref
        .read(roomPinsProvider((_session, e.roomId)))
        .value;
    final String? id = e.eventId;
    if (pins == null || !pins.canPin || id == null) return null;
    return pins.messages.any((m) => m.eventId == id);
  }

  Future<void> pin(Event e, {required bool on}) => _run(
    pinMessage((_session, e.roomId, e.id)),
    on ? "Could not pin this message." : "Could not unpin this message.",
    () => chat(e.roomId).pin(e, on: on),
  );

  /// Saves a file attachment's original bytes where the user picks (#92).
  Future<void> download(MediaInfo media) async {
    ref.read(composerProvider.notifier).report(null);
    // Only the name: a bridged file name may carry a path.
    final String name = media.filename
        .split(RegExp(r"[/\\]"))
        .last
        .replaceAll(RegExp(r"[\x00-\x1f\x7f]"), "")
        .trim();
    final LoomSession session = _session;
    await _run(
      saveMedia((session, media.source)),
      "File not downloaded.",
      () async => await saveAttachment(
        bytes: Uint8List.fromList(
          await session.mediaBytes(source: media.source),
        ),
        filename: switch (name) {
          "" || "." || ".." => "attachment",
          _ => name,
        },
        mimeType: media.mimetype ?? "application/octet-stream",
      ),
    );
  }

  /// Sends your favorite reaction to [e]. Returns false when its network
  /// can't take it, so another has to be picked.
  Future<bool> favorite(Event e) async {
    if (!reacts(e) ||
        e.delivery == Delivery.queued ||
        e.delivery == Delivery.system) {
      return true;
    }
    final String emoji = reactionsFor(
      ref.read(controlProvider(_session)),
      roomScope(e.roomId),
    ).favorite;
    if (emoji.isEmpty) return true;
    final Set<String> mine = {
      ...e.myReactions.keys,
      ...e.tapbacks.keys,
      for (final entry in e.reactions.entries)
        if (entry.value.contains(_session.userId())) entry.key,
    };
    final (String, String, String) token = (e.roomId, e.id, emoji);
    if (mine.any((key) => (tapbacks[key] ?? key) == emoji) ||
        _favorites.contains(token)) {
      return true;
    }
    final Network service = network(e.roomId);
    final ChatAdapter adapter = chat(e.roomId);
    if (!(adapter.reactions(service)?.contains(emoji) ?? true) ||
        (!adapter.multipleReactions(service) && mine.isNotEmpty)) {
      return false;
    }
    _favorites.add(token);
    await react(e, emoji);
    return true;
  }
}
