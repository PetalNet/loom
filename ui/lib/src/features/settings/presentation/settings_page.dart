import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";

import "../../../../account_devices.dart";
import "../../../../chat_accounts.dart";
import "../../../../chat_preferences.dart";
import "../../../../control.dart";
import "../../../../ghost.dart";
import "../../../../notification_settings.dart";
import "../../../../providers.dart";
import "../../../../style.dart";
import "../../../app/build_info.dart";
import "../../../components/photo.dart";
import "../../auth/presentation/login_page.dart";
import "../../conversation/application/outgoing_typing.dart";
import "../../verification/presentation/verification_page.dart";

typedef _Category = ({
  String id,
  String title,
  String detail,
  IconData icon,
  String aliases,
});

class SettingsPage extends HookConsumerWidget {
  const new({required this.session, this.initialPage, super.key});
  final LoomSession session;
  final String? initialPage;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final wide = MediaQuery.sizeOf(c).width >= 820;
    final page = useState<String?>(initialPage);
    final history = useMemoized(() => <String?>[]);
    final search = useTextEditingController();
    final query = useState("");
    final prefs = ref.watch(preferencesProvider);
    final controls = ref.watch(controlProvider(session));
    final preview = ref.watch(offlinePreviewProvider);
    final sync = ref.watch(syncStatusProvider(session)).value;
    final typing = ref.watch(typingPreferenceProvider);
    final services = {
      for (final r
          in ref.watch(roomListProvider(session)).value ?? <RoomSummary>[])
        networkOf(r.network).label,
    };
    final items = <_Category>[
      (
        id: "account",
        title: "Account & devices",
        detail: preview
            ? "Preview sign-in"
            : "Profile, sessions and verification",
        icon: Symbols.manage_accounts_rounded,
        aliases: "profile avatar edit rename revoke logout sign out recovery devices trust",
      ),
      (
        id: "networks",
        title: "Chat accounts",
        detail: "Connections, names and icons",
        icon: Symbols.hub_rounded,
        aliases:
            "networks bridges accounts reconnect openbubbles imessage engine backup history ${services.join(" ")}",
      ),
      (
        id: "chats",
        title: "Chats",
        detail: "Swipes and reactions",
        icon: Symbols.forum_rounded,
        aliases: "conversation gestures double tap",
      ),
      (
        id: "notifications",
        title: "Notifications",
        detail:
            "${controls.value("notificationPreview", "full")} previews · delivery checks",
        icon: Symbols.notifications_rounded,
        aliases: "background battery push permission alerts sound test mute",
      ),
      (
        id: "privacy",
        title: "Privacy & security",
        detail: controls.anyGhost
            ? "Ghost Mode active"
            : "Typing, read receipts and Ghost Mode",
        icon: Symbols.lock_rounded,
        aliases:
            "typing indicators share private read receipts invisible ghost",
      ),
      (
        id: "appearance",
        title: "Appearance",
        detail:
            "${prefs.night ? "Dark" : "Light"} · Haptics ${prefs.haptics ? "on" : "off"}",
        icon: Symbols.palette_rounded,
        aliases: "theme dark light colors haptic feedback vibration",
      ),
      (
        id: "advanced",
        title: "Advanced & about",
        detail: buildLabel,
        icon: Symbols.info_rounded,
        aliases: "sync diagnostics version licenses open source",
      ),
      if (query.value.isNotEmpty) ...[
        (
          id: "swipes",
          title: "Swipe actions",
          detail: "Chats",
          icon: Symbols.swipe_rounded,
          aliases: "swipe left right gestures",
        ),
        (
          id: "reactions",
          title: "Reactions",
          detail: "Chats",
          icon: Symbols.favorite_rounded,
          aliases: "favorite double tap tapbacks emoji quick reactions",
        ),
        (
          id: "verification",
          title: "Device verification",
          detail: "Account & devices",
          icon: Symbols.verified_user_rounded,
          aliases: "keys backup trust recovery",
        ),
      ],
    ];
    void open(String id) {
      if (!wide && page.value != id) history.add(page.value);
      page.value = id;
    }

