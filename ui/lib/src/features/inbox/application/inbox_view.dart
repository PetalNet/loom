import "dart:math" as math;

import "package:collection/collection.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:freezed_annotation/freezed_annotation.dart";
import "package:hooks_riverpod/hooks_riverpod.dart"
    show ProviderListenableSelect;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart" show IconData;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../../components/search_text.dart";
import "../../conversation/domain/verification_code.dart";
import "../../conversation/presentation/body_text.dart" show previewOf;
import "../../networks/registry.dart";
import "../../people/application/address_book.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "inbox_rows.dart";

part "inbox_view.freezed.dart";
part "inbox_view.g.dart";

/// The tab an inbox opens on, and whether it is the panel beside the rail.
typedef InboxStart = ({String tab, bool panel});

@Riverpod(dependencies: [])
InboxStart inboxStart(Ref ref) => throw UnimplementedError();

/// What the Chats list shows (#242): the inbox itself, or one of the places
/// a chat can be put out of it. One switcher is the only way in to each, so
/// Search has no folders of its own for them. Codes lists the chats whose
/// newest message is a sign-in code (#443); the ones older than
/// [codeShelfLife] are only there, out of Recent and Unread. Later views (companies and
/// promotions, spam) are further values here.
enum ChatsView {
  recent("Recent", Symbols.schedule_rounded),
  unread("Unread", Symbols.mark_chat_unread_rounded),
  invites("Invites", Symbols.mail_rounded),
  codes("Codes", Symbols.password_rounded),
  archive("Archive", Symbols.archive_rounded),
  low("Low priority", Symbols.low_priority_rounded);

  new(this.label, this.icon);
  final String label;
  final IconData icon;

  /// Whether [row] is listed in this view. A code that arrived before
  /// [tuckedBefore] has left Recent and Unread for Codes. [from] says how a
  /// code in its newest message would be worded.
  bool lists(
    ThreadRow row, {
    required DateTime tuckedBefore,
    required CodeSource from,
  }) => switch (this) {
    recent => row.folder == Folder.inbox && !staleCode(row, tuckedBefore, from),
    unread =>
      row.folder == Folder.inbox &&
          row.unread > 0 &&
          !staleCode(row, tuckedBefore, from),
    invites => row.folder == Folder.invites,
    codes => row.folder == Folder.inbox && codeOf(row.latest, from) != null,
    archive => row.folder == Folder.archive,
    low => row.folder == Folder.low,
  };

  /// Recent and Unread are the Chats list; the others list whatever was put
  /// there, channels included.
  bool get everyKind => this != recent && this != unread;
}

/// What the inbox is narrowed to.
@freezed
abstract class InboxFilter with _$InboxFilter {
  const factory({
    /// Search, Chats and Channels are the bar's three destinations (#386).
    required String tab,

    /// In the panel beside the rail, which has the pins: here they are rows
    /// among the others.
    @Default(false) bool panel,

    /// Which of Chats' views shows (#242).
    @Default(ChatsView.recent) ChatsView view,

    /// Search looks everywhere, with one filter of its own for the bridges'
    /// chats, which no view lists.
    @Default("All") String folder,
    @Default("") String query,

    /// Search's login, by its scope.
    String? account,
  }) = _InboxFilter;

  const new _();

  bool get searching => tab == "Search";
  bool get channels => tab == "Channels";
  bool get chats => tab == "Chats";
  bool get agents => tab == "Agents";

  /// The Chats list itself, not one of its other views.
  bool get recent => chats && view == ChatsView.recent;
}

@Riverpod(dependencies: [inboxStart])
class InboxFilters extends _$InboxFilters {
  @override
  InboxFilter build() {
    final (:String tab, :bool panel) = ref.read(inboxStartProvider);
    return InboxFilter(tab: tab, panel: panel);
  }

  /// Goes to a tab. Search starts afresh each time.
  void go(String tab) => state = InboxFilter(tab: tab, panel: state.panel);
  void show(ChatsView view) => state = state.copyWith(view: view);
  void folder(String folder) => state = state.copyWith(folder: folder);
  void query(String query) => state = state.copyWith(query: query);
  void account(String? account) => state = state.copyWith(account: account);
}

/// One listed chat.
@freezed
abstract class InboxEntry with _$InboxEntry {
  const factory({
    /// The chat as the filter shows it.
    required ThreadRow row,

    /// The complete person: a login's filter narrows the row, and opening or
    /// pinning it still means the full contact.
    required ThreadRow full,
  }) = _InboxEntry;

  const new _();

  String get id => row.contact.id;
  Contact get person => full.contact;
}

