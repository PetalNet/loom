import "dart:async";
import "dart:convert";
import "dart:math" as math;

import "package:clock/clock.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        DoubleProperty,
        FlagProperty,
        ObjectFlagProperty,
        StringProperty,
        defaultTargetPlatform,
        kIsWeb;
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:geolocator/geolocator.dart" show Geolocator;
import "package:hooks_riverpod/experimental/mutation.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show ProviderListenable;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";

import "../../../app/screens.dart" show continueApplePage, localApplePage;
import "../../../app/theme.dart";
import "../../../components/avatar.dart";
import "../../../components/confirm_dialog.dart";
import "../../../components/identity.dart";
import "../../../components/preview_label.dart";
import "../../../components/section.dart";
import "../../../components/unfold.dart";
import "../../../shared/keep_awake.dart";
import "../../../shared/shown_id.dart";
import "../../composer/application/room_drafts.dart" show isReplyById;
import "../../composer/application/send.dart";
import "../../composer/data/clipboard_image.dart";
import "../../composer/data/location.dart";
import "../../composer/data/pasted_image.dart";
import "../../composer/presentation/attach_panel.dart";
import "../../composer/presentation/emoji_panel.dart";
import "../../composer/presentation/poll_form.dart";
import "../../composer/presentation/schedule.dart";
import "../../media/presentation/review.dart";
import "../../networks/chat_adapter.dart";
import "../../networks/matrix_chat.dart";
import "../../networks/registry.dart";
import "../../openbubbles/application/contacts.dart" show isLocalRoom;
import "../../openbubbles/application/network.dart";
import "../../people/application/address_book.dart";
import "../../people/application/people.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../../settings/application/preferences.dart";
import "../../settings/application/sender_labels.dart";
import "../../transcripts/application/transcripts.dart";
import "../../transcripts/presentation/voice_note_settings.dart";
import "../application/chat.dart";
import "../application/composer.dart";
import "../application/derived.dart";
import "../application/members.dart";
import "../application/message_actions.dart";
import "../application/quoted.dart";
import "../application/timeline.dart";
import "../domain/agent_parts.dart";
import "../domain/agent_quota.dart";
import "../domain/agent_run.dart";

import "../domain/sender_label.dart";
import "agent_dock.dart";
import "body_text.dart";
import "chat_controls.dart";
import "chat_history.dart";
import "chat_visuals.dart";
import "composer_text.dart";
import "dictation_light.dart";
import "hold_option.dart";
import "mention_menu.dart";
import "message_parts.dart";
import "network_swipe.dart";
import "open_chat.dart";
import "panel_slot.dart";
import "piece_view.dart";
import "send_label.dart";
import "voice_bar.dart";

/// The message bar and what sits around it: errors, pickers, the network it
/// sends on, and the panels in the keyboard's place.
@Dependencies([
  currentChat,
  chatRoute,
  chatAdapter,
  chatControls,
  chatRooms,
  networkNames,
  Composer,
  MessageActions,
  ChatHistory,
])
class ComposerBar extends HookConsumerWidget {
  const new({
    required this.padding,
    required this.keyboard,
    required this.onReact,
    super.key,
  });

  /// The system inset at the bottom of the whole page, and how far the
  /// keyboard reaches over it: the page's own Scaffold hides them from
  /// everything in its body.
  final double padding;
  final double keyboard;

  /// The emoji picker reacted to a message.
  final void Function(Event event, String emoji) onReact;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final (person: Contact p, room: _, :ThreadRef? thread) = ref.watch(
      currentChatProvider,
    );
    final Endpoint route = ref.watch(chatRouteProvider);
    final List<Endpoint> chips = ref
        .watch(chipOrderProvider(session, p.id))
        .unlockView;
    final bool grouped = ref.watch(
      controlProvider(session)
          .select((prefs) => chipGroups(prefs, chips).any((g) => g.length > 1)),
    );
    final ChatAdapter adapter = ref.watch(chatAdapterProvider);
    final ChatControls controls = ref.watch(chatControlsProvider);
    final ComposerText text = controls.text;
    final ComposerState state = ref.watch(composerProvider);
    final Composer composer = ref.watch(composerProvider.notifier);
    // Null where there is no speech engine: the web and all but arm64.
    final Transcripts? speech = ref.watch(transcriptsProvider);
    final ValueNotifier<String?> stopping = useState<String?>(null);
    useKeepAwake(on: state.recording || state.dictating);
    Future<void> dictate() async {
      if (speech == null) return;
      // Without the model there is nothing to listen with yet.
      if (!await speech.checkModel()) {
        if (c.mounted) await c.openPage<void>(const VoiceNoteSettings());
      } else if (c.mounted) {
        await composer.dictate(speech);
      }
    }

    final bool scheduling =
        !kIsWeb && thread == null && session is PieceStorage;
    Future<void> schedule() async {
      final String draft = text.draft.text;
      final DateTime? at = await scheduleTime(c, p.name, route.network, draft);
      if (c.mounted && at != null) {
        await composer.schedule(route.roomId, draft, at);
      }
    }