    final active = page.value ?? (wide ? "account" : null);
    final needle = query.value.trim().toLowerCase();
    final matches = items
        .where((i) => "${i.title} ${i.aliases}".toLowerCase().contains(needle))
        .toList();
    final menu = Scaffold(
      appBar: AppBar(title: const Text("Settings")),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 30),
          children: [
            TextField(
              controller: search,
              decoration: const InputDecoration(
                prefixIcon: Icon(Symbols.search_rounded),
                hintText: "Search settings",
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(26)),
                ),
              ),
              onChanged: (text) => query.value = text,
            ),
            const SizedBox(height: 14),
            if (needle.isEmpty)
              ListTile(
                leading: AccountPhoto(session: session, size: 42),
                title: Text(
                  preview ? "Avery Lane" : session.userId().split(":").first,
                ),
                subtitle: Text(
                  session.userId(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => open("account"),
              ),
            if (matches.isEmpty)
              const ListTile(
                title: Text("No matching settings"),
                subtitle: Text("Try “swipe”, “typing” or a service name."),
              ),
            for (final item in matches)
              ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
                selected: wide && active == item.id,
                selectedTileColor: Theme.of(c).colorScheme.secondaryContainer,
                leading: Icon(item.icon),
                title: Text(item.title),
                subtitle: Text(item.detail),
                trailing: const Icon(Symbols.chevron_right_rounded),
                onTap: () => open(item.id),
              ),
          ],
        ),
      ),
    );
    if (active == null) return menu;
    Widget section(String name, List<Widget> children) => Scaffold(
      appBar: AppBar(title: Text(name)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: children,
        ),
      ),
    );
    Widget detail() => switch (active) {
      "account" when preview => section("Account & devices", [
        SettingsGroup("Preview", [
          SettingsRow(
            "Preview sign-in",
            detail: "Beeper email code",
            onTap: () async {
              final s = await c.openPage<LoomSession>(const LoginPage());
              if (s != null && c.mounted) {
                ref.read(accountProvider.notifier).replace(s);
              }
            },
          ),
          SettingsRow("Device verification", onTap: () => open("verification")),
        ]),
      ]),
      "account" => AccountDevices(session: session),
      "networks" => ChatAccounts(session: session),
      "notifications" => NotificationSettings(session: session),
      "verification" => VerificationPage(session: session),
      "swipes" => SwipeSettings(session: session),
      "reactions" => ReactionSettings(session: session),
      "chats" => section("Chats", [
        SettingsGroup("On this device", [
          SettingsRow(
            "Swipe actions",
            detail: "Configure left and right",
            onTap: () => open("swipes"),
          ),
          SettingsRow(
            "Reactions",
            detail: "Double-tap and six quick reactions",
            onTap: () => open("reactions"),
          ),
          SettingsRow(
            "Read receipts",
            detail: "Privacy & security",
            onTap: () => open("privacy"),
          ),
        ]),
        const SettingsGroup("Read behavior", [
          SettingsRow(
            "At the bottom of a visible chat",
            detail: "Mark as read covers linked routes. Archive keeps unread badges. Open Chat settings for diagnostics.",
          ),
        ]),
      ]),
      "privacy" => section("Privacy & security", [
        SettingsGroup("On this device", [
          SettingsRow(
            "Ghost Mode",
            leading: const Icon(Symbols.visibility_off_rounded),
            detail: controls.active(null)
                ? "All accounts · ${expiration(controls.until(null))}"
                : controls.anyGhost
                ? "Specific accounts or chats protected"
                : "Off",
            onTap: () => showGhost(c, session, []),
          ),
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
          SettingsRow(
            "Device verification",
            detail: "Trust, backup and recovery",
            onTap: () => open("verification"),
          ),
        ]),
      ]),
      "appearance" => section("Appearance", [
        SettingsGroup("On this device", [
          SettingsRow(
            "Dark appearance",
            value: prefs.night,
            onChanged: (v) =>
                ref.read(preferencesProvider.notifier).themeMode(night: v),
          ),
          SettingsRow(
            "Haptic feedback",
            value: prefs.haptics,
            onChanged: (v) async {
              await ref.read(preferencesProvider.notifier).tactile(haptics: v);
              if (c.mounted) ref.read(preferencesProvider.notifier).tick();
            },
          ),
          SettingsRow(
            "Account icons",
            detail: "Choose a chat account to customize",
            onTap: () => open("networks"),
          ),
        ]),
      ]),
      _ => section("Advanced & about", [
        SettingsGroup("Loom", [
          SettingsRow(
            "Matrix sync",
            detail: switch (sync) {
              "synced" => "Synced",
              "running" => "Connecting",
              null => "Waiting for sync",
              _ => "Check connection",
            },
          ),
          SettingsRow("Version", detail: buildLabel),
          SettingsRow(
            "Open-source licenses",
            detail: "Flutter packages, Rust crates and fonts in Loom",
            onTap: () => showLicensePage(context: c, applicationName: "Loom"),
          ),
        ]),
      ]),
    };
    final panel = KeyedSubtree(key: ValueKey(active), child: detail());
    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            SizedBox(width: 340, child: menu),
            const VerticalDivider(width: 1),
            Expanded(child: panel),
          ],
        ),
      );
    }
    final direct = initialPage == active;
    void back() {
      page.value = history.isEmpty ? null : history.removeLast();
    }

    if (direct) return panel;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) back();
      },
      child: Navigator(
        key: ValueKey(active),
        pages: [
          MaterialPage<void>(child: menu),
          MaterialPage<void>(key: ValueKey(active), child: panel),
        ],
        onDidRemovePage: (_) {
          if (c.mounted) back();
        },
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(StringProperty("initialPage", initialPage));
  }
}
