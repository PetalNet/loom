// TextBubble, MessageHolder, TimestampSeparator, DeliveredIndicator, Reaction and
// ConversationTextField adapted from OpenBubbles / BlueBubbles (Apache-2.0).
// Loom supplies projected Matrix events and composer routes; see third_party/openbubbles/NOTICE.
import "dart:async";
import "dart:math" as math;

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        IntProperty,
        StringProperty;
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:go_router/go_router.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";

import "../../../app/leave_swipe.dart";
import "../../../app/pane_switch.dart";
import "../../../app/theme.dart";
import "../../../components/unfold.dart";
import "../../composer/data/attachment_input.dart"
    if (dart.library.js_interop) "../../composer/data/attachment_input_web.dart";
import "../../inbox/application/inbox_rows.dart" show selectedChatProvider;
import "../../networks/registry.dart";
import "../../people/application/address_book.dart" show currentAppleRoute;
import "../../people/application/people.dart" show contactsProvider;
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart" show controlProvider;
import "../../settings/application/sender_labels.dart" show combinedWith;
import "../application/chat.dart";
import "../application/composer.dart";
import "../application/message_actions.dart";
import "../application/message_search.dart";
import "../application/message_selection.dart";
import "../application/receipts.dart";
import "agent_review.dart";
import "chat_background.dart";
import "chat_controls.dart";
import "chat_header.dart";
import "chat_history.dart";
import "chat_messages.dart";
import "chat_visuals.dart";
import "code_view.dart";
import "composer_bar.dart";
import "invite_view.dart";
import "message_dialogs.dart";
import "moved_banner.dart";
import "network_chips.dart";
import "open_chat.dart" show followLeaving;
import "panel_slot.dart";
import "pinned_banner.dart";
import "select_text.dart";
import "selection_mode.dart";
import "thread_header.dart";

/// A chat's screen. While the chat is an invite nobody has answered, that is
/// the invite (#242): the chat below is not built, so nothing of the room is
/// read, paged, sent or fetched until it is accepted.
class Conversation extends HookConsumerWidget {
  const new({
    required this.person,
    super.key,
    this.initialRoom,
    this.matches = const [],
    this.thread,
  });
  final Contact person;
  final String? initialRoom;

  /// Search hits, newest first, identified within their original room.
  final List<(String, String)> matches;

  /// Set for one thread of the chat (#236), in the chat's own window.
  /// [person] then has only the route it is on.
  final ThreadRef? thread;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final String id = initialRoom ?? person.routes.first.roomId;
    final (:RoomSummary? invite, :bool gone) = ref.watch(
      roomMapProvider(session).select(
        (rooms) => (
          invite: switch (rooms.value?[id]) {
            final RoomSummary room? when room.invite => room,
            _ => null,
          },
          // Declined, or a space, which is never a chat to stay on.
          gone: rooms.value?[id]?.isSpace ?? true,
        ),
      ),
    );
    // The invite this screen opened on, kept while an answered one leaves
    // the room list before the screen has closed.
    final ObjectRef<RoomSummary?> opened = useRef<RoomSummary?>(null);
    if (invite != null) opened.value = invite;
    final RoomSummary? first = opened.value;
    if (first == null) {
      if (thread == null && matches.isEmpty && person.routes.length > 1) {
        final String? live = ref.watch(
          roomMapProvider(session).select(
            (rooms) => currentAppleRoute(id, person.routes, rooms.value),
          ),
        );
        if (live != null &&
            ref.watch(
              controlProvider(session).select(
                (prefs) => combinedWith(prefs, person.routes, id).contains(live),
              ),
            )) {
          return _chat(person, live);
        }
      }
      return _chat(person);
    }
    // Accepted, the room may turn out to be somebody already here.
    final Contact? owner = ref.watch(
      contactsProvider(session).select(
        (people) => people.value
            ?.where((p) => p.routes.any((r) => r.roomId == id))
            .firstOrNull,
      ),
    );
    // One fades into the other.
    return AnimatedSwitcher(
      duration: context.motion,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeIn,
      layoutBuilder: (current, previous) =>
          Stack(fit: StackFit.expand, children: [...previous, ?current]),
      child: invite != null || gone
          ? InviteView(
              // An accepted request is an invite, with answers of its own.
              key: ValueKey(first.asked ? "asked" : "invite"),
              tag: person.id,
              room: first,
              open: invite != null,
              onGone: () => _close(context, ref),
            )
          : KeyedSubtree(
              key: ValueKey("chat ${owner?.id}"),
              child: _chat(owner ?? person),
            ),
    );
  }

  Widget _chat(Contact person, [String? live]) => ProviderScope(
    overrides: [
      currentChatProvider.overrideWithValue((
        person: person,
        room: live ?? initialRoom,
        thread: thread,
      )),
      searchMatchesProvider.overrideWithValue(matches.toIList()),
    ],
    child: const ChatPage(),
  );

  /// Leaves a chat that is no more, such as a declined invite.
  static void _close(BuildContext c, WidgetRef ref) {
    if (!c.mounted) return;
    if (GoRouter.maybeOf(c) case final router?) return router.go("/");
    ref.read(selectedChatProvider.notifier).open(null);
    if (!c.hasPane) Navigator.of(c).maybePop();
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Contact>("person", person))
      ..add(StringProperty("initialRoom", initialRoom))
      ..add(IntProperty("matchCount", matches.length))
      ..add(DiagnosticsProperty<ThreadRef?>("thread", thread));
  }
}

