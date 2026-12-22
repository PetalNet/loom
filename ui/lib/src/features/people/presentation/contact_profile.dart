import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";
import "package:url_launcher/url_launcher.dart";

import "../../../app/theme.dart";
import "../../../components/avatar.dart";
import "../../../components/network_mark.dart";
import "../../../components/section.dart";
import "../../conversation/presentation/conversation_page.dart"
    show Conversation;
import "../../networks/registry.dart";
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../../settings/application/preferences.dart";
import "../application/address_book.dart";
import "../application/people.dart";
import "directory_page.dart";

Future<void> openContactProfile(
  BuildContext context,
  LoomSession session,
  Contact contact,
) async {
  await context.openPage<void>(_Profile(session, contact));
}

class _Profile extends ConsumerWidget {
  const new(this.session, this.initial);
  final LoomSession session;
  final Contact initial;
  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<Contact>("initial", initial));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final book = ref.watch(addressBookProvider(session));
    final id = book.store.root(initial.id);
    final p = book.cards.where((card) => card.id == id).firstOrNull ?? initial;
    // The page shows only these chat names from preferences. Selecting them
    // keeps unrelated writes from rebuilding the profile.
    final labels = ref.watch(
      controlProvider(session).select(
        (policy) => [
          for (final route in p.routes)
            policy.label(route.roomId, route.network.label),
        ].lock,
      ),
    );
    final handles = book.handles(id);
    final pinned = book.pinIds.contains(id);
    final targets = ref
        .watch(networkRegistryProvider(session))
        .destinations(handles)
        .toList();
    Future<void> start(NewChatTarget target) async {
      final room = target.begin();
      if (room == null) return;
      try {
        await WidgetsBinding.instance.endOfFrame;
        if (!context.mounted) return;
        final person = ref
            .read(contactsProvider(session))
            .where((card) => card.routes.any((r) => r.roomId == room))
            .firstOrNull;
        if (person == null) return;
        await context.openPage<void>(
          Conversation(
            session: session,
            person: person,
            initialRoom: room,
            tick: ref.read(preferencesProvider.notifier).tick,
          ),
        );
      } finally {
        target.release();
      }
    }

    final direct = book.rooms.where((r) => r.isDirect).map((r) => r.id).toSet();
    final person = p.routes.every((r) => direct.contains(r.roomId));
    final phone = handles.where((h) => h.startsWith("tel:")).firstOrNull;
    void chat(Endpoint route) {
      unawaited(
        context.openPage<void>(
          Conversation(
            session: session,
            person: p,
            initialRoom: route.roomId,
            tick: ref.read(preferencesProvider.notifier).tick,
          ),
        ),
      );
    }

    void undo(String text, VoidCallback action) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(text),
            action: SnackBarAction(label: "Undo", onPressed: action),
          ),
        );
    }

    Future<void> link() async {
      final other = await context.openPage<Contact>(
        DirectoryPage(
          title: "Link contacts",
          session: session,
          where: (candidate) =>
              candidate.id != id &&
              candidate.routes.every((r) => direct.contains(r.roomId)),
          onOpen: (c) => Navigator.of(context).pop(c),
        ),
      );
      if (other == null || !context.mounted) return;
      if (await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
              title: const Text("Link contacts?"),
              content: Text(
                "Show ${other.name} and ${p.name} together. You can unlink their accounts later.",
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(c),
                  child: const Text("Cancel"),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(c, true),
                  child: const Text("Link"),
                ),
              ],
            ),
          ) !=
          true) {
        return;
      }
      final wasPinned = book.pinIds.contains(other.id);
      await book.link(p, other);
      undo("Contacts linked", () {
        book.store.unlink(other.id);
        if (wasPinned) book.store.pin(other.id, true);
        if (!pinned) book.store.pin(id, false);
        unawaited(book.commit());
      });
    }

    Future<void> edit() async {
      var name = p.name;
      var numbers = handles
          .where((v) => v.startsWith("tel:") || v.startsWith("mailto:"))
          .map((v) => v.substring(v.indexOf(":") + 1))
          .join("\n");
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text("Edit in Loom"),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: name,
                  decoration: const InputDecoration(labelText: "Name"),
                  onChanged: (v) => name = v.trim(),
                ),
                TextFormField(
                  initialValue: numbers,
                  maxLines: null,
                  decoration: const InputDecoration(
                    labelText: "Phone numbers and emails",
                    helperText: "One per line",
                  ),
                  onChanged: (v) => numbers = v,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text("Cancel"),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text("Save"),
            ),
          ],
        ),
      );
      if (ok != true || !context.mounted) return;
      book.store
        ..save(id)
        ..put("name/$id", name)
        ..put("edited/$id", numbers);
      await book.commit();
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(person ? "Contact" : "Chat"),
        actions: [
          if (person)
            IconButton(
              tooltip: "Edit",
              icon: const Icon(Icons.edit_outlined),
              onPressed: edit,
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        children: [
          Center(child: Avatar(p, size: 88)),
          const SizedBox(height: 16),
          Text(
            p.name,
            style: Theme.of(context).textTheme.headlineSmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              if (phone != null)
                FilledButton.tonalIcon(
                  onPressed: () => launchUrl(Uri.parse(phone)),
                  icon: const Icon(Icons.call_outlined),
                  label: const Text("Call"),
                ),
              if (p.routes.isNotEmpty)
                FilledButton.tonalIcon(
                  onPressed: () => chat(p.routes.first),
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: const Text("Message"),
                ),
              FilledButton.tonalIcon(
                onPressed: () => book.pin(id, !pinned),
                icon: Icon(pinned ? Icons.push_pin : Icons.push_pin_outlined),
                label: Text(pinned ? "Unpin" : "Pin"),
              ),
            ],
          ),
          if (person && !book.store.saved(id))
            ListTile(
              leading: const Icon(Icons.person_add_outlined),
              title: const Text("Save to Contacts"),
              onTap: () {
                book.store.save(id);
                unawaited(book.commit());
              },
            ),
          for (final h in handles)
            ListTile(
              title: Text(h.substring(h.indexOf(":") + 1)),
              subtitle: Text(h.split(":").first),
              onTap: h.startsWith("mailto:") || h.startsWith("tel:")
                  ? () => launchUrl(Uri.parse(h))
                  : null,
            ),
          if (person)
            ListTile(
              leading: const Icon(Icons.link),
              title: const Text("Link contacts"),
              onTap: link,
            ),
          if (person && targets.isNotEmpty) ...[
            const Section("Start a chat"),
            for (final target in targets)
              ListTile(
                leading: Mark(target.service),
                title: Text(target.service.label),
                subtitle: Text("${target.recipient} · From ${target.sender}"),
                onTap: () => start(target),
              ),
          ],
          if (p.routes.isNotEmpty) const Section("Linked chats"),
          for (final (i, route) in p.routes.indexed)
            ListTile(
              leading: Mark(route.network),
              title: Text(labels[i]),
              subtitle: Text(route.handle),
              onTap: () => chat(route),
              trailing: !person || (book.members[id]?.length ?? 0) < 2
                  ? null
                  : TextButton(
                      onPressed: () {
                        final source = book.sources[route.roomId]!;
                        final detached = book.detach(id, source);
                        undo("Chat unlinked", () {
                          book.store.link(id, detached);
                          unawaited(book.commit());
                        });
                      },
                      child: const Text("Unlink"),
                    ),
            ),
          if (person && book.store.saved(id))
            ListTile(
              leading: const Icon(Icons.person_remove_outlined),
              title: const Text("Remove from Loom contacts"),
              subtitle: const Text("Keeps chats and phone contacts"),
              onTap: () {
                book.store
                  ..pin(id, false)
                  ..put("saved/$id", false);
                unawaited(book.commit());
                undo("Contact removed", () {
                  book.store.save(id);
                  if (pinned) book.store.pin(id, true);
                  unawaited(book.commit());
                });
              },
            ),
        ],
      ),
    );
  }
}
