import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        FlagProperty,
        ValueListenable;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:intl/intl.dart";
import "package:material_ui/material_ui.dart";
import "package:riverpod_annotation/experimental/scope.dart";

import "../../../app/theme.dart";
import "../../../components/ago.dart";
import "../../../shared/clock.dart";
import "../../ghost/ghost_ui.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/chat.dart";
import "../application/timeline.dart";
import "chat_visuals.dart";

/// Over a thread (#236), in place of the chat's header: that it is one,
/// whose chat it is in, and when the message it is under was sent.
@Dependencies([currentChat, shownTimeline])
class ThreadHeader extends ConsumerWidget implements PreferredSizeWidget {
  const new(
    this.thread, {
    required this.behind,
    super.key,
    this.compact = false,
  });
  final ThreadRef thread;

  /// As the chat header's.
  final ValueListenable<double> behind;
  final bool compact;

  double get _height => compact ? 56 : 64;

  @override
  Size get preferredSize => Size.fromHeight(_height);

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final Contact person = ref.watch(
      currentChatProvider.select((c) => c.person),
    );
    DateTime? timeOf(IList<Event>? events) =>
        events?.where((e) => e.eventId == thread.root).firstOrNull?.time;
    // A long thread opens at its latest replies, before its original is here.
    // The chat it was opened from mostly has that.
    final DateTime? time =
        ref.watch(shownTimelineProvider.select((s) => timeOf(s.events))) ??
        ref.watch(
          timelineProvider(session, thread.room).select((s) => timeOf(s.value)),
        );
    final DateTime? at = time?.toLocal();
    final String? sent = at == null
        ? null
        : "${dayLabel(at, ref.watch(nowProvider(Tick.day)))}, "
              "${DateFormat.jm().format(at)}";
    return ValueListenableBuilder(
      valueListenable: behind,
      builder: (c, behind, title) => AppBar(
        toolbarHeight: _height,
        backgroundColor: headerSurface(c, behind),
        flexibleSpace: GhostHeaderTint(target: person.id, rooms: [thread.room]),
        titleSpacing: compact ? 14 : 0,
        title: title,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text("Thread", style: compact ? type(17, FontWeight.w500) : type(20)),
          // Whose chat first: that is where an answer goes.
          Text(
            [person.name, ?sent].join(" · "),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: type(12.5, FontWeight.w400, c.muted),
          ),
        ],
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<ThreadRef>("thread", thread))
      ..add(DiagnosticsProperty<ValueListenable<double>>("behind", behind))
      ..add(FlagProperty("compact", value: compact, ifTrue: "compact"));
  }
}
