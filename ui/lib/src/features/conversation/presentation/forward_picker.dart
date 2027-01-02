import "dart:async";

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, IterableProperty, ObjectFlagProperty;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/avatar.dart";
import "../../../components/loom_dialog.dart";
import "../../../components/tick.dart";
import "../../../components/unfold.dart";
import "../../networks/chat_adapter.dart";
import "../../networks/registry.dart";
import "../../people/application/people.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";

/// Sends one message to the chat of a room ID.
typedef ForwardMessage = Future<void> Function(Event event, String room);

/// Picks the chats to forward [events] to, and sends each of them there, in
/// order. True once every one is sent. [failedUnseen] says what failed when
/// the picker was closed before it could.
Future<bool> showForwardPicker(
  BuildContext context, {
  required List<Event> events,
  required ForwardMessage send,
  required ValueChanged<String> failedUnseen,
}) async =>
    await showLoomDialog<bool>(
      context: context,
      constraints: const BoxConstraints(maxWidth: 440),
      builder: (_) => _ForwardPicker(
        events: events,
        send: send,
        failedUnseen: failedUnseen,
      ),
    ) ??
    false;

/// Unlike a forward, an external share has no source room or event.
Future<void> showSharePicker(
  BuildContext context, {
  required String text,
  required List<ChatAttachment> files,
  required String? suggestedRoom,
  required ValueChanged<String> failedUnseen,
}) async {
  await showLoomDialog<bool>(
    context: context,
    constraints: const BoxConstraints(maxWidth: 440),
    builder: (_) => _ForwardPicker(
      share: (text: text, files: files, suggestedRoom: suggestedRoom),
      failedUnseen: failedUnseen,
    ),
  );
}

typedef _Share = ({
  String text,
  List<ChatAttachment> files,
  String? suggestedRoom,
});

typedef _Target = ({Contact contact, RoomSummary room, String? network});

