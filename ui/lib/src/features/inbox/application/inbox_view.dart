import "package:collection/collection.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:freezed_annotation/freezed_annotation.dart";
import "package:hooks_riverpod/hooks_riverpod.dart"
    show ProviderListenableSelect;
import "package:riverpod_annotation/riverpod_annotation.dart";

import "../../conversation/presentation/body_text.dart" show previewOf;
import "../../networks/registry.dart";
import "../../people/application/address_book.dart";
import "../../session/domain/session.dart";
import "inbox_rows.dart";

part "inbox_view.freezed.dart";
part "inbox_view.g.dart";

/// The session an inbox lists. Each `Inbox` overrides it in a `ProviderScope`
/// of its own, so its filter and ticks last as long as that page does.
@Riverpod(dependencies: [])
LoomSession inboxSession(Ref ref) => throw UnimplementedError();

/// The tab an inbox opens on.
@Riverpod(dependencies: [])
String inboxStart(Ref ref) => throw UnimplementedError();

/// What the inbox is narrowed to.
@freezed
abstract class InboxFilter with _$InboxFilter {
  const factory({
    /// Search, Chats and Channels are the bar's three destinations (#386).
    required String tab,

    /// Search has folders of its own.
    @Default("All") String folder,
    @Default("") String query,

    /// Search's login, by its scope.
    String? account,
  }) = _InboxFilter;

  const new _();

  bool get searching => tab == "Search";
  bool get channels => tab == "Channels";

  /// The tab, or Search's folder.
  String get name => searching ? folder : tab;
}

@Riverpod(dependencies: [inboxStart])
class InboxFilters extends _$InboxFilters {
  @override
  InboxFilter build() => InboxFilter(tab: ref.read(inboxStartProvider));

  /// Goes to a tab. Search starts afresh each time.
  void go(String tab) => state = InboxFilter(tab: tab);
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
    /// Whether the room list has loaded, or failed.
    required bool loaded,
    required bool failed,

    /// Every chat listed, by contact ID.
    required IMap<String, InboxEntry> entries,

    /// The rows, in order, without what [pins] shows above them.
    required IList<String> visible,

    /// Chats in a Matrix space or a bridged community that are still in
    /// Chats: Channels lists them under their space so it can be browsed, and
    /// sent over in one go (#248).
    required IList<String> waiting,

    /// Pins lead Chats and Channels, by the person's ID and in their order.
    required IList<String> pinIds,
    required IMap<String, InboxPin> pins,
  }) = _InboxView;
}

@Riverpod(dependencies: [inboxSession, InboxFilters])
InboxView inboxView(Ref ref) {
  final LoomSession session = ref.watch(inboxSessionProvider);
  final InboxFilter filter = ref.watch(inboxFiltersProvider);
  final bool searching = filter.searching;
  final AsyncValue<IList<ThreadRow>> rows = ref.watch(
    inboxRowsProvider(
      session,
      all: filter.tab == "Chats",
      account: filter.account,
    ),
  );
  final ({IList<Contact> cards, IList<String> pins}) book = ref.watch(
    addressBookProvider(session)
        .select((b) => (pins: b.pinIds.lock, cards: b.cards.lock)),
  );
  final IList<ThreadRow> data = rows.value ?? const IListConst<ThreadRow>([]);
  final String query = filter.query.toLowerCase();
  final Folder folder = switch (filter.name) {
    "Archive" => Folder.archive,
    "Low" => Folder.low,
    "Bridges" => Folder.bridges,
    _ => Folder.inbox,
  };
  bool named(ThreadRow r) => r.contact.name.toLowerCase().contains(query);
  final List<ThreadRow> matches = [
    for (final r in data)
      if ((searching && filter.folder == "All" || r.folder == folder) &&
          (searching || r.contact.kind.name == filter.tab.toLowerCase()) &&
          (named(r) ||
              flat(previewOf(r.latest.body)).toLowerCase().contains(query)))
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
    final Map<String, RoomSummary> rooms = ref.watch(roomMapProvider(session));
    for (final r in data) {
      if (r.folder == Folder.inbox &&
          r.contact.kind == Kind.chats &&
          rooms[r.latest.roomId]?.server != null) {
        entries[r.contact.id] = entry(r);
        waiting.add(r.contact.id);
      }
    }
  }
  // Pins belong to contacts of either kind, so Chats and Channels each
  // lead with their own; the Archive, Low and Bridges folders list theirs
  // as rows.
  final bool showPins =
      !searching ||
      filter.account != null && filter.folder == "All" && query.isEmpty;
  final Map<String, InboxEntry> byPerson = {
    for (final r in visible)
      entries[r.contact.id]!.person.id: entries[r.contact.id]!,
  };
  // A contact without a chat yet is a person, so it pins in Chats.
  final Map<String, Contact> cards = {
    if (showPins && filter.account == null && filter.tab == "Chats")
      for (final card in book.cards)
        if (card.routes.isEmpty) card.id: card,
  };
  final pinIds = <String>{
    if (showPins) ...[
      ...book.pins.where(
        (id) => byPerson.containsKey(id) || cards.containsKey(id),
      ),
      // Also display sample pins in the offline preview.
      for (final MapEntry(:key, :value) in byPerson.entries)
        if (value.row.pinned) key,
    ],
  };
  return InboxView(
    loaded: rows.hasValue,
    failed: rows.hasError,
    entries: entries.lock,
    visible: [
      // A pinned channel also stays listed in its server's card (#436).
      for (final r in visible)
        if (filter.channels ||
            !pinIds.contains(entries[r.contact.id]!.person.id))
          r.contact.id,
    ].lock,
    waiting: waiting.lock,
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

  void toggle(String id) => state = state.toggle(id);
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
});

@Riverpod(dependencies: [])
InboxRowSpec inboxRow(Ref ref) => throw UnimplementedError();

/// [s] on one line.
String flat(String s) => s.replaceAll(RegExp(r"\s+"), " ").trim();
