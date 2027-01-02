import "dart:async";
import "dart:typed_data";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        defaultTargetPlatform,
        kIsWeb;
import "package:go_router/go_router.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

import "../../../app/theme.dart";
import "../../../components/confirm_dialog.dart";
import "../../../components/loom_dialog.dart";
import "../../../components/network_mark.dart";
import "../../../components/photo.dart";
import "../../../components/pick_photo.dart";
import "../../../components/settings_rows.dart";
import "../../../shared/storage.dart";
import "../../composer/application/room_drafts.dart";
import "../../composer/application/scheduled.dart";
import "../../conversation/application/offline.dart";
import "../../inbox/data/room_list.dart" show roomCacheKey;
import "../../media/application/media.dart" show ownAvatarProvider;
import "../../media/data/link_preview_cache.dart" show isLinkPreviewKey;
import "../../media/data/media_drafts.dart";
import "../../networks/registry.dart" show networkRegistryProvider;
import "../../openbubbles/application/network.dart";
import "../../openbubbles/presentation/local_page.dart";
import "../../people/application/address_book.dart";
import "../../push/application/matrix_delivery.dart";
import "../../push/application/push.dart";
import "../../session/application/account.dart";
import "../../session/application/sync.dart";
import "../../session/data/live_session.dart";
import "../../session/data/mobile_data.dart";
import "../../session/data/purge.dart"
    if (dart.library.js_interop) "../../session/data/purge_web.dart";
import "../../session/domain/session.dart";
import "../../transcripts/application/transcripts.dart";
import "../../verification/application/e2ee_status.dart";
import "../application/account_service.dart";
import "../application/control.dart";
import "account_sessions.dart";

bool isAccountCache(String key, String user) =>
    key == "cache.${roomCacheKey(user)}" ||
    key == "cache.rooms.$user" ||
    key == "cache.people.$user" ||
    key == "cache.reads.$user" ||
    (key.startsWith("cache.") &&
        isLinkPreviewKey(key.substring("cache.".length), user)) ||
    key == "cache.address.v1.$user" ||
    key == "cache.profiles.v1.$user" ||
    key.startsWith("cache.timeline.$user.!") ||
    isAccountDraft(key, user);

/// What the one sign-out confirmation says. Signing out is a full log out of
/// Loom on this device, so it names everything that goes: [apple] where
/// iMessage runs on this phone. Text drafts travel with the account (#413),
/// so [signOutLoss] counts only what hasn't reached it. iMessage drafts are
/// not counted there, so this names them.
String signOutNote({required bool apple, bool ended = false}) => [
  "You’ll be signed out of everything in Loom on this device${apple ? ", including iMessage on this phone and its drafts" : ""}. Chats, keys and anything unsent that’s saved here are removed.",
  "Make sure you can recover your encrypted history first.",
  if (ended) "Your server has ended this session. This device may still be listed there.",
].join("\n\n");

/// The drafts signing out would lose, or null for none: [text] drafts that
/// couldn't sync, [unchecked] ones the account may no longer have, and [media]
/// drafts, which stay on the device.
String? signOutLoss({
  required int text,
  required int? media,
  int unchecked = 0,
}) => text > 0 || unchecked > 0 || media != 0
    ? [
        if (text > 0) "Text drafts not synced yet: $text",
        if (unchecked > 0) "Text drafts that couldn’t be checked: $unchecked",
        if (media != 0) "Media drafts: ${media ?? "unknown"}",
      ].join("\n")
    : null;

/// How the header's one sync indicator reads.
enum _Sync { synced, syncing, offline, reconnecting, attention }

/// The login's own connection, by the rules its chats go by.
NetworkConnection _matrixConnection(WidgetRef ref, LoomSession session) =>
    ref.watch(
      connectionProvider(
        session,
        ref
            .watch(networkRegistryProvider(session))
            .adapters
            .firstWhere((a) => !a.deviceOnly),
      ),
    );

String _matrixSync(AsyncValue<String> sync, NetworkConnection connection) =>
    sync.hasError
    ? "Check connection"
    : connection.offline
    ? (connection.reconnecting ? "Reconnecting" : "Offline")
    : switch (sync.value) {
        "synced" => "Synced",
        staleKeys || signedOut => "Stopped · sign out and back in",
        _ => "Connecting",
      };

