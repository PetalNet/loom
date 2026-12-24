import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        IterableProperty,
        StringProperty;
import "package:flutter/services.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/ago.dart";
import "../../people/application/address_book.dart";
import "../../people/presentation/call_menu.dart";
import "../../session/domain/session.dart";
import "../application/members.dart";
import "typing.dart";

/// The header's second line: connection trouble, who is typing, a group's
/// members, or where and when the person was last active. Typing and the
/// members are watched here, so they rebuild this line, not the chat.
class HeaderStatus extends ConsumerWidget {
  const new({
    super.key,
    required this.session,
    required this.person,
    required this.chips,
    required this.shownRoom,
    required this.names,
    required this.offline,
    required this.direct,
    required this.inGroup,
    required this.membersRoom,
    required this.heard,
    required this.heardLabel,
    required this.routeLabel,
  });
  final LoomSession session;
  final Contact person;
  final List<Endpoint> chips;
  final String? shownRoom;
  final Map<String, String> names;
  final bool offline;
  final bool direct;
  final bool inGroup;

  /// The room whose members the line may list, when its network has them.
  final String? membersRoom;

  /// Their latest message here, and the label of the network it came on.
  final Event? heard;
  final String? heardLabel;
  final String routeLabel;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final p = person;
    final typing = watchTyping(ref, session, p.routes, chips, shownRoom);
    final typers = typing.typers;
    // The mocks' second line (stock2, msgstates2): who is in a group, else
    // where a DM lives, with when they were last active when known.
    final members = [
      if (membersRoom case final room?)
        for (final m
            in ref.watch(shownMembersProvider((session, room))) ??
                const IListConst<Typer>([]))
          if (m.userId != session.userId()) m.name,
    ];
    final style = type(12, FontWeight.w400, c.muted);
    // Connection trouble lives in the header, in the error colour (stock1,
    // 2), once it has lasted ([offline]).
    if (offline) {
      return Row(
        spacing: 4,
        children: [
          Icon(
            Symbols.cloud_off_rounded,
            size: 14,
            color: Theme.of(c).colorScheme.error,
          ),
          Text(
            "Offline · reconnecting",
            style: type(12, FontWeight.w400, Theme.of(c).colorScheme.error),
          ),
        ],
      );
    }
    if (typers.isNotEmpty) {
      return Text(
        direct && p.routes.length > 1 && shownRoom == null
            ? "Typing on ${names[typing.routes.first.roomId]}…"
            : typingLine([for (final t in typers) t.name]),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }
    // A two-person room flagged as a group would just repeat the name, so
    // it reads like a DM instead.
    if (inGroup && (members.length > 1 || members.any((m) => m != p.name))) {
      return Text(
        members.join(", "),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }
    if (heard case final heard? when heardLabel != null) {
      return Ago(heard.time, prefix: "Active on $heardLabel · ", style: style);
    }
    return Text(routeLabel, style: style);
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<Contact>("person", person))
      ..add(IterableProperty<Endpoint>("chips", chips))
      ..add(StringProperty("shownRoom", shownRoom))
      ..add(DiagnosticsProperty<Map<String, String>>("names", names))
      ..add(FlagProperty("offline", value: offline, ifTrue: "offline"))
      ..add(FlagProperty("direct", value: direct, ifTrue: "direct"))
      ..add(FlagProperty("inGroup", value: inGroup, ifTrue: "group"))
      ..add(StringProperty("membersRoom", membersRoom))
      ..add(DiagnosticsProperty<Event?>("heard", heard))
      ..add(StringProperty("heardLabel", heardLabel))
      ..add(StringProperty("routeLabel", routeLabel));
  }
}

enum HeaderMenuAction { media, ghost, settings }

class HeaderCallButton extends ConsumerWidget {
  const new({
    super.key,
    required this.session,
    required this.person,
    required this.current,
  });
  final LoomSession session;
  final Contact person;

  /// The network in use, whose number leads the picker.
  final Endpoint current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dialer = ref.watch(dialerProvider);
    final options = ref.watch(
      addressBookProvider(session).select((book) {
        final id = book.store.root(person.id);
        return callOptions(
          dialer: dialer,
          handles: book.handles(id),
          routes: person.routes,
          labels: book.handleLabels(id),
          current: [
            current.handle,
            ...?book.rooms
                .where((r) => r.id == current.roomId)
                .firstOrNull
                ?.dmIdentifiers,
          ],
        );
      }),
    );
    return CallMenu(
      options: options,
      builder: (_, call) => IconButton(
        tooltip: "Call",
        icon: const Icon(Symbols.call_rounded),
        onPressed: call,
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DiagnosticsProperty<Contact>("person", person))
      ..add(DiagnosticsProperty<Endpoint>("current", current));
  }
}
