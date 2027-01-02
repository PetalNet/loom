import "dart:async";
import "dart:convert";
import "dart:ui" show FlutterView;

import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        StringProperty,
        TargetPlatform,
        defaultTargetPlatform,
        kDebugMode,
        kIsWeb;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:go_router/go_router.dart";
import "package:hooks_riverpod/experimental/persist.dart" show Storage;
import "package:hooks_riverpod/hooks_riverpod.dart";
// The FRB types live under the bridge package src, as in push.dart.
// ignore: implementation_imports
import "package:loom_spike/src/rust/api/loom.dart" as rust;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../features/auth/presentation/login_page.dart";
import "../features/composer/application/draft_sync.dart";
import "../features/composer/application/scheduled.dart";
import "../features/conversation/application/codes.dart";
import "../features/conversation/application/message_search.dart"
    show noticedMessageProvider;
import "../features/conversation/application/offline.dart";
import "../features/conversation/presentation/open_chat.dart"
    show leavePagesAboveChats;
import "../features/inbox/application/inbox_rows.dart" show anyUnreadProvider;
import "../features/networks/registry.dart"
    show
        NetworkAdapter,
        networkRegistryProvider,
        roomMapProvider,
        unifiedRoomsProvider;
import "../features/onboarding/presentation/onboarding_page.dart";
import "../features/openbubbles/application/contacts.dart" show isLocalRoom;
import "../features/people/application/address_book.dart";
import "../features/people/application/people.dart";
import "../features/preview/application/preview.dart";
import "../features/preview/data/mock_session.dart";
import "../features/preview/presentation/reply_line_lab.dart";
import "../features/push/application/agent_notice.dart";
import "../features/push/application/matrix_delivery.dart";
import "../features/push/application/push.dart";
import "../features/push/application/web_notifications.dart";
import "../features/push/data/web_notify.dart";
import "../features/session/application/account.dart";
import "../features/session/application/sync.dart";
import "../features/session/data/live_session.dart";
import "../features/session/data/saved_identity.dart"
    if (dart.library.js_interop) "../features/session/data/saved_identity_web.dart"
    show onPageExit;
import "../features/session/domain/session.dart";
import "../features/session/presentation/sign_in_again_prompt.dart";
import "../features/settings/application/preferences.dart";
import "../features/verification/presentation/onboarding.dart";
import "../shared/debug.dart";
import "../shared/storage.dart" show PrefsStorage, cacheStorageProvider;
import "../shared/tab_icon.dart";
import "channel_history.dart";
import "leave_swipe.dart";
import "loom_theme.dart";
import "screens.dart";
import "shell.dart";
import "splash.dart";
import "theme.dart";
import "theme_store.dart";
import "wallpaper.dart";

class LoomApp extends HookConsumerWidget {
  const new({super.key});
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final GoRouter router = useMemoized(
      () => GoRouter(
        routes: [
          GoRoute(
            path: "/",
            builder: (_, _) => const _AccountHome(),
            routes: [
              GoRoute(
                path: "room/:id",
                pageBuilder: (_, state) => LeaveSwipePage(
                  key: state.pageKey,
                  child: _AccountHome(room: state.pathParameters["id"]),
                ),
                routes: [
                  // Settings opened beside a chat, which Back returns to.
                  GoRoute(
                    path: "settings",
                    builder: (_, _) => const _AccountHome(settings: true),
                  ),
                ],
              ),
              GoRoute(
                path: "settings",
                builder: (_, _) => const _AccountHome(settings: true),
              ),
            ],
          ),
        ],
        onException: (_, _, router) => router.go("/"),
      ),
    );
    useEffect(() => router.dispose, const []);
    // A tapped notification opens its room (#123), and there the thread its
    // message is in (#236).
    void opened(TappedNotice notice) {
      leavePagesAboveChats();
      if (notice.event case final event?) {
        ref
            .read(noticedMessageProvider.notifier)
            .show(room: notice.room, event: event);
      }
      router.go(Uri(pathSegments: ["", "room", notice.room]).toString());
    }

