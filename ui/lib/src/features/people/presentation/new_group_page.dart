import "dart:async";
import "dart:typed_data";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, ObjectFlagProperty;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/pick_photo.dart";
import "../../../components/section.dart";
import "../../../shared/shown_id.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/new_chat.dart";
import "matrix_person_tile.dart";

/// A new group's room and, once sync has delivered it, its inbox entry.
typedef NewGroup = ({String room, Contact? contact});

/// Chooses a photo for the group, as [PickPhoto.pickPhoto] gives it.
typedef ChoosePhoto = Future<({Uint8List? bytes, String? wrong})> Function(
  BuildContext context,
);

Future<({Uint8List? bytes, String? wrong})> _choosePhoto(BuildContext c) => c
    .pickPhoto(note: "Everyone in the group sees it.", network: Network.matrix);

/// New group (#243), reached from New chat: a name, an optional photo and
/// the people to invite, picked from Matrix contacts or found by name or
/// Matrix ID. The group is private and end-to-end encrypted. Pops with the
/// [NewGroup] it created. Only for a session that can start chats.
class NewGroupPage extends HookConsumerWidget {
  const new({this.choosePhoto = _choosePhoto, super.key});
  final ChoosePhoto choosePhoto;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final ColorScheme cs = Theme.of(c).colorScheme;
    final TextEditingController name = useTextEditingController();
    final bool named = useListenableSelector(
      name,
      () => name.text.trim().isNotEmpty,
    );
    final ValueNotifier<String> query = useState("");
    final ValueNotifier<Uint8List?> photo = useState<Uint8List?>(null);
    final ValueNotifier<IList<Typer>> chosen = useState<IList<Typer>>(
      const IListConst([]),
    );
    final ValueNotifier<bool> busy = useState(false);
    final ValueNotifier<String?> problem = useState<String?>(null);

    final String term = query.value.trim();
    final String needle = term.toLowerCase();
    final IList<Typer> known = ref.watch(matrixContactsProvider(session));
    final AsyncValue<IList<Typer>> search = ref.watch(
      matrixPeopleProvider((session, term)),
    );
    // The last answer stays while the next one loads, so rows never blink
    // out between keystrokes. A failed search has no answer to show.
    final ObjectRef<IList<Typer>> found = useRef<IList<Typer>>(
      const IListConst([]),
    );
    if (term.length < 2) {
      found.value = const IListConst([]);
    } else if (search.hasValue) {
      found.value = search.requireValue;
    } else if (search.hasError) {
      found.value = const IListConst([]);
    }
    final Set<String> picked = {for (final p in chosen.value) p.userId};
    final List<Typer> contacts = [
      for (final p in known)
        if (needle.isEmpty ||
            p.name.toLowerCase().contains(needle) ||
            p.userId.toLowerCase().contains(needle))
          p,
    ];
    final Set<String> listed = {for (final p in contacts) p.userId};
    final List<Typer> others = [
      for (final p in found.value)
        if (!listed.contains(p.userId)) p,
    ];
    final rows = <Object>[
      if (contacts.isNotEmpty) ...["Contacts", ...contacts],
      if (others.isNotEmpty) ...["On Matrix", ...others],
    ];

    void toggle(Typer p) {
      chosen.value = picked.contains(p.userId)
          ? chosen.value.removeWhere((q) => q.userId == p.userId)
          : chosen.value.add(p);
    }

    Future<void> addPhoto() async {
      problem.value = null;
      final ({Uint8List? bytes, String? wrong}) photoPick;
      try {
        photoPick = await choosePhoto(c);
      } on Object {
        if (c.mounted) problem.value = "Couldn’t open that photo.";
        return;
      }
      if (!c.mounted) return;
      problem.value = photoPick.wrong;
      if (photoPick.bytes case final bytes?) photo.value = bytes;
    }

    Future<void> create() async {
      if (busy.value || !named) return;
      FocusScope.of(c).unfocus();
      busy.value = true;
      problem.value = null;
      final ProviderContainer scope = ProviderScope.containerOf(
        c,
        listen: false,
      );
      try {
        final String room = await session.roomStarter!.createGroup(
          name: name.text.trim(),
          avatar: photo.value,
          invite: [for (final p in chosen.value) p.userId],
        );
        final Contact? contact = await contactOfRoom(scope, session, room);
        if (c.mounted) {
          Navigator.pop<NewGroup>(c, (room: room, contact: contact));
        }
      } on Object {
        if (!c.mounted) return;
        busy.value = false;
        problem.value = "Couldn’t create the group. Try again.";
      }
    }

