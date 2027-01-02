import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/gestures.dart" show kDoubleTapTimeout;
import "package:hooks_riverpod/hooks_riverpod.dart"
    show ProviderListenableSelect, ProviderSubscription;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../../app/screens.dart" as screens;
import "../../../app/theme.dart";
import "../../../components/avatar.dart";
import "../../../components/confirm_dialog.dart";
import "../../../components/photo.dart";
import "../../../shared/shown_id.dart";
import "../../media/application/arrival.dart";
import "../../media/application/viewable.dart";
import "../../networks/chat_adapter.dart";
import "../../networks/reaction_catalog.dart" show tapbacks;
import "../../networks/registry.dart";
import "../../people/application/address_book.dart";
import "../../people/application/ignored.dart";
import "../../people/application/room_admin.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../../settings/application/preferences.dart";
import "../../settings/presentation/chat_preferences.dart";
import "../../shares/application/feed.dart";
import "../application/chat.dart";
import "../application/composer.dart";
import "../application/derived.dart";
import "../application/gallery.dart";
import "../application/message_actions.dart";
import "../application/message_selection.dart";
import "../domain/sender_label.dart";
import "chat_controls.dart";
import "chat_history.dart";
import "forward_picker.dart";
import "message_content.dart";
import "message_menu.dart";
import "reaction_people.dart";
import "select_text.dart";
import "sender_face.dart";

part "message_dialogs.g.dart";