    final Storage<String, String>? cache = ref.watch(cacheStorageProvider);
    useEffect(() {
      if (cache is! PrefsStorage) return null;
      void flush() => unawaited(cache.flush());
      final lifecycle = AppLifecycleListener(onHide: flush, onPause: flush);
      final void Function() stopPageExit = onPageExit(flush);
      return () {
        lifecycle.dispose();
        stopPageExit();
        flush();
      };
    }, [cache]);
    // A link too. This hears of one before the router does, which observes
    // from when it is first built.
    useEffect(() {
      final links = _RoomLinks();
      WidgetsBinding.instance.addObserver(links);
      return () => WidgetsBinding.instance.removeObserver(links);
    }, const []);
    useEffect(() {
      void open() {
        final TappedNotice? notice = tappedNotice.value;
        if (notice == null) return;
        tappedNotice.value = null;
        opened(notice);
      }

      tappedNotice.addListener(open);
      open();
      unawaited(openLaunchNotification());
      return () => tappedNotice.removeListener(open);
      // It only uses the router, which stays.
      // ignore_keys: opened
    }, const []);
    // Browser notifications (#95): only while the tab is in the background,
    // and only for networks whose Notifications switch is on. `?debug=1`
    // logs which of those gates kept each message quiet. This listens here,
    // once: an open room's route stacks a second home page under it, and a
    // listener in each showed every message twice.
    final LoomSession? session = ref.watch(accountProvider).value;
    // Copies a code as it arrives when Settings say so (#443). Watched
    // here, the one place that is never under another page.
    if (session != null) ref.watch(codeArrivalsProvider(session));
    if (!kIsWeb && session is PieceStorage && session != null) {
      ref.watch(scheduledProvider(session).select((_) => true));
    }
    useEffect(() {
      if (!pushSupported || session is! LiveSession) return null;
      bool current() =>
          c.mounted &&
          identical(ref.read(accountProvider).value, session) &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
      void resume() {
        if (current()) {
          unawaited(resumeMatrixDelivery(session, current: current));
        }
      }

      pushRouteChanged.addListener(resume);
      final lifecycle = AppLifecycleListener(onResume: resume);
      WidgetsBinding.instance.addPostFrameCallback((_) => resume());
      final StreamSubscription<rust.InAppNotice> sub = listenAndroidNotices(
        session,
        active: () => androidNoticeFallback(
          background: () {
            final AppLifecycleState? state =
                WidgetsBinding.instance.lifecycleState;
            return c.mounted &&
                identical(ref.read(accountProvider).value, session) &&
                (state == AppLifecycleState.hidden ||
                    state == AppLifecycleState.paused);
          },
          ready: () async => (await matrixDeliveryStatus()).ready,
        ),
      );
      return () {
        pushRouteChanged.removeListener(resume);
        lifecycle.dispose();
        unawaited(sub.cancel());
      };
    }, [session]);
    // The tab's icon says whether something waits to be read. Listened to, not
    // watched, so that a message rebuilds nothing here.
    final TabIcon? tabIcon = ref.watch(tabIconProvider);
    useEffect(() {
      if (tabIcon == null || session == null) return null;
      // The blue of Loom's own unread badges.
      final Color light = theme(night: false).colorScheme.primary;
      final Color dark = theme(night: true).colorScheme.primary;
      void show({required bool unread}) =>
          tabIcon(unread: unread, light: light, dark: dark);
      final ProviderSubscription<bool> sub = ref.listenManual(
        anyUnreadProvider(session),
        (_, unread) => show(unread: unread),
        fireImmediately: true,
      );
      return () {
        sub.close();
        show(unread: false);
      };
    }, [tabIcon, session]);
    final bool notify = ref.watch(webNotificationsProvider);
    useEffect(() {
      final s = session;
      // The core only watches for notices while someone listens. Off the
      // web the switch stays off and showNotice shows nothing.
      if (s == null || !(notify || verbose)) return null;
      final StreamSubscription<rust.InAppNotice> sub = s.notices.listen((
        n,
      ) async {
        void log(String outcome) => trace("notification ${n.roomId}: $outcome");
        final rust.PushPreview_Message? m = switch (n.preview) {
          final rust.PushPreview_Message m => m,
          _ => null,
        };
        if (m == null) return log("not a message");
        if (!notify) return log("off in Settings");
        if (!tabInBackground) return log("Loom is in front");
        final rust.RoomSummary? room = ref
            .read(roomMapProvider(s))
            .value?[n.roomId];
        if (room != null && room.muted) return log("muted");
        final NoticePolicy policy = await NoticePolicy.load(
          s,
          n.roomId,
          room: room,
        );
        if (!c.mounted ||
            !identical(ref.read(accountProvider).value, s) ||
            !ref.read(webNotificationsProvider) ||
            !tabInBackground) {
          return;
        }
        if (!policy.enabled) return log("disabled");
        if (!AgentNotices.of(s).allows(
          m,
          n.roomId,
          n.eventId,
          (sender) => ref.read(addressBookProvider(s)).isAgentUser(sender),
        )) {
          return log("quiet agent update");
        }
        final (String title, String body) = noticeText(
          asContact(m, ref.read(profilesProvider(s)), roomId: n.roomId),
          room: ref.read(roomNameProvider(s, n.roomId)),
          direct: room?.isDirect,
          preview: policy.preview,
        );
        log(
          showNotice(
                title: policy.label == null
                    ? title
                    : "$title · ${policy.label}",
                artwork: policy.artwork == null
                    ? null
                    : "data:image/png;base64,${base64Encode(policy.artwork!)}",
                body: body,
                room: n.roomId,
                tag: n.eventId,
                onClick: () => opened((room: n.roomId, event: n.eventId)),
              ) ??
              "shown",
        );
      });
      return sub.cancel;
      // n is the listener's own parameter, not a field.
      // ignore_keys: n, opened
    }, [notify, session]);
    // On an iPhone, Safari's edge swipe fights leaving a channel by a drag.
    final RouterConfig<Object> config = useMemoized(
      () => kIsWeb && defaultTargetPlatform == TargetPlatform.iOS
          ? withoutChannelHistory(
              router,
              isChannel: (room) => switch (ref.read(accountProvider).value) {
                final LoomSession s? =>
                  ref
                          .read(contactsProvider(s))
                          .value
                          ?.any(
                            (p) =>
                                p.kind == Kind.channels &&
                                p.routes.any((r) => r.roomId == room),
                          ) ??
                      false,
                null => false,
              },
              when: () {
                final FlutterView view = View.of(c);
                return view.physicalSize.width / view.devicePixelRatio < wide;
              },
            )
          : router,
    );
    final ({bool haptics, bool night, bool system, bool wallpaper}) prefs = ref
        .watch(preferencesProvider);
    // Watched with the setting off too, so it is current when turned on.
    final WallpaperPalette? wallpaper = ref.watch(wallpaperProvider);
    final ThemeLibraryState library = ref.watch(themeStoreProvider);
    final (:LoomTheme? custom, id: _, wallpaper: WallpaperPalette? palette) =
        library.resolve(wallpaperPref: prefs.wallpaper, wallpaper: wallpaper);
    return MaterialApp.router(
      routerConfig: config,
      debugShowCheckedModeBanner: false,
      title: "Loom",
      builder: (_, page) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (_, key) => escapeBack(
          key,
          router.routerDelegate.navigatorKey.currentState,
          ref.read(accountProvider).value,
        ),
        child: ThemeChange(child: page!),
      ),
      theme: theme(night: false, wallpaper: palette, custom: custom),
      darkTheme: theme(night: true, wallpaper: palette, custom: custom),
      themeAnimationDuration: MediaQuery.disableAnimationsOf(c)
          ? Duration.zero
          : kThemeAnimationDuration,
      themeMode: prefs.system
          ? ThemeMode.system
          : prefs.night
          ? ThemeMode.dark
          : ThemeMode.light,
    );
  }
}

