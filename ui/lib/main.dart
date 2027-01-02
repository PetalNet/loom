// Inbox ListTile adapted from OpenBubbles / BlueBubbles CupertinoConversationTile
// (Apache-2.0). Loom supplies merged rows, badge fan and unread tint; see third_party/openbubbles/NOTICE.
import "dart:async";
import "dart:ui" show DartPluginRegistrant, PlatformDispatcher;

import "package:flutter/foundation.dart" show kDebugMode, kIsWeb, kReleaseMode;
import "package:flutter_local_notifications/flutter_local_notifications.dart";
import "package:flutter_web_plugins/url_strategy.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

import "src/app/app.dart";
import "src/app/build_info.dart";
import "src/app/cursors.dart";
import "src/app/splash.dart";
import "src/app/wallpaper.dart";
import "src/features/composer/application/room_drafts.dart";
import "src/features/composer/application/scheduled.dart";
import "src/features/openbubbles/application/contacts.dart";
import "src/features/openbubbles/application/network.dart";
import "src/features/openbubbles/worker_stub.dart"
    if (dart.library.io) "src/features/openbubbles/worker.dart";
import "src/features/people/presentation/call_menu.dart"
    show dialerProvider, findDialer;
import "src/features/preview/application/preview.dart";
import "src/features/preview/data/mock_session.dart";
import "src/features/push/application/matrix_delivery.dart";
import "src/features/push/application/push.dart";
import "src/features/settings/presentation/licenses_page.dart";
import "src/shared/cache_seal.dart"
    if (dart.library.js_interop) "src/shared/cache_seal_web.dart";
import "src/shared/console.dart";
import "src/shared/error_reports.dart";
import "src/shared/storage.dart";

/// Android runs notification actions in a background isolate from here.
@pragma("vm:entry-point")
Future<void> _notificationAction(NotificationResponse r) async {
  // With the app closed this is a new isolate, which never ran main().
  if (r.actionId != null) DartPluginRegistrant.ensureInitialized();
  PlatformDispatcher.instance.onError ??= _uncaught;
  await reports.followStoredChoice();
  await reports.watch(() => notificationAction(r));
}

/// Errors outside Flutter's own callbacks. Not handled here: they still
/// reach the console as before.
bool _uncaught(Object error, StackTrace stack) {
  reports.capture(error, stack);
  return false;
}

Future<void> main(List<String> args) async {
  if (nativeDesktop) CursorBinding();
  WidgetsFlutterBinding.ensureInitialized();
  // Release builds print only the exception; keep what was building and
  // the stack too, so a tester's console says where it broke. On web the
  // whole report is one console entry, not one per line.
  FlutterError.onError = (d) {
    if (!kIsWeb) FlutterError.presentError(d);
    if (kIsWeb || kReleaseMode) {
      consoleError(
        "${d.exceptionAsString()}\n"
        "${d.context?.toDescription() ?? "While running"} (${d.library ?? "Flutter"})\n"
        "${d.stack}",
      );
    }
    reports.flutterError(d);
  };
  PlatformDispatcher.instance.onError = _uncaught;
  // Error reports are off unless this device turned them on (#96). Read
  // before the background starts below, which return early.
  await reports.followStoredChoice();
  if (args.contains("--loom-scheduled") && pushSupported) {
    await runScheduledWake();
    return;
  }
  if (args.contains("--loom-matrix-delivery") && pushSupported) {
    await runMatrixDelivery(_notificationAction);
    return;
  }
  // A widget that fails to build shows one muted line in its place, not
  // the grey box Flutter sizes to whatever room it is given, which in the
  // timeline is the whole screen.
  ErrorWidget.builder = (_) => const BuildFailed();
  usePathUrlStrategy();
  registerLicenses();
  // Name the build in every console dump (#10).
  // ignore: avoid_print
  print("Loom $buildLabel");
  // Notifications failing to set up must never keep the app from opening.
  try {
    await initPush(_notificationAction);
  } on Object catch (e) {
    debugPrint("Push setup failed: $e");
  }
  // UnifiedPush starts the engine headless to deliver a push; no UI then.
  if (args.contains("--unifiedpush-bg")) return;
  final (
    SharedPreferences settings,
    CacheSeal? seal,
    bool dialer,
    WallpaperPalette? wallpaper,
  ) = await (
    SharedPreferences.getInstance(),
    openCacheSeal(),
    findDialer(),
    readWallpaper(),
  ).wait;
  if (localAndroid) {
    await moveRoomSettings(settings);
    await RoomDrafts.loadLocal();
  }
  void run(MockLoom? session) => runApp(
    // Starting the offline preview runs the app again in a fresh scope.
    ProviderScope(
      key: ObjectKey(session),
      overrides: [
        deviceSettingsProvider.overrideWithValue(settings),
        cacheSealProvider.overrideWithValue(seal),
        dialerProvider.overrideWithValue(dialer),
        launchWallpaperProvider.overrideWithValue(wallpaper),
        if (kDebugMode && session != null) ...previewOverrides(session),
      ],
      child: const LoomApp(),
    ),
  );
  if (kDebugMode) preview.addListener(() => run(preview.value));
  run(null);
  // The iMessage process can't send its errors; they go on the next return.
  AppLifecycleListener(onResume: () => unawaited(reports.sendStored()));
  Splash.watchPageSplash();
}

@pragma("vm:entry-point")
Future<void> openBubblesWorkerMain() => startLocalWorker();