/// The one indicator answers for everything its detail sheet lists: Matrix
/// messages, contacts and, where it runs, iMessage. Anything stuck outranks
/// having no connection, which outranks anything still moving. [saving] is a
/// profile change on its way to the account; merely loading this page is not
/// syncing.
_Sync _overall(
  AsyncValue<String> sync,
  NetworkConnection connection,
  AddressBook? contacts,
  OpenBubblesNetwork? local, {
  required bool saving,
}) {
  if (sync.hasError ||
      syncEnded(sync.value) ||
      (contacts != null &&
          (contacts.locked || contacts.status == "Verify device to sync")) ||
      // iMessage that was never set up, or was stopped, is not a fault.
      (local != null &&
          (local.error != null ||
              (!local.connected && local.stage != "stopped")))) {
    return _Sync.attention;
  }
  if (connection.offline) {
    return connection.reconnecting ? _Sync.reconnecting : _Sync.offline;
  }
  return sync.value == "synced" &&
          !saving &&
          !(contacts != null &&
              (contacts.pending || contacts.status == "Pending"))
      ? _Sync.synced
      : _Sync.syncing;
}

String _appleSync(OpenBubblesNetwork local) =>
    local.error ??
    (local.connected
        ? "Connected"
        : local.stage == "stopped"
        ? "Not connected"
        : "Finish setting up");

/// The account page: who you are and the accounts your chats come through.
/// What syncs sits behind the header's sync indicator, and what protects the
/// account is on the Security page (#418).
class AccountDevices extends ConsumerStatefulWidget {
  const new({this.service, super.key});

  /// The account's profile and sign-out. Left out, a signed-in session
  /// supplies its own and the offline preview has none.
  final AccountService? service;

  @override
  ConsumerState<AccountDevices> createState() => _Devices();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<AccountService?>("service", service));
  }
}

class _Devices extends ConsumerState<AccountDevices> {
  /// The account this page opened on. Signing out waits on several steps, and
  /// the page may be gone before the last one, so it holds the session itself.
  late final LoomSession _session = ref.read(currentSessionProvider);
  LiveSession get _live => _session as LiveSession;
  late final AccountService? _service =
      widget.service ?? ref.read(accountServiceProvider(_session));
  final _name = TextEditingController();
  AccountRow? _profile;
  bool _profileFailed = false;
  bool _busy = false;
  int _saving = 0;
  bool _editing = false;
  bool _remoteDone = false;
  bool _signingOut = false;
  // The Matrix data is gone and only the iMessage erase is outstanding.
  bool _appleLeft = false;
  String? _info;

  @override
  void initState() {
    super.initState();
    unawaited(refresh());
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    if (_busy || _remoteDone) return;
    setState(() {
      _busy = true;
      _info = null;
    });
    await reload();
    if (mounted) setState(() => _busy = false);
  }

  /// Counts the profile changes on their way to the account, which the sync
  /// indicator spins for. Waiting on a dialog is not work, and neither is
  /// loading this page.
  Future<T> _work<T>(Future<T> Function() request) async {
    _saving++;
    if (mounted) setState(() {});
    try {
      return await request();
    } finally {
      _saving--;
      if (mounted) setState(() {});
    }
  }

  Future<void> reload() async {
    final AccountService? service = _service;
    if (service == null) return;
    try {
      _profile = await service.profile();
      _profileFailed = false;
    } on Object {
      _profileFailed = true;
    }
  }