/// A pinned contact, which may not have a chat yet.
typedef InboxPin = ({Contact person, InboxEntry? entry});

/// What the inbox lists.
@freezed
abstract class InboxView with _$InboxView {
  const factory({
    /// Whether the room list is still loading, failed or is here.
    required AsyncValue<void> rooms,

    /// Every chat listed, by contact ID.
    required IMap<String, InboxEntry> entries,

    /// The rows, in order, without what [pins] shows above them.
    required IList<String> visible,

    /// Chats in a Matrix space or a bridged community that are still in
    /// Chats: Channels lists them under their space so it can be browsed, and
    /// sent over in one go (#248).
    required IList<String> waiting,

    /// Archived chats of agents, which the Agents tab keeps at its foot.
    required IList<String> archived,

    /// Invites nobody has answered yet, whichever view shows. This account's
    /// own requests to join wait for somebody else, so they don't count.
    required int invites,

    /// Pins lead Chats and Channels, by the person's ID and in their order.
    required IList<String> pinIds,
    required IMap<String, InboxPin> pins,
  }) = _InboxView;
}

@Riverpod(dependencies: [InboxFilters])
InboxView inboxView(Ref ref) {
  final LoomSession session = ref.watch(currentSessionProvider);
  final InboxFilter filter = ref.watch(inboxFiltersProvider);
  final bool searching = filter.searching;
  final AsyncValue<IList<ThreadRow>> rows = ref.watch(
    inboxRowsProvider(
      session,
      all: filter.chats && !filter.view.everyKind,
      account: filter.account,
    ),
  );
  final ({IList<Contact> cards, IList<String> pins}) book = ref.watch(
    addressBookProvider(session)
        .select((b) => (pins: b.pinIds.lock, cards: b.cards.lock)),
  );
  final IList<ThreadRow> data = rows.value ?? const IListConst<ThreadRow>([]);
  final String query = filter.query.toLowerCase();
  // A code older than about a day is tucked into Codes (#443).
  final DateTime tuckedBefore = ref.watch(codesTuckedBeforeProvider);
  final ISet<String> direct = filter.chats
      ? ref.watch(
          roomMapProvider(session).select(
            (rooms) => ISet({
              for (final r in rooms.value?.values ?? const <RoomSummary>[])
                if (r.isDirect && !r.invite) r.id,
            }),
          ),
        )
      : const ISet<String>.empty();
  final ISet<String> asked = filter.chats
      ? ref.watch(
          roomMapProvider(session).select(
            (rooms) => ISet({
              for (final r in rooms.value?.values ?? const <RoomSummary>[])
                if (r.asked) r.id,
            }),
          ),
        )
      : const ISet<String>.empty();
  bool listed(ThreadRow r) => searching
      ? filter.folder == "All" || r.folder == Folder.bridges
      : filter.chats
      ? filter.view.lists(
          r,
          tuckedBefore: tuckedBefore,
          from: CodeSource.of(
            direct: direct.contains(r.latest.roomId),
            name: r.contact.name,
          ),
        )
      : r.folder == Folder.inbox;
  bool named(ThreadRow r) => r.contact.name.toLowerCase().contains(query);
  // An agent's archived chat is under Agents, and only there.
  bool elsewhere(ThreadRow r) =>
      filter.chats &&
      filter.view == ChatsView.archive &&
      r.contact.kind == Kind.agents;
  final String tab = filter.tab.toLowerCase();
  final List<ThreadRow> matches = [
    for (final r in data)
      if (listed(r) &&
          !elsewhere(r) &&
          (searching ||
              filter.chats && filter.view.everyKind ||
              r.contact.kind.name == tab) &&
          (query.isEmpty ||
              named(r) ||
              flatText(previewOf(r.latest.body)).toLowerCase().contains(query)))
        r,
  ];
  // Search ranks name matches above message matches (review 12-03), each
  // group in its recency order.
  final List<ThreadRow> visible = query.isEmpty
      ? matches
      : [...matches.where(named), ...matches.whereNot(named)];
  // A filter narrows the inbox. A pin still opens the full contact.
  final IList<ThreadRow> complete = searching || filter.account != null
      ? ref.watch(inboxRowsProvider(session)).value ?? data
      : data;
  final Map<String, ThreadRow> full = {
    for (final row in complete)
      for (final route in row.contact.routes) route.roomId: row,
  };
  InboxEntry entry(ThreadRow r) =>
      InboxEntry(row: r, full: full[r.latest.roomId] ?? r);
  final Map<String, InboxEntry> entries = {
    for (final r in visible) r.contact.id: entry(r),
  };
  final waiting = <String>[];
  if (filter.channels) {
    final Map<String, RoomSummary> rooms =
        ref.watch(roomMapProvider(session)).value ?? const {};
    for (final r in data) {
      if (r.folder == Folder.inbox &&
          r.contact.kind == Kind.chats &&
          rooms[r.latest.roomId]?.server != null) {
        entries[r.contact.id] = entry(r);
        waiting.add(r.contact.id);
      }
    }
  }
  final archived = <String>[];
  if (filter.agents) {
    for (final r in data) {
      if (r.folder == Folder.archive && r.contact.kind == Kind.agents) {
        entries[r.contact.id] = entry(r);
        archived.add(r.contact.id);
      }
    }
  }
  // Pins belong to contacts of either kind, so Chats and Channels each
  // lead with their own; every other view of Chats and the Bridges filter
  // list theirs as rows.
  final bool showPins =
      filter.recent && !filter.panel ||
      filter.channels ||
      searching &&
          filter.account != null &&
          filter.folder == "All" &&
          query.isEmpty;
  final Map<String, InboxEntry> byPerson = {
    for (final r in visible)
      entries[r.contact.id]!.person.id: entries[r.contact.id]!,
  };
  // A pinned agent is on Chats' board, though Chats does not list it.
  if (showPins && filter.recent && filter.account == null) {
    for (final r in data) {
      if (r.contact.kind == Kind.agents &&
          r.folder == Folder.inbox &&
          book.pins.contains(r.contact.id)) {
        final InboxEntry pinned = entries[r.contact.id] = entry(r);
        byPerson[pinned.person.id] = pinned;
      }
    }
  }
  // A contact without a chat yet is a person, so it pins in Chats.
  final Map<String, Contact> cards = {
    if (showPins && filter.account == null && filter.recent)
      for (final card in book.cards)
        if (card.routes.isEmpty) card.id: card,
  };
  final pinIds = <String>{
    if (showPins) ...[
      ...book.pins.where(
        (id) => byPerson.containsKey(id) || cards.containsKey(id),
      ),
    ],
  };
  return InboxView(
    rooms: rows.derive((_) {}),
    entries: entries.lock,
    visible: [
      // A pinned channel also stays listed in its server's card (#436).
      for (final r in visible)
        if (filter.channels ||
            !pinIds.contains(entries[r.contact.id]!.person.id))
          r.contact.id,
    ].lock,
    waiting: waiting.lock,
    archived: archived.lock,
    invites: filter.chats
        ? data
              .where(
                (r) =>
                    r.folder == Folder.invites &&
                    !asked.contains(r.latest.roomId),
              )
              .length
        : 0,
    pinIds: pinIds.toIList(),
    pins: IMap({
      for (final id in pinIds)
        id: (person: byPerson[id]?.person ?? cards[id]!, entry: byPerson[id]),
    }),
  );
}

