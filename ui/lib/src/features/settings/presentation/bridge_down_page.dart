import "dart:async";

import "package:clock/clock.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:intl/intl.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/screens.dart";
import "../../../app/theme.dart";
import "../../../components/ago.dart";
import "../../../components/settings_rows.dart";
import "../../../shared/clock.dart";
import "../../../shared/shown_id.dart";
import "../../conversation/presentation/open_chat.dart";
import "../../networks/down_networks.dart";
import "../../openbubbles/application/network.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/bridge_bots.dart";
import "bridge_manager.dart";

/// What a knot in the inbox's thread is about: each network that is down, what
/// its bridge says went wrong, and what puts it right.
class BridgeDownPage extends HookConsumerWidget {
  const new({super.key});

  /// How often it is looked at again. The state is already on the device.
  static const every = Duration(seconds: 3);

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final ValueNotifier<IList<BridgeDown>?> found =
        useState<IList<BridgeDown>?>(null);
    // What was down when the page opened, or since: once it is back, the page
    // says so.
    final ValueNotifier<ISet<Network>> seen = useState(
      const ISetConst<Network>({}),
    );
    useEffect(() {
      var open = true;
      ISet<Network> known = const ISetConst<Network>({});
      Future<void> look() async {
        try {
          final List<BridgeDown> now = await session.bridgeBots.bridgesDown();
          if (!open) return;
          known = known.addAll(now.map((b) => networkOf(b.network)));
          found.value = now.lock;
          seen.value = known;
        } on Object {
          // Not asked: what was known stays.
        }
      }

      Timer? timer;
      final ProviderSubscription<bool> visibility = ref.listenManual(
        screenVisibleProvider,
        (_, visible) {
          timer?.cancel();
          if (!visible) return;
          unawaited(look());
          timer = Timer.periodic(every, (_) => unawaited(look()));
        },
        fireImmediately: true,
      );
      return () {
        open = false;
        visibility.close();
        timer?.cancel();
      };
    }, [session]);
    final BridgeBotList? bots = watchBridgeBots(ref, session).value;
    final bool apple =
        ref.watch(localIMessageProvider) &&
        ref.watch(
          downNetworksProvider(session)
              .select((n) => n?.contains(Network.imessage) ?? false),
        );
    final IList<BridgeDown>? down = found.value;
    final Set<Network> still = {
      for (final b in down ?? const IListConst<BridgeDown>([]))
        networkOf(b.network),
    };
    return Scaffold(
      appBar: AppBar(title: const Text("Not connected")),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            // Drawn once, with what can be done about it.
            if (down != null && bots != null) ...[
              for (final b in down)
                _Down(
                  b,
                  bot: bots.managed.where((m) => m.id == b.bot).firstOrNull,
                  start: bots.unstarted
                      .where((m) => m.userId == b.bot)
                      .firstOrNull,
                  key: ValueKey(b.bot),
                ),
              for (final n in seen.value)
                if (!still.contains(n))
                  SettingsNote(
                    Symbols.check_circle_rounded,
                    "${n.label} is connected again.",
                  ),
            ],
            if (apple)
              SettingsGroup("iMessage", [
                SettingsRow(
                  "iMessage lost its connection",
                  detail: ref.read(openBubblesProvider).renewing
                      ? "Retrying registration on this phone"
                      : "Open iMessage settings to reconnect",
                  leading: const Icon(Symbols.link_off_rounded),
                  onTap: () => unawaited(c.openPage<void>(localApplePage())),
                ),
              ]),
            if (down != null && down.isEmpty && !apple && seen.value.isEmpty)
              const SettingsNote(
                Symbols.check_circle_rounded,
                "Everything is connected.",
              ),
          ],
        ),
      ),
    );
  }
}

/// One bridge that is down.
class _Down extends HookConsumerWidget {
  const new(this.bridge, {required this.bot, required this.start, super.key});
  final BridgeDown bridge;

  /// Its bot's chat, when there is one.
  final BridgeBot? bot;

  /// Its bot, when there is no chat with it yet.
  final OwnBridgeBot? start;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final ValueNotifier<bool> busy = useState(false);
    final ValueNotifier<String?> failed = useState<String?>(null);
    final Network network = networkOf(bridge.network);
    final String name = network.generic
        ? shownId(bridge.network)
        : network.label;
    final ThemeData theme = Theme.of(c);
    final ColorScheme cs = theme.colorScheme;
    // A BigInt on the web.
    // ignore: noop_primitive_operations
    final DateTime? since = switch (bridge.since?.toInt()) {
      final int ms => DateTime.fromMillisecondsSinceEpoch(ms),
      null => null,
    };
    Future<void> signIn(BridgeBot bot) async {
      if (busy.value) return;
      busy.value = true;
      failed.value = null;
      final String? why = await sendToBot(ref, session, bot, "login");
      if (!c.mounted) return;
      busy.value = false;
      failed.value = why;
      // The bot asks for what it needs there.
      if (why == null) openChat(c, bot.chat, room: bot.room.id);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Material(
                color: cs.errorContainer,
                borderRadius: BorderRadius.circular(24),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 16,
                    children: [
                      Icon(
                        bridge.signedOut
                            ? Symbols.key_off_rounded
                            : Symbols.cloud_off_rounded,
                        color: cs.onErrorContainer,
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 4,
                          children: [
                            Text(
                              bridge.signedOut
                                  ? "$name is signed out"
                                  : "$name lost its connection",
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: cs.onErrorContainer,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              bridge.signedOut
                                  ? "Messages don’t come or go until you "
                                        "sign in again."
                                  : "Its bridge can’t reach $name now, and "
                                        "keeps trying.",
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: cs.onErrorContainer,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        SettingsGroup(null, [
          if (bot case final bot?) ...[
            if (bridge.signedOut)
              SettingsRow(
                "Sign in again",
                detail:
                    failed.value ??
                    (busy.value
                        ? "Asking the bridge…"
                        : "Sends “login” to the bridge’s bot, which asks for "
                              "what it needs in its chat"),
                leading: const Icon(Symbols.login_rounded),
                onTap: () => unawaited(signIn(bot)),
              ),
            SettingsRow(
              "Manage this bridge",
              detail: "Its bot’s chat and everything it can do",
              leading: const Icon(Symbols.tune_rounded),
              onTap: () => unawaited(c.openPage<void>(BridgePage(bot.room.id))),
            ),
          ] else if (start case final start?)
            BridgeStartRow(start)
          else
            SettingsRow(
              "Set it up in Bridges",
              detail: "Loom has no chat with this bridge’s bot",
              leading: const Icon(Symbols.tune_rounded),
              onTap: () => unawaited(
                c.openPage<void>(settingsPage(initialPage: "bridges")),
              ),
            ),
        ]),
        SettingsGroup("What the bridge says", [
          SettingsRow(
            bridge.message ?? "No reason given",
            detail: [
              ?bridge.code,
              if (since != null)
                "${dayLabel(since, clock.now())} · ${DateFormat.jm().format(since)}",
              shownId(bridge.bot),
            ].join("\n"),
            leading: const Icon(Symbols.asterisk_rounded),
          ),
        ]),
      ],
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<BridgeDown>("bridge", bridge))
      ..add(DiagnosticsProperty<BridgeBot?>("bot", bot))
      ..add(DiagnosticsProperty<OwnBridgeBot?>("start", start));
  }
}