/// The chat inside its scope.
@Dependencies([
  currentChat,
  searchMatches,
  heard,
  chatRoute,
  shownRooms,
  shownTimeline,
  chatRooms,
  chatOffline,
  chatConnection,
  networkNames,
  chatAdapter,
  chatControls,
  Composer,
  Receipts,
  ChatHistory,
  MessageActions,
  MessageDialogs,
  MessageSelection,
])
class ChatPage extends HookConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    // Held for as long as the page is open, also while another covers it.
    useEffect(() {
      final List<ProviderSubscription<void>> held = [
        ref.listenManual(composerProvider, (_, _) {}),
        ref.listenManual(receiptsProvider, (_, _) {}),
        ref.listenManual(chatHistoryProvider, (_, _) {}),
        ref.listenManual(messageActionsProvider, (_, _) {}),
        ref.listenManual(messageDialogsProvider, (_, _) {}),
        ref.listenManual(messageSelectionProvider, (_, _) {}),
      ];
      return () {
        for (final provider in held) {
          provider.close();
        }
      };
    }, const []);
    final LoomSession session = ref.watch(currentSessionProvider);
    final (:Contact person, room: _, :ThreadRef? thread) = ref.watch(
      currentChatProvider,
    );
    final ChatControls controls = ref.watch(chatControlsProvider);
    final ChatHistory history = ref.watch(chatHistoryProvider.notifier);
    final MessageActions actions = ref.watch(messageActionsProvider.notifier);
    // Files pasted into the message field or dropped on the chat.
    useEffect(
      () => listenForAttachments(
        accepts: (point) {
          final ComposerState state = ref.read(composerProvider);
          final ChatRooms rooms = ref.read(chatRoomsProvider);
          // One that is on its way out leaves them to the chat coming in.
          if (!FrontPane.isFront(c) ||
              rooms.readOnly ||
              rooms.local != null ||
              state.busy ||
              state.voice != null ||
              state.editing != null ||
              ModalRoute.of(c)?.isCurrent != true) {
            return false;
          }
          if (point == null) {
            return controls.text.field.hasFocus ||
                primaryFocus?.context
                        ?.findAncestorWidgetOfExactType<EditableText>() ==
                    null;
          }
          final box = c.findRenderObject() as RenderBox?;
          return box != null && box.size.contains(box.globalToLocal(point));
        },
        onFiles: (files) =>
            ref.read(composerProvider.notifier).addPhotos(files),
      ),
      [controls],
    );
    // A chat opened at a keyboard is ready to type in, unless something is
    // already open over it. So is one that comes back while it was leaving.
    final bool front = FrontPane.of(c);
    useEffect(() {
      if (!front || !c.canHover || ref.read(chatRoomsProvider).readOnly) {
        return null;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!c.mounted || !FrontPane.isFront(c)) return;
        final BuildContext around = Navigator.of(c).context;
        if ((ModalRoute.of(c)?.isCurrent ?? true) &&
            (ModalRoute.of(around)?.isCurrent ?? true)) {
          controls.text.field.requestFocus();
        }
      });
      return null;
    }, [controls, front]);
    // Coming back to this route sends the receipts held while covered.
    final bool current = ModalRoute.isCurrentOf(c) ?? true;
    useEffect(() {
      ref.read(receiptsProvider.notifier).look(current: current);
      return null;
    }, [current]);
    // A channel slides away under a finger (#466); a chat never does.
    final bool selecting = ref.watch(
      messageSelectionProvider.select((s) => s.isNotEmpty),
    );
    useLeaveSwipe(
      c,
      enabled:
          person.kind == Kind.channels &&
          !c.hasPane &&
          thread == null &&
          !selecting,
      when: () {
        final ComposerState state = ref.read(composerProvider);
        final TextSelection selection = controls.text.draft.selection;
        return !state.recording &&
            !state.capturing &&
            !(controls.text.field.hasFocus &&
                selection.isValid &&
                !selection.isCollapsed);
      },
    );
    useEffect(() => followLeaving(c, thread: thread != null), const []);
    final ValueNotifier<double> behind = useValueNotifier(0);
    final NetworkRegistry registry = ref.watch(
      networkRegistryProvider(session),
    );
    final ISet<String>? shown = ref.watch(shownRoomsProvider);
    // The networks float over the messages, unless the header has them.
    final bool floating =
        thread == null && person.routes.length > 1 && !ChatNetworks.inHeader(c);
    final EdgeInsets around = MediaQuery.viewPaddingOf(c);
    final double below = math.max(
      around.bottom,
      MediaQuery.paddingOf(c).bottom,
    );
    final double keyboard = math.max(
      0,
      MediaQuery.viewInsetsOf(c).bottom - below,
    );
    // On a wide window the header ends level with the inbox's 70 dp one beside
    // it.
    final gap = SizedBox(height: c.isWide ? 6 : 4);
    final chatBody = SelectionExits(
      child: Scaffold(
        key: controls.page,
        appBar: thread == null
            ? ChatHeader(behind: behind, compact: c.hasRail)
            : ThreadHeader(thread, behind: behind, compact: c.hasRail),
        body: SafeArea(
          top: false,
          child: Column(
            key: history.body,
            children: [
              // One surface with the header.
              ValueListenableBuilder(
                valueListenable: behind,
                builder: (c, behind, above) => Material(
                  color: headerSurface(c, behind),
                  child: SizedBox(width: double.infinity, child: above),
                ),
                // What is about the whole chat stays with it.
                child: thread != null
                    ? gap
                    : Column(
                        children: [
                          const _MatchBar(),
                          const _RoomBanners(),
                          for (final r in person.routes)
                            if (shown?.contains(r.roomId) ?? true)
                              ?registry
                                  .forRoom(r.roomId)
                                  .chat
                                  .visibility(r.roomId),
                          SaveSenderSuggestion(person: person),
                          gap,
                        ],
                      ),
              ),
              Expanded(
                child: ChatBackground(
                  child: LayoutBuilder(
                    builder: (_, room) => Column(
                      children: [
                        Expanded(
                          child: Stack(
                            children: [
                              // Its own overlay, so a message's hover
                              // actions never draw over the header.
                              Positioned.fill(
                                child: Overlay.wrap(
                                  // The timeline paints under the glass composer.
                                  clipBehavior: Clip.none,
                                  child: ChatMessages(
                                    behind: behind,
                                    keyboard: keyboard,
                                    over: floating ? NetworkChips.room : 0,
                                  ),
                                ),
                              ),
                              // Messages pass behind it, on both sides.
                              if (floating)
                                const Positioned(
                                  top: 0,
                                  left: 0,
                                  right: 0,
                                  child: Center(
                                    heightFactor: 1,
                                    child: ChatNetworks(),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: room.maxHeight,
                          ),
                          child: LaidOutHeight(
                            onHeight: (height) => controls.under = height,
                            child: MessageSelectionBar(
                              // Where the message bar's own edges are.
                              margin: EdgeInsets.fromLTRB(
                                12,
                                0,
                                12,
                                below +
                                    math.min(
                                      12,
                                      math.max(4, 12 - below) + keyboard,
                                    ),
                              ),
                              child: ComposerBar(
                                padding: below,
                                keyboard: keyboard,
                                onReact: (e, emoji) =>
                                    unawaited(actions.react(e, emoji)),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return ReviewHost(child: chatBody);
  }
}

/// Whether the rooms on screen were upgraded (#246), and what is pinned in
/// them (#247).
@Dependencies([currentChat, shownRooms, ChatHistory, Composer])
class _RoomBanners extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final (:Contact person, room: _, thread: _) = ref.watch(
      currentChatProvider,
    );
    final ISet<String>? shown = ref.watch(shownRoomsProvider);
    final List<String> rooms = [
      for (final r in person.routes)
        if (shown?.contains(r.roomId) ?? true) r.roomId,
    ];

    @Dependencies([ChatHistory, Composer])
    Future<void> open(RoomPin pin) async {
      final PinnedMessage message = pin.message;
      final bool reached = await ref
          .read(chatHistoryProvider.notifier)
          .openMessage(room: pin.room, id: message.eventId);
      if (reached || !c.mounted) return;
      if (message.text case final text?) {
        // Too far back to scroll to: what it says can still be read.
        await c.openPage<void>(
          SelectTextPage(
            body: text,
            sender: pinSender(message),
            time: DateTime.fromMillisecondsSinceEpoch(message.ts.toInt()),
          ),
        );
      } else {
        ref
            .read(composerProvider.notifier)
            .report("That message is too far back to show here.");
      }
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        MovedBanner(rooms: rooms),
        PinnedBanner(
          rooms: rooms,
          onOpen: open,
          seeking: ref.watch(chatHistoryProvider.select((s) => s.seeking)),
        ),
      ],
    );
  }
}

/// Steps through the search hits the chat was opened at, or was handed by a
/// search since.
@Dependencies([searchMatches, ChatHistory])
class _MatchBar extends HookConsumerWidget {
  const new();

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final IList<(String, String)> opened = ref.watch(searchMatchesProvider);
    final (:int match, :ChatMatches? found, :int count) = ref.watch(
      chatHistoryProvider.select(
        (s) =>
            (match: s.match, found: s.found, count: s.matches(opened).length),
      ),
    );
    final ChatHistory history = ref.watch(chatHistoryProvider.notifier);
    // The bar as last built with hits, shown while it closes.
    final ObjectRef<Widget> last = useRef<Widget>(const SizedBox.shrink());
    if (count > 0) {
      last.value = Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            tooltip: "Older match",
            onPressed: match + 1 < count
                ? () => history.jumpToMatch(match + 1)
                : null,
            icon: const Icon(Symbols.keyboard_arrow_up_rounded),
          ),
          Text("${match + 1} of $count"),
          IconButton(
            tooltip: "Newer match",
            onPressed: match > 0 ? () => history.jumpToMatch(match - 1) : null,
            icon: const Icon(Symbols.keyboard_arrow_down_rounded),
          ),
          // Hits handed over by a search are put away here; a chat opened
          // on its hits keeps them until it closes.
          if (opened.isEmpty)
            IconButton(
              tooltip: "Done",
              onPressed: () =>
                  ref.read(foundInChatProvider.notifier).done(found),
              icon: const Icon(Symbols.close_rounded),
            ),
        ],
      );
    }
    // Opens and closes with the timeline moving on the same frames, when
    // hits arrive in a chat already open or are put away.
    return Unfold(
      open: count > 0,
      child: IgnorePointer(ignoring: count == 0, child: last.value),
    );
  }
}
