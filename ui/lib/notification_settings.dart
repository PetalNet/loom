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

class _NotificationSettingsState extends ConsumerState<NotificationSettings> {
  String? _result;
  void _refresh() {
    if (mounted) setState(() {});
  }

  void _test() {
    final failure = showNotice(
      title: "Loom",
      body: "Local test notification",
      room: "local-test",
      tag: "local-test",
      onClick: () {},
    );

    setState(
      () => _result =
          failure ?? "Local test requested. Check your notifications.",
    );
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

    Future<void> alerts(bool? enabled) =>
        prefs.set("notifications", enabled, scope: scope);

    return Scaffold(
      appBar: AppBar(
        title: Text(apple ? "iMessage previews" : "Notifications"),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            if (pushSupported && !apple)
              SettingsGroup("On this device", [
                backgroundDeliveryRow(context, widget.session),
              ]),
            if (!apple)
              SettingsGroup("Alerts", [
                if (!pushSupported || scope != null)
                  SettingsRow(
                    "Message alerts",
                    detail: scope == null
                        ? "Default for this login on this device"
                        : "Applies to this selection on this device",
                    value: prefs.value<bool>(
                      "notifications",
                      true,
                      scope: scope,
                    ),
                    onChanged: alerts,
                  ),
                if (scope != null &&
                    prefs.local("notifications", scope) != null)
                  SettingsRow(
                    "Use inherited alerts",
                    onTap: () => alerts(null),
                  ),
                const SettingsRow(
                  "Chat mute",
                  detail: "Long-press a chat to mute it across Matrix clients. Turning alerts on here keeps muted chats quiet.",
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
                          _refresh();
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
                      _refresh();
                    },
                  ),
              ]),
            if (kIsWeb && browser != null && !apple)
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

SettingsRow backgroundDeliveryRow(BuildContext context, LoomSession? session) =>
    SettingsRow(
      "Background delivery",
      detail: "Connections, permissions and battery",
      leading: const Icon(Symbols.sync_rounded),
      onTap: () =>
          context.openPage<void>(BackgroundDeliveryPage(session: session)),
    );

class BackgroundDeliveryPage extends ConsumerStatefulWidget {
  const new({required this.session, super.key});
  final LoomSession? session;

  @override
  ConsumerState<BackgroundDeliveryPage> createState() =>
      _BackgroundDeliveryState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(
      FlagProperty("hasSession", value: session != null, ifTrue: "yes"),
    );
  }
}

class _BackgroundDeliveryState extends ConsumerState<BackgroundDeliveryPage>
    with WidgetsBindingObserver {
  static const _system = MethodChannel("dev.petalnet.loom/alerts");
  Map<String, bool?> _status = {};
  int _revision = 0;
  int _refreshKey = 0;
  String _registration = "Unknown";
  String _received = "Unknown";
  String? _result;
  MatrixDeliveryStatus? _matrix;
  bool _savingMatrix = false;
  Timer? _matrixCheck;

  Future<void> _setMatrix(bool enabled) async {
    final session = widget.session;
    if (_savingMatrix || session is! LiveSession) return;
    setState(() {
      _savingMatrix = true;
      _result = null;
    });
    try {
      if (enabled) {
        if (!await enableMatrixDelivery(session)) {
          throw StateError("Cannot start");
        }
      } else {
        await stopMatrixDelivery();
      }
    } on Object {
      if (mounted) _result = "Couldn’t change Matrix delivery. Try again.";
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
    final revision = ++_revision;
    var status = <String, bool?>{};
    MatrixDeliveryStatus? matrix;
    var registration = "Unknown";
    var received = "Unknown";
    if (pushSupported) {
      if (widget.session is LiveSession) {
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
      if (widget.session is LiveSession) {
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
    }
    if (!mounted || revision != _revision) return;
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
    final session = widget.session;
    final controls = session == null
        ? null
        : ref.watch(controlProvider(session));
    return Scaffold(
      appBar: AppBar(title: const Text("Background delivery")),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            SettingsGroup("On this device", [
              const SettingsRow(
                "Automatic delivery",
                detail: "Loom keeps syncing when you leave the app. This uses battery and may show ongoing notifications.",
              ),
              if (controls != null)
                SettingsRow(
                  "Message alerts",
                  detail: "Default for this login. Muted chats and account overrides still apply.",
                  value: controls.value<bool>("notifications", true),
                  onChanged: (on) => controls.set("notifications", on),
                ),
              SettingsRow(
                "Notification permission",
                detail: switch (_status["permission"]) {
                  true => "Allowed",
                  false => "Blocked",
                  null => "Unknown",
                },
                onTap: () => _open("notifications"),
              ),
            ]),
            if (session is LiveSession)
              SettingsGroup("Matrix", [
                SettingsRow(
                  "Keep connected",
                  leading: const Icon(Symbols.sync_rounded),
                  detail: switch (_matrix) {
                    null => "Checking Android service…",
                    (ready: true, running: _, enabled: _) =>
                      "Connected · Syncing directly on this device",
                    (running: true, ready: _, enabled: _) =>
                      "Waiting for Matrix sync",
                    (enabled: true, running: _, ready: _) =>
                      "Paused · Reconnect to resume direct delivery.",
                    _ => "Off · Registered push alerts can still arrive.",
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

            _IMessageDelivery(session: session, key: ValueKey(_refreshKey)),
            SettingsGroup("Android", [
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
                  true => "On · Choose Unrestricted if alerts arrive late",
                  false => "Exempt",
                  null => "Unknown",
                },
                onTap: () => _open("battery"),
              ),
            ]),
            if (session is LiveSession)
              SettingsGroup("Matrix push", [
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
              ]),
            SettingsGroup("Diagnostics", [
              SettingsRow(
                "Refresh status",
                onTap: () {
                  setState(() => _refreshKey++);
                  unawaited(_refresh());
                },
              ),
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
class _IMessageDelivery extends ConsumerStatefulWidget {
  const new({required this.session, super.key});
  final LoomSession? session;

  @override
  ConsumerState<_IMessageDelivery> createState() => _IMessageDeliveryState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(
      FlagProperty("hasSession", value: session != null, ifTrue: "yes"),
    );
  }
}

class _IMessageDeliveryState extends ConsumerState<_IMessageDelivery>
    with WidgetsBindingObserver {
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
      if (!mounted || _revision != current) return;
      setState(() {
        _state = next;
        _running = active;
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

    return SettingsGroup("iMessage · Local", [
      SettingsRow(
        "Receive in background",
        leading: const Icon(Symbols.sync_rounded),
        detail: current == null
            ? "Checking Android service…"
            : _running
            ? "Running on this device"
            : background
            ? "Paused · Reconnect iMessage to resume"
            : active
            ? "Off · Messages sync while Loom is open"
            : "Starts automatically when you connect iMessage",
        value: background,
        onChanged: !ready || (!active && !background)
            ? null
            : (on) => _save(() => changeIMessageBackground(on)),
      ),
      if (controls != null) ...[
        SettingsRow(
          "iMessage alerts",
          leading: const Icon(Symbols.notifications_rounded),
          detail: "Background alerts hide names and messages.",
          value: controls.value<bool>("notifications", true, scope: localApple),
          onChanged: !ready ? null : (on) => _save(() => alerts(on)),
        ),
        if (controls.local("notifications", localApple) != null)
          SettingsRow(
            "Use inherited alerts",
            onTap: _saving ? null : () => _save(() => alerts(null)),
          ),
      ],
      if (session != null)
        SettingsRow(
          "iMessage previews",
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
