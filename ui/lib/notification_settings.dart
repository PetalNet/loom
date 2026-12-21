import "dart:async";

import "package:flutter/services.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:shared_preferences/shared_preferences.dart";

import "control.dart";
import "providers.dart";
import "push.dart";
import "style.dart";
import "web_notify.dart";

class NotificationSettings extends ConsumerStatefulWidget {
  const new({required this.session, this.scope, super.key});
  final LoomSession session;
  final String? scope;

  @override
  ConsumerState<NotificationSettings> createState() =>
      _NotificationSettingsState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(StringProperty("scope", scope));
  }
}

class _NotificationSettingsState extends ConsumerState<NotificationSettings>
    with WidgetsBindingObserver {
  static const _system = MethodChannel("dev.petalnet.loom/alerts");
  Map<String, bool?> _status = {};
  String _registration = "Unknown";
  String _received = "Unknown";
  String? _result;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  Future<void> _refresh() async {
    var status = <String, bool?>{};
    var registration = "Unknown";
    var received = "Unknown";
    if (pushSupported) {
      try {
        status = await _system.invokeMapMethod<String, bool?>("status") ?? {};
      } on Object {
        // Unsupported OS diagnostics remain unknown.
      }
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();
        registration = prefs.getString("push.registration") ?? "Unknown";
        if (prefs.getInt("push.received") case final stamp?) {
          received = DateTime.fromMillisecondsSinceEpoch(stamp)
              .toString()
              .split(".")
              .first;
        }
      } on Object {
        // No stored registration or delivery evidence available.
      }
    }
    if (!mounted) return;
    setState(() {
      _registration = registration;
      _received = received;
      _status = status;
    });
  }

  Future<void> _open(String page) async {
    try {
      if (await _system.invokeMethod<bool>(page) ?? false) return;
    } on Object {
      // OEM settings activities vary.
    }
    if (mounted) {
      setState(() => _result = "Open Android Settings → Apps → Loom");
    }
  }

  Future<void> _test() async {
    String? failure;
    if (kIsWeb) {
      failure = showNotice(
        title: "Loom",
        body: "Local test notification",
        room: "local-test",
        tag: "local-test",
        onClick: () {},
      );
    } else {
      await _refresh();
      if (_status["permission"] == false || _status["channel"] == false) {
        failure = "Allow notifications in Android settings first";
      } else {
        try {
          await sendLocalTest();
        } on Object {
          failure = "Couldn’t post a test notification";
        }
      }
    }
    if (mounted) {
      setState(
        () => _result =
            failure ?? "Local test requested. Check your notifications.",
      );
    }
  }

  Future<void> _register() async {
    var result = "Couldn’t register. Check your UnifiedPush distributor.";
    try {
      if (await startPush()) {
        result = "Registration requested. Refresh to check progress.";
      }
    } on Object {
      // The distributor may no longer be installed.
    }
    if (mounted) setState(() => _result = result);
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(controlProvider(widget.session));
    final scope = widget.scope;
    final preview = NoticePreview.parse(
      prefs.value("notificationPreview", "full", scope: scope),
    );
    final browser = notifyPermission();
    final available = pushSupported || (kIsWeb && browser != null);
    return Scaffold(
      appBar: AppBar(title: const Text("Notifications")),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            SettingsGroup("Alerts", [
              SettingsRow(
                "Message alerts",
                detail: scope == null
                    ? "Default for this login on this device"
                    : "Applies to this selection on this device",
                value: prefs.value("notifications", true, scope: scope),
                onChanged: (v) => prefs.set("notifications", v, scope: scope),
              ),
              if (scope != null && prefs.local("notifications", scope) != null)
                SettingsRow(
                  "Use inherited alerts",
                  onTap: () => prefs.set("notifications", null, scope: scope),
                ),
              const SettingsRow(
                "Chat mute",
                detail: "Long-press a chat to mute it across Matrix clients. Turning alerts on here keeps muted chats quiet.",
              ),
            ]),
            SettingsGroup("Notification previews", [
              for (final p in NoticePreview.values)
                SettingsRow(
                  p.label,
                  detail: p.description,
                  leading: Icon(
                    preview == p
                        ? Symbols.radio_button_checked_rounded
                        : Symbols.radio_button_unchecked_rounded,
                  ),
                  onTap: () =>
                      prefs.set("notificationPreview", p.name, scope: scope),
                ),
              if (scope != null &&
                  prefs.local("notificationPreview", scope) != null)
                SettingsRow(
                  "Use inherited preview",
                  onTap: () =>
                      prefs.set("notificationPreview", null, scope: scope),
                ),
            ]),
            if (pushSupported)
              SettingsGroup("Android delivery", [
                SettingsRow(
                  "Notification permission",
                  detail: switch (_status["permission"]) {
                    true => "Allowed",
                    false => "Blocked",
                    null => "Unknown",
                  },
                  onTap: () => _open("notifications"),
                ),
                SettingsRow(
                  "Messages channel",
                  detail: switch (_status["channel"]) {
                    true => "Enabled",
                    false => "Blocked",
                    null => "Unknown or not created yet",
                  },
                  onTap: () => _open("notifications"),
                ),
                SettingsRow(
                  "Background activity",
                  detail: switch (_status["restricted"]) {
                    true => "Restricted · Check App info → Battery",
                    false => "No app restriction reported",
                    null => "Unknown",
                  },
                  onTap: () => _open("battery"),
                ),
                SettingsRow(
                  "Battery optimization",
                  detail: switch (_status["optimized"]) {
                    true => "On · May delay alerts",
                    false => "Exempt",
                    null => "Unknown",
                  },
                  onTap: () => _open("battery"),
                ),
                SettingsRow("UnifiedPush registration", detail: _registration),
                SettingsRow(
                  "Retry registration",
                  detail: "Requires a distributor such as ntfy",
                  onTap: _register,
                ),
                SettingsRow("Last remote push received", detail: _received),
                SettingsRow("Refresh status", onTap: _refresh),
              ]),
            if (kIsWeb)
              SettingsGroup("Browser delivery", [
                SettingsRow(
                  "Browser permission",
                  detail: switch (browser) {
                    "granted" => "Allowed",
                    "denied" =>
                      "Blocked · Change this site’s browser permissions",
                    "default" => "Tap to request permission",
                    _ => "Unavailable",
                  },
                  onTap: browser == "default"
                      ? () async {
                          await requestNotifyPermission();
                          await _refresh();
                        }
                      : null,
                ),
                if (browser != null)
                  SettingsRow(
                    "Background tab alerts",
                    detail: "Keep a Loom tab open. Closing every tab stops delivery.",
                    value: ref.watch(webNotificationsProvider),
                    onChanged: (enabled) async {
                      final action = ref.read(
                        webNotificationsProvider.notifier,
                      );
                      final granted =
                          enabled &&
                          await requestNotifyPermission() == "granted";
                      if (mounted) await action.change(enabled: granted);
                      await _refresh();
                    },
                  ),
              ]),
            if (available)
              SettingsGroup("Presentation", [
                SettingsRow(
                  "Send local test",
                  detail: "Checks this device’s display only. Remote delivery is separate.",
                  onTap: _test,
                ),
                if (_result case final result?) SettingsRow(result),
              ]),
          ],
        ),
      ),
    );
  }
}
