// The lock in a chat's header and the one card it opens (#414). Both read
// [chatTrust], so the header never says more than the card can explain.
import "dart:async";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        DoubleProperty,
        EnumProperty;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart"
    show ProviderListenable, StreamProviderFamily;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/screens.dart";
import "../../../app/theme.dart";
import "../../../components/corner_badge.dart";
import "../../../components/loom_dialog.dart";
import "../../../components/settings_rows.dart";
import "../../../components/unfold.dart";
import "../../../shared/shown_id.dart";
import "../../../shared/untrusted_text.dart";
import "../../openbubbles/application/contacts.dart" show isLocalRoom;
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../verification/presentation/verify_sheet.dart";
import "../domain/chat_trust.dart";

/// One chat's people as the SDK has them, by session, room and whether the
/// room is encrypted: the core goes through a crowded room for changed
/// identities only when it is. Everything else the answer rests on comes
/// through `trustChanges`, so an answer is never dropped for a new count
/// and its warning with it.
typedef RoomTrustKey = ({LoomSession session, String roomId, bool encrypted});

RoomTrustKey _trustKey(LoomSession session, RoomSummary room) =>
    (session: session, roomId: room.id, encrypted: room.encrypted);

/// What is left of [last] once it may no longer hold: nobody is known to be
/// everyone, so the chat is not verified, and a changed identity still is.
/// With [lost] nothing will correct it soon, so it is not about now either.
RoomTrust? _outdated(RoomTrust? last, {bool lost = false}) => last == null
    ? null
    : RoomTrust(
        people: last.people,
        complete: false,
        unreadable: last.unreadable,
        current: last.current && !lost,
        ownChanged: last.ownChanged,
        ownUnsignedDevices: last.ownUnsignedDevices,
        deviceId: last.deviceId,
        deviceKey: last.deviceKey,
      );

/// The answer in [state]. One being asked for again is outdated meanwhile.
RoomTrust? _answer(AsyncValue<RoomTrust?> state) =>
    state.isLoading || state.hasError
    ? _outdated(state.value, lost: state.hasError)
    : state.value;

/// A check that failed with no answer before it: nobody is known, and that
/// it was not made is said. It is not the same as one still being made.
const _unread = RoomTrust(
  people: [],
  complete: false,
  unreadable: [],
  current: false,
  ownChanged: false,
  ownUnsignedDevices: true,
);

/// Null until the SDK has answered and for a chat that is not a Matrix
/// room, which leave the lock at its weaker reading. While it is asked
/// again, and when it can no longer answer, the last answer is [_outdated],
/// or [_unread] when there is none.
/// Asked again whenever anyone's identity or sessions change and whenever
/// someone joins, leaves or is invited, so a changed key or a newcomer
/// shows in an open chat without anything being tapped. The session also
/// reports the moment it starts listening, which asks once more: nothing
/// that changed between the first answer and that moment is missed. It is
/// asked again when the app comes back too: the device may have slept, and
/// the core says so only when its own clock next runs.
final StreamProviderFamily<RoomTrust?, RoomTrustKey> roomTrustProvider =
    StreamProvider.autoDispose.family<RoomTrust?, RoomTrustKey>((
      ref,
      key,
    ) async* {
      final Object session = key.session;
      if (isLocalRoom(key.roomId)) {
        yield null;
        return;
      }
      if (session is! RoomTrustSource) {
        yield _unread;
        return;
      }
      Future<RoomTrust?> read() async {
        try {
          return await session.roomTrust(roomId: key.roomId);
        } on Object {
          return null;
        }
      }

      final asks = StreamController<void>();
      void ask() {
        if (!asks.isClosed) asks.add(null);
      }

      // One that failed has stopped reporting, as one that ended has.
      final StreamSubscription<void> changes = session.trustChanges().listen(
        (_) => ask(),
        onError: (Object _) => unawaited(asks.close()),
        onDone: () => unawaited(asks.close()),
        cancelOnError: true,
      );
      final lifecycle = AppLifecycleListener(onResume: ask);
      ref.onDispose(() {
        lifecycle.dispose();
        unawaited(changes.cancel());
        unawaited(asks.close());
      });

      RoomTrust? last = await read() ?? _unread;
      yield last;
      await for (final void _ in asks.stream) {
        // The last answer is the one that may have stopped being true.
        yield last = _outdated(last);
        yield last = await read() ?? _outdated(last, lost: true);
      }
      // Nothing says when the last answer stops being true any more.
      yield _outdated(last, lost: true);
    });

