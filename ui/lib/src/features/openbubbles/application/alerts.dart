import "dart:async";

import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:flutter_local_notifications/flutter_local_notifications.dart";
import "package:material_ui/material_ui.dart";

import "../../push/application/push.dart";
import "../../settings/application/control.dart";
import "contacts.dart" show isLocalRoom;

const _alerts = MethodChannel("dev.petalnet.loom/imessage_alerts");
const _bridge = MethodChannel("dev.petalnet.loom/local_imessage");

typedef IMessageAlerts = ({
  bool background,
  bool globalEnabled,
  bool enabled,
  bool permission,
  NoticePreview preview,
});

Future<IMessageAlerts> _settings([Map<String, Object>? change]) async {
  final Map<String, Object?>? state = await _alerts
      .invokeMapMethod<String, Object?>(
        change == null ? "alertsSettings" : "alertsConfigure",
        change,
      );
  if (state == null) throw StateError("No iMessage settings");
  return (
    background: state["background"] == true,
    globalEnabled: state["globalEnabled"] != false,
    enabled: state["enabled"] == true,
    permission: state["permission"] == true,
    preview: NoticePreview.parse(state["preview"] as String? ?? "private"),
  );
}

Future<IMessageAlerts> iMessageAlertSettings() => _settings();

Future<bool> iMessageBackgroundEnabled() async {
  if (!pushSupported) return false;
  try {
    final IMessageAlerts settings = await _settings();
    return settings.globalEnabled && settings.background;
  } on Object {
    return false;
  }
}

Future<bool> iMessageBackgroundRunning() async =>
    await _bridge.invokeMethod<bool>("backgroundRunning") ?? false;

Future<bool> setIMessageBackground(bool enabled) async =>
    await _bridge.invokeMethod<bool>("setBackground", enabled) ?? false;

Future<bool> requestIMessagePermission() async {
  if (!pushSupported) return false;
  if ((await _settings()).permission) return true;
  return await FlutterLocalNotificationsPlugin()
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission() ??
      false;
}

Future<void> pauseIMessageBackground() async {
  await _settings({"pause": true});
  if (await setIMessageBackground(false)) {
    throw StateError("Service still running");
  }
}

/// A verified explicit reconnect clears Stop connection, never a switch-off.
/// The native owner validates the scope and rechecks policy on service start.
Future<void> connectIMessageBackground(String scope) async {
  final IMessageAlerts settings = await _settings({"connectedScope": scope});
  if (settings.globalEnabled &&
      settings.background &&
      !await iMessageBackgroundRunning() &&
      !await setIMessageBackground(true) &&
      await iMessageBackgroundEnabled()) {
    throw StateError("Service stopped");
  }
}

Future<void> changeIMessageBackground(bool enabled) async {
  // Save first so worker restarts and the Android service see the same policy.
  final IMessageAlerts settings = await _settings({"background": enabled});
  if (settings.background != enabled) {
    throw StateError("Not saved");
  }
  final bool effective = enabled && settings.globalEnabled;
  if (await setIMessageBackground(effective) != effective) {
    throw StateError("Service did not change state");
  }
}

Future<void> syncIMessageAlerts(Control control) async {
  if (!pushSupported) return;
  final bool enabled =
      control.valid && control.value("notifications", true, scope: localApple);
  final NoticePreview preview = control.valid
      ? NoticePreview.parse(
          control.value("notificationPreview", "full", scope: localApple),
        )
      : NoticePreview.private;
  await _settings({
    "enabled": enabled,
    "preview": preview.name,
    "mutedRooms": ?control.mutedAppleRooms,
  });
}

Future<void> _sync(Control control) async {
  try {
    await syncIMessageAlerts(control);
  } on Object {
    // Older builds lack the channel. Try again on resume.
  }
}

/// The Android worker expires this lease after 45 seconds even on abrupt exit.
/// Only one current route may suppress alerts. No chat identifiers go to disk
/// on the Flutter side.
final _visibility = _Visibility();

class _Visibility {
  int owners = 0;
  Timer? timer;
  AppLifecycleListener? listener;
  Object? owner;
  String? sender;
  String? peer;
  bool foreground = false;

  void attach() {
    if (owners++ > 0) return;
    listener = AppLifecycleListener(onStateChange: update);
    update(WidgetsBinding.instance.lifecycleState);
  }

  void detach() {
    if (--owners > 0) return;
    listener?.dispose();
    listener = null;
    update(null);
  }

  void update(AppLifecycleState? state) {
    foreground = state == AppLifecycleState.resumed;
    timer?.cancel();
    if (foreground) {
      timer = Timer.periodic(
        const Duration(seconds: 20),
        (_) => unawaited(report()),
      );
    }
    unawaited(report());
  }

  Future<void> report() async {
    try {
      await _alerts.invokeMethod<void>("alertsVisible", {
        "foreground": foreground,
        "local": foreground ? sender : null,
        "chat": foreground ? peer : null,
      });
    } on Object {
      // Expiration makes notifications resume even if a clear call is lost.
    }
  }
}

/// Opens the chat of a notification the iMessage process posted and the
/// user tapped. Android hands each tap over once.
Future<void> openTappedIMessage() async {
  try {
    final String? room = await _alerts.invokeMethod<String>("alertsTapped");
    if (room != null && isLocalRoom(room)) {
      tappedNotice.value = (room: room, event: null);
    }
  } on Object {
    // Older builds lack the call.
  }
}

/// Keeps the device's iMessage alerts in step with [control]. [local] is
/// whether this device runs its own iMessage account (`localIMessageProvider`).
void useIMessageAlerts(Control control, {required bool local}) {
  useEffect(() {
    if (!pushSupported || !local) return null;
    _visibility.attach();
    void sync() => unawaited(_sync(control));
    final resume = AppLifecycleListener(
      onResume: () {
        sync();
        unawaited(openTappedIMessage());
      },
    );
    unawaited(openTappedIMessage());
    (bool, String, bool, String) last = (
      control.valid,
      control.mutedAppleRooms?.join() ?? "",
      control.value("notifications", true, scope: localApple),
      control.value("notificationPreview", "full", scope: localApple),
    );
    void changed() {
      final (bool, String, bool, String) current = (
        control.valid,
        control.mutedAppleRooms?.join() ?? "",
        control.value("notifications", true, scope: localApple),
        control.value("notificationPreview", "full", scope: localApple),
      );
      if (last == current) return;
      last = current;
      sync();
    }

    control.addListener(changed);
    sync();
    return () {
      control.removeListener(changed);
      resume.dispose();
      _visibility.detach();
    };
  }, [control, local]);
}

void useVisibleIMessage(BuildContext context, String sender, String peer) {
  final current = ModalRoute.isCurrentOf(context) == true;
  useEffect(() {
    if (!pushSupported || !current) return null;
    final owner = Object();
    _visibility
      ..owner = owner
      ..sender = sender
      ..peer = peer;
    if (_visibility.foreground) unawaited(_visibility.report());
    return () {
      if (_visibility.owner != owner) return;
      _visibility
        ..owner = null
        ..sender = null
        ..peer = null;
      if (_visibility.foreground) unawaited(_visibility.report());
    };
  }, [current, sender, peer]);
}