  Future<void> run(Future<void> Function() fn) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _info = null;
    });
    try {
      await fn();
    } on Object {
      _info = _appleLeft
          ? "Your Matrix account is signed out and its data is off this device, but iMessage is still on this phone. Finish signing out before you sign in again."
          : _remoteDone
          ? "You’re signed out, but some data is still on this device. Finish signing out before you sign in again."
          : "Couldn’t confirm the change. Try again.";
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void editName() => setState(() {
    _name.text = _profile?["name"] as String? ?? "";
    _editing = true;
  });

  Future<void> saveName() async {
    final String value = _name.text.trim();
    final String current = _profile?["name"] as String? ?? "";
    setState(() => _editing = false);
    if (value.isEmpty || value == current) return;
    await run(() async {
      await _work(() => _service!.setName(value));
      await reload();
    });
  }

  Future<void> avatar() => run(() async {
    // The new photo is for every page, also once this one is closed.
    final ProviderContainer app = ProviderScope.containerOf(
      context,
      listen: false,
    );
    final (:Uint8List? bytes, :String? wrong) = await context.pickPhoto(
      note: "People you chat with on Matrix can see it.",
    );
    if (wrong != null) _info = wrong;
    if (bytes == null) return;
    await _work(() => _service!.setPhoto(bytes));
    app.invalidate(ownAvatarProvider(_session));
    await reload();
  });

  Future<void> logout() => run(() async {
    final String user = _session.userId();
    final SharedPreferences? prefs = ref.read(deviceSettingsProvider);
    final Map<String, String>? opened = ref.read(cacheSealProvider)?.opened;
    final Account owner = ref.read(accountProvider.notifier);
    final LoomSession login = _session;
    final bool apple = ref.read(localIMessageProvider);
    final OpenBubblesNetwork local = ref.read(openBubblesProvider);
    final GoRouter? router = GoRouter.maybeOf(context);
    final NavigatorState nav = Navigator.of(context);
    // An account with nothing stored for it on this device (the offline
    // preview's) has nothing to review or clear: it only ends.
    if (!login.storesOnDevice) {
      owner.signedOut(login);
      if (nav.mounted) nav.popUntil((route) => route.isFirst);
      router?.go("/");
      return;
    }
    if (!_remoteDone) {
      // Asked now, for the confirmation to show; nothing waits for it.
      ref.invalidate(e2eeStatusProvider(login));
      final AddressBook book = ref.read(addressBookProvider(login));
      if (book.pending) {
        if (!await context.confirm(
          title: "Wait for contacts to sync?",
          action: "Continue",
          note: "Cancel to stay signed in and let them finish. Signing out now discards unsynced contacts and pins.",
        )) {
          return;
        }
      }
      // Drafts travel with the account. Send any that haven't gone yet or
      // that it no longer has, so the confirmation only counts what could
      // really be lost.
      final drafts = RoomDrafts(prefs, user, login);
      final (:int unsynced, :int unchecked) = await drafts.settle(
        login,
        const Duration(seconds: 5),
      );
      int? media;
      try {
        media = await MediaDrafts.count();
      } on Object {
        media = null;
      }
      if (!mounted ||
          !await context.confirm(
            title: "Sign out of Loom?",
            action: "Sign out",
            icon: Symbols.logout_rounded,
            subject: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              // What would be lost comes first: on a short screen the rest
              // may have to be scrolled to.
              children: [
                if (signOutLoss(
                      text: unsynced,
                      unchecked: unchecked,
                      media: media,
                    )
                    case final loss?)
                  Text(loss),
                _Recoverable(login),
                Text(user),
              ],
            ),
            note: signOutNote(
              apple: apple,
              ended: ref.read(syncStatusProvider(login)).value == signedOut,
            ),
          )) {
        return;
      }
      try {
        if (!mounted) return;
        setState(() => _signingOut = true);
        await _service!.signOut();
        _remoteDone = true;
      } on Object {
        _signingOut = false;
        if (_session is LiveSession) {
          recoverMatrixDelivery(_live);
          if (mounted && pushSupported) ref.invalidate(scheduledProvider(_live));
        }
        _info = "The server hasn’t confirmed sign-out. Check your connection and retry.";
        return;
      }
    }
    _appleLeft = false;
    await clearAccountPush();
    RoomDrafts.end(login);
    // The Matrix account's data goes first and on its own, so nothing that
    // happens to iMessage below can leave its keys and chats on the device.
    await MediaDrafts.discardAll();
    await ref.read(transcriptsProvider)?.clear();
    await purgeSettings(user);
    opened?.removeWhere((key, _) => isAccountCache(key, user));
    if (prefs != null) {
      for (final String key in prefs.getKeys().where(
        (k) => isAccountCache(k, user),
      )) {
        if (!await prefs.remove(key)) {
          throw StateError("Could not clear local cache");
        }
      }
    }
    // Its chats go with the account's, whose rooms they are.
    local.detachAll();
    await purgeStore(await _service!.savedAs());
    // One sign-out covers every account chats come through. iMessage has no
    // server step: its login and messages only exist on this phone. Until
    // that is confirmed this page stays, so the next login can't inherit it.
    if (apple) {
      _appleLeft = true;
      await local.signOut();
      _appleLeft = false;
    }
    owner.signedOut(login);
    if (nav.mounted) nav.popUntil((route) => route.isFirst);
    router?.go("/");
    finishLogout();
  });

  Future<void> syncDetails() {
    Widget details(BuildContext _) => _SyncDetails(live: _service != null);
    return context.canHover
        ? showLoomDialog<void>(context: context, builder: details)
        : showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            showDragHandle: true,
            builder: details,
          );
  }

  Widget syncIndicator(_Sync state) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final (String label, Color ink) = switch (state) {
      _Sync.synced => ("Synced", colors.onSecondaryContainer),
      _Sync.syncing => ("Syncing…", colors.onSecondaryContainer),
      _Sync.offline => ("Offline", colors.onSecondaryContainer),
      _Sync.reconnecting => ("Reconnecting…", colors.onSecondaryContainer),
      _Sync.attention => ("Needs attention", colors.onErrorContainer),
    };
    return Semantics(
      button: true,
      label: "Sync details",
      child: Material(
        color: state == _Sync.attention
            ? colors.errorContainer
            : colors.secondaryContainer,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: syncDetails,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              // The pill resizes with its label while icon and text
              // cross-fade, so nothing jumps between states.
              child: AnimatedSize(
                duration: context.motion,
                curve: Curves.fastOutSlowIn,
                child: AnimatedSwitcher(
                  duration: context.motion,
                  child: Row(
                    key: ValueKey(state),
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: [
                      SizedBox.square(
                        dimension: 18,
                        child: switch (state) {
                          _Sync.synced => Icon(
                            Symbols.check_circle_rounded,
                            size: 18,
                            color: ink,
                          ),
                          _Sync.syncing ||
                          _Sync.reconnecting => CircularProgressIndicator(
                            strokeWidth: 2,
                            color: ink,
                          ),
                          _Sync.offline => Icon(
                            Symbols.cloud_off_rounded,
                            size: 18,
                            color: ink,
                          ),
                          _Sync.attention => Icon(
                            Symbols.sync_problem_rounded,
                            size: 18,
                            color: ink,
                          ),
                        },
                      ),
                      Text(
                        label,
                        style: Theme.of(context).textTheme.labelLarge
                            ?.copyWith(color: ink),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget header(_Sync state) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final bool editable = _service != null && !_remoteDone;
    final TextStyle? title = theme.textTheme.headlineSmall?.copyWith(
      color: colors.onSurface,
      fontWeight: FontWeight.w600,
    );
    final name = _profile?["name"] as String?;
    const photo = AccountPhoto(size: 96);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
          child: Column(
            children: [
              if (!editable)
                photo
              else
                Tooltip(
                  message: "Change profile photo",
                  child: Semantics(
                    button: true,
                    label: "Change profile photo",
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        InkWell(
                          customBorder: const CircleBorder(),
                          onTap: _busy ? null : avatar,
                          child: photo,
                        ),
                        Positioned(
                          right: -2,
                          bottom: -2,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: colors.primary,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: colors.surface,
                                  width: 3,
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(6),
                                child: Icon(
                                  Symbols.photo_camera_rounded,
                                  size: 16,
                                  color: colors.onPrimary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              // One fixed slot for the name and its editor, so starting or
              // ending an edit moves nothing below it.
              SizedBox(
                height: 56,
                child: Center(
                  child: !editable
                      ? Text(_session.userId(), style: title)
                      : _editing
                      ? ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 360),
                          child: TextField(
                            controller: _name,
                            autofocus: true,
                            textAlign: TextAlign.center,
                            textCapitalization: TextCapitalization.words,
                            textInputAction: TextInputAction.done,
                            style: title,
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: "Your name",
                              prefixIcon: IconButton(
                                tooltip: "Cancel",
                                onPressed: () =>
                                    setState(() => _editing = false),
                                icon: const Icon(Symbols.close_rounded),
                              ),
                              suffixIcon: IconButton(
                                tooltip: "Save name",
                                onPressed: saveName,
                                icon: const Icon(Symbols.check_rounded),
                              ),
                            ),
                            onSubmitted: (_) => saveName(),
                          ),
                        )
                      : Tooltip(
                          message: "Edit name",
                          child: InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: _busy ? null : editName,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                spacing: 8,
                                children: [
                                  Flexible(
                                    child: Text(
                                      name ??
                                          (_profileFailed
                                              ? "Couldn’t load your name"
                                              : _profile == null
                                              ? ""
                                              : "Add your name"),
                                      style: title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  Icon(
                                    Symbols.edit_rounded,
                                    size: 18,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                ),
              ),
              if (editable)
                Text(
                  _session.userId(),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (!_remoteDone) syncIndicator(state),
                  // Every account can be left, the offline preview's too:
                  // with nothing kept on the device, it only ends.
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: colors.error,
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: _busy ? null : logout,
                    icon: const Icon(Symbols.logout_rounded, size: 18),
                    label: Text(
                      _remoteDone ? "Finish signing out" : "Sign out",
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Under way from when the page opens, so that signing out has it to show.
    ref.listen(e2eeStatusProvider(_session), (_, _) {});
    final ColorScheme colors = Theme.of(context).colorScheme;
    final AsyncValue<String> sync = ref.watch(syncStatusProvider(_session));
    final NetworkConnection connection = _matrixConnection(ref, _session);
    final real = _service != null;
    final AddressBook? contacts = real
        ? ref.watch(addressBookProvider(_session))
        : null;
    final bool apple = ref.watch(localIMessageProvider);
    final OpenBubblesNetwork? local = apple
        ? ref.watch(openBubblesProvider)
        : null;
    final server = _profile?["server"] as String?;
    return PopScope(
      canPop: !_signingOut && !_remoteDone,
      child: Scaffold(
        appBar: AppBar(title: const Text("Account & devices")),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              ListenableBuilder(
                listenable: Listenable.merge([local]),
                builder: (context, _) => header(
                  _overall(
                    sync,
                    connection,
                    contacts,
                    local,
                    saving: _saving > 0,
                  ),
                ),
              ),
              if (_info case final String message)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
                  child: Text(
                    message,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),
                ),
              if (!_remoteDone) ...[
                SettingsGroup("Connected through", [
                  SettingsRow(
                    "Matrix",
                    leading: const Mark(Network.matrix, size: 36),
                    detail: [
                      ?server,
                      _matrixSync(sync, connection),
                    ].join(" · "),
                  ),
                  if (apple)
                    ListenableBuilder(
                      listenable: ref.watch(openBubblesProvider),
                      builder: (context, _) => SettingsRow(
                        "iMessage",
                        leading: const Mark(Network.imessage, size: 36),
                        detail:
                            "On this phone · ${_appleSync(ref.read(openBubblesProvider))}",
                        onTap: () =>
                            context.openPage<void>(const LocalIMessagePage()),
                      ),
                    ),
                ]),
                if (real &&
                    !kIsWeb &&
                    defaultTargetPlatform == TargetPlatform.android)
                  const SettingsGroup("Connection", [_MobileDataSwitch()]),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Whether the encrypted history can be had again after signing out, as far
/// as it is known: the confirmation is never held up for it.
class _Recoverable extends ConsumerWidget {
  const new(this.session);
  final LoomSession session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<E2eeStatus> status = ref.watch(
      e2eeStatusProvider(session),
    );
    // What is missing from the backup gets its chance while this is open.
    final KeyUpload upload = ref.watch(keyUploadProvider(session)).latest;
    return Text(
      status.isLoading
          ? "Checking key backup and recovery…"
          : switch (status.latest) {
              final E2eeStatus it? => [
                it.words(upload),
                ?it.signOutRisk(upload),
              ].join("\n"),
              null =>
                "Couldn’t check key backup and recovery\n${E2eeWords.riskNow}",
            },
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<LoomSession>("session", session));
  }
}

/// What the sync indicator opens: each thing that syncs, with its own state.
/// Contacts can be nudged from here, or unlocked with the recovery key.
class _SyncDetails extends ConsumerStatefulWidget {
  const new({required this.live});

  /// False in the offline preview, which has no contacts to sync.
  final bool live;

  @override
  ConsumerState<_SyncDetails> createState() => _SyncDetailsState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<bool>("live", live));
  }
}

class _SyncDetailsState extends ConsumerState<_SyncDetails> {
  bool _busy = false;
  String? _info;

  Future<void> _run(Future<void> Function() fn) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _info = null;
    });
    try {
      await fn();
    } on Object {
      _info = "That didn’t finish. Try again.";
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _contacts(AddressBook contacts) => _run(() async {
    await contacts.sync();
    if (!contacts.locked || !mounted) return;
    final String? key = await askText(
      context,
      title: "Unlock encrypted contacts",
      label: "Recovery key",
      action: "Unlock",
      secret: true,
    );
    if (key != null) await contacts.sync(recoveryKey: key);
  });

  Future<void> _import(AddressBook contacts) => _run(() async {
    if (!await context.confirm(
      title: "Import phone contacts?",
      action: "Import",
      destructive: false,
      note: "Loom will keep importing changes and share contact details with your other devices using end-to-end encryption.",
    )) {
      return;
    }
    await contacts.importPhone();
    _info = "Phone contacts imported.";
  });

  @override
  Widget build(BuildContext context) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final ThemeData theme = Theme.of(context);
    final AsyncValue<String> sync = ref.watch(syncStatusProvider(session));
    final NetworkConnection connection = _matrixConnection(ref, session);
    final AddressBook? contacts = widget.live
        ? ref.watch(addressBookProvider(session))
        : null;
    final bool apple = ref.watch(localIMessageProvider);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              header: true,
              child: Text("Sync", style: theme.textTheme.titleLarge),
            ),
            SettingsGroup(null, [
              SettingsRow("Messages", detail: _matrixSync(sync, connection)),
              if (contacts != null) ...[
                SettingsRow(
                  "Contacts",
                  detail: _busy ? "Working…" : contacts.status,
                  onTap: _busy ? null : () => _contacts(contacts),
                ),
                if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
                  SettingsRow(
                    "Import phone contacts",
                    detail: "Copy names, photos, numbers and emails into Loom. Changes in Loom stay separate from your phone book.",
                    onTap: _busy ? null : () => _import(contacts),
                  ),
              ],
              if (apple)
                ListenableBuilder(
                  listenable: ref.watch(openBubblesProvider),
                  builder: (context, _) => SettingsRow(
                    "iMessage",
                    detail: _appleSync(ref.read(openBubblesProvider)),
                  ),
                ),
            ]),
            if (_info case final String message)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
                child: Text(message, textAlign: TextAlign.center),
              ),
          ],
        ),
      ),
    );
  }
}

class _MobileDataSwitch extends StatefulWidget {
  const new();

  @override
  State<_MobileDataSwitch> createState() => _MobileDataSwitchState();
}

class _MobileDataSwitchState extends State<_MobileDataSwitch> {
  bool? _enabled;
  bool _busy = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_update());
  }

  Future<void> _update([bool? enabled]) async {
    if (!_busy) setState(() => _busy = true);
    final bool? value = await mobileFallback(enabled);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _failed = value == null;
      _enabled = value ?? _enabled;
    });
  }

  @override
  Widget build(BuildContext context) => SettingsRow(
    "Use mobile data if Wi-Fi fails",
    detail: _failed ? "Couldn’t check this setting. Try again." : "If Wi-Fi can’t reach Matrix, Loom can use mobile data, including for media. Data charges may apply.",
    failed: _failed,
    value: _enabled ?? false,
    onChanged: _busy ? null : _update,
  );
}