    final bool popovers = c.canHover;
    // Whether "@room" can be sent is asked as the chat opens and kept while
    // it is open, so the @ picker never opens without the row and then
    // grows it (#239). So are the people its messages' pills name, which
    // then have their names while the chat is scrolled. Listening does not
    // rebuild the bar.
    if (adapter.members) {
      ref
        ..listen(roomMentionProvider((session, route.roomId)), (_, _) {})
        ..listen(mentionNamesProvider((session, route.roomId)), (_, _) {});
    }
    // The attach popover follows the state. A menu can't open or close during
    // build.
    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final bool open = popovers && state.attaching;
        if (!c.mounted || open == controls.attachMenu.isOpen) return;
        if (open) {
          controls.attachMenu.open();
          controls.focusAttach();
        } else {
          controls.attachMenu.close();
        }
      });
      return null;
    }, [controls, state.attaching, popovers]);
    if (ref.watch(chatRoomsProvider.select((r) => r.readOnly))) {
      if (route.network == Network.imessage && isLocalRoom(route.roomId)) {
        final Control prefs = ref.watch(controlProvider(session));
        if (prefs.peerAddress(route.roomId) case final peer?) {
          return _PreviousLogin(
            peer: peer,
            own: prefs.ownAddress(route.roomId),
          );
        }
      }
      return const ListTile(
        leading: Icon(Symbols.lock_rounded),
        title: Text("Read-only history"),
      );
    }
    // Nothing can be sent from here, and the chat above says why (#146).
    if (ref.watch(chatRoomsProvider.select((r) => r.local != null))) {
      return const SizedBox.shrink();
    }
    // A thread from before the network stopped carrying them can be read.
    if (thread != null &&
        !ref.watch(chatRoomsProvider.select((r) => r.threads))) {
      return const SizedBox.shrink();
    }
    final MutationState<void> command = ref.watch(
      sendMessage(sendKey(session, route.roomId, thread?.root)),
    );
    // A message on its way holds nothing up: the next can follow at once.
    final bool sending = state.uploading;
    final bool busy =
        sending ||
        state.capturing ||
        state.recording ||
        state.dictating ||
        state.voice != null;
    final bool canPasteImage = !busy && state.editing == null;
    final bool androidPaste =
        canPasteImage &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android;
    // The gap under the composer matches the 12 dp at its sides (#393). A
    // system inset below the chat already supplies part of it, unless the
    // keyboard is over that.
    final double composerGap = math.min(
      12,
      math.max<double>(4, 12 - padding) + keyboard,
    );
    final Map<String, String> names = ref
        .watch(networkNamesProvider)
        .unlockView;
    // pickRoute refuses a switch during these, so the swipe is off as well.
    final bool canSwitch = state.editing == null && !state.busy;
    // Swiping anywhere on the bar: only with an empty box (NetworkSwipe.idle)
    // and nothing staged that a switch would drop.
    final bool wideSwipe = canSwitch && chips.length > 1 && !state.hasMedia;

    /// The picker's people for the "@name" being typed, if it shows.
    List<Typer> mentioned() => !adapter.members || text.mention.value == null
        ? const []
        : mentionMatches(
            ref.read(roomMembersProvider(session, route.roomId)).value ??
                const IListConst([]),
            text.mention.value!,
            ref.read(profilesProvider(session)),
            room: _roomMention(
              ref.read(roomMentionProvider((session, route.roomId))),
            ),
          );
    void emoji() => composer.toggleEmoji(popover: popovers);
    // Esc closes the topmost thing first: a popover or panel, then an edit,
    // then the reply. The draft and focus stay (Eli 12-05). With none of
    // them open it is the page's.
    bool escape() {
      if (mentioned().isNotEmpty) {
        text.mention.value = null;
      } else if (controls.emojiMenu.isOpen) {
        controls.emojiMenu.close();
      } else if (state.panel || state.attaching) {
        composer.closePanels();
      } else if (state.dictating) {
        unawaited(composer.stopDictating());
      } else if (state.editing != null) {
        composer.cancelEdit();
      } else if (state.reply != null) {
        composer.cancelReply();
      } else {
        // A recording is stopped or thrown away on purpose.
        return state.recording || state.capturing;
      }
      return true;
    }

    void pickEmoji(String e) {
      if (composer.pickEmoji(e) case final target?) onReact(target, e);
    }

    Future<void> sendMedia() => composer.sendMedia(
      (network) => c.confirm(
        title: "Send as audio?",
        action: "Send audio",
        network: network,
        note: "This bridge may not support native voice notes. Send a playable audio file instead?",
        destructive: false,
      ),
    );
    @Dependencies([Composer])
    Future<void> review() async {
      final List<ReviewPick>? result = await reviewMedia(c, composer.staged());
      if (!c.mounted || result == null) return;
      if (ref.read(composerProvider).uploading) return;
      composer
        ..review(result)
        ..saveDraft();
    }

    final attachPanel = AttachPanel(
      picks: state.files,
      library: state.library.unlockView,
      onToggle: composer.togglePick,
      onBrowse: () => unawaited(composer.browse()),
      onAction: (a) => unawaited(_attach(c, ref, a)),
      location: ref.watch(
        roomMapProvider(session)
            .select((rooms) => rooms.value?[route.roomId]?.locations ?? true),
      ),
      poll: ref.watch(
        roomMapProvider(session)
            .select((rooms) => adapter.canPoll(rooms.value?[route.roomId])),
      ),
    );
    // A choice must go back to the sender on this route, even when
    // the contact merges several networks into one timeline.
    final AddressBook book = ref.watch(addressBookProvider(session));
    final TimelineListProvider events = timelineListProvider(
      session,
      p.id,
      thread: thread,
    );
    final AgentRun? run = book.agentsShown
        ? activeRun(
            ref.watch(events).reversed.where((e) => e.roomId == route.roomId),
            book.isAgentUser,
          )
        : null;
    final AgentQuota? quota =
        run != null &&
            ref.watch(
              roomMapProvider(session).select(
                (rooms) => rooms.value?[run.event.roomId]?.encrypted == true,
              ),
            )
        ? AgentQuota.parse(agentField(run.event, "quota"))
        : null;
    final AgentParts? parts = run == null ? null : AgentParts(run.event);
    final bool questions =
        run != null &&
        run.state == RunState.waiting &&
        run.choices.isEmpty &&
        run.event.eventId != null &&
        ref
                .watch(
                  conversationPiecesProvider(session, p.id, thread: thread),
                )
                .links[(room: route.roomId, event: run.event.eventId!)]
                ?.kind ==
            "questions";
    final bool encrypted = ref.watch(
      roomMapProvider(session)
          .select((m) => m.value?[route.roomId]?.encrypted == true),
    );
    final AgentMessages? outgoing =
        encrypted &&
            adapter is MatrixChatAdapter &&
            adapter.messages is AgentMessages
        ? adapter.messages as AgentMessages
        : null;
    @Dependencies([chatRoute])
    bool current() {
      if (!c.mounted ||
          run == null ||
          ref.read(chatRouteProvider).roomId != route.roomId) {
        return false;
      }
      final AddressBook now = ref.read(addressBookProvider(session));
      return activeRun(
            ref.read(events).reversed.where((e) => e.roomId == route.roomId),
            now.isAgentUser,
          )?.event ==
          run.event;
    }

    @Dependencies([chatRoute, Composer])
    Future<void> chooseDelivery() async {
      if (parts == null || outgoing == null || !current()) return;
      final String draft = text.draft.text;
      final String? choice = await showModalBottomSheet<String>(
        context: c,
        builder: (sheet) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final mode in parts.delivery)
                ListTile(
                  leading: Icon(
                    mode == "steer"
                        ? Symbols.turn_right_rounded
                        : Symbols.queue_rounded,
                  ),
                  title: Text(mode == "steer" ? "Steer" : "Queue"),
                  subtitle: Text(
                    mode == "steer"
                        ? "Send into the current run"
                        : "Send after the current run",
                  ),
                  onTap: () => Navigator.pop(sheet, mode),
                ),
              if (speech != null)
                ListTile(
                  leading: const Icon(Symbols.speech_to_text_rounded),
                  title: const Text("Dictate"),
                  onTap: () => Navigator.pop(sheet, "dictate"),
                ),
            ],
          ),
        ),
      );
      if (choice == null ||
          !current() ||
          text.draft.text != draft ||
          ref.read(composerProvider).editing != null) {
        return;
      }
      if (choice == "dictate") return await dictate();
      if (parts.delivery.contains(choice)) {
        await composer.send(
          delivery: (sender: outgoing, mode: choice, room: route.roomId),
        );
      }
    }

    @Dependencies([chatRoute])
    Future<void> changeModel(AgentModel model) async {
      if (outgoing == null || run == null || !current() || model.active) return;
      try {
        await outgoing.sendAgentMessage(
          roomId: route.roomId,
          body: "Switch model to ${model.label}",
          field: "dev.petalnet.loom.control",
          data: jsonEncode({
            "v": 1,
            "action": "switch_model",
            "model": model.id,
            "run": run.run,
          }),
          replyTo: run.event.eventId,
        );
      } on Object {
        if (c.mounted) composer.report("Model change not confirmed.");
      }
    }

    final MessageActions actions = ref.watch(messageActionsProvider.notifier);
    final String? cancelKey = parts?.cancelKey;
    final String? stopId = run?.event.eventId;
    final bool canStop =
        run != null &&
        run.state == RunState.working &&
        cancelKey != null &&
        stopId != null &&
        actions.reacts(run.event) &&
        state.editing == null &&
        state.reply == null &&
        !run.event.myReactions.containsKey(cancelKey);
    @Dependencies([chatRoute])
    Future<void> stopRun() async {
      if (!canStop || stopping.value == stopId || !current()) return;
      stopping.value = stopId;
      final bool sent = await actions.sendReaction(run.event, cancelKey);
      if (c.mounted && !sent && stopping.value == stopId) stopping.value = null;
    }

    final List<ChildRun> children = parts?.children ?? const [];
    final int activeChildren = children
        .where((child) => child.state == "running")
        .length;
    @Dependencies([chatRoute])
    Future<void> showChildren() async {
      if (run == null || !current()) return;
      final contacts = <String, Contact>{
        for (final contact
            in ref.read(contactsProvider(session)).value ?? const <Contact>[])
          for (final endpoint in contact.routes) endpoint.roomId: contact,
      };
      final Set<String> keys = {for (final child in children) ?child.cancel};
      final ({ChildRun child, bool stop})?
      result = await showModalBottomSheet<({ChildRun child, bool stop})>(
        context: c,
        showDragHandle: true,
        useSafeArea: true,
        builder: (sheet) => ListView(
          shrinkWrap: true,
          children: [
            for (final child in children)
              ListTile(
                title: Text(child.title),
                subtitle: Text(
                  [
                    child.state,
                    if (child.cost case final amount?)
                      "\$${amount.toStringAsFixed(2)}",
                    if (contacts[child.room] case final person?) person.name,
                  ].join(" · "),
                ),
                onTap: contacts.containsKey(child.room)
                    ? () => Navigator.pop(sheet, (child: child, stop: false))
                    : null,
                trailing:
                    child.cancel != null &&
                        child.cancel != parts?.cancelKey &&
                        keys.length ==
                            children.where((r) => r.cancel != null).length &&
                        !run.choices.any(
                          (choice) => choice.key == child.cancel,
                        ) &&
                        !run.event.myReactions.containsKey(child.cancel) &&
                        actions.reacts(run.event)
                    ? IconButton(
                        tooltip: "Stop ${child.title}",
                        onPressed: () =>
                            Navigator.pop(sheet, (child: child, stop: true)),
                        icon: const Icon(Symbols.stop_circle_rounded),
                      )
                    : null,
              ),
          ],
        ),
      );
      if (result == null || !c.mounted || !current()) return;
      final ChildRun child = result.child;
      if (result.stop) {
        if (await c.confirm(
              title: "Stop subagent?",
              action: "Stop",
              subject: Text(child.title),
            ) &&
            current()) {
          await actions.sendReaction(run.event, child.cancel!);
        }
      } else if (contacts[child.room] case final person?) {
        openChat(c, person, room: child.room);
      }
    }

    @Dependencies([chatRoute])
    Future<bool> reject(AgentRun prompt, String note) async {
      final String? id = prompt.event.eventId;
      if (outgoing == null ||
          id == null ||
          !current() ||
          prompt != run ||
          prompt.state != RunState.waiting ||
          !actions.reacts(prompt.event) ||
          !prompt.choices.any((choice) => choice.key == "❌") ||
          AgentPermission.read(prompt.event)?.feedback != true ||
          prompt.choices.any(
            (choice) => prompt.event.myReactions.containsKey(choice.key),
          )) {
        return false;
      }
      try {
        await outgoing.sendAgentMessage(
          roomId: route.roomId,
          body: "Denied: $note",
          field: "dev.petalnet.loom.prompt_reply",
          data: jsonEncode({
            "v": 1,
            "decision": "reject",
            "key": "❌",
            "message": note,
          }),
          replyTo: id,
        );
        return true;
      } on Object {
        return false;
      }
    }

    @Dependencies([chatRoute])
    Future<bool> answer(AgentRun prompt, String key) async {
      final Event target = prompt.event;
      final Event? now = ref
          .read(events)
          .where((e) => e.roomId == target.roomId && e.id == target.id)
          .firstOrNull;
      final bool isSwitch =
          quota != null &&
          quota.warn(clock.now().millisecondsSinceEpoch) &&
          quota.actions.any((a) => a.key == key);
      if (isSwitch &&
          (ref
                      .read(roomMapProvider(session))
                      .value?[target.roomId]
                      ?.encrypted !=
                  true ||
              quota.actions.any(
                (a) => target.myReactions.containsKey(a.key),
              ))) {
        return false;
      }
      if (now == null ||
          now != target ||
          !actions.reacts(now) ||
          !ref.read(addressBookProvider(session)).isAgentUser(now.sender!) ||
          ref.read(chatRouteProvider).roomId != now.roomId ||
          (!isSwitch && !prompt.choices.any((choice) => choice.key == key)) ||
          prompt.choices.any(
            (choice) => now.myReactions.containsKey(choice.key),
          )) {
        return false;
      }
      return await actions.sendReaction(now, key);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (scheduling)
          ScheduleLine(session: session, route: route, name: p.name),
        if (state.error != null || command is MutationError)
          _ErrorLine(state.error),
        // A voice note is one item and the bar itself: no row for it
        // (#398).
        if (state.uploading && state.voice == null) ...[
          LinearProgressIndicator(value: state.processed / state.total),
          Text("Queueing attachment ${state.processed + 1} of ${state.total}"),
        ] else if (state.retry && state.hasMedia)
          TextButton(
            onPressed: sendMedia,
            child: const Text("Retry failed attachments"),
          ),
        if (run != null &&
            !state.recording &&
            !state.dictating &&
            state.editing == null &&
            !state.hasMedia &&
            !state.panel &&
            !state.attaching)
          Flexible(
            child: questions
                ? ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(c).height * .4,
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
                      child: PieceView(
                        run.event,
                        Text(run.event.body),
                        docked: true,
                        key: ValueKey(run.event.eventId),
                      ),
                    ),
                  )
                : AgentDock(
                    quota: quota,
                    key: ValueKey((
                      run.event.roomId,
                      run.event.id,
                      run.event.agentJson,
                      run.event.agentParts,
                      run.event.body,
                    )),
                    run: run,
                    childRuns: children.isEmpty
                        ? null
                        : TextButton.icon(
                            onPressed: showChildren,
                            icon: const Icon(Symbols.account_tree_rounded),
                            label: Text(
                              activeChildren == 0
                                  ? "View subagents"
                                  : "$activeChildren ${activeChildren == 1 ? "subagent" : "subagents"} running",
                            ),
                          ),
                    onReject: outgoing == null ? null : reject,
                    onChoice:
                        run.event.eventId != null && actions.reacts(run.event)
                        ? answer
                        : null,
                  ),
          ),
        const _Shortcodes(),
        const _MentionPicker(),
        // Keep the sender visible when the selected chip scrolls off
        // screen. The picker grows from this label (hold3).
        // Beside a rail the header's chips never scroll off, and the field
        // names the network. A group's chip can't pick within it, so this
        // does there too.
        if (chips.length > 1 && (!c.hasRail || grouped))
          Align(
            alignment: AlignmentDirectional.centerStart,
            // Each room's newest message, watched here: the label
            // rebuilds when one changes, not with every snapshot.
            child: Consumer(
              builder: (_, ref, _) => SendLabel(
                swipe: controls.swipe,
                locked: !canSwitch,
                wide: wideSwipe,
                names: names,
                routes: chips,
                current: route,
                last: ref
                    .watch(
                      mergedConversationProvider(session, p.id).select(
                        (s) => IMap({
                          for (final e
                              in s.value ?? const IListConst<Event>([]))
                            if (e.delivery != Delivery.system) e.roomId: e.time,
                        }),
                      ),
                    )
                    .unlockView,
                onPick: composer.pickRoute,
              ),
            ),
          ),
        // One 48 dp surfaceContainer field, with add_circle first and the
        // emoji button (camera on phones) after the text. Beside it is a
        // primaryContainer circle (#457): mic when empty, otherwise send,
        // and a voice note's stop and send. Together they span the timeline
        // column, like the message list above them (Eli 12-05).
        SizedBox(
          key: controls.bar,
          width: double.infinity,
          // A sideways drag anywhere on the bar or beside it, the buttons too,
          // switches network while the box is empty (#389).
          child: NetworkSwipeArea(
            swipe: controls.swipe,
            enabled: wideSwipe,
            padding: EdgeInsets.fromLTRB(12, 0, 12, composerGap),
            // With a hardware keyboard, Enter sends and Shift+Enter
            // adds a line.
            child: CallbackShortcuts(
              bindings: {
                if (kIsWeb ||
                    defaultTargetPlatform == TargetPlatform.linux ||
                    defaultTargetPlatform == TargetPlatform.macOS ||
                    defaultTargetPlatform == TargetPlatform.windows)
                  const SingleActivator(LogicalKeyboardKey.enter): () {
                    if (text.mention.value case final q?) {
                      final List<Typer> rows = mentioned();
                      if (rows.isNotEmpty) {
                        text.completeMention(
                          q,
                          rows[text.mentionRow.value.clamp(0, rows.length - 1)],
                        );
                        return;
                      }
                    }
                    final String? prefix = text.shortcode;
                    if (prefix != null) {
                      final MapEntry<String, String>? alias = shortcodeMatches(
                        prefix.toLowerCase(),
                      ).firstOrNull;
                      if (alias != null) {
                        text.completeEmoji(prefix, alias.value);
                        return;
                      }
                    }
                    unawaited(
                      state.picks.isNotEmpty || state.voice != null
                          ? sendMedia()
                          : composer.send(),
                    );
                  },
              },
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (_, key) =>
                    key is KeyDownEvent &&
                        key.logicalKey == LogicalKeyboardKey.escape &&
                        escape()
                    ? KeyEventResult.handled
                    : KeyEventResult.ignored,
                child: composerSurface(
                  leave: () => !wideSwipe && controls.swipe.idle.value,
                  button: ListenableBuilder(
                    // While an edit is on its way, Send is for other words
                    // than those.
                    listenable: state.savingEdit == null
                        ? text.input
                        : Listenable.merge([text.input, text.draft]),
                    builder: (c, _) {
                      final bool typed = text.input.value.$1;
                      final bool saving =
                          state.savingEdit != null &&
                          text.draft.text.trim() == state.savingEdit;
                      final (
                        String tip,
                        IconData icon,
                        void Function()? action,
                      ) = state.recording
                          ? (
                              "Stop recording",
                              Symbols.stop_rounded,
                              composer.record,
                            )
                          : state.dictating
                          ? (
                              "Stop dictating",
                              Symbols.stop_rounded,
                              composer.stopDictating,
                            )
                          : state.voice != null
                          ? (
                              "Send voice note",
                              Symbols.arrow_upward_rounded,
                              sending ? null : sendMedia,
                            )
                          : typed || state.picks.isNotEmpty
                          ? (
                              "Send message",
                              Symbols.arrow_upward_rounded,
                              sending || saving
                                  ? null
                                  : state.picks.isNotEmpty
                                  ? sendMedia
                                  : () => unawaited(composer.send()),
                            )
                          : canStop
                          ? (
                              "Stop run",
                              Symbols.stop_rounded,
                              stopping.value == stopId || state.busy || sending
                                  ? null
                                  : () => unawaited(stopRun()),
                            )
                          : (
                              "Record voice",
                              Symbols.mic_rounded,
                              state.capturing || sending
                                  ? null
                                  : composer.record,
                            );
                      final bool directed =
                          typed &&
                          !state.busy &&
                          !state.hasMedia &&
                          state.editing == null &&
                          run?.state == RunState.working &&
                          outgoing != null &&
                          parts != null &&
                          parts.delivery.isNotEmpty;
                      final bool later =
                          scheduling &&
                          typed &&
                          !busy &&
                          !state.hasMedia &&
                          state.editing == null &&
                          state.reply == null &&
                          !directed;
                      return HoldOption(
                        label: later
                            ? "Schedule send"
                            : directed
                            ? "Delivery"
                            : "Dictate",
                        icon: later
                            ? Symbols.schedule_send_rounded
                            : directed
                            ? Symbols.send_rounded
                            : Symbols.speech_to_text_rounded,
                        onPick: later
                            ? () => unawaited(schedule())
                            : directed
                            ? () => unawaited(chooseDelivery())
                            : speech == null ||
                                  state.recording ||
                                  state.dictating ||
                                  state.capturing ||
                                  state.voice != null ||
                                  sending
                            ? null
                            : () => unawaited(dictate()),
                        onFeel: ref.read(preferencesProvider.notifier).tick,
                        child: composerButton(
                          c,
                          tip: tip,
                          destructive: tip == "Stop run",
                          icon: icon,
                          action: action,
                        ),
                      );
                    },
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (parts != null &&
                          outgoing != null &&
                          state.editing == null &&
                          !state.hasMedia &&
                          !state.busy &&
                          (parts.models.isNotEmpty ||
                              parts.commands.isNotEmpty))
                        ListenableBuilder(
                          listenable: Listenable.merge([
                            text.field,
                            text.draft,
                          ]),
                          builder: (c, _) {
                            final String draft = text.draft.text;
                            final List<AgentCommand> matches =
                                draft.startsWith("/")
                                ? parts.commands
                                      .where(
                                        (cmd) =>
                                            "/${cmd.name}".startsWith(draft),
                                      )
                                      .take(4)
                                      .toList()
                                : [];
                            final AgentModel? model = parts.models
                                .where((m) => m.active)
                                .firstOrNull;
                            return UnfoldSlot(
                              child: !text.field.hasFocus
                                  ? null
                                  : Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        if (parts.models.isNotEmpty)
                                          ActionChip(
                                            tooltip: "Change model",
                                            onPressed: () async {
                                              final AgentModel? picked =
                                                  await showModalBottomSheet<
                                                    AgentModel
                                                  >(
                                                    context: c,
                                                    builder: (sheet) => SafeArea(
                                                      child: ListView(
                                                        shrinkWrap: true,
                                                        children: [
                                                          for (final m
                                                              in parts.models)
                                                            ListTile(
                                                              title: Text(
                                                                m.label,
                                                              ),
                                                              selected:
                                                                  m.active,
                                                              trailing: m.active
                                                                  ? const Icon(
                                                                      Symbols
                                                                          .check_rounded,
                                                                    )
                                                                  : null,
                                                              onTap: () =>
                                                                  Navigator.pop(
                                                                    sheet,
                                                                    m,
                                                                  ),
                                                            ),
                                                        ],
                                                      ),
                                                    ),
                                                  );
                                              if (picked != null) {
                                                await changeModel(picked);
                                              }
                                            },
                                            label: Text(
                                              model?.label ?? "Model",
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            avatar: const Icon(
                                              Symbols.expand_more_rounded,
                                              size: 16,
                                            ),
                                          ),
                                        if (matches.isNotEmpty)
                                          ConstrainedBox(
                                            constraints: const BoxConstraints(
                                              maxHeight: 144,
                                            ),
                                            child: ListView(
                                              shrinkWrap: true,
                                              primary: false,
                                              children: [
                                                for (final cmd in matches)
                                                  ListTile(
                                                    dense: true,
                                                    title: Text("/${cmd.name}"),
                                                    subtitle:
                                                        cmd.description.isEmpty
                                                        ? null
                                                        : Text(
                                                            cmd.description,
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                          ),
                                                    onTap: () {
                                                      if (!current()) return;
                                                      final next =
                                                          "/${cmd.name} ";
                                                      text
                                                          .draft
                                                          .value = TextEditingValue(
                                                        text: next,
                                                        selection:
                                                            TextSelection.collapsed(
                                                              offset:
                                                                  next.length,
                                                            ),
                                                      );
                                                      text.field.requestFocus();
                                                    },
                                                  ),
                                              ],
                                            ),
                                          ),
                                      ],
                                    ),
                            );
                          },
                        ),
                      UnfoldSlot(
                        child: state.picks.isEmpty
                            ? null
                            : StagedPicks(
                                picks: state.picks.unlockView,
                                onRemove: composer.removePick,
                                onReview: state.uploading ? null : review,
                              ),
                      ),
                      UnfoldSlot(
                        child: switch (state.editing ?? state.reply) {
                          final Event r => _ReplyBar(
                            r,
                            editing: state.editing != null,
                            saving: state.savingEdit != null,
                          ),
                          null => null,
                        },
                      ),
                      Focus(
                        canRequestFocus: false,
                        skipTraversal: true,
                        onKeyEvent: (_, k) => text.mentionKey(k, mentioned()),
                        child: Actions(
                          actions: {
                            if (androidPaste)
                              PasteTextIntent: CallbackAction<PasteTextIntent>(
                                onInvoke: (intent) {
                                  unawaited(() async {
                                    if (await composer.pasteClipboardImage()) {
                                      return;
                                    }
                                    if (!c.mounted) return;
                                    final EditableTextState? editable =
                                        primaryFocus?.context
                                            ?.findAncestorStateOfType<
                                              EditableTextState
                                            >();
                                    if (editable != null) {
                                      await editable.pasteText(intent.cause);
                                    } else {
                                      final ClipboardData? data =
                                          await Clipboard.getData(
                                            Clipboard.kTextPlain,
                                          );
                                      if (c.mounted && data?.text != null) {
                                        composer.insert(data!.text!);
                                      }
                                    }
                                  }());
                                  return null;
                                },
                              ),
                          },
                          child: composerField(
                            c,
                            hint: state.dictating
                                ? "Listening…"
                                : state.picks.isNotEmpty
                                ? "Add a caption"
                                : run?.state == RunState.working &&
                                      state.editing == null
                                ? "Steer or ask"
                                : c.hasRail
                                ? "Message on ${names[route.roomId] ?? routeName(c, route)}"
                                : "Message",
                            controller: text.draft,
                            readOnly: busy,
                            contentInsertionConfiguration: canPasteImage
                                ? ContentInsertionConfiguration(
                                    allowedMimeTypes: imagePasteMimeTypes,
                                    onContentInserted: composer.insertContent,
                                  )
                                : null,
                            contextMenuBuilder: androidPaste
                                ? (_, editableTextState) =>
                                      _AndroidPasteContextMenu(
                                        editableTextState: editableTextState,
                                        onPasteImage:
                                            composer.pasteClipboardImage,
                                      )
                                : null,
                            // A voice note takes over the whole bar (#398).
                            covered: state.recording || state.voice != null,
                            cover: (field) => VoiceBar(
                              recording: state.recording,
                              draft: state.voice,
                              levels: controls.recorder.levels,
                              onDiscard: state.capturing || state.uploading
                                  ? null
                                  : () => composer.record(discard: true),
                              child: field,
                            ),
                            onChanged: composer.typed,
                            focusNode: text.field,
                            onTap: composer.tapped,
                            // Enter presses the focused button here,
                            // where the composer's own Enter sends.
                            leading: Shortcuts(
                              shortcuts: const {
                                SingleActivator(LogicalKeyboardKey.enter):
                                    ActivateIntent(),
                              },
                              // Above the composer, which grows by the staged
                              // row over the same time.
                              child: TweenAnimationBuilder(
                                tween: Tween<double>(
                                  end: state.picks.isEmpty ? 0 : stagedHeight,
                                ),
                                duration: c.motion,
                                curve: Unfold.curve,
                                builder: (c, staged, button) => MenuAnchor(
                                  controller: controls.attachMenu,
                                  onClose: composer.closeAttach,
                                  alignmentOffset: Offset(
                                    0,
                                    -panelHeight - 56 - staged,
                                  ),
                                  reservedPadding: const EdgeInsets.all(12),
                                  clipBehavior: Clip.antiAlias,
                                  style: const MenuStyle(
                                    shape: WidgetStatePropertyAll(
                                      RoundedRectangleBorder(
                                        borderRadius: BorderRadius.all(
                                          Radius.circular(16),
                                        ),
                                      ),
                                    ),
                                    padding: WidgetStatePropertyAll(
                                      EdgeInsets.zero,
                                    ),
                                  ),
                                  menuChildren: [
                                    if (popovers)
                                      Focus(
                                        focusNode: controls.attachFocus,
                                        child: SizedBox(
                                          width: 384,
                                          child: attachPanel,
                                        ),
                                      ),
                                  ],
                                  child: button,
                                ),
                                // A 48 dp target with the mocks' plain outlined
                                // add_circle (stock2, threads4).
                                child: SizedBox(
                                  height: 48,
                                  child: DictationLight(
                                    on: state.dictating,
                                    child: IconButton(
                                      style: IconButton.styleFrom(
                                        fixedSize: const Size.square(48),
                                      ),
                                      tooltip: state.attaching && !popovers
                                          ? "Keyboard"
                                          : "Attachments",
                                      color: state.attaching
                                          ? Theme.of(c).colorScheme.primary
                                          : Theme.of(c)
                                                .colorScheme
                                                .onSurfaceVariant,
                                      disabledColor: Theme.of(c).disabledColor,
                                      onPressed: busy || state.editing != null
                                          ? null
                                          : composer.attach,
                                      icon: Badge.count(
                                        count: state.picks.length,
                                        isLabelVisible: state.picks.isNotEmpty,
                                        child: Icon(
                                          state.attaching && !popovers
                                              ? Symbols.keyboard_rounded
                                              : Symbols.add_circle_rounded,
                                          size: 24,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            actions: _Unheard(
                              hidden: state.dictating,
                              child: popovers
                                  ? MenuAnchor(
                                      controller: controls.emojiMenu,
                                      alignmentOffset: Offset(
                                        -emojiPopoverSize.width,
                                        -emojiPopoverSize.height - 8,
                                      ),
                                      reservedPadding: const EdgeInsets.all(12),
                                      clipBehavior: Clip.antiAlias,
                                      style: const MenuStyle(
                                        alignment: AlignmentDirectional.topEnd,
                                        shape: WidgetStatePropertyAll(
                                          RoundedRectangleBorder(
                                            borderRadius: BorderRadius.all(
                                              Radius.circular(16),
                                            ),
                                          ),
                                        ),
                                        padding: WidgetStatePropertyAll(
                                          EdgeInsets.zero,
                                        ),
                                      ),
                                      menuChildren: [
                                        // Esc closes the picker first; see
                                        // openEmoji.
                                        CallbackShortcuts(
                                          bindings: {
                                            const SingleActivator(
                                              LogicalKeyboardKey.escape,
                                            ): emoji,
                                          },
                                          child: Focus(
                                            focusNode: controls.emojiFocus,
                                            child: SizedBox(
                                              width: emojiPopoverSize.width,
                                              child: EmojiPanel(
                                                popover: true,
                                                onPick: pickEmoji,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                      child: IconButton(
                                        key: controls.emojiButton,
                                        tooltip: "Emoji",
                                        color: c.muted,
                                        onPressed: sending ? null : emoji,
                                        icon: const Icon(
                                          Symbols.mood_rounded,
                                          size: 22,
                                        ),
                                      ),
                                    )
                                  : IconButton(
                                      tooltip: "Camera",
                                      color: c.muted,
                                      // An edit takes no attachments.
                                      onPressed: busy || state.editing != null
                                          ? null
                                          : () {
                                              ref
                                                  .read(
                                                    preferencesProvider
                                                        .notifier,
                                                  )
                                                  .tick();
                                              unawaited(composer.takePhoto());
                                            },
                                      icon: const Icon(
                                        Symbols.photo_camera_rounded,
                                        size: 22,
                                      ),
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        const _TrackersRemoved(),
        if (!popovers)
          // A short window has less room than a panel.
          Flexible(
            child: PopScope<void>(
              canPop: !(state.panel || state.attaching),
              onPopInvokedWithResult: (popped, _) {
                if (!popped && (state.panel || state.attaching)) {
                  composer.closePanels();
                }
              },
              child: PanelSlot(
                height: panelHeight,
                keyboard: keyboard,
                waiting: state.handoff,
                gap: 12 - composerGap,
                onHeight: (height) => controls.panel = height,
                onLift: (lifted) => controls.panelLifted = lifted,
                child: state.panel
                    ? CallbackShortcuts(
                        bindings: {
                          const SingleActivator(LogicalKeyboardKey.escape):
                              emoji,
                        },
                        child: Focus(
                          focusNode: controls.emojiFocus,
                          child: EmojiPanel(onPick: pickEmoji),
                        ),
                      )
                    : state.attaching
                    ? attachPanel
                    : null,
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _attach(BuildContext c, WidgetRef ref, String action) async {
    final LoomSession session = ref.read(currentSessionProvider);
    final (:Contact person, room: _, thread: _) = ref.read(currentChatProvider);
    final Composer composer = ref.read(composerProvider.notifier);
    switch (action) {
      case "Camera":
        await composer.takePhoto();
      case "File":
        await composer.pickFiles();
      case "Location":
        await composer.shareLocation(
          (point, route) => c.confirm(
            title: "Send your location?",
            action: "Send",
            icon: Symbols.location_on_rounded,
            subject: Text(
              [
                coords(point),
                if (point.accuracy case final a?) "±${a.round()} m",
              ].join(" · "),
              style: type(
                15,
                FontWeight.w400,
                Theme.of(c).colorScheme.onSurface,
              ),
            ),
            network: route.network,
            destructive: false,
            note:
                "Sent once to ${person.name} via "
                "${ref.read(controlProvider(session)).label(route.roomId, route.network.label)}",
          ),
        );
      case "Poll":
        // The chat it is for: the route can change while it is written.
        final String room = ref.read(chatRouteProvider).roomId;
        PollRules takes(RoomSummary? chat) =>
            (canHide: chat?.hiddenPolls ?? false, limits: pollLimits(chat));
        final ProviderListenable<RoomSummary?> row = roomMapProvider(session)
            .select((rooms) => rooms.value?[room]);
        final now = ValueNotifier<PollRules>(takes(ref.read(row)));
        final ProviderSubscription<RoomSummary?> follow = ref.listenManual(
          row,
          (_, chat) {
            if (chat != null) now.value = takes(chat);
          },
        );
        await showPollForm(
          c,
          takes: now,
          onSend: (poll) => composer.sendPoll(room, poll),
        );
        follow.close();
      case "Contact":
        final Iterable<Contact> people =
            ref
                .read(contactsProvider(session))
                .value
                ?.where(
                  (p) => p.kind != Kind.channels && p.routes.isNotEmpty,
                ) ??
            const [];
        final String? handle = await showDialog<String>(
          context: c,
          builder: (c) => Dialog(
            child: ListView(
              shrinkWrap: true,
              children: [
                const Section("Share a contact"),
                for (final p in people)
                  ListTile(
                    title: Text(p.name),
                    subtitle: Text(shownHandle(p.routes.first.handle)),
                    leading: Avatar(p, size: 40),
                    onTap: () =>
                        Navigator.pop(c, "${p.name}: ${p.routes.first.handle}"),
                  ),
              ],
            ),
          ),
        );
        if (c.mounted && handle != null) composer.insert(handle);
    }
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DoubleProperty("padding", padding))
      ..add(DoubleProperty("keyboard", keyboard))
      ..add(ObjectFlagProperty.has("onReact", onReact));
  }
}

/// Android text-selection toolbar that surfaces "Paste" when the system
/// clipboard holds an image (`image/*`), even without plain text, and routes
/// image pastes through the composer's staged attachment flow.
class _AndroidPasteContextMenu extends HookWidget {
  const new({required this.editableTextState, required this.onPasteImage});

  final EditableTextState editableTextState;
  final Future<bool> Function() onPasteImage;

  @override
  Widget build(BuildContext context) {
    final AsyncSnapshot<bool> image = useFuture(
      useMemoized(hasClipboardImage, const []),
    );
    final List<ContextMenuButtonItem> items = List.of(
      editableTextState.contextMenuButtonItems,
    );
    if (image.data ?? false) {
      void paste() {
        editableTextState.hideToolbar();
        unawaited(() async {
          if (!await onPasteImage() && editableTextState.mounted) {
            await editableTextState.pasteText(SelectionChangedCause.toolbar);
          }
        }());
      }

      final int existing = items.indexWhere(
        (item) => item.type == ContextMenuButtonType.paste,
      );
      if (existing >= 0) {
        items[existing] = ContextMenuButtonItem(
          onPressed: paste,
          type: ContextMenuButtonType.paste,
          label: items[existing].label,
        );
      } else {
        final int afterCopy = items.lastIndexWhere(
          (item) =>
              item.type == ContextMenuButtonType.cut ||
              item.type == ContextMenuButtonType.copy,
        );
        items.insert(
          afterCopy >= 0 ? afterCopy + 1 : 0,
          ContextMenuButtonItem(
            onPressed: paste,
            type: ContextMenuButtonType.paste,
          ),
        );
      }
    }
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: editableTextState.contextMenuAnchors,
      buttonItems: items,
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(
        DiagnosticsProperty<EditableTextState>(
          "editableTextState",
          editableTextState,
        ),
      )
      ..add(
        ObjectFlagProperty<Future<bool> Function()>.has(
          "onPasteImage",
          onPasteImage,
        ),
      );
  }
}

/// The field's trailing button, out of the way while dictating: a photo or an
/// emoji would land in the middle of what is being typed.
class _Unheard extends StatelessWidget {
  const new({required this.hidden, required this.child});
  final bool hidden;
  final Widget child;

  @override
  Widget build(BuildContext c) => IgnorePointer(
    ignoring: hidden,
    child: ExcludeSemantics(
      excluding: hidden,
      child: AnimatedOpacity(
        opacity: hidden ? 0 : 1,
        duration: c.motion,
        child: child,
      ),
    ),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(FlagProperty("hidden", value: hidden, ifTrue: "hidden"));
  }
}

/// Composer errors take stock3's red failed treatment: the error icon and
/// colour. A blocked location opens the app's settings on Android.
class _ErrorLine extends StatelessWidget {
  const new(this.error);
  final String? error;

  @override
  Widget build(
    BuildContext c,
  ) => // Composer errors take stock3's red failed treatment: the
      // error icon and colour. A blocked location opens the app's
      // settings on Android.
      GestureDetector(
        onTap:
            error == LocationUnavailable.blocked &&
                !kIsWeb &&
                defaultTargetPlatform == TargetPlatform.android
            ? () => unawaited(Geolocator.openAppSettings())
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 6,
            children: [
              Icon(
                Symbols.error_rounded,
                size: 16,
                color: Theme.of(c).colorScheme.error,
              ),
              Flexible(
                child: Text(
                  error ?? "Send not confirmed. Check the conversation before trying again.",
                  style: type(
                    13,
                    FontWeight.w500,
                    Theme.of(c).colorScheme.error,
                  ),
                ),
              ),
            ],
          ),
        ),
      );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("error", error));
  }
}

/// Emoji for the ":shortcode" being typed.
@Dependencies([chatControls])
class _Shortcodes extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final ComposerText text = ref.watch(
      chatControlsProvider.select((c) => c.text),
    );
    return ValueListenableBuilder(
      valueListenable: text.input,
      builder: (c, state, _) {
        final String? prefix = state.$2;
        if (prefix == null) return const SizedBox.shrink();
        final Iterable<MapEntry<String, String>> matches = shortcodeMatches(
          prefix.toLowerCase(),
        ).take(5);
        if (matches.isEmpty) return const SizedBox.shrink();
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final alias in matches)
                TextButton(
                  onPressed: () => text.completeEmoji(prefix, alias.value),
                  child: Text("${alias.value} :${alias.key}:"),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Whether the picker has "@room" in this chat, or null while that is still
/// being asked. The picker waits for it, so it opens with every row in place
/// and none arrives under a finger (#239). The chat asks as it opens, so the
/// wait is over before an "@" is typed.
bool? _roomMention(AsyncValue<bool> answer) =>
    answer.hasValue ? answer.value : (answer.isLoading ? null : false);

/// The @ picker (M3 menu, no mock): above the composer at the field's start,
/// a row per person with their face, name and handle; arrows move the
/// highlight, Enter or Tab picks, Esc closes it.
@Dependencies([chatRoute, chatAdapter, chatControls])
class _MentionPicker extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final Endpoint route = ref.watch(chatRouteProvider);
    final ChatAdapter adapter = ref.watch(chatAdapterProvider);
    final ComposerText text = ref.watch(
      chatControlsProvider.select((c) => c.text),
    );
    return ValueListenableBuilder(
      valueListenable: text.mention,
      builder: (c, query, _) {
        if (query == null || !adapter.members) {
          return const SizedBox.shrink();
        }
        return Consumer(
          builder: (c, ref, _) {
            final List<Typer> matches = mentionMatches(
              ref
                      .watch(roomMembersProvider(session, route.roomId))
                      .value
                      ?.unlockView ??
                  const [],
              query,
              ref.watch(profilesProvider(session)),
              room: _roomMention(
                ref.watch(roomMentionProvider((session, route.roomId))),
              ),
            );
            if (matches.isEmpty) return const SizedBox.shrink();
            return Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(60, 0, 12, 6),
                child: ValueListenableBuilder(
                  valueListenable: text.mentionRow,
                  builder: (c, pick, _) => MentionMenu(
                    people: matches,
                    highlight: pick.clamp(0, matches.length - 1),
                    onPick: (p) => text.completeMention(query, p),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// The message being replied to or edited, above the field. Tapping
/// it goes to that message.
@Dependencies([currentChat, chatRooms, Composer, ChatHistory])
class _ReplyBar extends ConsumerWidget {
  const new(this.r, {required this.editing, required this.saving});
  final Event r;
  final bool editing;

  /// The edit was sent and is waiting for its answer.
  final bool saving;

  /// Its event ID; a message still being sent has only its row's.
  String get _id => r.eventId ?? r.id;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final (person: Contact(:String name), room: _, thread: _) = ref.watch(
      currentChatProvider,
    );
    final bool group = ref.watch(chatRoomsProvider.select((r) => r.group));
    final Composer composer = ref.watch(composerProvider.notifier);
    final Event r = isReplyById(this.r)
        ? ref
                  .watch(
                    quotedProvider(
                      ref.watch(currentSessionProvider),
                      this.r.roomId,
                      _id,
                    ),
                  )
                  .value ??
              this.r
        : this.r;
    final PreviewPresentation preview = eventPreview(r, previewOf);
    final bool thumb = r.media != null && QuoteThumb.shows(r.media!);
    final bool seeking = ref.watch(
      chatHistoryProvider.select((s) => s.seeking == _id),
    );
    // A click here counts as one in the field, which keeps its focus.
    return TextFieldTapRegion(
      child: Semantics(
        container: true,
        button: true,
        hint: "Go to message",
        // Its ink is drawn here, inside the message bar's rounded corners.
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () => unawaited(
              ref
                  .read(chatHistoryProvider.notifier)
                  .openQuoted(room: r.roomId, id: _id),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
              child: Row(
                spacing: 6,
                children: [
                  SizedBox.square(
                    dimension: 16,
                    child: AnimatedSwitcher(
                      duration: c.motion,
                      child: seeking
                          ? CircularProgressIndicator(
                              key: const ValueKey("seeking"),
                              strokeWidth: 2,
                              color: c.muted,
                            )
                          : Icon(
                              key: ValueKey(saving),
                              saving
                                  ? Symbols.schedule_rounded
                                  : editing
                                  ? Symbols.edit_rounded
                                  : Symbols.reply_rounded,
                              semanticLabel: saving ? "Saving edit" : null,
                              size: 16,
                              color: c.muted,
                            ),
                    ),
                  ),
                  // A1: who wrote the message, in their
                  // hue, never the chat's name; without
                  // a sender, only the preview (Eli 12-05).
                  if (editing
                          ? "Editing"
                          : replyBarSenderName(
                              r,
                              groupRoom: group,
                              peerName: name,
                            )
                      case final who?)
                    Text(
                      who,
                      style: type(
                        13,
                        FontWeight.w600,
                        !editing && r.delivery == Delivery.received
                            ? nameHue(r.sender ?? who)
                            : Theme.of(c).colorScheme.primary,
                      ),
                    ),
                  if (thumb)
                    QuoteThumb(
                      media: r.media!,
                      size: 28,
                      fallback: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: Theme.of(c)
                              .colorScheme
                              .surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Icon(
                          QuoteThumb.icon(r.media!),
                          size: 16,
                          color: c.muted,
                        ),
                      ),
                    )
                  else if (preview.icon case final icon?)
                    Icon(icon, size: 16, color: c.muted),
                  Expanded(
                    child: Text(
                      preview.text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: type(13, FontWeight.w400, c.muted),
                    ),
                  ),
                  IconButton(
                    tooltip: editing ? "Cancel edit" : "Cancel reply",
                    visualDensity: VisualDensity.compact,
                    iconSize: 18,
                    onPressed: editing
                        ? composer.cancelEdit
                        : composer.cancelReply,
                    icon: const Icon(Symbols.close_rounded),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<Event>("r", r))
      ..add(FlagProperty("editing", value: editing, ifTrue: "editing"))
      ..add(FlagProperty("saving", value: saving, ifTrue: "saving"));
  }
}

/// How many trackers were stripped from the links typed (#172), with Undo.
@Dependencies([chatControls])
class _TrackersRemoved extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final ComposerText text = ref.watch(
      chatControlsProvider.select((c) => c.text),
    );
    return ListenableBuilder(
      listenable: text.draft,
      builder: (c, _) {
        final int n = text.trackersRemoved;
        final ColorScheme cs = Theme.of(c).colorScheme;
        return UnfoldSlot(
          child: n == 0
              ? null
              : Padding(
                  padding: const EdgeInsets.fromLTRB(28, 0, 16, 4),
                  child: Row(
                    spacing: 6,
                    children: [
                      Icon(
                        Symbols.verified_user_rounded,
                        size: 16,
                        fill: 1,
                        color: cs.primary,
                      ),
                      Text(
                        "$n tracker${n == 1 ? "" : "s"} removed",
                        style: type(12, FontWeight.w500, c.muted),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: text.undoStrip,
                        child: const Text("Undo"),
                      ),
                    ],
                  ),
                ),
        );
      },
    );
  }
}

/// Never reassign an old room or replay its failed sends. Review the current
/// sending identity and destination before opening a separate live chat.
class _PreviousLogin extends HookConsumerWidget {
  const new({required this.peer, required this.own});
  final String peer;
  final String? own;
  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(FlagProperty("hasPeer", value: peer.isNotEmpty, ifTrue: "yes"))
      ..add(FlagProperty("hasSender", value: own != null, ifTrue: "yes"));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final OpenBubblesNetwork network = useListenable(
      ref.watch(openBubblesProvider),
    );
    final List<String> senders = network.handles
        .where((h) => h.toLowerCase() != peer.toLowerCase())
        .toList();
    final bool available =
        network.connected && senders.isNotEmpty && network.historyScope != null;
    return SafeArea(
      top: false,
      child: ListTile(
        leading: const Icon(Symbols.lock_rounded),
        title: Text(
          available
              ? "History from a previous iMessage login"
              : "iMessage is disconnected",
        ),
        subtitle: Text(
          available ? "Continue chat" : "Open iMessage settings",
          style: TextStyle(color: Theme.of(context).colorScheme.primary),
        ),
        onTap: () async {
          if (!available) {
            await context.openPage<void>(localApplePage());
            return;
          }
          final String? scope = network.historyScope;
          final String? sender = senders.contains(own)
              ? own
              : senders.length == 1
              ? senders.single
              : await showDialog<String>(
                  context: context,
                  builder: (c) => SimpleDialog(
                    title: const Text("Send from"),
                    children: [
                      for (final handle in senders)
                        SimpleDialogOption(
                          onPressed: () => Navigator.pop(c, handle),
                          child: Text(appleHandleLabel(handle)),
                        ),
                    ],
                  ),
                );
          if (sender != null &&
              context.mounted &&
              network.connected &&
              network.historyScope == scope &&
              network.handles.contains(sender)) {
            await context.openPage<void>(continueApplePage(sender, peer));
          }
        },
      ),
    );
  }
}
