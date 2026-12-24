import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, StringProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/empty_state.dart";
import "../../../components/search_text.dart";
import "../../conversation/application/message_search.dart";
import "../../conversation/application/timeline.dart";
import "../../conversation/domain/sender_label.dart";
import "../../conversation/presentation/open_chat.dart";
import "../../networks/chat_adapter.dart";
import "../../networks/registry.dart"
    show NetworkRegistry, networkRegistryProvider, roomMapProvider;
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../application/address_book.dart";
import "../domain/app_profile.dart";

/// Search within one person's or group's messages, from their contact page
/// (#256).
///
/// A chat that is not encrypted is searched by the homeserver, through all
/// of its history. An end-to-end encrypted chat cannot be: the server holds
/// only ciphertext, so Loom searches what is loaded on this device and says
/// so, with a way to load more. A hit opens the chat on that message, with
/// every other hit one step away.
class ContactSearchPage extends ConsumerStatefulWidget {
  const new({required this.person, super.key});
  final Contact person;

  @override
  ConsumerState<ContactSearchPage> createState() => _ContactSearchState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("person", person.id));
  }
}

/// How each of a contact's chats can be searched.
typedef _Scope = ({
  /// Not encrypted: the homeserver searches these.
  List<String> open,

  /// End-to-end encrypted: only what is loaded here can be searched.
  List<String> encrypted,

  /// Kept on this device alone, whole, with no server to ask.
  List<String> onDevice,
});

class _ContactSearchState extends ConsumerState<ContactSearchPage> {
  String _term = "";
  Timer? _debounce;

  /// Bumped by every new search, so a slow answer to an old one is dropped.
  int _search = 0;
  final _serverHits = <MessageHit>[];
  String? _next;

  /// Every token the server gave for a next page of this search. One it
  /// gives twice only leads round again, so it ends the search.
  final _tokens = <String>{};

  /// The rooms the server answered this search for, once it has. The core
  /// keeps a room from the server unless it is known not to be encrypted,
  /// whatever the room list here says, and those are searched on the device.
  Set<String>? _answered;
  bool _asking = false;
  bool _serverFailed = false;

  /// Encrypted chats loaded back to their first message.
  final _atStart = <String>{};
  bool _loadingEarlier = false;