/// Where [c]'s widget is on screen.
Rect _onScreen(BuildContext c) {
  final box = c.findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// What a message opens over the chat: its menu, the reaction picker, the
/// lightbox. They belong to the page, not to the row, which may scroll away
/// or be replaced by a newer one while they are up.
@Riverpod(
  dependencies: [
    currentChat,
    chatRoute,
    chatControls,
    shownTimeline,
    ChatHistory,
    Composer,
    MessageActions,
    MessageSelection,
  ],
)
class MessageDialogs extends _$MessageDialogs {
  @override
  void build() {
    ref.onDispose(() {
      _tapTimeout?.cancel();
      _tapTarget = null;
    });
    // Kept loaded for the message menu, which opens without waiting.
    final LoomSession session = ref.watch(currentSessionProvider);
    final IList<String> rooms = ref.watch(
      currentChatProvider.select(
        (c) => IList(c.person.routes.map((r) => r.roomId)),
      ),
    );
    for (final room in rooms) {
      ref.listen(roomPowersProvider((session, room)), (_, _) {});
    }
  }

  LoomSession get _session => ref.read(currentSessionProvider);
  Contact get _person => ref.read(currentChatProvider).person;
  Composer get _composer => ref.read(composerProvider.notifier);
  MessageActions get _actions => ref.read(messageActionsProvider.notifier);

  /// The chat's page while it is open.
  BuildContext? get _page =>
      ref.mounted ? ref.read(chatControlsProvider).page.currentContext : null;

  /// A double tap on [e]: your favorite reaction, or the picker where its
  /// network can't take that one.
  Future<void> _favorite(Event e) async {
    if (!await _actions.favorite(e) && ref.mounted) openEmoji(e);
  }

  (String, String)? _tapTarget;
  Timer? _tapTimeout;

  /// A click on a bubble retries a failed send, and a second one in quick
  /// succession sends your favorite reaction. One click alone changes
  /// nothing on screen (#400): times come from a sideways swipe.
  void tap(Event e) {
    if (e.delivery == Delivery.failed && e.rejected == null) {
      unawaited(_actions.retry(e));
      return;
    }
    final (String, String) key = (e.roomId, e.id);
    // Only clicks which already won the tap gesture compete for a favorite.
    // Keep the original single-tap behavior, link handling and desktop selection.
    _tapTimeout?.cancel();
    if (_tapTarget == key) {
      _tapTarget = null;
      unawaited(_favorite(e));
    } else {
      _tapTarget = key;
      _tapTimeout = Timer(kDoubleTapTimeout, () => _tapTarget = null);
    }
  }

  /// Opens the emoji picker to react to [e]: its network's own choices where
  /// it has them, else every emoji, beside [at] on a computer.
  void openEmoji(Event e, {Rect? at}) {
    final BuildContext? context = _page;
    if (context == null) return;

    final List<String>? choices = _actions
        .chat(e.roomId)
        .reactions(_actions.network(e.roomId));
    if (choices != null) {
      if (_actions.reacts(e)) unawaited(_reactionPicker(e, choices));
      return;
    }
    _composer.openEmoji(e, popover: context.canHover, at: at);
  }

  Future<void> _reactionPicker(Event e, List<String> choices) async {
    final BuildContext? context = _page;
    if (context == null) return;

    final String? choice = await showDialog<String>(
      context: context,
      builder: (c) => Dialog(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Wrap(
            children: [
              for (final emoji in choices)
                TextButton(
                  onPressed: () => Navigator.pop(c, emoji),
                  child: Text(
                    emoji,
                    style: const TextStyle(
                      fontFamily: emojiFamily,
                      fontSize: 24,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (choice != null && ref.mounted) await _actions.react(e, choice);
  }

  /// What this account may delete for everyone, of its own and of others'.
  ({bool own, bool others}) _powers(Event e) {
    final RoomPowers? powers = ref
        .read(roomPowersProvider((_session, e.roomId)))
        .value;
    return (
      own:
          _actions.chat(e.roomId).canChange(e, unsend: true) &&
          _actions.carries(e.roomId, (r) => r.deletes) &&
          (powers?.canDeleteOwn ?? true),
      // Only where the room gives this account the power, which the core
      // never says of a bridge's room. Not by the network the inbox lists the
      // room under: a member's own profile can sway that, and would take the
      // delete away.
      others: powers?.canDeleteOthers ?? false,
    );
  }

  /// Whether every one of [events] can be forwarded.
  bool canForward(List<Event> events) =>
      events.isNotEmpty &&
      events.every((e) => _actions.chat(e.roomId).canForward(e));

  /// Picks chats and sends [events] to them. True once they are all sent.
  // The viewer's own page, which the picker goes over.
  // ignore: riverpod_lint/avoid_build_context_in_providers
  Future<bool> forward(List<Event> events, {BuildContext? over}) async {
    final BuildContext? context = over ?? _page;
    if (context == null || !canForward(events)) return false;
    // Held from here: a send goes on if the chat is left meanwhile.
    final Map<String, ChatAdapter> from = {
      for (final e in events) e.roomId: _actions.chat(e.roomId),
    };
    final Composer composer = _composer;
    return await showForwardPicker(
      context,
      events: events,
      send: (e, to) => from[e.roomId]!.forward(e, to),
      // Said in this chat, for a picker closed before it could say it.
      failedUnseen: (message) {
        if (ref.mounted) composer.report(message);
      },
    );
  }

  /// The words of [events] to put on the clipboard, naming who said what
  /// where more than one did. Empty where there are none.
  String copyText(List<Event> events) {
    String words(Event e) => switch (e.media) {
      final MediaInfo media => media.caption?.trim() ?? "",
      // A sticker's body is only its alt text.
      null => e.kind == "utd" ? "" : e.body,
    };
    String who(Event e) =>
        e.delivery == Delivery.received ? eventSenderLabel(e) : "Me";
    final List<Event> said = [
      for (final e in events)
        if (words(e).isNotEmpty) e,
    ];
    final bool several = {for (final e in said) who(e)}.length > 1;
    return [
      for (final e in said)
        if (several) "${who(e)}: ${words(e)}" else words(e),
    ].join("\n");
  }

  /// Which deletes all of [events] allow: `mine`, your own for everyone and
  /// others' for you, and `everyone`, all of them for everyone, which needs
  /// the power over another person's among them.
  ({bool mine, bool everyone}) deletable(List<Event> events) {
    bool own(Event e) => e.delivery != Delivery.received;
    return (
      mine: events.isNotEmpty && events.every((e) => !own(e) || _powers(e).own),
      everyone:
          !events.every(own) &&
          events.every((e) => own(e) ? _powers(e).own : _powers(e).others),
    );
  }

  /// Asks, then deletes [events] as [deletable] says. True once confirmed; a
  /// delete that fails is reported above the message bar.
  Future<bool> deleteAll(List<Event> events, {bool everyone = false}) async {
    final BuildContext? context = _page;
    if (context == null || events.isEmpty) return false;
    final List<Event> removed = [
      for (final e in events)
        if (everyone || e.delivery != Delivery.received) e,
    ];
    final int hidden = events.length - removed.length;
    final Network net = _actions.network(events.first.roomId);
    final String note = switch ((removed.length, hidden)) {
      (_, 0) when everyone =>
        "Deleted for everyone in this room. This can't be undone.",
      (_, 0) => _actions.chat(events.first.roomId).removalNotice(net),
      (0, _) => "Removed only for you. Others still see them.",
      (final int all, final int me) =>
        "Your $all are deleted for everyone. The other $me are removed only "
            "for you.",
    };
    final bool ok = await context.confirm(
      title: events.length == 1
          ? "Delete this message?"
          : "Delete ${events.length} messages?",
      action: "Delete",
      icon: Symbols.delete_rounded,
      network: net,
      note: note,
    );
    if (!ok || !ref.mounted) return false;
    final MessageActions actions = _actions;
    await Future.wait([
      for (final e in events)
        if (removed.contains(e)) actions.remove(e) else actions.hide(e),
    ]);
    return true;
  }

  /// Long-press on a bubble: the locked menu (longpress3). A mouse gets a
  /// context menu beside [at]. Delete asks first with the locked confirm
  /// dialog (confirm2, L1). [from] is where the bubble is on screen.
  Future<void> openMenu(Event e, {required Rect from, Rect? at}) async {
    final BuildContext? context = _page;
    if (context == null) return;

    ref.read(preferencesProvider.notifier).tick();
    final own = e.delivery != Delivery.received;
    final ChatAdapter adapter = _actions.chat(e.roomId);
    final List<String>? choices = adapter.reactions(_actions.network(e.roomId));
    final List<String> quick = reactionsFor(
      ref.read(controlProvider(_session)),
      roomScope(e.roomId),
    ).quick;
    // What the room's power levels let this account change (#245). Read
    // again behind the menu, so a role given or taken shows next time.
    final (LoomSession, String) key = (_session, e.roomId);
    final RoomPowers? powers = ref.read(roomPowersProvider(key)).value;
    ref.invalidate(roomPowersProvider(key));
    final AddressBook book = ref.read(addressBookProvider(_session));
    final savedKey = "gallerySaved/${galleryKey(e)}";
    final saved = book.store.get(savedKey) == true;
    final MessageChoice? picked = await showMessageMenu(
      context,
      event: e,
      own: own,
      from: from,
      at: at,
      reactions: _actions.reacts(e),
      reply: _actions.replies(e),
      thread: _actions.threads(e),
      // An edit would send its "* Name" line back as ordinary text, and
      // a poll's question back as a message that replaces the poll.
      edit:
          e.kind != "emote" &&
          // By its kind: a poll from an older offline cache has no answers.
          e.kind != "poll" &&
          e.kind != "location" &&
          adapter.canChange(e, unsend: false) &&
          _actions.carries(e.roomId, (r) => r.edits) &&
          (powers?.canEdit ?? true),
      delete: _powers(e).own,
      // A moderator's delete, for everyone.
      deleteOther: e.delivery == Delivery.received && _powers(e).others,
      forward: adapter.canForward(e),
      select: selectable(e),
      endPoll:
          _actions.canEndPoll(e) && (own || (powers?.canDeleteOthers ?? false)),
      ignore: adapter.canIgnore(e, _actions.network(e.roomId)),
      pinned: _actions.pinned(e),
      inGallery: e.eventId != null && book.agentChats.contains(e.roomId)
          ? saved
          : null,
      save: isAudio(e),
      moreReactions: choices == null,
      shortcuts: choices == null
          ? quick
          : {...quick.where(choices.contains), ...choices}.toList(),
    );
    if (!context.mounted || !ref.mounted) return;
    switch (picked) {
      case null || MessageAction.copy:
        return;
      case MessageAction.reply:
        _composer.startReply(e);
      case MessageAction.thread:
        ref.read(chatHistoryProvider.notifier).openThreadOf(e);
      case MessageAction.hide:
        await _actions.hide(e);
      case MessageAction.ignore:
        if (!await context.confirmIgnore(eventSenderLabel(e))) return;
        if (ref.mounted) await _actions.ignore(e);
      case MessageAction.pin || MessageAction.unpin:
        await _actions.pin(e, on: picked == MessageAction.pin);
      case MessageAction.gallery:
        book.store.put(savedKey, saved ? null : true);
        await book.commit();
      case MessageAction.save:
        await _actions.download(e.media!);
      case MessageAction.selectLong:
        await context.openPage<void>(
          SelectTextPage(
            body: e.body,
            sender: own ? "You" : _person.name,
            time: e.written ?? e.time,
          ),
        );
      case MessageAction.info:
        await showMessageInfo(context, e);
      case MessageAction.forward:
        await forward([e]);
      case MessageAction.select:
        ref.read(messageSelectionProvider.notifier).toggle([e]);
      case MessageAction.moreReactions:
        openEmoji(e, at: from);
      case MessageAction.edit:
        _composer.edit(e);
      case MessageAction.endPoll:
        final bool ok = await context.confirm(
          title: "End this poll?",
          action: "End poll",
          icon: Symbols.ballot_rounded,
          network: _actions.network(e.roomId),
          note:
              "Everyone sees the final result, and nobody can vote after "
              "this. This can't be undone.",
        );
        if (!ok || !ref.mounted) return;
        await _actions.endPoll(e);
      case MessageAction.delete:
        final Network net = _actions.network(e.roomId);
        final bool ok = await context.confirm(
          title: own
              ? "Delete this message?"
              : "Delete ${switch (e.sender) {
                  final String id => shownId(id),
                  null => "this person",
                }}'s message?",
          action: "Delete",
          icon: Symbols.delete_rounded,
          subject: Align(
            alignment: own ? Alignment.centerRight : Alignment.centerLeft,
            child: PlainBubble(
              liftedText(e),
              own: own,
              html: e.html,
              room: e.roomId,
              mention: e.mentionsMe,
              emoji: isEmojiOnly(e),
            ),
          ),
          network: net,
          note: own
              ? adapter.removalNotice(net)
              : "Deleted for everyone in this room. This can't be undone.",
        );
        if (!ok || !ref.mounted) return;
        await _actions.remove(e);
      case ReactWith(:final key):
        await _actions.react(e, key);
    }
  }

  /// Lightbox A over the chat's photos, oldest first (stock2, 8).
  Future<void> openLightbox(Event at) async {
    final BuildContext? context = _page;
    if (context == null) return;
    final LoomSession session = _session;
    final Contact p = _person;
    final Endpoint route = ref.read(chatRouteProvider);
    final List<Event> photos = [
      for (final e in ref.read(shownTimelineProvider).events)
        if (e.kind != "sticker" && isViewable(e)) e,
    ];
    final List<RoomSummary>? rooms = ref
        .read(unifiedRoomsProvider(session))
        .value
        ?.unlock;
    // Groups name and show the actual sender, as their bubbles do.
    final ISet<String> groups = ref
        .read(addressBookProvider(session))
        .groupRooms;
    final bool group = p.routes.any((r) => groups.contains(r.roomId));
    await screens.openLightbox(
      context,
      items: photos.isEmpty ? [at] : photos,
      at: at,
      sender: (e) => e.delivery != Delivery.received
          ? "You"
          : group
          ? eventSenderLabel(e)
          : p.name,
      // Your own photos show your account photo.
      avatar: (e) => e.delivery == Delivery.received
          ? group
                ? SizedBox.square(
                    dimension: 32,
                    child: FittedBox(
                      child: SenderFace(
                        userId: e.sender,
                        name: eventSenderLabel(e),
                        avatar: e.senderAvatar,
                      ),
                    ),
                  )
                : Avatar(p, size: 32, badges: false)
          : const AccountPhoto(size: 32),
      arrival: (e) => arrivalOf(e, networkIn(p, route, e.roomId), rooms),
      reacts: _actions.reacts,
      replies: _actions.replies,
      onReply: (e) {
        if (!ref.mounted) return;
        _composer.startReply(e);
      },
      onReact: (e) {
        if (!ref.mounted) return;
        openEmoji(e);
      },
    );
  }

  /// The viewer's pages for [at]: reels and posts swipe on into each other,
  /// and a story stands alone.
  ShareFeed _shares(Event at) {
    final bool alone = !inFeed(at);
    final IList<Event> events = ref.read(shownTimelineProvider).events;
    final ChatHistoryState history = ref.read(chatHistoryProvider);
    return (
      items: alone
          ? [
              for (final e in events)
                if (shareKey(e) == shareKey(at)) e,
            ].lock
          : feedOf(events),
      atStart: alone || history.atStart,
      paging: history.paging,
    );
  }

  /// The share viewer, grown out of [card].
  // The card the viewer grows out of.
  // ignore: riverpod_lint/avoid_build_context_in_providers
  Future<void> openShare(Event at, BuildContext card) async {
    final BuildContext? context = _page;
    if (context == null) return;
    final Contact p = _person;
    final ISet<String> groups = ref
        .read(addressBookProvider(_session))
        .groupRooms;
    final bool group = p.routes.any((r) => groups.contains(r.roomId));
    final List<String> saved = reactionsFor(
      ref.read(controlProvider(_session)),
      roomScope(at.roomId),
    ).quick;
    final feed = ValueNotifier<ShareFeed>(_shares(at));
    void update(Object? _, Object? _) {
      if (ref.mounted) feed.value = _shares(at);
    }

    final List<ProviderSubscription<Object?>> watching = [
      ref.listen(shownTimelineProvider, update),
      ref.listen(chatHistoryProvider, update),
    ];
    Rect? where() => card.mounted && card.findRenderObject()!.attached
        ? _onScreen(card)
        : null;
    try {
      await screens.openShareViewer(
        context,
        feed: feed,
        initial: shareKey(at),
        card: where,
        actions: screens.ShareCalls(
          sender: (e) => e.delivery != Delivery.received
              ? "you"
              : group
              ? eventSenderLabel(e)
              : p.name,
          canSend: (e) => canForward([e]),
          send: (over, e) => unawaited(forward([e], over: over)),
          replies: _actions.replies,
          reply: (e) {
            if (ref.mounted) _composer.startReply(e);
          },
          quick: (e) {
            if (e.delivery == Delivery.queued || !_actions.reacts(e)) {
              return const [];
            }
            final List<String>? choices = _actions
                .chat(e.roomId)
                .reactions(_actions.network(e.roomId));
            return (choices == null
                    ? saved
                    : {...saved.where(choices.contains), ...choices})
                .take(3)
                .toList();
          },
          react: (e, emoji) => unawaited(_actions.react(e, emoji)),
          older: () {
            if (ref.mounted) {
              ref.read(chatHistoryProvider.notifier).loadOlder();
            }
          },
        ),
      );
    } finally {
      for (final s in watching) {
        s.close();
      }
      // The route's last frames still listen.
      WidgetsBinding.instance.addPostFrameCallback((_) => feed.dispose());
    }
  }

  /// Who put the reaction [key] on [e], and the others on it.
  Future<void> whoReacted(Event e, String key) async {
    final BuildContext? context = _page;
    if (context == null) return;

    final Set<String> ids = {for (final v in e.reactions.values) ...v};
    final IList<Event> list = ref.read(
      timelineListProvider(
        _session,
        _person.id,
        thread: ref.read(currentChatProvider).thread,
      ),
    );
    await showReactionPeople(
      context,
      reactions: e.reactions,
      labelOf: (k) => tapbacks[k] ?? k,
      initialKey: key,
      room: _actions.chat(e.roomId).members ? e.roomId : null,
      known: {
        for (final row in list)
          if (row.roomId == e.roomId &&
              ids.contains(row.sender) &&
              row.senderName != null)
            row.sender!: (name: row.senderName!, avatar: row.senderAvatar),
      },
    );
  }
}
