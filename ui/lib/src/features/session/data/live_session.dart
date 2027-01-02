// The generated FRB binding lives in the sibling spike; use it without copying it.
// ignore_for_file: implementation_imports
import "dart:async";
import "dart:math" as math;

import "package:flutter/foundation.dart";
import "package:flutter/widgets.dart";
import "package:http/http.dart" as http;
import "package:loom_spike/loom_bridge.dart";
import "package:loom_spike/src/rust/api/loom.dart" as rust;
import "package:path_provider/path_provider.dart";
import "package:shared_preferences/shared_preferences.dart";

import "../../../shared/console.dart";
import "../../../shared/error_reports.dart";
import "../../../shared/serial_queue.dart";
import "../../auth/data/browser_trip.dart"
    if (dart.library.js_interop) "../../auth/data/browser_trip_web.dart";
import "../../ghost/ghost_store.dart";
import "../../media/data/link_preview_service.dart";
import "../../settings/application/control.dart";
import "../domain/session.dart";
import "mobile_data.dart";
import "record_watch.dart";
import "resilient_stream.dart";
import "saved_identity.dart"
    if (dart.library.js_interop) "saved_identity_web.dart";
import "sync_monitor.dart";

/// The user gave up on a sign-in in the browser.
final class BrowserSignInCancelled implements Exception {
  const new();
  @override
  String toString() => "browser sign-in cancelled";
}

