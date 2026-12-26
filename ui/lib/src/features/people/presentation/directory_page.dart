import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/avatar.dart";
import "../../../components/chats_pending.dart";
import "../../../components/section.dart";
import "../../../shared/shown_id.dart";
import "../../conversation/presentation/join_page.dart";
import "../../networks/registry.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../application/address_book.dart";
import "../application/directory.dart";
import "../application/ignored.dart";
import "../application/new_chat.dart";
import "../domain/room_address.dart";
import "contact_profile.dart";
import "matrix_person_tile.dart";
import "new_group_page.dart";

/// New chat's row for the room whose address was typed (#260), by that
/// address in full.
@immutable
class _Room {
  const new(this.link);
  final RoomLink link;
}

/// New chat's first row, which opens New group.
const _newGroup = Object();

/// The people Loom knows: New chat, where a tap starts a chat, and Contacts,
/// where it opens the person's profile.
class DirectoryPage extends HookConsumerWidget {
  const new({required this.title, this.onOpen, super.key});
  final String title;

  /// Opens a person's chat, on the room named when they have several. Contacts
  /// opens none.
  final void Function(Contact contact, {String? room})? onOpen;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final ValueNotifier<String> query = useState("");
    final String term = query.value.trim();
    final String needle = term.toLowerCase();
    // New chat also starts chats that don't exist yet (#243): with anyone
    // on Matrix, or a new group. Contacts only lists.
    final RoomStarter? starter = title == "New chat"
        ? session.roomStarter
        : null;
    // A room's address, or a link to one, is no person to search for.
    final RoomLink? typed = title == "New chat" && session is RoomJoiner
        ? typedRoom(term)
        : null;
    final ValueNotifier<String?> starting = useState<String?>(null);
    final ValueNotifier<String?> notice = useState<String?>(null);
    final AddressBook book = ref.watch(addressBookProvider(session));
    final DirectoryPeople people = ref.watch(directoryProvider(session));
    final AsyncValue<Map<String, RoomSummary>> rooms = ref.watch(
      roomMapProvider(session),
    );
    bool matches(Contact p) =>
        needle.isEmpty ||
        [
          p.name,
          ...book.handles(p.id),
          ...p.routes.map((r) => r.handle),
        ].any((v) => v.toLowerCase().contains(needle));
    final groups = <String, List<Contact>>{
      "Contacts": people.contacts.where(matches).toList(),
      "From chats": people.fromChats.where(matches).toList(),
    };
    final rows = <Object>[
      if (starter != null && needle.isEmpty) _newGroup,
      if (typed != null) _Room(typed),
    ];
    for (final MapEntry<String, List<Contact>> entry in groups.entries) {
      final List<Contact> matches = entry.value;
      if (matches.isEmpty) continue;
      matches.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
      rows
        ..add(entry.key)
        ..addAll(matches);
    }
    final AsyncValue<IList<Typer>>? search = starter == null
        ? null
        : ref.watch(matrixPeopleProvider((session, typed == null ? term : "")));
    // The last answer stays while the next one loads, so rows never blink
    // out between keystrokes. A failed search has no answer to show.
    final ObjectRef<IList<Typer>> found = useRef<IList<Typer>>(
      const IListConst([]),
    );
    if (term.length < 2 || typed != null) {
      found.value = const IListConst([]);
    } else if (search != null && search.hasValue) {
      found.value = search.requireValue;
    } else if (search != null && search.hasError) {
      found.value = const IListConst([]);
    }
    final NetworkRegistry registry = ref.watch(
      networkRegistryProvider(session),
    );

    /// The Matrix ID a tap on [p]'s own row starts a chat with: theirs when
    /// they have no chat yet and that one ID is the only way to reach them.
    String? startedBy(Contact p) {
      if (starter == null || p.routes.isNotEmpty) return null;
      final List<String> handles = book.handles(p.id);
      final List<String> ids = handles.map(matrixId).nonNulls.toList();
      return ids.length == 1 && registry.destinations(handles).isEmpty
          ? ids.single
          : null;
    }

    if (starter != null) {
      // A found person is left out only when a row above already reaches
      // them on Matrix: it has their direct chat, or its tap starts one.
      // A saved Matrix ID that the row doesn't lead to stays offered, or
      // nothing here could start that chat.
      final Set<String> listed = {
        for (final row in rows)
          if (row is Contact) ...{
            ?matrixUserOf(row, rooms.value ?? const {}),
            ?startedBy(row),
          },
      };
      final List<Typer> others = [
        for (final p in found.value)
          if (!listed.contains(p.userId)) p,
      ];
      if (others.isNotEmpty) {
        rows
          ..add("On Matrix")
          ..addAll(others);
      }
    }
    final int onMatrix = rows.whereType<Typer>().length;

    /// Opens the direct chat with a Matrix user, creating it only when
    /// this account has none with them.
    Future<void> start(String userId) async {
      if (starter == null || starting.value != null) return;
      FocusScope.of(c).unfocus();
      starting.value = userId;
      notice.value = null;
      final ProviderContainer scope = ProviderScope.containerOf(
        c,
        listen: false,
      );
      try {
        final String room = await starter.startDirectChat(userId: userId);
        final Contact? contact = await contactOfRoom(scope, session, room);
        if (!c.mounted) return;
        if (contact == null) {
          notice.value = "Chat started. It will appear in your chats soon.";
        } else {
          onOpen?.call(contact, room: room);
        }
      } on Object {
        if (c.mounted) {
          notice.value = "Couldn’t start a chat with ${shownId(userId)}.";
        }
      } finally {
        if (c.mounted) starting.value = null;
      }
    }