/// Hears of the addresses the system opens the app at, and leaves them to the
/// router.
class _RoomLinks with WidgetsBindingObserver {
  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) {
    if (routeInformation.uri.pathSegments case ["room", _]) {
      leavePagesAboveChats();
    }
    return Future.syncValue(false);
  }
}

class _AccountHome extends HookConsumerWidget {
  const new({this.room, this.settings = false});
  final String? room;
  final bool settings;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final AsyncValue<LoomSession?> account = ref.watch(accountProvider);
    final LoomSession? session = account.value;
    final Account actions = ref.read(accountProvider.notifier);
    // A restored session resumes once its first frame is painted: scheduled
    // once per session, not from every build (#287).
    useEffect(() {
      if (session != null) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => session.resumeAfterPaint(),
        );
      }
      return null;
    }, [session]);
    if (account.isLoading) return const Splash();
    if (session == null) {
      return LoginPage(
        initialError: account.hasError
            ? "Couldn't open your saved session. Close and reopen Loom to "
                  "try again.\n\nSigning in here instead sets this up as "
                  "a new device and discards the encryption keys of the "
                  "old one. Encrypted messages whose keys are not in your "
                  "key backup or on another device can't be read again."
            : null,
        onSession: actions.replace,
        onPreview: kDebugMode
            ? () => preview.value = MockLoom(
                agents: true,
                typingDemo: true,
                longMessages: true,
                invites: previewInvites,
              )..addShares()
            : null,
        onReplyLines: kDebugMode
            ? () => preview.value = MockLoom(replyLines: true)
            : null,
      );
    }
    // The reply-line comparison (#350) is a preview session of its own.
    if (kDebugMode && session is MockLoom && session.replyLines) {
      return ReplyLineLab(onClose: () => preview.value = null);
    }
    return settings
        ? settingsPage()
        : _Started(key: ObjectKey(session), room: room);
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("room", room))
      ..add(DiagnosticsProperty<bool>("settings", settings));
  }
}