    final Uint8List? image = photo.value;
    return Scaffold(
      appBar: AppBar(
        title: const Text("New group"),
        actions: [
          // Shown once there is a name to create: a button that can't act
          // is left out, not greyed.
          AnimatedSwitcher(
            duration: c.motion,
            child: named && !busy.value
                ? Padding(
                    padding: const EdgeInsetsDirectional.only(end: 12),
                    child: FilledButton(
                      onPressed: () => unawaited(create()),
                      child: const Text("Create"),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(4),
          child: AnimatedSwitcher(
            duration: c.motion,
            child: busy.value
                ? const LinearProgressIndicator(minHeight: 4)
                : const SizedBox(height: 4, width: double.infinity),
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Row(
                spacing: 14,
                children: [
                  Tooltip(
                    message: image == null ? "Add a photo" : "Remove photo",
                    child: Material(
                      color: cs.surfaceContainerHigh,
                      shape: const CircleBorder(),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: busy.value
                            ? null
                            : image == null
                            ? () => unawaited(addPhoto())
                            : () => photo.value = null,
                        child: SizedBox.square(
                          dimension: 56,
                          child: AnimatedSwitcher(
                            duration: c.motion,
                            child: image == null
                                ? Icon(
                                    Symbols.add_a_photo_rounded,
                                    key: const ValueKey("empty"),
                                    color: cs.onSurfaceVariant,
                                  )
                                : Image.memory(
                                    image,
                                    key: const ValueKey("photo"),
                                    width: 56,
                                    height: 56,
                                    fit: BoxFit.cover,
                                    gaplessPlayback: true,
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: TextField(
                      controller: name,
                      enabled: !busy.value,
                      autofocus: true,
                      textCapitalization: TextCapitalization.sentences,
                      maxLength: 255,
                      decoration: const InputDecoration(
                        hintText: "Group name",
                        counterText: "",
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Row(
                spacing: 8,
                children: [
                  Icon(Symbols.lock_rounded, size: 16, color: c.muted),
                  Expanded(
                    child: Text(
                      "End-to-end encrypted. Only people you invite can join.",
                      style: type(12.5, FontWeight.w400, c.muted),
                    ),
                  ),
                ],
              ),
            ),
            AnimatedSize(
              duration: c.motion,
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: problem.value == null
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                      child: Text(
                        problem.value!,
                        style: type(13, FontWeight.w500, cs.error),
                      ),
                    ),
            ),
            AnimatedSize(
              duration: c.motion,
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: chosen.value.isEmpty
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final p in chosen.value)
                              InputChip(
                                key: ValueKey(p.userId),
                                // Who is invited is their ID: a name alone
                                // could be anyone's.
                                label: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (p.name != shownId(p.userId) &&
                                        p.name.trim().isNotEmpty)
                                      Text(p.name),
                                    Text(
                                      shownId(p.userId),
                                      style: type(
                                        11.5,
                                        FontWeight.w400,
                                        c.muted,
                                      ),
                                    ),
                                  ],
                                ),
                                tooltip: shownId(p.userId),
                                onDeleted: busy.value ? null : () => toggle(p),
                              ),
                          ],
                        ),
                      ),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: TextField(
                enabled: !busy.value,
                onChanged: (v) => query.value = v,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Symbols.search_rounded),
                  hintText: "Add people by name or Matrix ID",
                ),
              ),
            ),
            if (rows.isEmpty && term.length >= 2 && !search.isLoading)
              Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  search.hasError
                      ? "Couldn’t search Matrix. Type a full Matrix ID, "
                            "like @name:server."
                      : "Nobody found. Type a full Matrix ID, like "
                            "@name:server.",
                ),
              ),
            Expanded(
              child: ListView.builder(
                itemCount: rows.length,
                itemBuilder: (context, index) {
                  final Object item = rows[index];
                  if (item is String) return Section(item);
                  final p = item as Typer;
                  final bool on = picked.contains(p.userId);
                  return MatrixPersonTile(
                    key: ValueKey(p.userId),
                    person: p,
                    onTap: busy.value ? null : () => toggle(p),
                    trailing: AnimatedSwitcher(
                      duration: c.motion,
                      switchInCurve: Curves.easeOutBack,
                      transitionBuilder: (child, a) => ScaleTransition(
                        scale: a,
                        child: FadeTransition(opacity: a, child: child),
                      ),
                      child: Icon(
                        on
                            ? Symbols.check_circle_rounded
                            : Symbols.add_circle_rounded,
                        key: ValueKey(on),
                        fill: on ? 1 : 0,
                        color: on ? cs.primary : cs.onSurfaceVariant,
                        semanticLabel: on ? "Invited" : "Invite",
                      ),
                    ),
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
    properties.add(
      ObjectFlagProperty<ChoosePhoto>.has("choosePhoto", choosePhoto),
    );
  }
}