/// The chats ticked by their photos (#423), by contact ID. Only rows on screen
/// count: a search, folder or account filter that hides a ticked chat also
/// lets go of its tick, so the bar never acts on a chat that cannot be seen.
@Riverpod(dependencies: [inboxView])
class InboxPicks extends _$InboxPicks {
  @override
  ISet<String> build() {
    final IList<String> ids = ref.watch(
      inboxViewProvider.select((v) => v.visible),
    );
    return (stateOrNull ?? const ISet.empty()).intersection(ids);
  }

  /// The chat ticked or unticked last, where a run starts.
  String? _last;

  void toggle(String id) {
    _last = id;
    state = state.toggle(id);
  }

  /// Ticks every chat listed from the last one ticked to [id].
  void through(String id) {
    final IList<String> ids = ref.read(inboxViewProvider).visible;
    final int from = ids.indexOf(_last ?? id);
    final int to = ids.indexOf(id);
    if (state.isEmpty || from < 0) return toggle(id);
    _last = id;
    state = state.addAll(
      ids.sublist(math.min(from, to), math.max(from, to) + 1),
    );
  }

  void clear() => state = const ISet.empty();
}

/// Which listed chat a row draws, and how. Channels draws a channel under
/// Active now and again in its server's card (#436), so the prefix keeps the
/// two keys apart.
typedef InboxRowSpec = ({
  String id,
  String prefix,

  /// Its preview leads with its server's name.
  bool tagged,
  bool compact,
  bool hash,

  /// It is listed under its server's own heading.
  bool grouped,
});

@Riverpod(dependencies: [])
InboxRowSpec inboxRow(Ref ref) => throw UnimplementedError();