class LiveSession
    implements
        LoomSession,
        PieceStorage,
        AgentMessages,
        DeviceVerification,
        RestoringDevice,
        PresenceControl,
        PresenceSource,
        RoomControl,
        RoomInvites,
        RoomJoiner,
        AccountAlerts,
        DeviceChats,
        ReadMarkers,
        RoomTrustSource,
        RoomStarter,
        BridgeBots,
        RoomModerator,
        Threads,
        Forwarding {
  new(rust.LoomSession session, this._user)
    : resolved = session,
      ready = Future.syncValue(session),
      restoringDeviceId = null {
    _keepRecord(session);
    _foldThreads(session);
  }

  new restoring(
    this._user,
    this.restoringDeviceId,
    Future<rust.LoomSession?> Function() restoreHandle,
  ) {
    _paint = Completer<void>();
    // Load the core alongside Flutter's first frame; only the restore
    // waits for the paint (#13).
    ready = _paint!.future.then((_) => restoreHandle()).then((session) async {
      if (session == null || await session.userId() != _user) {
        throw StateError("Saved account changed during restore");
      }
      _keepRecord(session);
      _foldThreads(session);
      return resolved = session;
    });
  }

  /// [of], for the messages of the thread under [_thread].
  new _inThread(LiveSession of, this._thread)
    : _account = of,
      _user = of._user,
      resolved = of.resolved,
      ready = of.ready,
      restoringDeviceId = null,
      _sending = of._sending;

  /// The root whose thread the message calls are for, or null for the chats.
  String? _thread;

  /// The signed-in session a thread's belongs to, which the privacy settings
  /// are kept for.
  LiveSession? _account;

  @override
  RoomMessages inThread(String root) => LiveSession._inThread(this, root);

  @override
  Future<String?> threadOf({
    required String roomId,
    required String eventId,
  }) async => await (await ready).threadOf(roomId: roomId, eventId: eventId);

  /// Replies in threads leave the chat for the thread's own view (#236).
  static void _foldThreads(rust.LoomSession session) => unawaited(
    Future.sync(() => session.setThreadRepliesHidden(hidden: true))
        .catchError((Object _) {
          // They then show in the chat, where nothing is lost.
          consoleError("Threads: replies stay in the chat");
        }),
  );

  static void Function()? _stopKeeping;

  /// The write of a renewed record that is under way, if any.
  static Future<void>? _keeping;

  /// For a sign-out: once this completes, nothing more is written to the
  /// saved record. Sealing takes a moment, and a write that ended after the
  /// record was removed would put the account back.
  static Future<void> stopKeepingRecord() async {
    await stopMobileFallback();
    _stopKeeping?.call();
    _stopKeeping = null;
    await _keeping;
  }

  /// An OAuth session's tokens are renewed every few minutes, and the saved
  /// record with them (#255): the old one no longer signs in. On the web
  /// another tab may renew first; this one then takes that tab's record.
  /// The newest handle of this isolate keeps the record. Elsewhere the core
  /// writes it itself, once for every isolate (`TokenKeeper`).
  static void _keepRecord(rust.LoomSession session) {
    if (!kIsWeb) return;
    _stopKeeping?.call();
    rust.SubscriptionCancellation? stop;
    var stopped = false;
    void Function()? unwatch;
    _stopKeeping = () {
      stopped = true;
      unwatch?.call();
      unawaited(stop?.cancel());
    };
    unawaited(() async {
      try {
        final String dir = await _dir;
        final rust.SubscriptionCancellation signal = stop =
            await rust.SubscriptionCancellation.create();
        if (stopped) return await signal.cancel();
        unwatch = _savedRecord(session, dir).follow();
        await for (final String record in session.sessionRecords(
          cancellation: signal,
        )) {
          if (stopped) break;
          final Future<void> write = renewSessionRecord(dir, record);
          _keeping = write.then((_) {}, onError: (Object _) {});
          await write;
        }
      } on Object catch (e) {
        // The session still works; only its next start is at risk.
        consoleError("Session record not kept: ${e.runtimeType}");
      }
    }());
  }

  static final _records = Expando<SavedRecord>();

  /// What this tab knows of the record other tabs save for [session].
  static SavedRecord _savedRecord(rust.LoomSession session, String dir) =>
      _records[session] ??= SavedRecord(
        listen: (saved) => onSessionRecordSaved(dir, saved),
        read: () => readSessionRecord(dir),
        adopt: (record) => session.adoptSessionRecord(record: record),
        openAgain: openAgain,
      );

  /// Before a sign-out: throws if another tab goes on with this session after
  /// all, in which case the page starts over from its record.
  static Future<void> checkEnded(rust.LoomSession session) async {
    if (kIsWeb && !await _savedRecord(session, await _dir).maySignOut()) {
      throw StateError("The session goes on in another tab");
    }
  }

  @override
  Future<void> setGhostPresence({required bool offline}) async {
    // That it is off is looked up: another window may have turned it on.
    await _tellPresence(await ready, ghost: offline);
  }

  /// This window's number in the core, while it is open there.
  int? _window;

  /// The last thing said of this account's presence, or on its way.
  Future<void> _told = Future.syncValue(null);

  /// Tells the core whether this window is on screen and Ghost Mode is on.
  /// Android's windows share one core, which has the account online while any
  /// of them is on screen with Ghost Mode off. A push or the background
  /// connection says nothing, or it would speak over the app in front (#251).
  ///
  /// One at a time, and each looks at the screen just before it speaks, so
  /// the last word is never an old one. [ghost] is that it was just turned on.
  Future<void> _tellPresence(rust.LoomSession handle, {bool ghost = false}) {
    final Future<void> before = _told;
    Future<void> tell() async {
      try {
        await before;
      } on Object {
        // Whoever said it was told.
      }
      _lookAgain?.cancel();
      // Refused when another window turned Ghost Mode on meanwhile, which
      // then holds. Looking again finds it.
      for (var tries = 0; tries < 5; tries++) {
        final int ticket = await handle.presenceTicket();
        // Leaving the screen waits for nothing.
        final bool? on = ghost
            ? true
            : _offScreen
            ? null
            : await _ghosted(handle);
        final bool taken = await handle.sayPresence(
          window: _window,
          onScreen: !_offScreen,
          ghost: on,
          ticket: ticket,
        );
        if (taken) return;
      }
    }

    return _told = tell();
  }

  /// Whether Android has the app in the background. A split screen or a
  /// system dialog in front leaves it inactive, which is still in use. A
  /// browser's tab counts as open until it is closed.
  static bool get _offScreen =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      switch (WidgetsBinding.instance.lifecycleState) {
        AppLifecycleState.hidden ||
        AppLifecycleState.paused ||
        AppLifecycleState.detached => true,
        AppLifecycleState.resumed ||
        AppLifecycleState.inactive ||
        null => false,
      };

  rust.LoomSession? resolved;
  Completer<void>? _paint;
  @override
  void resumeAfterPaint() {
    _paint?.complete();
    _paint = null;
  }

  late final Future<rust.LoomSession> ready;
  final String _user;
  @override
  final String? restoringDeviceId;

  /// Native: the app-private support directory. Web: the prefix of the
  /// localStorage session record and the IndexedDB store names.
  static Future<String> get _dir async =>
      kIsWeb ? "loom" : "${(await getApplicationSupportDirectory()).path}/loom";

  // The app and UnifiedPush callbacks restore concurrently; FRB may only
  // initialise once. A failed fetch must not poison every subsequent login.
  static Future<void>? _initializing;
  static Future<void> get _init => _initializing ??= initLoomBridge()
      .then(
        // The core's warnings and panics join error reports, if those are on.
        (_) => reports.coreStarted(
          listen: () => rust.coreFaults().map(
            (f) =>
                (level: f.level, target: f.target, file: f.file, line: f.line),
          ),
          stop: rust.stopCoreFaults,
        ),
      )
      .catchError((Object e, StackTrace stack) {
        _initializing = null;
        Error.throwWithStackTrace(e, stack);
      });

  static Future<rust.LoomSession?> _restoreHandle() async {
    final String dir = await _dir;
    final String? record = await readSessionRecord(dir);
    if (record == null) return null;
    await _init;
    return await rust.restoreSession(dataDir: dir, record: record);
  }

  /// Only the interactive app has a first frame. UnifiedPush must be able to
  /// restore and finish even if Flutter never builds a widget.
  static Future<LiveSession?> restoreForUi() async {
    final String dir = await _dir;
    if (kIsWeb || defaultTargetPlatform == TargetPlatform.android) {
      final ({String device, String user})? saved = await readSavedIdentity(
        dir,
      );
      if (saved != null) {
        _init.ignore();
        return LiveSession.restoring(saved.user, saved.device, _restoreHandle);
      }
    }
    // Only absence skips the bridge. Rust diagnoses unreadable records.
    if (!await hasSavedSession(dir)) return null;
    // It starts while the record is read.
    _init.ignore();
    return await restore();
  }

  static Future<LiveSession?> restore() async {
    final rust.LoomSession? session = await _restoreHandle();
    return session == null ? null : await _open(session);
  }

  static Future<LiveSession> _open(rust.LoomSession session) async =>
      LiveSession(session, await session.userId());

  /// Keeps the record a login returned, then opens the session. One that was
  /// [givenUp] meanwhile, or whose record can't be kept, is ended instead:
  /// nothing here would know of it at the next start.
  static Future<LiveSession> _signedIn(
    (rust.LoomSession, String) login, {
    bool Function()? givenUp,
  }) async {
    final (rust.LoomSession session, String record) = login;
    try {
      if (givenUp?.call() ?? false) throw const BrowserSignInCancelled();
      final String dir = await _dir;
      await writeSessionRecord(dir, record);
      await rust.keepSignIn(dataDir: dir, record: record);
    } on Object {
      session.abandon().ignore();
      rethrow;
    }
    return await _open(session);
  }

  static Future<String> requestCode(String email) async {
    await _init;
    return await rust.beeperRequestCode(email: email);
  }

  static Future<LiveSession> login(String request, String code) async {
    await _init;
    return await _signedIn(
      await rust.beeperLogin(
        dataDir: await _dir,
        request: request,
        code: code,
        deviceName: _device,
      ),
    );
  }

  static String get _device => kIsWeb ? "Loom (web)" : "Loom";

  /// The homeserver and login flows for [user] (a full Matrix ID wins) or
  /// else [homeserver], found through `.well-known`.
  static Future<rust.LoginServer> discover({
    required String user,
    String homeserver = "",
  }) async {
    await _init;
    return await rust.discoverLogin(user: user, homeserver: homeserver);
  }

  /// `m.login.password` on any homeserver; the user may be a localpart or a
  /// full Matrix ID.
  static Future<LiveSession> password({
    required String homeserver,
    required String user,
    required String password,
  }) async {
    await _init;
    return await _signedIn(
      await rust.passwordLogin(
        dataDir: await _dir,
        homeserver: homeserver,
        user: user,
        password: password,
        deviceName: _device,
      ),
    );
  }

  static BrowserTrip? _trip;

  /// The core's `signin::NOT_OURS`: a callback it refused without using.
  static const _notOurs = "not a callback this app is waiting for";

  /// Sign-in on the homeserver's own web page: OAuth where the server has
  /// it, else `m.login.sso`, through [provider] if one was chosen, and only
  /// if its page is on [shown]. Call at
  /// once from the tap that asks for it. Waits for the browser to come
  /// back, until [cancelBrowser]; then throws [BrowserSignInCancelled].
  static Future<LiveSession> browser({
    required String homeserver,
    required String shown,
    String? provider,
  }) async {
    _trip?.close();
    final BrowserTrip trip = _trip = BrowserTrip.start();
    try {
      await _init;
      final String dir = await _dir;
      final String url = await rust.browserSignInUrl(
        dataDir: dir,
        homeserver: homeserver,
        shown: shown,
        redirect: trip.redirect,
        clientUri: trip.clientUri,
        web: kIsWeb,
        provider: provider,
      );
      // Given up on while the core was asking the server.
      if (trip.closed) throw const BrowserSignInCancelled();
      await _waitsForBrowser(true);
      await trip.open(url);
      await for (final String callback in trip.callbacks) {
        try {
          return await _signedIn(
            await rust.browserSignInFinish(
              dataDir: dir,
              callback: callback,
              deviceName: _device,
            ),
            givenUp: () => trip.closed,
          );
        } on Object catch (e) {
          // Someone else's callback, or a second copy: keep waiting.
          if (!e.toString().contains(_notOurs)) rethrow;
        }
      }
      throw const BrowserSignInCancelled();
    } on Object {
      // The core says so of a sign-in given up while it asked the server.
      if (trip.closed) throw const BrowserSignInCancelled();
      rethrow;
    } finally {
      trip.close();
      await _waitsForBrowser(false);
      if (identical(_trip, trip)) {
        _trip = null;
        // Whatever comes back later is refused.
        rust.browserSignInCancel().ignore();
      }
    }
  }

  /// Stops waiting for the browser, or for the server to finish what the
  /// browser came back with: a sign-in it completes after this is ended.
  static void cancelBrowser() {
    final BrowserTrip? trip = _trip;
    if (trip == null || trip.closed) return;
    trip.close();
    rust.browserSignInCancel().ignore();
  }

  /// Set while the browser has a sign-in page open. Off the web the system may
  /// close Loom meanwhile, and what the browser then comes back with belongs
  /// to a sign-in that no longer exists.
  static const _browserKey = "browser_sign_in_waiting";

  static Future<void> _waitsForBrowser(bool waits) async {
    if (kIsWeb) return;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      waits
          ? await prefs.setBool(_browserKey, true)
          : await prefs.remove(_browserKey);
    } on Object {
      // Only the explanation at the next start is lost.
    }
  }

  /// Whether Loom was closed while the last sign-in had the browser open, so
  /// that it could not finish. Says so once.
  static Future<bool> browserCutOff() async {
    if (kIsWeb || _trip != null) return false;
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final bool waited = prefs.getBool(_browserKey) ?? false;
    if (waited) await prefs.remove(_browserKey);
    return waited;
  }

  @override
  String userId() => _user;
  @override
  Stream<String> startSync() async* {
    final rust.LoomSession handle = await ready;
    final opened = Completer<void>();
    void done() {
      if (!opened.isCompleted) opened.complete();
    }

    // The core counts this window for as long as this listens, so not after
    // Android has destroyed it. Without a number it is never online.
    int? number;
    final StreamSubscription<int> window = handle.openWindow().listen(
      (id) {
        _window = number = id;
        done();
      },
      onError: (Object _) => done(),
      onDone: done,
    );
    final screen = AppLifecycleListener(
      onStateChange: (_) => unawaited(
        // The core may be going away with the account.
        _tellPresence(handle).catchError((Object _) {}),
      ),
    );
    try {
      yield* monitorSync(
        subscribe: () async* {
          await opened.future;
          await _tellPresence(handle);
          yield* _subscribe(handle);
        },
        refresh: handle.fillPreviews,
        kickSync: handle.networkChanged,
      );
    } finally {
      screen.dispose();
      if (_window == number) _window = null;
      _lookAgain?.cancel();
      unawaited(window.cancel());
    }
  }

  /// [startSync] for a connection nobody is looking at. It leaves what the
  /// account's presence is to the app.
  Stream<String> startUnattendedSync() async* {
    final rust.LoomSession handle = await ready;
    yield* monitorSync(
      subscribe: () => _subscribe(handle),
      refresh: handle.fillPreviews,
      kickSync: handle.networkChanged,
    );
  }

  Stream<String> _subscribe(rust.LoomSession handle) async* {
    yield* kIsWeb
        ? handle.startSync().asyncMap((status) async {
            // Before the person is told to sign out, which would end the
            // session for every tab.
            if (status != signedOut) return status;
            final SavedRecord saved = _savedRecord(handle, await _dir);
            return await saved.refused() ? status : "running";
          })
        : watchMobileData(handle.startSync());
  }

  Future<bool> _ghosted(rust.LoomSession handle) async {
    try {
      final bool on = await GhostController.activeNow(this)
          .timeout(const Duration(seconds: 3));
      _unknown = 0;
      return on;
    } on Object {
      // A missing privacy policy must never advertise an active user. Nothing
      // may change for hours, so it is looked up again until it is known.
      _lookAgain?.cancel();
      if (_window != null) {
        _lookAgain = Timer(
          Duration(seconds: math.min(2 << math.min(_unknown++, 5), 60)),
          () => unawaited(_tellPresence(handle).catchError((Object _) {})),
        );
      }
      return true;
    }
  }

  /// The next look at whether Ghost Mode is on, after storage did not say, and
  /// how many times in a row it didn't.
  Timer? _lookAgain;
  int _unknown = 0;

  @override
  Stream<List<RoomSummary>> rooms() => resilientEditedStream(
    subscribe: () async {
      final rust.LoomSession session = await ready;
      final rust.SubscriptionCancellation stop =
          await rust.SubscriptionCancellation.create();
      try {
        return (stream: session.rooms(cancellation: stop), cancel: stop.cancel);
      } on Object {
        unawaited(stop.cancel().catchError((Object _) {}));
        rethrow;
      }
    },
    apply: (rooms, e) => _edited(rooms, e.start, e.remove, e.insert),
  );

  Stream<BigInt> contactsUpdates() async* {
    final rust.LoomSession session = await ready;
    final rust.SubscriptionCancellation stop =
        await rust.SubscriptionCancellation.create();
    try {
      yield* session.contactsUpdates(cancellation: stop);
    } finally {
      unawaited(stop.cancel());
    }
  }

  @override
  Stream<List<TimelineEntry>> timeline({required String roomId}) =>
      resilientEditedStream(
        subscribe: () async {
          final rust.LoomSession session = await ready;
          final rust.SubscriptionCancellation stop =
              await rust.SubscriptionCancellation.create();
          try {
            return (
              stream: session.timeline(
                roomId: roomId,
                thread: _thread,
                cancellation: stop,
              ),
              cancel: stop.cancel,
            );
          } on Object {
            unawaited(stop.cancel().catchError((Object _) {}));
            rethrow;
          }
        },
        apply: (entries, e) => _edited(entries, e.start, e.remove, e.insert),
      );

  @override
  Future<bool> paginateBack({required String roomId, required int count}) =>
      ready.then(
        (h) => h.paginateBack(roomId: roomId, count: count, thread: _thread),
      );
  @override
  Future<void> fillPreviews() => ready.then((h) => h.fillPreviews());

  /// The messages each room was asked to send.
  Map<String, SerialQueue> _sending = {};

  /// Runs [send] once every message sent to the room before it is queued, or
  /// has failed. The core prepares each message before queueing it, so two
  /// at once could trade places.
  Future<void> _inTurn(
    String roomId,
    Future<void> Function(rust.LoomSession) send,
  ) => _sending
      .putIfAbsent(roomId, SerialQueue.new)
      .run(() async => await send(await ready));

  @override
  Future<void> sendAgentMessage({
    required String roomId,
    required String body,
    required String field,
    required String data,
    String? replyTo,
  }) => _inTurn(
    roomId,
    (h) => h.sendAgentMessage(
      roomId: roomId,
      body: body,
      field: field,
      data: data,
      thread: _thread,
      replyTo: replyTo,
    ),
  );

  @override
  Future<void> sendText({required String roomId, required String body}) =>
      _inTurn(
        roomId,
        (h) => h.sendText(roomId: roomId, body: body, thread: _thread),
      );
  @override
  Future<void> sendLocation({
    required String roomId,
    required String body,
    required String geoUri,
  }) => _inTurn(
    roomId,
    (h) => h.sendLocation(
      roomId: roomId,
      body: body,
      geoUri: geoUri,
      thread: _thread,
    ),
  );
  @override
  Future<void> react({
    required String roomId,
    required String itemId,
    required String key,
  }) async {
    await (await ready).timelineAction(
      roomId: roomId,
      itemId: itemId,
      thread: _thread,
      action: rust.TimelineAction.reaction(key: key),
    );
  }

  @override
  Future<void> vote({
    required String roomId,
    required String itemId,
    required List<String> answers,
  }) async {
    await (await ready).timelineAction(
      roomId: roomId,
      itemId: itemId,
      thread: _thread,
      action: rust.TimelineAction.vote(answers: answers),
    );
  }

  @override
  Future<void> sendPoll({required String roomId, required PollDraft poll}) =>
      _inTurn(
        roomId,
        (h) => h.sendPoll(
          roomId: roomId,
          question: poll.question,
          answers: poll.answers,
          maxSelections: poll.maxSelections,
          disclosed: poll.disclosed,
          thread: _thread,
        ),
      );

  @override
  Future<void> endPoll({required String roomId, required String itemId}) async {
    await (await ready).timelineAction(
      roomId: roomId,
      itemId: itemId,
      thread: _thread,
      action: const rust.TimelineAction.endPoll(),
    );
  }

  @override
  Future<void> edit({
    required String roomId,
    required String itemId,
    required String body,
  }) async {
    await (await ready).timelineAction(
      roomId: roomId,
      itemId: itemId,
      thread: _thread,
      action: rust.TimelineAction.edit(body: body),
    );
  }

  @override
  Future<void> recover({required String recoveryKey}) =>
      ready.then((h) => h.recover(recoveryKey: recoveryKey));
  @override
  Future<RecoverySetup> setupRecovery({
    String? password,
    bool approved = false,
  }) => ready.then(
    (h) => h.setupRecovery(password: password, approved: approved),
  );
  @override
  Future<E2eeStatus> e2EeStatus() => ready.then((h) => h.e2EeStatus());

  @override
  Stream<KeyUpload> keyUpload() async* {
    final rust.LoomSession session = await ready;
    final rust.SubscriptionCancellation stop =
        await rust.SubscriptionCancellation.create();
    try {
      yield* session.keyUpload(cancellation: stop);
    } finally {
      unawaited(stop.cancel());
    }
  }

  @override
  DeviceVerification get verification => this;

  @override
  RoomStarter get roomStarter => this;

  @override
  Future<List<Typer>> findPeople({required String term}) =>
      ready.then((h) => h.findPeople(term: term));

  @override
  Future<String> startDirectChat({required String userId}) =>
      ready.then((h) => h.startDirectChat(userId: userId));

  @override
  Future<String> createGroup({
    required String name,
    required List<String> invite,
    Uint8List? avatar,
  }) => ready.then(
    (h) => h.createGroup(name: name, avatar: avatar, invite: invite),
  );

  @override
  BridgeBots get bridgeBots => this;

  @override
  Future<List<BridgeDown>> bridgesDown() => ready.then((h) => h.bridgesDown());

  @override
  Future<List<OwnBridgeBot>> ownBridgeBots() =>
      ready.then((h) => h.ownBridgeBots());

  @override
  Future<bool> onlyBotIn({required String roomId, required String userId}) =>
      ready.then((h) => h.onlyBotIn(roomId: roomId, userId: userId));

  @override
  Future<String> botChat({required String userId}) =>
      ready.then((h) => h.botChat(userId: userId));

  @override
  Future<BotCommand> sendBotCommand({
    required String roomId,
    required String userId,
    required String command,
    required bool encrypted,
  }) async {
    // Not in turn behind the chat's other sends, nor once an account that is
    // slow to load is there: a sign-in code that goes out late goes to
    // whoever is in the chat by then.
    final rust.LoomSession handle;
    try {
      handle = await ready.timeout(const Duration(seconds: 10));
    } on TimeoutException {
      return BotCommand.notChecked;
    }
    return await handle.sendBotCommand(
      roomId: roomId,
      userId: userId,
      command: command,
      encrypted: encrypted,
    );
  }

  @override
  RoomModerator get moderator => this;

  @override
  Future<RoomPowers> roomPowers({required String roomId}) =>
      ready.then((h) => h.roomPowers(roomId: roomId));

  @override
  Future<List<RoomPerson>> moderatedPeople({required String roomId}) =>
      ready.then((h) => h.moderatedPeople(roomId: roomId));

  @override
  Future<void> setJoinRule({
    required String roomId,
    required String rule,
    List<String> spaces = const [],
  }) => ready.then(
    (h) => h.setJoinRule(roomId: roomId, rule: rule, spaces: spaces),
  );

  @override
  Future<void> setHistoryVisibility({
    required String roomId,
    required String visibility,
  }) => ready.then(
    (h) => h.setHistoryVisibility(roomId: roomId, visibility: visibility),
  );

  @override
  Future<String?> setRoomAlias({required String roomId, String? alias}) =>
      ready.then((h) => h.setRoomAlias(roomId: roomId, alias: alias));

  @override
  Future<void> setRole({
    required String roomId,
    required String userId,
    required String role,
  }) =>
      ready.then((h) => h.setRole(roomId: roomId, userId: userId, role: role));

  @override
  Future<bool> acceptKnock({required String roomId, required String userId}) =>
      ready.then((h) => h.acceptKnock(roomId: roomId, userId: userId));

  @override
  Future<bool> declineKnock({
    required String roomId,
    required String userId,
    String? reason,
  }) => ready.then(
    (h) => h.declineKnock(roomId: roomId, userId: userId, reason: reason),
  );

  @override
  Future<void> kick({
    required String roomId,
    required String userId,
    String? reason,
  }) =>
      ready.then((h) => h.kick(roomId: roomId, userId: userId, reason: reason));

  @override
  Future<void> ban({
    required String roomId,
    required String userId,
    String? reason,
  }) =>
      ready.then((h) => h.ban(roomId: roomId, userId: userId, reason: reason));

  @override
  Future<void> unban({required String roomId, required String userId}) =>
      ready.then((h) => h.unban(roomId: roomId, userId: userId));

  @override
  bool get receivesPushes => true;

  @override
  bool get storesOnDevice => true;

  @override
  Future<List<int>?> historyProgress() async =>
      await resolved?.historyProgress();

  @override
  Future<String?> incomingVerification() =>
      resolved?.incomingVerification() ?? Future.value();

  @override
  Future<String> requestSelfVerification() =>
      ready.then((h) => h.requestSelfVerification());

  @override
  Future<String> requestUserVerification({required String userId}) =>
      ready.then((h) => h.requestUserVerification(userId: userId));

  @override
  Future<UserTrust> trustOf({required String userId}) =>
      ready.then((h) => h.userTrust(userId: userId));

  @override
  Future<RoomTrust> roomTrust({required String roomId}) =>
      ready.then((h) => h.roomTrust(roomId: roomId));

  @override
  Stream<void> trustChanges() async* {
    yield* (await ready).trustChanges();
  }

  @override
  Future<VerificationSnapshot> verificationState({required String flowId}) =>
      ready.then((h) => h.verificationState(flowId: flowId));

  @override
  Future<void> verificationAction({
    required String flowId,
    required VerificationAction action,
  }) => ready.then((h) => h.verificationAction(flowId: flowId, action: action));
  @override
  Future<String?> ownAvatar() => ready.then((h) => h.ownAvatar());

  Future<void> _act(
    String roomId,
    String itemId,
    rust.TimelineAction a,
  ) async => await (await ready).timelineAction(
    roomId: roomId,
    itemId: itemId,
    thread: _thread,
    action: a,
  );

  @override
  Future<String?> newestEvent({required String roomId}) async =>
      await (await ready).newestEvent(roomId: roomId);

  @override
  Future<void> markRead({
    required String roomId,
    bool private = false,
    String? upTo,
  }) async {
    final rust.LoomSession session = await ready;
    final LiveSession account = _account ?? this;
    if ((await GhostController.forSession(account)).isRoomProtected(roomId)) {
      throw StateError("Ghost Mode is active");
    }
    final Control policy = await Control.forSession(account);
    final bool hidden =
        private ||
        policy.value("privateReceipts", false, scope: roomScope(roomId));
    final rust.ReadMark mark = switch (_thread) {
      final String thread => await session.markThreadRead(
        roomId: roomId,
        thread: thread,
        private: hidden,
        upTo: upTo,
      ),
      null => await session.markRead(
        roomId: roomId,
        private: hidden,
        upTo: upTo,
      ),
    };
    switch (mark) {
      case rust.ReadMark.sent:
      // A message nobody has answered has no thread to read.
      case rust.ReadMark.nothing when _thread != null:
        return;
      case rust.ReadMark.nothing:
        throw StateError("No event available for the read marker.");
      case rust.ReadMark.unreachable:
        throw const ServerUnreachable();
    }
  }

  /// The core tells a marker this device just moved as where it now is,
  /// before the server's echo of it.
  @override
  Future<ReadMarker?> fullyRead({required String roomId}) async {
    final rust.ReadMarker? marker = await (await ready).fullyRead(
      roomId: roomId,
    );
    if (marker == null) return null;
    return (
      eventId: marker.eventId,
      time: switch (marker.ts) {
        final BigInt ts? => DateTime.fromMillisecondsSinceEpoch(ts.toInt()),
        null => null,
      },
    );
  }

  @override
  Future<void> sendTyping({
    required String roomId,
    required bool typing,
  }) async {
    // A typing notice from before restore would be stale by the time it ran.
    if (typing &&
        (await GhostController.forSession(this)).isRoomProtected(roomId)) {
      return;
    }
    await resolved?.sendTyping(roomId: roomId, typing: typing);
  }

  @override
  Future<void> setLowPriority({required String roomId, required bool on}) =>
      ready.then((h) => h.setLowPriority(roomId: roomId, on_: on));
  @override
  Future<void> setArchived({required String roomId, required bool on}) =>
      ready.then((h) => h.setArchived(roomId: roomId, on_: on));
  @override
  Future<void> acceptInvite({required String roomId}) =>
      ready.then((h) => h.acceptInvite(roomId: roomId));
  @override
  Future<void> declineInvite({required String roomId}) =>
      ready.then((h) => h.declineInvite(roomId: roomId));
  @override
  Future<bool> autoJoin({required String roomId, required String inviter}) =>
      ready.then((h) => h.autoJoin(roomId: roomId, inviter: inviter));

  @override
  Stream<List<String>> leftRooms() async* {
    final rust.LoomSession session = await ready;
    final rust.SubscriptionCancellation stop =
        await rust.SubscriptionCancellation.create();
    try {
      yield* session.leftRooms(cancellation: stop);
    } finally {
      unawaited(stop.cancel());
    }
  }

  @override
  Future<FoundRoom> findRoom({
    required String address,
    required List<String> via,
  }) async =>
      switch (await (await ready).findRoom(address: address, via: via)) {
        rust.RoomLookup_Found(:final FoundRoom field0) => field0,
        rust.RoomLookup_Refused(:final JoinRefusal field0) => throw RoomRefused(
          field0,
        ),
      };
  @override
  Future<void> joinRoom({
    required String roomId,
    required List<String> via,
  }) async {
    final JoinRefusal? why = await (await ready).joinRoom(
      roomId: roomId,
      via: via,
    );
    if (why != null) throw RoomRefused(why);
  }

  @override
  Future<void> askToJoin({
    required String roomId,
    required List<String> via,
    String? reason,
  }) async {
    final JoinRefusal? why = await (await ready).askToJoin(
      roomId: roomId,
      via: via,
      reason: reason,
    );
    if (why != null) throw RoomRefused(why);
  }

  @override
  Future<void> withdrawRequest({required String roomId}) =>
      ready.then((h) => h.withdrawRequest(roomId: roomId));

  @override
  Future<bool> hiddenInvite({required String roomId}) =>
      ready.then((h) => h.hiddenInvite(roomId: roomId));

  @override
  Stream<List<Typer>> typing({required String roomId}) async* {
    yield* (await ready).typing(roomId: roomId);
  }

  @override
  Future<List<Typer>> mentionCandidates({required String roomId}) =>
      ready.then((h) => h.mentionCandidates(roomId: roomId));

  @override
  Future<List<Typer>> roomPeople({required String roomId}) =>
      ready.then((h) => h.roomPeople(roomId: roomId));

  @override
  Future<bool> canMentionRoom({required String roomId}) =>
      ready.then((h) => h.canMentionRoom(roomId: roomId));

  @override
  Future<void> setMuted({required String roomId, required bool on}) =>
      ready.then((h) => h.setMuted(roomId: roomId, on_: on));
  @override
  Future<AlertRules> alertRules() => ready.then((h) => h.alertRules());
  @override
  Future<AlertRules> setDefaultAlerts({
    required bool direct,
    required AlertLevel level,
  }) => ready.then((h) => h.setDefaultAlerts(direct: direct, level: level));
  @override
  Future<void> setQuietSenders(List<String> senders) =>
      ready.then((h) => h.setQuietSenders(senders: senders));
  @override
  Future<AlertRules> addAlertKeyword(String word) =>
      ready.then((h) => h.addAlertKeyword(word: word));
  @override
  Future<AlertRules> removeAlertKeyword(String word) =>
      ready.then((h) => h.removeAlertKeyword(word: word));
  @override
  Future<bool?> mentionsOnly({required String roomId}) =>
      ready.then((h) => h.mentionsOnly(roomId: roomId));
  @override
  Future<void> openImessage({
    required Uint8List key,
    required Future<({String answer, Uint8List file})?> Function(
      String question,
      Uint8List file,
    )
    engine,
  }) => ready.then(
    (h) => h.openImessage(
      key: key,
      engine: (question, file) async {
        try {
          final ({String answer, Uint8List file})? said = await engine(
            question,
            file,
          );
          return said == null
              ? null
              : rust.EngineAnswer(answer: said.answer, file: said.file);
        } on Object {
          // What it threw at may have been done.
          return null;
        }
      },
    ),
  );
  @override
  Future<void> imessageNews(String news) =>
      ready.then((h) => h.imessageNews(news: news));
  @override
  Future<String> imessageChat({
    required String login,
    required String me,
    required String peer,
  }) => ready.then((h) => h.imessageChat(login: login, me: me, peer: peer));
  @override
  Future<void> hideImessages(String roomId, List<String> messages) =>
      ready.then((h) => h.hideImessages(roomId: roomId, messages: messages));
  @override
  Future<void> dropUnusedImessageChat(String roomId) =>
      ready.then((h) => h.dropUnusedImessageChat(roomId: roomId));
  @override
  Future<void> eraseImessage() => ready.then((h) => h.eraseImessage());
  @override
  Future<void> setMentionsOnly({required String roomId, required bool? on}) =>
      ready.then((h) => h.setMentionsOnly(roomId: roomId, on_: on));
  @override
  Future<void> markUnread({required String roomId}) =>
      ready.then((h) => h.markUnread(roomId: roomId));
  @override
  Future<void> reply({
    required String roomId,
    required String itemId,
    required String body,
  }) => _inTurn(
    roomId,
    (_) => _act(roomId, itemId, rust.TimelineAction.reply(body: body)),
  );
  // In the destination's turn, so it keeps its place among what is sent there.
  @override
  Future<void> forward({
    required String roomId,
    required String itemId,
    required String toRoom,
  }) => _inTurn(
    toRoom,
    (h) => h.forward(
      roomId: roomId,
      itemId: itemId,
      toRoom: toRoom,
      thread: _thread,
    ),
  );
  @override
  Future<void> redact({required String roomId, required String itemId}) =>
      _act(roomId, itemId, const rust.TimelineAction.redact());
  @override
  Future<String> peopleLinks() => ready.then((h) => h.peopleLinks());

  @override
  Future<void> watchAgents({
    required List<String> rules,
    required List<String> users,
  }) => ready.then((h) => h.watchAgents(rules: rules, users: users));
  @override
  Future<String?> pieceState(String fingerprint, {String? update}) =>
      ready.then((h) => h.pieceState(fingerprint: fingerprint, update: update));

  @override
  Future<String?> readDraft({required String roomId}) =>
      ready.then((h) => h.readDraft(roomId: roomId));
  @override
  Future<void> writeDraft({required String roomId, required String data}) =>
      ready.then((h) => h.writeDraft(roomId: roomId, data: data));
  @override
  Future<String?> fetchDraft({required String roomId}) =>
      ready.then((h) => h.fetchDraft(roomId: roomId));
  @override
  Future<bool> identityIsPublished() =>
      ready.then((h) => h.identityIsPublished());
  @override
  Future<ReplyQuote?> quotedMessage({
    required String roomId,
    required String eventId,
  }) => ready.then((h) => h.quotedMessage(roomId: roomId, eventId: eventId));
  @override
  Stream<String?> draftChanges() async* {
    final rust.LoomSession session = await ready;
    final rust.SubscriptionCancellation stop =
        await rust.SubscriptionCancellation.create();
    try {
      yield* session.draftChanges(cancellation: stop);
    } finally {
      unawaited(stop.cancel());
    }
  }

  @override
  Future<MessageSearchPage> searchMessages({
    required List<String> rooms,
    required String term,
    String? nextBatch,
  }) => ready.then(
    (h) => h.searchMessages(roomIds: rooms, term: term, nextBatch: nextBatch),
  );
  @override
  Stream<List<String>> ignoredUsers() async* {
    final rust.LoomSession session = await ready;
    final rust.SubscriptionCancellation stop =
        await rust.SubscriptionCancellation.create();
    try {
      yield* session.ignoredUsers(cancellation: stop);
    } finally {
      unawaited(stop.cancel());
    }
  }

  @override
  Future<void> setIgnored({required String userId, required bool on}) =>
      ready.then((h) => h.setIgnored(userId: userId, on_: on));

  @override
  Future<RoomDetails> roomDetails({required String roomId}) =>
      ready.then((h) => h.roomDetails(roomId: roomId));

  @override
  Future<String?> setRoomName({
    required String roomId,
    required String name,
    required String was,
  }) => ready.then((h) => h.setRoomName(roomId: roomId, name: name, was: was));

  @override
  Future<void> setRoomAvatar({
    required String roomId,
    required List<int> bytes,
  }) => ready.then((h) => h.setRoomAvatar(roomId: roomId, bytes: bytes));

  @override
  Stream<void> roomChanges({required String roomId}) async* {
    final rust.LoomSession session = await ready;
    final rust.SubscriptionCancellation stop =
        await rust.SubscriptionCancellation.create();
    try {
      yield* session.roomChanges(roomId: roomId, cancellation: stop);
    } finally {
      unawaited(stop.cancel());
    }
  }

  @override
  Future<String?> setRoomTopic({
    required String roomId,
    required String topic,
    required String was,
  }) =>
      ready.then((h) => h.setRoomTopic(roomId: roomId, topic: topic, was: was));

  @override
  Future<void> enableEncryption({required String roomId}) =>
      ready.then((h) => h.enableEncryption(roomId: roomId));

  @override
  Future<void> inviteToRoom({required String roomId, required String userId}) =>
      ready.then((h) => h.inviteToRoom(roomId: roomId, userId: userId));

  @override
  Future<void> leaveRoom({required String roomId}) =>
      ready.then((h) => h.leaveRoom(roomId: roomId));

  @override
  Stream<RoomPins> pins({required String roomId}) async* {
    final rust.LoomSession session = await ready;
    final rust.SubscriptionCancellation stop =
        await rust.SubscriptionCancellation.create();
    try {
      yield* session.pins(roomId: roomId, cancellation: stop);
    } finally {
      unawaited(stop.cancel());
    }
  }

  @override
  Future<void> setPinned({
    required String roomId,
    required String eventId,
    required bool on,
  }) =>
      ready.then((h) => h.setPinned(roomId: roomId, eventId: eventId, on_: on));

  @override
  Stream<RoomMove?> roomMove({required String roomId}) async* {
    final rust.LoomSession session = await ready;
    final rust.SubscriptionCancellation stop =
        await rust.SubscriptionCancellation.create();
    try {
      yield* session.roomMove(roomId: roomId, cancellation: stop);
    } finally {
      unawaited(stop.cancel());
    }
  }

  @override
  Stream<PersonPresence?> presence({required String userId}) async* {
    final rust.LoomSession session = await ready;
    final rust.SubscriptionCancellation stop =
        await rust.SubscriptionCancellation.create();
    try {
      yield* session.presence(userId: userId, cancellation: stop);
    } finally {
      unawaited(stop.cancel());
    }
  }

  @override
  Future<String> joinSuccessor({
    required String roomId,
    required String confirmed,
  }) async {
    final rust.LoomSession session = await ready;
    final rust.SuccessorJoin join = await session.joinSuccessor(
      roomId: roomId,
      confirmed: confirmed,
    );
    return switch (join) {
      rust.SuccessorJoin_Joined(:final roomId) => roomId,
      rust.SuccessorJoin_Changed(:final to) => throw SuccessorChanged(to),
    };
  }

  @override
  Future<void> hideForMe({required String roomId, required String itemId}) =>
      ready.then(
        (h) => h.hideForMe(roomId: roomId, itemId: itemId, thread: _thread),
      );
  @override
  Future<void> retry({required String roomId, required String itemId}) =>
      _act(roomId, itemId, const rust.TimelineAction.retry());
  @override
  Future<void> retryReaction({
    required String roomId,
    required String itemId,
    required String key,
  }) => _act(roomId, itemId, rust.TimelineAction.retryReaction(key: key));
  @override
  Future<void> sendMedia({
    required String roomId,
    required List<int> bytes,
    required String filename,
    required String mimetype,
    String? caption,
    int? width,
    int? height,
    int? durationMs,
    List<double>? waveform,
    MediaThumbnail? thumbnail,
    String? replyTo,
  }) async {
    try {
      await _inTurn(
        roomId,
        (h) => h.sendMedia(
          roomId: roomId,
          bytes: Uint8List.fromList(bytes),
          filename: filename,
          mimetype: mimetype,
          caption: caption,
          width: width,
          height: height,
          durationMs: durationMs == null ? null : BigInt.from(durationMs),
          waveform: waveform == null ? null : Float32List.fromList(waveform),
          thumbnail: thumbnail,
          replyTo: replyTo,
          thread: _thread,
        ),
      );
    } on Object catch (e, stack) {
      // The composer shows only "Attachment not sent." (#322).
      consoleError(
        "Attachment not sent: $filename ($mimetype, ${bytes.length} bytes)\n"
        "$e\n$stack",
      );
      rethrow;
    }
  }

  @override
  Future<LinkPreview?> linkPreview({
    required http.Client client,
    required String url,
    String? shown,
  }) async {
    final Uri? base = previewService;
    if (base == null) return null;
    return await fetchLinkPreview(client, base, url, shown: shown);
  }

  @override
  Future<List<int>> mediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) async {
    final rust.LoomSession session = await ready;
    if (cancellation?.isCompleted ?? false) {
      throw StateError("media load cancelled");
    }
    final rust.MediaCancellation signal = await rust.MediaCancellation.create();
    unawaited(cancellation?.future.then((_) => signal.cancel()));
    return await session.mediaBytes(
      source: source,
      width: width,
      height: height,
      cancellation: signal,
    );
  }

  /// Registers this device's UnifiedPush endpoint as a Matrix HTTP pusher;
  /// a null gateway removes it.
  Future<void> setPusher({required String pushkey, String? gateway}) async =>
      await (await ready).setPusher(
        appId: "dev.petalnet.loom",
        pushkey: pushkey,
        gateway: gateway,
        deviceName: kIsWeb ? "Loom (web)" : "Loom",
      );

  /// Messages to notify about while the app is open (#95). The core
  /// subscribes once per session; every listener shares it.
  @override
  late final Stream<rust.InAppNotice> notices = (() async* {
    yield* (await ready).notifications();
  })().asBroadcastStream();

  Future<rust.PushPreview> resolveNotification({
    required String roomId,
    required String eventId,
  }) async {
    final rust.LoomSession h = await ready;
    return await h.resolveNotification(roomId: roomId, eventId: eventId);
  }
}

/// [list] after an edit from the core, which sends only the span that changed.
List<T> _edited<T>(List<T> list, int start, int remove, List<T> insert) {
  // take and skip silently truncate an out-of-range span. Once a delta is
  // missing the indices are meaningless until the next full snapshot.
  if (start < 0 ||
      remove < 0 ||
      start > list.length ||
      remove > list.length - start) {
    throw const FormatException("Edit is outside the current snapshot");
  }
  return [...list.take(start), ...insert, ...list.skip(start + remove)];
}
