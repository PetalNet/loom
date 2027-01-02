import "package:clock/clock.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        StringProperty,
        defaultTargetPlatform,
        kIsWeb;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/build_info.dart";
import "../../../app/theme.dart";
import "../../../app/theme_store.dart";
import "../../../app/wallpaper.dart";
import "../../../components/collapsing_title.dart";
import "../../../components/photo.dart";
import "../../../components/settings_rows.dart";
import "../../../shared/error_reports.dart";
import "../../conversation/application/codes.dart";
import "../../conversation/application/outgoing_typing.dart";
import "../../conversation/domain/room_events.dart"
    show matrixOnlyKey, roomChangesKey;
import "../../ghost/ghost_ui.dart";
import "../../networks/registry.dart" show DeriveAsync, unifiedRoomsProvider;
import "../../onboarding/presentation/onboarding_page.dart";
import "../../people/application/ignored.dart";
import "../../push/application/push.dart" show pushSupported;
import "../../push/presentation/notification_settings.dart";
import "../../session/application/account.dart";
import "../../session/data/live_session.dart";
import "../../session/domain/session.dart";
import "../../transcripts/application/transcripts.dart";
import "../../transcripts/presentation/voice_note_settings.dart";
import "../../verification/application/e2ee_status.dart";
import "../../verification/presentation/verification_page.dart";
import "../application/account_service.dart";
import "../application/control.dart";
import "../application/network_merges.dart";
import "../application/preferences.dart";
import "account_devices.dart";
import "agent_rules.dart";
import "bridge_manager.dart";
import "chat_accounts.dart";
import "chat_preferences.dart";
import "ignored_people.dart";
import "mobile_data_switch.dart";
import "network_merges_page.dart";
import "security_page.dart";
import "theme_picker.dart";

export "../../openbubbles/presentation/local_page.dart"
    show DirectPage, LocalIMessagePage;
export "bridge_down_page.dart";

typedef _Category = ({
  String id,
  String title,
  String detail,
  IconData icon,
  String aliases,
});

