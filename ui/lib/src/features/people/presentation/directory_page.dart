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
import "../../../components/section.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../../settings/presentation/open_settings.dart";
import "../application/address_book.dart";
import "../application/people.dart";
import "contact_profile.dart";

class DirectoryPage extends HookConsumerWidget {
  const new({
    required this.title,
    required this.session,
    required this.onOpen,
    super.key,
    this.settings,
    this.where,
  });
  final Widget? settings;
  final String title;
  final LoomSession session;
  final ValueChanged<Contact> onOpen;

  /// Narrows the list, as for the Combine picker.
  final bool Function(Contact)? where;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final query = useState("");
    final needle = query.value.trim().toLowerCase();
    final book = ref.watch(addressBookProvider(session));
    final preview = ref.watch(offlinePreviewProvider);
    final all = preview
        ? ref.watch(contactsProvider(session)).toList()
        : book.cards;
    final direct = book.rooms.where((r) => r.isDirect).map((r) => r.id).toSet();
    final groups = <String, List<Contact>>{"Contacts": [], "From chats": []};
    for (final p in all) {
      if (p.kind != Kind.chats || where?.call(p) == false) continue;
      if (!preview && p.routes.any((r) => !direct.contains(r.roomId))) continue;
      if (needle.isNotEmpty &&
          ![
            p.name,
            ...book.handles(p.id),
            ...p.routes.map((r) => r.handle),
          ].any((v) => v.toLowerCase().contains(needle))) {
        continue;
      }
      groups[preview || book.store.saved(p.id) ? "Contacts" : "From chats"]!
          .add(p);
    }
    final rows = <Object>[];
    for (final entry in groups.entries) {
      final matches = entry.value;
      if (matches.isEmpty) continue;
      matches.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
      rows
        ..add(entry.key)
        ..addAll(matches);
    }
    // Chat names are the only preference this list shows. Selecting them
    // keeps an unrelated write from regrouping and re-sorting every contact.
    final labels = ref.watch(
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
      appBar: AppBar(
        title: Text(title),
        actions: [
          if (title == "New chat" && !preview)
            IconButton(
              tooltip: "Contacts",
              icon: const Icon(Symbols.contacts_rounded),
              onPressed: () => c.openPage<void>(
                DirectoryPage(
                  title: "Contacts",
                  session: session,
                  onOpen: onOpen,
                  settings: settings,
                ),
              ),
            ),
          if (settings != null)
            IconButton(
              tooltip: "Settings",
              icon: const Icon(Symbols.tune_rounded),
              onPressed: () => c.openSettings(settings!),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                onChanged: (v) => query.value = v,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Symbols.search_rounded),
                  hintText: "Name, phone, email or handle",
                ),
              ),
            ),
            if (rows.isEmpty)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Text("No matching contacts."),
              ),
            Expanded(
              child: ListView.builder(
                itemCount: rows.length,
                itemBuilder: (context, index) {
                  final item = rows[index];
                  if (item is String) {
                    return Section(item, detail: "${groups[item]!.length}");
                  }
                  final p = item as Contact;
                  final saved = preview || book.store.saved(p.id);
                  final detail = p.routes.isEmpty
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
                    trailing: !saved && where == null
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
                      if (where != null ||
                          preview ||
                          title == "New chat" && p.routes.isNotEmpty) {
                        onOpen(p);
                      } else {
                        await openContactProfile(c, session, p);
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
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(ObjectFlagProperty<ValueChanged<Contact>>.has("onOpen", onOpen))
      ..add(ObjectFlagProperty<bool Function(Contact)?>.has("where", where));
  }
}