  _Scope get _scope {
    final LoomSession session = ref.read(currentSessionProvider);
    final Map<String, RoomSummary> rooms =
        ref.read(roomMapProvider(session)).value ?? const {};
    final NetworkRegistry registry = ref.read(networkRegistryProvider(session));
    final ({List<String> encrypted, List<String> onDevice, List<String> open})
    scope = (open: <String>[], encrypted: <String>[], onDevice: <String>[]);
    for (final Endpoint r in widget.person.routes) {
      if (registry.forRoom(r.roomId).deviceOnly) {
        scope.onDevice.add(r.roomId);
      } else if (rooms[r.roomId]?.encrypted ?? true) {
        // A room not known yet is not handed to the server either.
        scope.encrypted.add(r.roomId);
      } else {
        scope.open.add(r.roomId);
      }
    }
    return scope;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _changed(String value) {
    final String term = value.trim();
    if (term == _term) return;
    _debounce?.cancel();
    _search++;
    setState(() {
      _term = term;
      _serverHits.clear();
      _next = null;
      _tokens.clear();
      _answered = null;
      _serverFailed = false;
      _asking = term.isNotEmpty && _scope.open.isNotEmpty;
    });
    // The device answers as each letter is typed; the server is asked once
    // the typing pauses.
    if (_asking) {
      _debounce = Timer(const Duration(milliseconds: 300), _ask);
    }
  }

  Future<void> _ask() async {
    final LoomSession session = ref.read(currentSessionProvider);
    final int search = _search;
    final List<String> rooms = _scope.open;
    if (_term.isEmpty || rooms.isEmpty) return;
    if (!_asking) setState(() => _asking = true);
    try {
      final MessageSearchPage page = await session.searchMessages(
        rooms: rooms,
        term: _term,
        nextBatch: _next,
      );
      if (!mounted || search != _search) return;
      setState(() {
        // Only about the rooms that were asked about, whatever comes back.
        final Set<String> answered = {
          for (final id in page.rooms)
            if (rooms.contains(id)) id,
        };
        _answered = answered;
        _serverHits.addAll(page.hits.where((h) => answered.contains(h.roomId)));
        final String? next = page.nextBatch;
        _next = next != null && _tokens.add(next) ? next : null;
        _asking = false;
      });
    } on Object {
      if (!mounted || search != _search) return;
      // Offline, or a server without search: the loaded messages are still
      // searched, and the page says that is all that was.
      setState(() {
        _serverFailed = true;
        _next = null;
        _asking = false;
      });
    }
  }

  /// Loads more history of the chats searched on this device, which then
  /// search themselves: the hits follow the timelines.
  Future<void> _loadEarlier(List<String> rooms) async {
    final LoomSession session = ref.read(currentSessionProvider);
    if (_loadingEarlier) return;
    setState(() => _loadingEarlier = true);
    final NetworkRegistry registry = ref.read(networkRegistryProvider(session));
    try {
      await Future.wait([
        for (final room in rooms)
          if (!_atStart.contains(room))
            () async {
              final ChatAdapter chat = registry.forRoom(room).chat;
              for (var i = 0; i < 5; i++) {
                if (await chat.older(room)) {
                  _atStart.add(room);
                  break;
                }
              }
            }(),
      ]);
    } on Object {
      // Offline: what is loaded stays searched, and the button stays.
    } finally {
      if (mounted) setState(() => _loadingEarlier = false);
    }
  }

  void _open(List<FoundMessage> hits, int index) {
    FocusScope.of(context).unfocus();
    ref
        .read(foundInChatProvider.notifier)
        .show(
          rooms: {for (final r in widget.person.routes) r.roomId},
          keys: [for (final h in hits) (h.roomId, h.id)],
          at: index,
        );
    openChat(context, widget.person, room: hits[index].roomId);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    final Contact p = widget.person;
    final LoomSession session = ref.watch(currentSessionProvider);
    // Watched so a room turning out encrypted, or arriving, moves it.
    final AsyncValue<Map<String, RoomSummary>> rooms = ref.watch(
      roomMapProvider(session),
    );
    ref.watch(networkRegistryProvider(session));
    final ({List<String> encrypted, List<String> onDevice, List<String> open})
    scope = _scope;
    // Open as far as the room list knows, but kept from the server.
    final Set<String>? answered = _answered;
    final List<String> unsure = [
      if (answered != null && !_serverFailed)
        for (final room in scope.open)
          if (!answered.contains(room)) room,
    ];
    final List<String> paged = [
      ...scope.encrypted,
      if (_serverFailed) ...scope.open else ...unsure,
    ];
    final timelines = <String, AsyncValue<IList<Event>>>{
      for (final room in [...paged, ...scope.onDevice])
        room: ref.watch(timelineProvider(session, room)),
    };
    final loaded = <Event>[for (final t in timelines.values) ...?t.value];
    // Chats still opening have messages this has not looked at yet.
    final bool opening = [
      rooms,
      ...timelines.values,
    ].any((t) => !t.hasValue && !t.hasError);
    final List<String> unopened = [
      for (final MapEntry(key: room, value: t) in timelines.entries)
        if (!t.hasValue && t.hasError) room,
    ];
    final List<Event> limited = [
      for (final e in loaded)
        if (paged.contains(e.roomId)) e,
    ];
    final Profiles profiles = ref.watch(profilesProvider(session));
    final Map<String, String> labels = ref.watch(
      controlProvider(session).select(
        (policy) => {
          for (final r in p.routes)
            r.roomId: policy.label(r.roomId, r.network.label),
        },
      ),
    );
    // The person's own name only for the one a direct chat is with: anyone
    // else whose message turns up in it is not passed off as them.
    String name(String roomId, String userId) {
      final RoomSummary? room = rooms.value?[roomId];
      return profiles[userId]?.name ??
          (room != null && room.isDirect && room.dmUser == userId
              ? p.name
              : senderLabel(null, userId));
    }

    final List<FoundMessage> hits = mergeFound(
      serverFound(_serverHits, me: session.userId(), name: name),
      searchLoaded(loaded, _term),
    );
    final MaterialLocalizations dates = MaterialLocalizations.of(context);
    final ({int readable, int undecrypted}) counts = searchableCount(limited);
    final bool complete = paged.every(_atStart.contains);
    final String? limits = opening || unopened.isNotEmpty && loaded.isEmpty
        ? null
        : searchLimits(
            encrypted: scope.encrypted.length,
            open: scope.open.length - unsure.length,
            unsure: unsure.length,
            serverFailed: _serverFailed,
            readable: counts.readable,
            undecrypted: counts.undecrypted,
            complete: complete,
            since: limited.isEmpty
                ? null
                : dates.formatShortDate(
                    limited
                        .map((e) => e.time)
                        .reduce((a, b) => a.isBefore(b) ? a : b)
                        .toLocal(),
                  ),
          );
    final TextStyle body = type(14, FontWeight.w400, cs.onSurfaceVariant);

    return Scaffold(
      appBar: AppBar(title: const Text("Search messages")),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: TextField(
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    onChanged: _changed,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Symbols.search_rounded),
                      hintText: "Search messages with ${p.name}",
                    ),
                  ),
                ),
                // Always in the column, so rows never shift when the
                // server is asked.
                SizedBox(
                  height: 4,
                  child: _asking || _loadingEarlier || opening
                      ? const LinearProgressIndicator()
                      : null,
                ),
                Expanded(
                  child: ListView.builder(
                    padding: EdgeInsets.only(
                      bottom: MediaQuery.paddingOf(context).bottom + 24,
                    ),
                    // The hits, then what the search could not look at.
                    itemCount: hits.length + 1,
                    itemBuilder: (context, index) {
                      if (index < hits.length) {
                        final FoundMessage hit = hits[index];
                        return ListTile(
                          key: ValueKey((hit.roomId, hit.id)),
                          title: Row(
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            spacing: 8,
                            children: [
                              Expanded(
                                child: Text(
                                  [
                                    hit.sender ?? "You",
                                    // Which chat, when the person has
                                    // more than one.
                                    if (p.routes.length > 1)
                                      ?labels[hit.roomId],
                                  ].join(" · "),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: type(
                                    15,
                                    FontWeight.w600,
                                    cs.onSurface,
                                  ),
                                ),
                              ),
                              Text(
                                dates.formatShortDate(hit.time.toLocal()),
                                style: type(
                                  12,
                                  FontWeight.w500,
                                  cs.onSurfaceVariant,
                                ).merge(figures),
                              ),
                            ],
                          ),
                          subtitle: Text.rich(
                            searchHits(
                              searchSnippet(flatText(hit.body), _term),
                              _term,
                              body,
                              cs.primary,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => _open(hits, index),
                        );
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_next != null && !_asking)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton(
                                  onPressed: () => unawaited(_ask()),
                                  child: const Text("Show earlier matches"),
                                ),
                              ),
                            ),
                          if (_term.isEmpty)
                            const EmptyState(
                              Symbols.search_rounded,
                              "Search this chat",
                              "Type a word or phrase to find the messages "
                                  "it is in.",
                            )
                          else if (hits.isEmpty &&
                              unopened.isNotEmpty &&
                              !opening) ...[
                            const EmptyState(
                              Symbols.error_rounded,
                              "Can't load these messages",
                              "Check your connection, then try again.",
                            ),
                            Center(
                              child: FilledButton.tonal(
                                onPressed: () {
                                  for (final room in unopened) {
                                    ref.invalidate(
                                      timelineProvider(session, room),
                                    );
                                  }
                                },
                                child: const Text("Try again"),
                              ),
                            ),
                          ] else if (hits.isEmpty && !_asking && !opening)
                            EmptyState(
                              Symbols.search_off_rounded,
                              "No matches",
                              "No message here contains \u201c$_term\u201d.",
                            ),
                          if (limits != null)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                spacing: 12,
                                children: [
                                  Icon(
                                    scope.encrypted.isEmpty
                                        ? Symbols.cloud_off_rounded
                                        : Symbols.lock_rounded,
                                    size: 18,
                                    color: cs.onSurfaceVariant,
                                  ),
                                  Expanded(
                                    child: Text(
                                      limits,
                                      style: body.copyWith(height: 20 / 14),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          // Gone once there is nothing earlier to load.
                          if (limits != null && !complete)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(50, 8, 20, 0),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: FilledButton.tonal(
                                  onPressed: () =>
                                      unawaited(_loadEarlier(paged)),
                                  child: const Text("Load earlier messages"),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