/// Keeps the splash up until the first sync answer, so the inbox never
/// flashes empty while the Matrix client starts.
class _Started extends HookConsumerWidget {
  const new({this.room, super.key});
  final String? room;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final AsyncValue<IList<rust.RoomSummary>> rooms = ref.watch(
      unifiedRoomsProvider(session),
    );
    final AsyncValue<String> status = ref.watch(syncStatusProvider(session));
    // Drafts that couldn't be sent go out with no chat open too.
    ref.listen(draftSyncProvider(session), (_, _) {});
    // Followed from the start, so a chat opened offline knows that it is.
    for (final NetworkAdapter adapter
        in ref.watch(networkRegistryProvider(session)).adapters) {
      ref.listen(connectionProvider(session, adapter), (_, _) {});
    }
    final bool missing =
        room != null &&
        !isLocalRoom(room!) &&
        status.value == "synced" &&
        rooms.hasValue &&
        !rooms.isLoading &&
        !rooms.requireValue.any((r) => r.id == room);
    useEffect(() {
      if (missing) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (c.mounted && ModalRoute.of(c)?.isCurrent == true) {
            unawaited(GoRouter.of(c).replace<void>("/"));
          }
        });
      }
      return null;
    }, [missing]);
    // The screens left out of the first download (#73) follow once a session is
    // open, behind the first sync.
    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(warmScreens()),
      );
      return null;
    }, const []);
    final bool failed =
        status.hasError ||
        syncEnded(status.value) ||
        (status.value?.startsWith("error") ?? false);
    // An empty list before the first sync is not "No chats yet"; once the
    // shell is up it stays up.
    final ObjectRef<bool> shown = useRef(false);
    if ((rooms.value?.isNotEmpty ?? false) ||
        (rooms.hasValue && status.value == "synced") ||
        failed) {
      shown.value = true;
    }
    // The unlock step goes first, then the choices: neither needs the initial
    // sync, which keeps running behind them.
    return SignInAgainPrompt(
      child: VerifyGate(
        child: OnboardingGate(
          child: AnimatedSwitcher(
            duration: c.motion,
            child: shown.value
                ? Shell(room: room)
                : Splash(
                    status: switch (status.value) {
                      null => "Connecting…",
                      "offline" => "Waiting for the network…",
                      _ => "Syncing conversations…",
                    },
                  ),
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(StringProperty("room", room));
  }
}

class BuildFailed extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext c) {
    final Color ink = Theme.of(c).colorScheme.onSurfaceVariant;
    return Directionality(
      textDirection: Directionality.maybeOf(c) ?? TextDirection.ltr,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Text.rich(
          TextSpan(
            children: [
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Icon(Symbols.error_rounded, size: 16, color: ink),
              ),
              const TextSpan(text: " Couldn't show this message"),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 13, color: ink),
        ),
      ),
    );
  }
}