class SettingsPage extends HookConsumerWidget {
  const new({this.initialPage, super.key});
  final String? initialPage;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final bool wide = c.isWide;
    // The pages open above the Settings list, oldest first. A link from one
    // page into another adds to it, so Back returns to the page the link was
    // on (#449).
    final ValueNotifier<List<String>> trail = useState<List<String>>([
      if (initialPage case final String page)
        if (page == "security") "privacy" else page,
    ]);
    // What the last link followed came for, to be pointed out on the page
    // it opened (#421).
    final ValueNotifier<({String page, String row})?> lit =
        useState<({String page, String row})?>(null);
    final TextEditingController search = useTextEditingController();
    final ValueNotifier<String> query = useState("");
    final ({bool haptics, bool night, bool system, bool wallpaper}) prefs = ref
        .watch(preferencesProvider);
    final WallpaperPalette? wallpaper = ref.watch(wallpaperProvider);
    final ThemeLibraryState themes = ref.watch(themeStoreProvider);
    final hasWallpaper = wallpaper != null;
    final String activeThemeLabel = themes.activeLabel(
      wallpaperPref: prefs.wallpaper,
      wallpaper: wallpaper,
    );
    final bool autoCopyCodes = ref.watch(autoCopyCodesProvider);
    final ErrorReporter reporter = ref.watch(errorReporterProvider);
    final Control controls = ref.watch(controlProvider(session));
    final (
      :bool ghostAny,
      :bool ghostGlobal,
      :int? ghostUntil,
      :int ghostChats,
    ) = ref.watch(
      ghostProvider(session).select(
        (g) => (
          ghostAny: g.anyActive,
          ghostGlobal: g.isGlobalActive,
          ghostUntil: g.globalUntil,
          ghostChats: g.activeChats.length,
        ),
      ),
    );
    final bool typing = ref.watch(typingPreferenceProvider);
    final AsyncValue<int> ignored = ref.watch(
      ignoredUsersProvider(session)
          .select((list) => list.derive((l) => l.length)),
    );
    final AsyncValue<E2eeStatus> e2ee = ref.watch(e2eeStatusProvider(session));
    // The last answer there was: a check that fails doesn't take it back.
    final unverified = e2ee.value?.deviceVerified == false;
    final hasDevices = ref.watch(accountServiceProvider(session)) != null;
    final bool touch =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    final bool cellular = hasDevices && pushSupported;
    final transcripts = ref.watch(transcriptsProvider) != null;
    final Set<String> services = {
      for (final r
          in ref.watch(unifiedRoomsProvider(session)).value ?? <RoomSummary>[])
        networkOf(r.network).label,
    };
    String normalize(String text) =>
        text.toLowerCase().replaceAll("’", "'").replaceAll("‑", "-");
    final String needle = normalize(query.value.trim());
    // In groups, by what someone comes to change (#418):
    // - the accounts chats come through, without which there is nothing else;
    // - how chats look and alert, which is changed most often after that;
    // - who sees and can reach the account, set once and then left;
    // - this build of Loom, looked at rather than set, so it is last.
    final items = <_Category>[
      (
        id: "account",
        title: "Account",
        detail: "Profile, sync and contacts",
        icon: Symbols.manage_accounts_rounded,
        aliases: "profile avatar photo name edit rename logout sign out matrix imessage sync contacts import",
      ),
      (
        id: "networks",
        title: "Networks & bridges",
        detail: "Chat accounts, iMessage and bridge bots",
        icon: Symbols.hub_rounded,
        aliases:
            "networks bridges accounts reconnect openbubbles imessage engine backup history push ntfy unifiedpush delivery retry registration ${services.join(" ")}",
      ),
      (
        id: "chats",
        title: "Chats",
        detail: c.canHover
            ? "Quick actions and reactions"
            : "Swipes and reactions",
        icon: Symbols.forum_rounded,
        aliases: "show room events show chat changes matrix chats only joined left invited renamed name changes topic membership room changes combined combine networks network groups merge merged texting group split conversation gestures double tap verification sign-in login codes otp 2fa copy clipboard agents agent bots rules",
      ),
      (
        id: "notifications",
        title: "Notifications",
        detail: switch (controls.value("notificationPreview", "full")) {
          "sender" => "Sender only",
          "private" => "Private",
          _ => "Full previews",
        },
        icon: Symbols.notifications_rounded,
        aliases: "alerts sound mute previews",
      ),
      (
        id: "appearance",
        title: "Appearance",
        detail:
            "${prefs.system
                ? "System"
                : prefs.night
                ? "Dark"
                : "Light"} · $activeThemeLabel",
        icon: Symbols.palette_rounded,
        aliases:
            "theme themes custom preset presets openbubbles monochrome oled petal matcha paper bubble bubbles background colors editor import export json dark light system haptic feedback vibration${hasWallpaper ? " wallpaper dynamic color material you palette" : ""}",
      ),
      (
        id: "privacy",
        title: "Privacy & security",
        detail: e2ee.hasError
            ? "Couldn’t check this device"
            : unverified
            ? "This device isn’t verified"
            : ghostAny
            ? "Ghost Mode active"
            : "Verification, Ghost Mode and receipts",
        icon: unverified ? Symbols.gpp_maybe_rounded : Symbols.shield_rounded,
        aliases: "typing indicators share private read receipts invisible ghost ignore ignored block blocked encryption encrypted e2ee verification verify verified keys key backup recovery trust devices sessions signed in revoke",
      ),
      if (pushSupported)
        (
          id: "data",
          title: "Connectivity",
          detail: "Mobile data, background alerts and battery",
          icon: Symbols.cell_wifi_rounded,
          aliases: "background delivery alerts push ntfy unifiedpush paranoid battery connection diagnostics sync keep connected",
        ),
      (
        id: "advanced",
        title: "About Loom",
        detail: buildLabel,
        icon: Symbols.info_rounded,
        aliases:
            "advanced version build licenses open source updates what’s new onboarding"
            "${reporter.available ? " error reports crash bugs" : ""}",
      ),
      if (needle.isNotEmpty) ...[
        (
          id: "bridges",
          title: "Bridge bots",
          detail: "Networks & bridges",
          icon: Symbols.conversion_path_rounded,
          aliases:
              "bridge bots bot mautrix manager log in login logout qr code link device commands ${services.join(" ")}",
        ),

        if (transcripts)
          (
            id: "transcripts",
            title: "Read voice notes",
            detail: "Chats",
            icon: Symbols.lyrics_rounded,
            aliases: "voice note transcript transcribe text speech model audio lyrics",
          ),
        (
          id: "swipes",
          title: swipeTitle(c),
          detail: "Chats",
          icon: Symbols.swipe_rounded,
          aliases: "swipe quick actions buttons hover left right gestures",
        ),
        (
          id: "reactions",
          title: "Reactions",
          detail: "Chats",
          icon: Symbols.favorite_rounded,
          aliases: "favorite double tap click tapbacks emoji quick reactions",
        ),
        (
          id: "agents",
          title: "Agents",
          detail: "Chats",
          icon: Symbols.asterisk_rounded,
          aliases: "agent bot assistant rule rules matrix id server invite join auto",
        ),
        (
          id: "ignored",
          title: "Ignored people",
          detail: "Privacy",
          icon: Symbols.block_rounded,
          aliases: "ignore block blocked hide mute matrix users",
        ),
        (
          id: "verification",
          title: "Device verification",
          detail: "Security",
          icon: Symbols.verified_user_rounded,
          aliases: "encryption keys backup trust recovery",
        ),
        (
          id: "themes",
          title: "Themes",
          detail: "Appearance · $activeThemeLabel",
          icon: Symbols.palette_rounded,
          aliases:
              "theme custom preset presets openbubbles monochrome oled petal matcha paper bubble bubbles background colors editor import export json${hasWallpaper ? " wallpaper dynamic color material you palette" : ""}",
        ),
      ],
    ];
    // Search targets are labels from Settings, never account or chat content.
    // Reuse the destination’s icon and the same highlight as an in-page link.
    final targets = <String, ({String page, String row})>{};
    if (needle.isNotEmpty) {
      void link(String page, String row, String aliases, {String? group}) {
        final _Category parent = items.firstWhere((item) => item.id == page);
        final id = "$page/$row";
        targets[id] = (page: page, row: group ?? row);
        items.add((
          id: id,
          title: row,
          detail: parent.title,
          icon: parent.icon,
          aliases: aliases,
        ));
      }

      if (cellular) {
        link(
          "data",
          mobileDataTitle,
          "wifi wi-fi mobile data cellular fallback internet",
          group: "Network",
        );
      }
      link("privacy", "Share typing activity", "typing indicators");
      link("privacy", "Private Matrix receipts", "read receipts seen");
      link("privacy", "Ghost Mode everywhere", "ghost invisible");
      link(
        "chats",
        "Show room events",
        "show chat changes join events membership departures matrix chats only",
      );
      if (touch) link("appearance", "Haptic feedback", "vibration vibrate");
      if (hasDevices) {
        link(
          "privacy",
          "Signed-in devices",
          "devices sessions revoke sign out",
          group: "Encryption",
        );
        link(
          "account",
          "Contacts",
          "sync unlock encrypted contacts",
          group: "Sync & contacts",
        );
        if (cellular) {
          link(
            "account",
            "Import phone contacts",
            "address book import",
            group: "Sync & contacts",
          );
        }
      }
      if (pushSupported) {
        link(
          "data",
          "Allow direct connections",
          "background alerts battery delivery sync",
        );
        link(
          "data",
          "Battery optimization",
          "optimization restriction android power",
        );
        link(
          "notifications",
          "Notification permission",
          "android allow blocked",
        );
        link("notifications", "Messages channel", "android notification sound");
        link("data", "Background activity", "restricted android battery");
        link("data", "Send local test", "notification diagnostics");
        link("data", "Refresh status", "diagnostics");
        if (ref.watch(transcriptsProvider)?.timing != null) {
          link(
            "data",
            "Last voice note timing",
            "performance speech diagnostics",
          );
        }
        if (session is LiveSession) {
          link("data", "UnifiedPush registration", "ntfy diagnostics");
          link("data", "Last remote push received", "last alert");
          link("data", "Retry registration", "ntfy push");
          link(
            "data",
            "Matrix alerts",
            "push only automatic always connected paranoid",
          );
          link(
            "data",
            "Push details",
            "ntfy unifiedpush push retry registration diagnostics",
          );
        }
      }
      if (kIsWeb) {
        link(
          "notifications",
          "Browser permission",
          "web notifications browser alerts",
        );
      }
      link("appearance", "Theme mode", "light dark automatic system");
      link("advanced", "What’s new", "updates setup onboarding");
      link("advanced", "Open-source licenses", "licences license");
      if (reporter.available) {
        link("advanced", "Send error reports", "crash reports diagnostics");
      }
      if (canAutoCopyCodes) {
        link(
          "chats",
          "Copy codes as they arrive",
          "verification sign-in otp 2fa clipboard",
        );
      }
      link("chats", "Combine networks", "merged split conversations");
      link("chats", "Network groups", "group networks");
      link(
        "notifications",
        "Notification previews",
        "hide message text sender only",
      );
    }
    void go(List<String> to) {
      // The verification page may have changed what the Security row says.
      if (trail.value.contains("verification") &&
          !to.contains("verification")) {
        ref.invalidate(e2eeStatusProvider(session));
      }
      trail.value = to;
    }

    // A row in the Settings list starts a new trail.
    void pick(String id) {
      final ({String page, String row})? target = targets[id];
      lit.value = target;
      go([target?.page ?? id]);
    }

    // A link on a page. A page already on the trail is returned to, not
    // opened a second time, so no Back step passes through it twice.
    // [row] names the row, or the group heading, the link is about.
    void open(String id, {String? row}) {
      lit.value = row == null ? null : (page: id, row: row);
      final int at = trail.value.indexOf(id);
      go(at < 0 ? [...trail.value, id] : trail.value.sublist(0, at + 1));
    }

    // Leaving by the bar's arrow or a swipe has already removed the page.
    void removed(Page<Object?> gone) {
      final int at = switch (gone.key) {
        ValueKey<String>(:final String value) => trail.value.indexOf(value),
        _ => -1,
      };
      if (at >= 0 && c.mounted) go(trail.value.sublist(0, at));
    }

    final List<String> shown = wide && trail.value.isEmpty
        ? const ["account"]
        : trail.value;
    final bool leaves = ModalRoute.of(c)?.canPop ?? false;
    // The first page of each group after the first. Search results are one
    // group: what is left of these would only look like stray gaps.
    const startsGroup = {"chats", "privacy", "advanced"};
    bool opens(_Category i) => needle.isEmpty && startsGroup.contains(i.id);
    final List<_Category> matches = items
        .where((i) => normalize("${i.title} ${i.aliases}").contains(needle))
        .toList();
    // The list marks the page on show, or the one a deeper page hangs off.
    final String marked =
        matches
            .where(
              (item) =>
                  lit.value != null &&
                  targets[item.id] == lit.value &&
                  shown.lastOrNull == lit.value?.page,
            )
            .firstOrNull
            ?.id ??
        shown.reversed.firstWhere(
          (id) => matches.any((i) => i.id == id),
          orElse: () => switch (shown.lastOrNull) {
            "verification" || "ignored" => "privacy",
            "bridges" => "networks",
            "themes" => "appearance",
            "agents" ||
            "swipes" ||
            "reactions" ||
            "merges" ||
            "transcripts" => "chats",
            _ => "",
          },
        );
    final ThemeData theme = Theme.of(c);
    final ColorScheme colors = theme.colorScheme;
    final TextTheme text = theme.textTheme;
    Widget category(_Category item, {required bool start, required bool end}) {
      final bool selected = wide && marked == item.id;
      final (Color fill, Color ink) = switch (item.id) {
        "account" ||
        "networks" ||
        "bridges" => (colors.primaryContainer, colors.onPrimaryContainer),
        "privacy" when unverified => (
          colors.errorContainer,
          colors.onErrorContainer,
        ),
        "privacy" ||
        "data" => (colors.tertiaryContainer, colors.onTertiaryContainer),
        _ => (colors.secondaryContainer, colors.onSecondaryContainer),
      };
      return Padding(
        padding: EdgeInsets.only(top: start ? 14 : SettingsSurface.gap),
        child: SettingsSurface(
          above: start ? 0 : 1,
          below: end ? 0 : 1,
          selected: selected,
          child: ListTile(
            contentPadding: const EdgeInsetsDirectional.only(
              start: 16,
              end: 12,
            ),
            minVerticalPadding: item.id == "advanced" ? 6 : 12,
            horizontalTitleGap: 14,
            selected: selected,
            selectedColor: colors.onSecondaryContainer,
            leading: CircleAvatar(
              radius: 20,
              backgroundColor: selected ? colors.primary : fill,
              foregroundColor: selected ? colors.onPrimary : ink,
              child: Icon(item.icon, size: 22),
            ),
            title: Text(item.title, style: text.titleMedium),
            subtitle: Text(
              item.detail,
              style: text.bodyMedium?.copyWith(
                color: selected
                    ? colors.onSecondaryContainer
                    : colors.onSurfaceVariant,
              ),
            ),
            trailing: wide
                ? null
                : Icon(
                    Symbols.chevron_right_rounded,
                    color: colors.onSurfaceVariant,
                    size: 20,
                  ),
            onTap: () => pick(item.id),
          ),
        ),
      );
    }

    final menu = Scaffold(
      body: SafeArea(
        child: CollapsingTitleScrollView(
          title: "Settings",
          // On a phone this list sits under the open pages, so it names
          // its own way out of Settings. Not maybePop: that steps back
          // through the pages open beside the list first.
          leading: leaves
              ? BackButton(onPressed: () => Navigator.pop(c))
              : null,
          actions: const [
            // Not a button: "Account" is the first row below.
            AccountPhoto(size: 34),
            SizedBox(width: 20),
          ],
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 36),
              sliver: SliverList.list(
                children: [
                  SearchBar(
                    controller: search,
                    hintText: "Search settings",
                    elevation: const WidgetStatePropertyAll(0),
                    backgroundColor: WidgetStatePropertyAll(
                      colors.surfaceContainerHigh,
                    ),
                    padding: const WidgetStatePropertyAll(
                      EdgeInsets.symmetric(horizontal: 16),
                    ),
                    leading: const Icon(Symbols.search_rounded),
                    trailing: query.value.isEmpty
                        ? null
                        : [
                            IconButton(
                              tooltip: "Clear search",
                              onPressed: () {
                                search.clear();
                                query.value = "";
                              },
                              icon: const Icon(Symbols.close_rounded),
                            ),
                          ],
                    onChanged: (v) => query.value = v,
                  ),
                  if (matches.isEmpty)
                    const ListTile(
                      title: Text("No matching settings"),
                      subtitle: Text(
                        "Try “swipe”, “typing” or a service name.",
                      ),
                    ),
                  for (final (i, item) in matches.indexed)
                    category(
                      item,
                      start: i == 0 || opens(item),
                      end: i == matches.length - 1 || opens(matches[i + 1]),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    Widget section(String name, List<Widget> children) => Scaffold(
      appBar: AppBar(title: Text(name)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: children,
        ),
      ),
    );
    Widget detail(String active) => switch (active) {
      "account" => const AccountDevices(),
      "data" => BackgroundDeliveryPage(key: ValueKey(lit.value?.row)),
      "networks" => const ChatAccounts(),
      "bridges" => const BridgeManager(),

      "notifications" => const NotificationSettings(),
      "verification" => const VerificationPage(),
      "ignored" => const IgnoredPeople(),
      "agents" => const AgentRules(),
      "swipes" => const SwipeSettings(),
      "reactions" => const ReactionSettings(),
      "merges" => const NetworkMergesPage(),
      "transcripts" when transcripts => const VoiceNoteSettings(),
      "chats" => section("Chats", [
        SettingsGroup("Timelines", [
          SettingsRow(
            "Combine networks",
            detail: controls.value("combined", true)
                ? "Combined · Chips choose where to send."
                : "Split · Chips switch the chat and sender.",
            value: controls.value("combined", true),
            onChanged: (enabled) => controls.set("combined", enabled),
          ),
          SettingsRow(
            "Network groups",
            detail: switch ([
              for (final MapEntry(:key, :value) in networkMerges(
                controls,
              ).entries)
                if (value.length > 1) mergeName(controls, key),
            ]) {
              [] => "Show several networks as one",
              final List<String> names => names.join(", "),
            },
            onTap: () => open("merges"),
          ),
        ]),
        SettingsGroup("Actions & reactions", [
          SettingsRow(
            swipeTitle(c),
            detail: c.canHover
                ? "The buttons on a chat in the list"
                : "Configure left and right",
            onTap: () => open("swipes"),
          ),
          SettingsRow(
            "Reactions",
            detail: "Double-${c.tap.toLowerCase()} and six quick reactions",
            onTap: () => open("reactions"),
          ),
          SettingsRow(
            "Agents",
            detail: "Which accounts are agents",
            onTap: () => open("agents"),
          ),
          if (transcripts)
            SettingsRow(
              "Read voice notes",
              detail: "Text worked out on this phone",
              onTap: () => open("transcripts"),
            ),
        ]),
        SettingsGroup("In a chat", [
          SettingsRow(
            "Show room events",
            detail: "Show joins, departures and room changes between messages. These never notify.",
            value: controls.value(roomChangesKey, false),
            onChanged: (enabled) =>
                controls.set(roomChangesKey, enabled ? true : null),
          ),
          SettingsReveal(
            show: controls.value(roomChangesKey, false),
            child: SettingsRow(
              "Matrix chats only",
              detail: "Hide room events in bridged chats.",
              value: controls.value(matrixOnlyKey, false),
              onChanged: (enabled) =>
                  controls.set(matrixOnlyKey, enabled ? true : null),
            ),
          ),
        ]),
        // A browser only lets a page copy from a tap, so the web has tap
        // to copy alone and this row is left out there (#443).
        if (canAutoCopyCodes)
          SettingsGroup("Sign-in codes", [
            SettingsRow(
              "Copy codes as they arrive",
              detail: autoCopyCodes
                  ? "While Loom is open, a new code replaces what is on the clipboard. Only from chats where you have copied a code before."
                  : "Off. ${c.tap} a code to copy it.",
              value: autoCopyCodes,
              onChanged: (on) =>
                  ref.read(autoCopyCodesProvider.notifier).turn(on: on),
            ),
          ]),
      ]),
      "privacy" => section("Privacy & security", [
        const SecurityPage(),
        SettingsGroup("Ghost Mode", [
          SettingsRow(
            "Ghost Mode everywhere",
            leading: const Icon(Symbols.visibility_off_rounded),
            detail: ghostGlobal
                ? switch (ghostRemaining(ghostUntil, clock.now())) {
                    final String left? => "On · $left left",
                    null => "On until turned off",
                  }
                : ghostChats > 0
                ? "Off · $ghostChats ${ghostChats == 1 ? "chat" : "chats"} ghosted"
                : "No read receipts, typing or online status",
            value: ghostGlobal,
            onChanged: (_) {
              ref.read(preferencesProvider.notifier).tick();
              ref.read(ghostProvider(session)).toggleGlobal().ignore();
            },
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Wrap(
              spacing: 8,
              children: [
                for (final (label, end) in ghostDurations(clock.now()))
                  ChoiceChip(
                    label: Text(label),
                    selected: label == "∞" && (ghostUntil ?? 0) >= ghostForever,
                    onSelected: (_) => ref
                        .read(ghostProvider(session))
                        .setGlobal(end)
                        .ignore(),
                  ),
              ],
            ),
          ),
          const SettingsRow("Drafts still sync while you type."),
          if (ghostChats > 1)
            SettingsRow(
              "Clear all ghosted chats",
              onTap: () =>
                  ref.read(ghostProvider(session)).clearChats().ignore(),
            ),
          for (final chat in ref.watch(ghostProvider(session)).activeChats)
            SettingsRow(
              ghostChatName(ref, chat),
              trailing: IconButton(
                tooltip: "Turn off Ghost Mode",
                icon: const Icon(Symbols.close_rounded),
                onPressed: () => ref
                    .read(ghostProvider(session))
                    .setChat(chat, null)
                    .ignore(),
              ),
            ),
        ]),
        SettingsGroup("Activity & receipts", [
          SettingsRow(
            "Share typing activity",
            detail: "Only on the selected route for a new message.",
            value: typing,
            onChanged: (v) =>
                ref.read(typingPreferenceProvider.notifier).change(enabled: v),
          ),
          SettingsRow(
            "Private Matrix receipts",
            detail: "Clear your badge without a public Matrix receipt. Bridges may handle read status separately.",
            value: controls.value("privateReceipts", false),
            onChanged: (v) => controls.set("privateReceipts", v),
          ),
        ]),
        SettingsGroup("People", [
          SettingsRow(
            "Ignored people",
            detail: switch (ignored) {
              AsyncValue(value: 0) => "No one on Matrix is ignored",
              AsyncValue(value: 1) => "1 person on Matrix",
              AsyncValue(value: final n?) => "$n people on Matrix",
              AsyncError() => "Could not load the list",
              _ => "Loading…",
            },
            onTap: () => open("ignored"),
          ),
        ]),
      ]),
      "appearance" || "themes" => section("Appearance", [
        SettingsGroup("Theme mode", [
          Padding(
            padding: const EdgeInsets.all(12),
            child: SegmentedButton<ThemeMode>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: ThemeMode.system, label: Text("System")),
                ButtonSegment(value: ThemeMode.light, label: Text("Light")),
                ButtonSegment(value: ThemeMode.dark, label: Text("Dark")),
              ],
              selected: {
                if (prefs.system)
                  ThemeMode.system
                else if (prefs.night)
                  ThemeMode.dark
                else
                  ThemeMode.light,
              },
              onSelectionChanged: (picked) async {
                final Preferences look = ref.read(preferencesProvider.notifier);
                await look.followSystem(
                  system: picked.single == ThemeMode.system,
                );
                if (picked.single != ThemeMode.system) {
                  await look.themeMode(night: picked.single == ThemeMode.dark);
                }
              },
            ),
          ),
        ]),
        if (touch)
          SettingsGroup("Touch", [
            SettingsRow(
              "Haptic feedback",
              detail: "Vibrate on swipes, reactions and controls.",
              value: prefs.haptics,
              onChanged: (v) async {
                await ref
                    .read(preferencesProvider.notifier)
                    .tactile(haptics: v);
                if (c.mounted) ref.read(preferencesProvider.notifier).tick();
              },
            ),
          ]),
        const ThemeGallery(),
      ]),
      // Sync status has one home, the indicator on Account (#418).
      _ => section("About Loom", [
        SettingsGroup(null, [
          SettingsRow("Version", detail: buildLabel),
          SettingsRow(
            "What’s new",
            detail: "Review updates and new setup choices",
            onTap: () => showUpdates(c, updatesFor(session)),
          ),
          SettingsRow(
            "Open-source licenses",
            detail: "Flutter packages, Rust crates and fonts in Loom",
            onTap: () => showLicensePage(context: c, applicationName: "Loom"),
          ),
        ]),
        // Only in a build with somewhere to send them (#96).
        if (reporter.available)
          SettingsGroup("Help fix Loom", [
            SettingsRow(
              "Send error reports",
              detail:
                  "Sends Loom's developers where in the code it broke, its "
                  "version, and whether this is Android or the web. Never "
                  "messages, names, IDs or keys.",
              value: ref.watch(errorReportsProvider),
              onChanged: (v) =>
                  ref.read(errorReportsProvider.notifier).change(enabled: v),
            ),
          ]),
      ]),
    };
    final bool direct = !wide && initialPage != null;
    // Opened straight onto one page: that page is all of Settings.
    if (direct && shown.length == 1) return detail(shown.single);
    // Picking from the list beside the pages swaps them at once; only a
    // link moves.
    // The key is named for the page it starts on, so a new first page beside
    // the list is a new navigator.
    final String? first = wide ? shown.first : null;
    final GlobalKey<NavigatorState> stack = useMemoized(
      () => GlobalKey<NavigatorState>(debugLabel: first),
      [first],
    );
    final pages = Navigator(
      key: stack,
      pages: [
        if (!wide && !direct)
          MaterialPage<void>(key: const ValueKey(0), child: menu),
        for (final id in shown)
          MaterialPage<void>(
            key: ValueKey(id),
            child: SettingsHighlight(
              target: lit.value?.page == id ? lit.value?.row : null,
              child: detail(id),
            ),
          ),
      ],
      onDidRemovePage: removed,
    );
    // The system back step closes whatever is on top here, a page a
    // settings page opened itself included, one at a time. With only the
    // first page left it leaves Settings.
    return NavigatorPopHandler<Object?>(
      onPopWithResult: (_) => stack.currentState?.maybePop(),
      child: wide
          ? Scaffold(
              body: Row(
                children: [
                  SizedBox(width: 340, child: menu),
                  const VerticalDivider(width: 1),
                  Expanded(child: pages),
                ],
              ),
            )
          : pages,
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("initialPage", initialPage));
  }
}