class _ForwardPicker extends HookConsumerWidget {
  const new({
    required this.failedUnseen,
    this.events = const [],
    this.send,
    this.share,
  });
  final List<Event> events;
  final ForwardMessage? send;
  final _Share? share;
  final ValueChanged<String> failedUnseen;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(ObjectFlagProperty<_Share>.has("share", share))
      ..add(IterableProperty<Event>("events", events))
      ..add(ObjectFlagProperty<ForwardMessage>.has("send", send))
      ..add(
        ObjectFlagProperty<ValueChanged<String>>.has(
          "failedUnseen",
          failedUnseen,
        ),
      );
  }

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final ColorScheme cs = Theme.of(c).colorScheme;
    final Map<String, RoomSummary> rooms =
        ref.watch(roomMapProvider(session)).value ?? const {};
    final IList<Contact> contacts =
        ref.watch(contactsProvider(session)).value ?? const IListConst([]);
    final ValueNotifier<String> query = useState("");
    // In the order ticked, which is the order they are sent to.
    final ValueNotifier<IList<String>> picked = useState<IList<String>>(
      const IListConst([]),
    );
    final ValueNotifier<bool> busy = useState(false);
    final ValueNotifier<bool> done = useState(false);
    final ValueNotifier<String?> problem = useState<String?>(null);
    // What has gone to each chat, so that trying again sends only the rest.
    final ObjectRef<Map<String, int>> sent = useRef(<String, int>{});

    final _Share? incoming = share;
    final int count = incoming == null
        ? events.length
        : incoming.files.isEmpty
        ? 1
        : incoming.files.length;
    final NetworkRegistry registry = ref.watch(
      networkRegistryProvider(session),
    );
    final bool places = events.any((e) => e.geo != null);
    // Only where a message can be sent; a bridge bot would read it as a
    // command. One row for each chat, never one standing for another account.
    final List<_Target> all =
        [
          for (final p in contacts)
            for (final r in p.routes)
              if (rooms[r.roomId] case final RoomSummary room
                  when !room.invite &&
                      !room.isSpace &&
                      !room.readOnly &&
                      !room.onOtherDevice &&
                      !room.isBridgeBot &&
                      (!places || room.locations))
                (
                  contact: Contact(
                    id: p.id,
                    name: p.name,
                    routes: [r],
                    kind: p.kind,
                  ),
                  room: room,
                  network: p.routes.length > 1 ? r.network.label : null,
                ),
        ]..sort(
          (a, b) => (b.room.lastTs ?? BigInt.zero).compareTo(
            a.room.lastTs ?? BigInt.zero,
          ),
        );
    // EXTRA_SHORTCUT_ID can come from any app. Offer a visible, checked
    // row only for a current destination, and never dispatch on receipt.
    final String? suggestion = incoming?.suggestedRoom;
    final _Target? suggested = all
        .where((t) => t.room.id == suggestion)
        .firstOrNull;
    final ObjectRef<bool> offered = useRef(false);
    useEffect(() {
      if (offered.value ||
          suggestion == null ||
          suggestion.isEmpty ||
          !ref.read(contactsProvider(session)).hasValue ||
          !ref.read(roomMapProvider(session)).hasValue) {
        return null;
      }
      offered.value = true;
      if (suggested != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (c.mounted && picked.value.isEmpty) {
            picked.value = [suggested.room.id].toIList();
          }
        });
      }
      return null;
    }, [suggested, suggestion, picked.value, ref]);
    final String needle = query.value.trim().toLowerCase();
    final List<_Target> shown = [
      if (suggested != null && picked.value.contains(suggestion)) suggested,
      for (final t in all)
        if ((t != suggested || !picked.value.contains(suggestion)) &&
            (needle.isEmpty || t.contact.name.toLowerCase().contains(needle)))
          t,
    ];
    String nameOf(String room) =>
        all.where((t) => t.room.id == room).firstOrNull?.contact.name ??
        rooms[room]?.name ??
        "a chat";

    // What was encrypted would be readable by the server of a chat that is
    // not. A chat on this phone's own iMessage has its own encryption.
    final bool private = events.any((e) => rooms[e.roomId]?.encrypted ?? false);
    final List<String> open = [
      if (private)
        for (final room in picked.value)
          if (rooms[room] case final RoomSummary r
              when !r.encrypted && r.network != "imessage")
            nameOf(room),
    ];

    Future<void> go() async {
      if (busy.value || done.value || picked.value.isEmpty) return;
      if (incoming != null &&
          picked.value.any((id) => !all.any((t) => t.room.id == id))) {
        picked.value = picked.value
            .where((id) => all.any((t) => t.room.id == id))
            .toIList();
        problem.value = "A selected chat is no longer available.";
        return;
      }
      busy.value = true;
      problem.value = null;
      final failed = <String>[];
      for (final String room in picked.value) {
        final String name = nameOf(room);
        try {
          // In order, and none past one that failed, so trying again keeps it.
          for (int i = sent.value[room] ?? 0; i < count; i++) {
            if (incoming == null) {
              await send!(events[i], room);
            } else {
              if (!c.mounted || !all.any((t) => t.room.id == room)) {
                throw StateError("Chat unavailable");
              }
              final ChatAdapter chat = registry.forRoom(room).chat;
              final String? issue = incoming.files.isEmpty
                  ? await chat.send(
                      ref,
                      room,
                      incoming.text,
                      incoming.text,
                      null,
                    )
                  : await chat.media(room, incoming.files[i], null);
              if (issue != null) throw StateError(issue);
            }
            sent.value[room] = i + 1;
          }
        } on Object {
          failed.add(name);
        }
      }
      final String? wrong = failed.isEmpty
          ? null
          : "Not ${incoming == null ? "forwarded" : "sent"} to ${failed.join(", ")}.";
      if (!c.mounted) {
        if (wrong != null) failedUnseen(wrong);
        return;
      }
      busy.value = false;
      problem.value = wrong;
      if (wrong != null) return;
      done.value = true;
      await Future<void>.delayed(const Duration(milliseconds: 700));
      if (c.mounted && (ModalRoute.of(c)?.isCurrent ?? false)) {
        Navigator.pop(c, true);
      }
    }

    Widget note(IconData icon, String text, Color ink) => Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
      child: Row(
        spacing: 8,
        children: [
          Icon(icon, size: 18, color: ink),
          Expanded(child: Text(text, style: type(13, FontWeight.w500, ink))),
        ],
      ),
    );

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 560),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LoomDialogHeader(
              title: incoming != null
                  ? "Share to"
                  : events.length == 1
                  ? "Forward to"
                  : "Forward ${events.length} messages to",
            ),
            if (incoming != null && MediaQuery.viewInsetsOf(c).bottom == 0)
              Container(
                margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(16),
                ),
                constraints: const BoxConstraints(maxHeight: 100),
                child: SingleChildScrollView(
                  child: Text(
                    [
                      if (incoming.text.isNotEmpty) incoming.text,
                      for (final file in incoming.files) file.name,
                    ].join("\n"),
                    style: type(14, FontWeight.w500, cs.onSurface),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                onChanged: (v) => query.value = v,
                textInputAction: TextInputAction.search,
                decoration: const InputDecoration(
                  isDense: true,
                  prefixIcon: Icon(Symbols.search_rounded, size: 20),
                  hintText: "Search chats",
                ),
              ),
            ),
            // Its height holds while searching, so the dialog stays put.
            Flexible(
              child: SizedBox(
                height: all.length * 72,
                child: ListView.builder(
                  padding: EdgeInsets.zero,
                  itemExtent: 72,
                  itemCount: shown.length,
                  itemBuilder: (c, i) {
                    final _Target t = shown[i];
                    final String id = t.room.id;
                    final bool ticked = picked.value.contains(id);
                    void toggle() {
                      if (busy.value || done.value) return;
                      FocusScope.of(c).unfocus();
                      problem.value = null;
                      picked.value = ticked
                          ? picked.value.remove(id)
                          : picked.value.add(id);
                    }

                    return MergeSemantics(
                      key: ValueKey("forward to $id"),
                      child: Semantics(
                        checked: ticked,
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 24,
                          ),
                          leading: Avatar(t.contact, size: 40),
                          trailing: Tick(
                            size: 24,
                            ticked: ticked,
                            offered: true,
                          ),
                          // The network is part of the title, not a subtitle,
                          // so a row with one stays in line with the rest.
                          title: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                t.contact.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (t.network case final String network)
                                Text(
                                  network,
                                  style: type(
                                    13,
                                    FontWeight.w400,
                                    cs.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                          onTap: toggle,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            Unfold(
              open: open.isNotEmpty,
              child: note(
                Symbols.lock_open_rounded,
                "Not encrypted in ${open.join(", ")}.",
                cs.onSurfaceVariant,
              ),
            ),
            Unfold(
              open: problem.value != null,
              child: note(Symbols.error_rounded, problem.value ?? "", cs.error),
            ),
            // Shown once there is somewhere to send to: a button that can't
            // act is left out, not greyed.
            Unfold(
              open: picked.value.isNotEmpty,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: FilledButton.icon(
                  onPressed: () => unawaited(go()),
                  icon: busy.value
                      ? SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: cs.onPrimary,
                          ),
                        )
                      : Icon(
                          done.value
                              ? Symbols.check_rounded
                              : Symbols.send_rounded,
                          size: 18,
                        ),
                  label: Text(
                    done.value
                        ? incoming == null
                              ? "Forwarded"
                              : "Sent"
                        : busy.value
                        ? incoming == null
                              ? "Forwarding"
                              : "Sending"
                        : problem.value != null
                        ? "Try again"
                        : "Send",
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}