/// What [room]'s lock says now. A room that is [cached], from the list
/// saved on the device, is not asked about: it is not known yet.
ChatTrust watchChatTrust(
  WidgetRef ref,
  RoomSummary? room, {
  required bool cached,
}) {
  final LoomSession session = ref.watch(currentSessionProvider);
  final RoomTrust? trust = room == null || cached
      ? null
      : _answer(ref.watch(roomTrustProvider(_trustKey(session, room))));
  return chatTrust(room, me: session.userId(), trust: trust, cached: cached);
}

/// The lock's four drawings. One colour for the first three; only an
/// unencrypted Matrix room or a changed identity takes the error tint.
class TrustIcon extends StatelessWidget {
  const new(this.level, {this.size = 24, super.key});
  final TrustLevel level;
  final double size;

  static IconData glyph(TrustLevel level) => switch (level) {
    TrustLevel.verified || TrustLevel.own => Symbols.lock_rounded,
    TrustLevel.thirdParty => Symbols.lock_open_rounded,
    TrustLevel.exposed => Symbols.no_encryption_rounded,
  };

  @override
  Widget build(BuildContext c) {
    final ColorScheme cs = Theme.of(c).colorScheme;
    final IconData icon = glyph(level);
    final Color color = level == TrustLevel.exposed
        ? cs.error
        : cs.onSurfaceVariant;
    // Verified fills the same lock in, so earning or losing it is one
    // shape changing, not two icons swapping. A different shape fades.
    return AnimatedSwitcher(
      duration: c.motion,
      switchInCurve: Unfold.curve,
      switchOutCurve: Unfold.curve,
      child: TweenAnimationBuilder<double>(
        key: ValueKey(icon),
        tween: Tween(end: level == TrustLevel.verified ? 1 : 0),
        duration: c.motion,
        curve: Unfold.curve,
        builder: (_, fill, _) =>
            Icon(icon, size: size, fill: fill, color: color),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(EnumProperty<TrustLevel>("level", level))
      ..add(DoubleProperty("size", size));
  }
}

/// The header's lock, a badge on the face's lower right corner with a tap
/// target of [target] around it. [room] is watched, so the lock follows the room's
/// encryption state and who runs its bridge as the core reports them.
/// [cached] says the room list on show is the one saved on the device: what
/// it holds was true of an earlier run, so it earns nothing until the live
/// list arrives.
class TrustLock extends ConsumerWidget {
  const new({
    required this.room,
    required this.cached,
    this.badge = 20,
    this.inset = EdgeInsetsDirectional.zero,
    super.key,
  });
  final ProviderListenable<RoomSummary?> room;
  final ProviderListenable<bool> cached;

  /// The badge's size.
  final double badge;

  /// Where the badge is in the target, from its lower start corner.
  final EdgeInsetsDirectional inset;

  static const double target = 40;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final ChatTrust trust = watchChatTrust(
      ref,
      ref.watch(room),
      cached: ref.watch(cached),
    );
    return IconButton(
      tooltip: trust.title,
      onPressed: () => unawaited(
        showLoomDialog<void>(
          context: c,
          builder: (_) => _TrustCard(room: room, cached: cached, page: c),
        ),
      ),
      padding: inset,
      alignment: AlignmentDirectional.bottomStart,
      style: IconButton.styleFrom(
        fixedSize: const Size.square(target),
        minimumSize: const Size.square(target),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: CornerBadge(
        size: badge,
        color: Theme.of(c).colorScheme.surfaceContainerHighest,
        child: TrustIcon(trust.level, size: badge * .7),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<ProviderListenable<RoomSummary?>>("room", room))
      ..add(DiagnosticsProperty<ProviderListenable<bool>>("cached", cached))
      ..add(DoubleProperty("badge", badge))
      ..add(DiagnosticsProperty<EdgeInsetsDirectional>("inset", inset));
  }
}

class _TrustCard extends HookConsumerWidget {
  const new({required this.room, required this.cached, required this.page});
  final ProviderListenable<RoomSummary?> room;
  final ProviderListenable<bool> cached;

  /// The chat page, for what opens once this card has closed.
  final BuildContext page;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final RoomSummary? r = ref.watch(room);
    final bool saved = ref.watch(cached);
    final ChatTrust trust = watchChatTrust(ref, r, cached: saved);
    final RoomTrust? raw = r == null || saved
        ? null
        : _answer(ref.watch(roomTrustProvider(_trustKey(session, r))));
    final ThemeData theme = Theme.of(c);
    final ColorScheme cs = theme.colorScheme;
    final TextTheme text = theme.textTheme;
    final DeviceVerification? v = session.verification;
    final ValueNotifier<bool> details = useState(false);

    Future<void> verify(PersonTrust p) async {
      if (v == null || r == null) return;
      await c.showVerification(
        v,
        person: (userId: p.userId, name: personName(p)),
      );
      ref.invalidate(roomTrustProvider(_trustKey(session, r)));
    }

    Widget heading(String label) => Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 8),
      child: Text(
        label,
        style: text.labelLarge?.copyWith(color: cs.onSurfaceVariant),
      ),
    );

    final PersonTrust? only = trust.only;
    // Not everyone loaded: the room's own count, or the people listed when
    // those are more (the invited are listed and not counted).
    final int counted = (r?.memberCount ?? 1) - 1;
    final int total = trust.complete || trust.people.length > counted
        ? trust.people.length
        : counted;
    final technical = <(String, String)>[
      if (r != null) ("Room ID", shownId(r.id)),
      // An invitation's network and bridge are the inviter's word, and a
      // saved room's are an earlier run's.
      if (r != null &&
          !trust.matrix &&
          !isLocalRoom(r.id) &&
          !r.invite &&
          !saved) ...[
        ("Bridge network", plainName(r.network)),
        ("Bridge run by", hostLabel(r.bridgeHost) ?? "Not known"),
      ],
      if (r != null && !isLocalRoom(r.id)) ("Your Matrix ID", session.userId()),
      if (raw?.deviceId case final id?) ("This session", id),
      if (raw?.deviceKey case final key?) ("This session's key", key),
      if (trust.matrix)
        for (final p in trust.people.take(20)) ...[
          ("Matrix ID", shownId(p.userId)),
          if (p.identityKey case final key?)
            ("Identity key of ${shownId(p.userId)}", key),
        ],
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        LoomDialogHeader(title: trust.title, leading: TrustIcon(trust.level)),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  trust.summary,
                  style: text.bodyMedium?.copyWith(color: cs.onSurface),
                ),
                heading("Who is in between"),
                _Chain(trust),
                if (trust.privacy case final privacy?) ...[
                  heading(
                    "About ${trust.matrix ? "Matrix" : trust.nodes.last.detail ?? "this network"}",
                  ),
                  Text(
                    privacy.fact,
                    style: text.bodyMedium?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
                if (trust.matrix && (r?.encrypted ?? false)) ...[
                  const SizedBox(height: 20),
                  SettingsGroup("Verification", [
                    for (final p in trust.changed)
                      SettingsRow(
                        v != null && p.canVerify
                            ? "Verify ${personName(p)} again"
                            : "${personName(p)} is no longer verified",
                        detail:
                            "Your verification of ${shownId(p.userId)} no "
                            "longer holds: your identity or theirs changed "
                            "after it.",
                        leading: Icon(Symbols.warning_rounded, color: cs.error),
                        onTap: v != null && p.canVerify
                            ? () => unawaited(verify(p))
                            : null,
                      ),
                    if (trust.changed.isEmpty && only != null)
                      if (only.verified && only.unsignedDevices)
                        SettingsRow(
                          "${personName(only)} has an unverified session",
                          detail:
                              "You verified the identity of "
                              "${shownId(only.userId)}, but it has not "
                              "signed one of their sessions.",
                          leading: const Icon(Symbols.shield_rounded),
                        )
                      else if (only.verified)
                        SettingsRow(
                          "${personName(only)} is verified",
                          // However it was compared, this is what holds
                          // now, and for which Matrix ID.
                          detail:
                              "Your identity has signed the identity of "
                              "${shownId(only.userId)}.",
                          leading: const Icon(
                            Symbols.verified_user_rounded,
                            fill: 1,
                          ),
                        )
                      else if (v != null && only.canVerify)
                        SettingsRow(
                          "Verify ${personName(only)}",
                          detail:
                              "Compare emoji to be sure it's really "
                              "${shownId(only.userId)}.",
                          leading: const Icon(Symbols.shield_rounded),
                          onTap: () => unawaited(verify(only)),
                        )
                      else
                        SettingsRow(
                          "${personName(only)} is not verified",
                          detail:
                              "There is nothing to compare with "
                              "${shownId(only.userId)} yet: they have no "
                              "identity keys, or this device is not verified "
                              "itself.",
                          leading: const Icon(Symbols.shield_rounded),
                        ),
                    if (only == null)
                      SettingsRow(
                        total > 0
                            ? "${trust.verifiedCount} of $total people verified"
                            : "Nobody verified yet",
                        detail: trust.complete
                            ? "Verify someone from their profile."
                            : raw == null
                            ? "Loom is still checking who is here."
                            : !raw.current
                            ? "Loom has not been able to check since it "
                                  "last connected."
                            : raw.unreadable.isNotEmpty
                            ? "Loom could not check "
                                  "${unreadableNames(raw.unreadable)}."
                            : "Loom has not loaded everyone here, so it "
                                  "counts the rest as not verified.",
                        leading: const Icon(Symbols.group_rounded),
                      ),
                  ]),
                ],
                if (v != null && r != null && !isLocalRoom(r.id)) ...[
                  const SizedBox(height: 12),
                  SettingsGroup(null, [
                    SettingsRow(
                      "Security settings",
                      detail: "Device verification and recovery",
                      leading: const Icon(Symbols.security_rounded),
                      onTap: () {
                        Navigator.pop(c);
                        if (page.mounted) {
                          // Over the whole window: beside the inbox, a
                          // chat's own pane is too narrow for Settings.
                          unawaited(
                            Navigator.of(
                              page,
                              rootNavigator: true,
                            ).context.openPage<void>(
                              settingsPage(initialPage: "security"),
                            ),
                          );
                        }
                      },
                    ),
                  ]),
                ],
                if (technical.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Material(
                    color: cs.surfaceContainer,
                    borderRadius: BorderRadius.circular(22),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        InkWell(
                          onTap: () => details.value = !details.value,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 56),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      "Technical details",
                                      style: text.bodyLarge?.copyWith(
                                        color: cs.onSurface,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                  AnimatedRotation(
                                    turns: details.value ? .5 : 0,
                                    duration: c.motion,
                                    curve: Unfold.curve,
                                    child: Icon(
                                      Symbols.expand_more_rounded,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Unfold(
                          open: details.value,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 10,
                              children: [
                                for (final (label, value) in technical)
                                  Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        label,
                                        style: text.labelMedium?.copyWith(
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ),
                                      SelectableText(
                                        value,
                                        style: text.bodySmall?.copyWith(
                                          color: cs.onSurface,
                                          fontFamily: "monospace",
                                        ),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<ProviderListenable<RoomSummary?>>("room", room))
      ..add(DiagnosticsProperty<ProviderListenable<bool>>("cached", cached))
      ..add(DiagnosticsProperty<BuildContext>("page", page));
  }
}

/// The parties from this device to the other end, top to bottom, with what
/// protects each hop between them.
class _Chain extends StatelessWidget {
  const new(this.trust);
  final ChatTrust trust;

  @override
  Widget build(BuildContext c) {
    final ThemeData theme = Theme.of(c);
    final ColorScheme cs = theme.colorScheme;
    final Color open = trust.level == TrustLevel.exposed
        ? cs.error
        : cs.onSurfaceVariant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, node) in trust.nodes.indexed) ...[
          Row(
            spacing: 12,
            children: [
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: cs.onSurfaceVariant,
                  shape: BoxShape.circle,
                ),
              ),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    text: node.name,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: cs.onSurface,
                      fontWeight: FontWeight.w500,
                    ),
                    children: [
                      if (node.detail case final detail?)
                        TextSpan(
                          text: "  $detail",
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (trust.links.elementAtOrNull(i) case final link?)
            Row(
              spacing: 8,
              children: [
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 5),
                  width: 2,
                  height: 30,
                  color: link.sealed ? cs.onSurfaceVariant : open,
                ),
                Icon(
                  link.sealed
                      ? Symbols.lock_rounded
                      : Symbols.lock_open_rounded,
                  size: 16,
                  fill: link.sealed ? 1 : 0,
                  color: link.sealed ? cs.onSurfaceVariant : open,
                ),
                Expanded(
                  child: Text(
                    link.label,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: link.sealed ? cs.onSurfaceVariant : open,
                    ),
                  ),
                ),
              ],
            ),
        ],
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<ChatTrust>("trust", trust));
  }
}