    /// Opens the chat at [link], which asks first when it is not one of
    /// this account's.
    Future<void> room(RoomLink link) async {
      FocusScope.of(c).unfocus();
      notice.value = null;
      final RoomChat? to = await chatOfLink(c, session, link);
      if (to != null && c.mounted) onOpen?.call(to.contact, room: to.room);
    }

    Future<void> newGroup() async {
      notice.value = null;
      final NewGroup? made = await c.openPage<NewGroup>(const NewGroupPage());
      if (made == null || !c.mounted) return;
      if (made.contact case final contact?) {
        onOpen?.call(contact, room: made.room);
      } else {
        notice.value = "Group created. It will appear in your chats soon.";
      }
    }

    // Chat names are the only preference this list shows. Selecting them
    // keeps an unrelated write from regrouping and re-sorting every contact.
    final IMap<(String, String), String> labels = ref.watch(
      controlProvider(session).select(
        (policy) => {
          for (final row in rows)
            if (row is Contact)
              for (final r in row.routes)
                (r.roomId, r.network.label): policy.label(
                  r.roomId,
                  r.network.label,
                ),
        }.lock,
      ),
    );
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                autofocus: c.canHover,
                onChanged: (v) => query.value = v,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Symbols.search_rounded),
                  hintText: starter == null
                      ? "Name, phone, email or handle"
                      : "Name, phone, email or Matrix address",
                ),
              ),
            ),
            // What a start came to, said where it was asked for.
            AnimatedSize(
              duration: c.motion,
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: notice.value == null
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          notice.value!,
                          style: type(13, FontWeight.w500, c.muted),
                        ),
                      ),
                    ),
            ),
            if (rows.isEmpty && !rooms.hasValue)
              ChatsPending(rooms)
            else if (rows.isEmpty && !(search?.isLoading ?? false))
              Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  starter == null
                      ? "No matching contacts."
                      : search!.hasError
                      ? "No matching contacts, and Loom couldn’t search "
                            "Matrix. Type a full Matrix ID, like "
                            "@name:server."
                      : "No matching contacts. To reach someone new, type "
                            "their full Matrix ID, like @name:server.",
                ),
              ),
            Expanded(
              child: ListView.builder(
                itemCount: rows.length,
                itemBuilder: (context, index) {
                  final Object item = rows[index];
                  if (identical(item, _newGroup)) {
                    return ListTile(
                      leading: CircleAvatar(
                        radius: 22,
                        backgroundColor: Theme.of(context)
                            .colorScheme
                            .primaryContainer,
                        foregroundColor: Theme.of(context)
                            .colorScheme
                            .onPrimaryContainer,
                        child: const Icon(Symbols.group_add_rounded),
                      ),
                      title: const Text("New group"),
                      onTap: () => unawaited(newGroup()),
                    );
                  }
                  if (item is _Room) {
                    return ListTile(
                      leading: const CircleAvatar(
                        radius: 22,
                        child: Icon(Symbols.tag_rounded),
                      ),
                      title: Text(item.link.address),
                      subtitle: const Text("Open this address"),
                      trailing: const Icon(Symbols.chevron_right_rounded),
                      onTap: () => unawaited(room(item.link)),
                    );
                  }
                  if (item is String) {
                    return Section(
                      item,
                      detail: item == "On Matrix"
                          ? "$onMatrix"
                          : "${groups[item]!.length}",
                    );
                  }
                  if (item is Typer) {
                    return MatrixPersonTile(
                      key: ValueKey(item.userId),
                      person: item,
                      onTap: () => unawaited(start(item.userId)),
                      trailing: _StartMark(busy: starting.value == item.userId),
                    );
                  }
                  final p = item as Contact;
                  final bool saved = people.contacts.contains(p);
                  final String? detail = p.routes.isEmpty
                      ? book.handles(p.id).firstOrNull
                      : p.routes
                            .map((r) => labels[(r.roomId, r.network.label)]!)
                            .join(" · ");
                  return ListTile(
                    leading: Avatar(p, size: 44),
                    title: Text(p.name),
                    subtitle: detail == null
                        ? null
                        : Text(
                            detail,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                    trailing: !saved
                        ? IconButton(
                            tooltip: "Save to Contacts",
                            icon: const Icon(Symbols.person_add_rounded),
                            onPressed: () async {
                              book.store.save(p.id);
                              await book.commit();
                            },
                          )
                        : const Icon(Symbols.chevron_right_rounded),
                    onTap: () async {
                      FocusScope.of(c).unfocus();
                      // A saved person with no chat yet and only Matrix to
                      // reach them on: start that chat. With other networks
                      // to choose from, their page asks which.
                      if (startedBy(p) case final id?) {
                        await start(id);
                      } else if (title == "New chat" && p.routes.isNotEmpty) {
                        onOpen?.call(p);
                      } else {
                        await openContactProfile(c, p);
                      }
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("title", title))
      ..add(
        ObjectFlagProperty<void Function(Contact, {String? room})?>.has(
          "onOpen",
          onOpen,
        ),
      );
  }
}

/// The end of a Matrix person's row: a chat mark, and a spinner in its
/// place while their chat is being opened.
class _StartMark extends StatelessWidget {
  const new({required this.busy});
  final bool busy;

  @override
  Widget build(BuildContext c) => SizedBox.square(
    dimension: 24,
    child: AnimatedSwitcher(
      duration: c.motion,
      child: busy
          ? const Padding(
              key: ValueKey("busy"),
              padding: EdgeInsets.all(3),
              child: CircularProgressIndicator(strokeWidth: 2.4),
            )
          : const Icon(Symbols.chat_add_on_rounded, key: ValueKey("idle")),
    ),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<bool>("busy", busy));
  }
}
