import "dart:async";

import "package:flutter/services.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:shared_preferences/shared_preferences.dart";

import "control.dart";
import "live.dart";
import "matrix_delivery.dart";
import "providers.dart";
import "push.dart";
import "src/features/openbubbles/application/alerts.dart";
import "src/features/openbubbles/application/network.dart";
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
  MatrixDeliveryStatus? _matrix;
  bool _savingMatrix = false;
  Timer? _matrixCheck;

  Future<void> _setMatrix(bool enabled) async {
    if (_savingMatrix || widget.session is! LiveSession) return;
    setState(() {
      _savingMatrix = true;
      _result = null;
    });
    try {
      if (enabled) {
        if (!await enableMatrixDelivery(widget.session as LiveSession)) {
          throw StateError("Cannot start");
        }
      } else {
        await stopMatrixDelivery();
      }
    } on Object {
      if (mounted) _result = "Couldn’t change Matrix delivery. Check notification permission and try again.";
    } finally {
      if (mounted) {
        setState(() => _savingMatrix = false);
        await _refresh();
      }
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _matrixCheck?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  Future<void> _refresh() async {
    var status = <String, bool?>{};
    MatrixDeliveryStatus? matrix;
    var registration = "Unknown";
    var received = "Unknown";
    if (pushSupported) {
      if (widget.scope == null && widget.session is LiveSession) {
        try {
          matrix = await matrixDeliveryStatus();
        } on Object {
          // Status unavailable. Never imply a connection is active.
        }
      }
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
      _matrix = matrix;
      _matrixCheck?.cancel();
      if (matrix?.running == true && matrix?.ready != true) {
        _matrixCheck = Timer(
          const Duration(seconds: 5),
          () => unawaited(_refresh()),
        );
      }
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
    final apple = scope == localApple;
    final preview = NoticePreview.parse(
      prefs.value(
        "notificationPreview",
        apple ? "private" : "full",
        scope: scope,
      ),
    );
    final browser = notifyPermission();
    final available = pushSupported || (kIsWeb && browser != null);
    return Scaffold(
      appBar: AppBar(title: const Text("Notifications")),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            if (apple)
              IMessageDelivery(session: widget.session)
            else
              SettingsGroup("Alerts", [
                SettingsRow(
                  "Message alerts",
                  detail: scope == null
                      ? "Default for this login on this device"
                      : "Applies to this selection on this device",
                  value: prefs.value("notifications", true, scope: scope),
                  onChanged: (v) => prefs.set("notifications", v, scope: scope),
                ),
                if (scope != null &&
                    prefs.local("notifications", scope) != null)
                  SettingsRow(
                    "Use inherited alerts",
                    onTap: () => prefs.set("notifications", null, scope: scope),
                  ),
                const SettingsRow(
                  "Chat mute",
                  detail: "Long-press a chat to mute it across Matrix clients. Turning alerts on here keeps muted chats quiet.",
                ),
              ]),
            if (pushSupported && scope == null && widget.session is LiveSession)
              SettingsGroup("Matrix delivery", [
                SettingsRow(
                  "Keep Matrix connected",
                  leading: const Icon(Symbols.sync_rounded),
                  detail: switch (_matrix) {
                    null => "Checking Android service…",
                    (ready: true, running: _, enabled: _) => "Connected · Direct sync and UnifiedPush can both deliver alerts.",
                    (running: true, ready: _, enabled: _) =>
                      "Waiting for Matrix sync. UnifiedPush stays available.",
                    (enabled: true, running: _, ready: _) =>
                      "Paused · Reconnect to resume direct delivery.",
                    _ => "Keep syncing after leaving Loom. Uses battery and shows an ongoing notification. UnifiedPush stays available.",
                  },
                  value: _matrix?.enabled ?? false,
                  onChanged: _matrix == null || _savingMatrix
                      ? null
                      : _setMatrix,
                ),
                if (_matrix?.enabled == true && _matrix?.running == false)
                  SettingsRow(
                    "Reconnect Matrix",
                    onTap: _savingMatrix ? null : () => _setMatrix(true),
                  ),
              ]),
            SettingsGroup("Notification previews", [
              if (apple)
                const SettingsRow(
                  "Local iMessage",
                  detail: "Background alerts always hide sender and message. In Loom, previews stay private until you choose a local or global setting.",
                ),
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
                if (!apple) ...[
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
                  SettingsRow(
                    "UnifiedPush registration",
                    detail: _registration,
                  ),
                  SettingsRow(
                    "Retry registration",
                    detail: "Requires a distributor such as ntfy",
                    onTap: _register,
                  ),
                  SettingsRow("Last remote push received", detail: _received),
                ],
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
            if (available && !apple)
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

/// Local delivery has its own Android service and no UnifiedPush endpoint.
class IMessageDelivery extends ConsumerStatefulWidget {
  const new({required this.session, this.showPreferences = false, super.key});
  final LoomSession? session;
  final bool showPreferences;

  @override
  ConsumerState<IMessageDelivery> createState() => _IMessageDeliveryState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(FlagProperty("hasSession", value: session != null, ifTrue: "yes"))
      ..add(
        FlagProperty("showPreferences", value: showPreferences, ifTrue: "yes"),
      );
  }
}

class _IMessageDeliveryState extends ConsumerState<IMessageDelivery>
    with WidgetsBindingObserver {
  static const _system = MethodChannel("dev.petalnet.loom/alerts");
  bool? _optimized;
  bool? _restricted;
  IMessageAlerts? _state;
  bool _running = false;
  bool _saving = false;
  String? _message;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _network = ref.read(openBubblesProvider)..addListener(_connectionChanged);
    unawaited(_refresh());
  }

  late final OpenBubblesNetwork _network;
  bool? _connected;
  void _connectionChanged() {
    final active = _network.connected;
    if (active == _connected) return;
    _connected = active;
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _network.removeListener(_connectionChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState next) {
    if (next == AppLifecycleState.resumed) unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final current = ++_revision;
    try {
      final next = await iMessageAlertSettings();
      final active = await iMessageBackgroundRunning();
      Map<String, bool?>? battery;
      try {
        battery = await _system.invokeMapMethod<String, bool?>("status");
      } on Object {
        // Some Android builds don't report background restrictions.
      }
      if (!mounted || _revision != current) return;
      setState(() {
        _state = next;
        _running = active;
        _optimized = battery?["optimized"];
        _restricted = battery?["restricted"];
      });
    } on Object {
      if (mounted && _revision == current) {
        setState(
          () => _message = "Couldn’t check local delivery. Tap to retry.",
        );
      }
    }
  }

  Future<void> _save(Future<void> Function() change) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      await change();
    } on Object {
      if (mounted) {
        setState(
          () => _message = "Couldn’t update delivery. Check notification permission and the iMessage connection.",
        );
      }
    } finally {
      if (mounted) {
        await _refresh();
        if (mounted) setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final controls = session == null
        ? null
        : ref.watch(controlProvider(session));
    final active = _network.connected;
    final current = _state;
    final background = current?.background == true || _running;
    final ready = !_saving && current != null;
    Future<void> alerts(bool? enabled) async {
      if (controls == null) return;
      if (enabled == true && !await requestIMessagePermission()) {
        throw StateError("Notification permission denied");
      }
      if (!mounted) return;
      await controls.set("notifications", enabled, scope: localApple);
      await syncIMessageAlerts(controls);
    }

    return SettingsGroup("Local delivery", [
      SettingsRow(
        "Receive in background",
        leading: const Icon(Symbols.sync_rounded),
        detail: current == null
            ? "Checking Android service…"
            : _running
            ? "Running with an ongoing notification. Loom will try to reconnect after a restart or app update."
            : background
            ? "Paused · Reconnect iMessage to resume"
            : active
            ? "Keep an ongoing notification and reconnect after a restart or app update. Uses battery."
            : "Connect iMessage to enable background delivery",
        value: background,
        onChanged: !ready || (!active && !background)
            ? null
            : (on) => _save(() => changeIMessageBackground(on)),
      ),
      SettingsRow(
        "Battery optimization",
        leading: const Icon(Symbols.battery_saver_rounded),
        detail: _restricted == true
            ? "Restricted · Open Battery and allow background activity"
            : switch (_optimized) {
                true => "On · Open Battery and choose Unrestricted if alerts are late",
                false => "Exempt from battery optimization",
                null => "Status unknown · Check App info → Battery",
              },
        onTap: () async {
          try {
            if (await _system.invokeMethod<bool>("battery") ?? false) return;
          } on Object {
            // Some manufacturers omit this settings shortcut.
          }
          if (mounted) {
            setState(
              () => _message = "Open Android Settings → Apps → Loom → Battery.",
            );
          }
        },
      ),
      if (controls != null) ...[
        SettingsRow(
          "Message alerts",
          leading: const Icon(Symbols.notifications_rounded),
          detail: "Silent while you’re viewing this chat. Background alerts always hide the sender and message.",
          value: controls.value("notifications", true, scope: localApple),
          onChanged: !ready ? null : (on) => _save(() => alerts(on)),
        ),
        if (controls.local("notifications", localApple) != null)
          SettingsRow(
            "Use inherited alerts",
            onTap: _saving ? null : () => _save(() => alerts(null)),
          ),
      ],
      if (current?.permission == false)
        SettingsRow(
          "Allow notifications",
          detail: "Check Loom and its Messages channel in Android settings.",
          onTap: () => _save(() async {
            if (!await requestIMessagePermission()) {
              await const MethodChannel("dev.petalnet.loom/alerts")
                  .invokeMethod<bool>("notifications");
            }
          }),
        ),
      if (widget.showPreferences && session != null)
        SettingsRow(
          "Notification previews",
          detail: NoticePreview.parse(
            controls!.value(
              "notificationPreview",
              "private",
              scope: localApple,
            ),
          ).label,
          onTap: () => context.openPage<void>(
            NotificationSettings(session: session, scope: localApple),
          ),
        ),
      if (_message case final text?)
        SettingsRow(
          text,
          onTap: () {
            setState(() => _message = null);
            unawaited(_refresh());
          },
        ),
    ]);
  }
}
