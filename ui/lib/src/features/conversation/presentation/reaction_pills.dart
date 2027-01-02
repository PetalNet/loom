import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        IterableProperty,
        ObjectFlagProperty,
        StringProperty;
import "package:flutter/services.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";

import "../../networks/reaction_catalog.dart" show tapbacks;
import "../../people/application/address_book.dart";
import "../../people/domain/app_profile.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/derived.dart";
import "../application/members.dart";
import "../domain/sender_label.dart";
import "sender_face.dart";
import "tapback.dart";

/// Resolves reactor avatars lazily only for rows that actually have reactions.
///
/// It is there for a row without any too: a first reaction then opens its
/// line, and the last one closes it. The [padding] is that of the line.
class ReactionPills extends ConsumerStatefulWidget {
  const new({
    super.key,
    required this.roomId,
    required this.personId,
    required this.loadMembers,
    required this.entries,
    required this.own,
    required this.onInspect,
    required this.onToggle,
    this.padding = EdgeInsets.zero,
  });

  final String roomId;
  final String personId;
  final bool loadMembers;
  final List<TapbackEntry> entries;
  final bool own;
  final ValueChanged<String> onInspect;
  final ValueChanged<String>? onToggle;
  final EdgeInsetsGeometry padding;

  @override
  ConsumerState<ReactionPills> createState() => _ReactionPillsState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("roomId", roomId))
      ..add(StringProperty("personId", personId))
      ..add(FlagProperty("loadMembers", value: loadMembers, ifTrue: "members"))
      ..add(IterableProperty<TapbackEntry>("entries", entries))
      ..add(FlagProperty("own", value: own, ifTrue: "own"))
      ..add(
        ObjectFlagProperty<ValueChanged<String>>.has("onInspect", onInspect),
      )
      ..add(ObjectFlagProperty<ValueChanged<String>?>.has("onToggle", onToggle))
      ..add(DiagnosticsProperty<EdgeInsetsGeometry>("padding", padding));
  }
}

class _ReactionPillsState extends ConsumerState<ReactionPills> {
  late bool _shown;

  /// There were reactions from the start: those do not come in.
  late bool _already;

  @override
  void initState() {
    super.initState();
    _already = _shown = widget.entries.isNotEmpty;
  }

  @override
  void didUpdateWidget(ReactionPills old) {
    super.didUpdateWidget(old);
    _shown = _shown || widget.entries.isNotEmpty;
  }

  @override
  Widget build(BuildContext context) {
    if (!_shown) return const SizedBox.shrink();
    final ReactionPills(
      :String roomId,
      :String personId,
      :bool loadMembers,
      :List<TapbackEntry> entries,
      :bool own,
      :ValueChanged<String> onInspect,
      :ValueChanged<String>? onToggle,
    ) = widget;
    final LoomSession session = ref.watch(currentSessionProvider);
    final IList<Typer>? members = loadMembers
        ? ref.watch(shownMembersProvider((session, roomId)))
        : null;
    final byId = <String, ({String name, String? avatar})>{
      if (members != null)
        for (final m in members)
          m.userId: (name: m.name.trim(), avatar: m.avatar),
    };
    final Profiles profiles = ref.watch(profilesProvider(session));
    final IList<Event> events = ref.read(
      timelineListProvider(session, personId),
    );
    for (final row in events) {
      final String? sender = row.sender;
      if (row.roomId != roomId || sender == null) continue;
      final ({String? avatar, String name})? existing = byId[sender];
      if (existing == null ||
          existing.name.isEmpty ||
          (existing.avatar == null && row.senderAvatar != null)) {
        byId[sender] = (
          name: (existing != null && existing.name.isNotEmpty)
              ? existing.name
              : (row.senderName ?? formatSenderId(sender)),
          avatar: existing?.avatar ?? row.senderAvatar,
        );
      }
    }
    return Padding(
      padding: widget.padding,
      child: Tapbacks(
        arriving: !_already,
        onGone: () => setState(() => _already = _shown = false),
        entries: entries,
        own: own,
        label: (k) => tapbacks[k] ?? k,
        onInspect: onInspect,
        onToggle: onToggle,
        avatar: (id, size) {
          final AppProfile? profile = profiles[id];
          final ({String? avatar, String name})? info =
              byId[id] ??
              (profile == null
                  ? null
                  : (name: profile.name, avatar: profile.avatar));
          final String display = id == session.userId()
              ? (info?.name.isNotEmpty ?? false ? info!.name : "You")
              : (info?.name.isNotEmpty ?? false
                    ? info!.name
                    : formatSenderId(id));
          return SenderFace(
            userId: id,
            name: display,
            avatar: info?.avatar,
            size: size,
          );
        },
      ),
    );
  }
}
