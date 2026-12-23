import "dart:async";
import "dart:convert";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        defaultTargetPlatform,
        kIsWeb;
import "package:flutter/services.dart" show Uint8List;
import "package:go_router/go_router.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:image_picker/image_picker.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/photo.dart";
import "../../../components/settings_rows.dart";
import "../../../shared/storage.dart";
import "../../media/data/media_drafts.dart";
import "../../people/application/address_book.dart";
import "../../push/application/matrix_delivery.dart";
import "../../push/application/push.dart";
import "../../push/presentation/notification_settings.dart";
import "../../session/application/account.dart";
import "../../session/application/sync.dart";
import "../../session/data/live_session.dart";
import "../../session/data/purge.dart"
    if (dart.library.js_interop) "../../session/data/purge_web.dart";
import "../../session/domain/session.dart";
import "../../transcripts/application/transcripts.dart";
import "../../verification/presentation/verification_page.dart";
import "../application/control.dart";

typedef _Row = Map<String, Object?>;

bool isAccountCache(String key, String user) =>
    key == "cache.rooms.$user" ||
    key == "cache.people.$user" ||
    key == "cache.address.v1.$user" ||
    key == "cache.profiles.v1.$user" ||
    key.startsWith("cache.timeline.$user.!") ||
    isAccountDraft(key, user);

bool isAccountDraft(String key, String user) =>
    key.startsWith("draft.[${jsonEncode(user)},");

class AccountDevices extends ConsumerStatefulWidget {
  const new({required this.session, super.key});
  final LoomSession session;

  @override
  ConsumerState<AccountDevices> createState() => _Devices();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<LoomSession>("session", session));
  }
}

class _Devices extends ConsumerState<AccountDevices> {
  LoomSession get _session => widget.session;
  LiveSession get _live => _session as LiveSession;
  _Row? _profile;
  List<_Row>? _devices;
  E2eeStatus? _trust;
  bool _profileFailed = false;
  bool _devicesFailed = false;
  bool _trustFailed = false;
  bool _busy = false;
  bool _remoteDone = false;
  bool _signingOut = false;
  String? _info;

  @override
  void initState() {
    super.initState();
    unawaited(refresh());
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

  Future<void> reload() async {
    final source = _session;
    await Future.wait([
      () async {
        try {
          _trust = await source.e2EeStatus();
          _trustFailed = false;
        } on Object {
          _trustFailed = true;
        }
      }(),
      if (source is LiveSession) ...[
        () async {
          try {
            _profile =
                jsonDecode(await (await source.ready).accountProfile()) as _Row;
            _profileFailed = false;
          } on Object {
            _profileFailed = true;
          }
        }(),
        () async {
          try {
            _devices = (jsonDecode(
              await (await source.ready).accountDevices(),
            ) as List<Object?>).cast<_Row>();
            _devicesFailed = false;
          } on Object {
            _devicesFailed = true;
          }
        }(),
      ],
    ]);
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
      _info = _remoteDone
          ? "Signed out on the server. Local cleanup failed. Retry before signing in again."
          : "Couldn’t confirm the change. Refresh and try again.";
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> confirm(
    String title,
    String body,
    String action, {
    Widget? image,
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [?image, Text(body)],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text("Cancel"),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<String?> input(
    String title,
    String initial, {
    bool secret = false,
    String? label,
  }) {
    var value = initial;
    return showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: TextFormField(
            initialValue: initial,
            autofocus: true,
            obscureText: secret,
            enableSuggestions: !secret,
            autocorrect: !secret,
            decoration: InputDecoration(
              labelText: label ?? (secret ? "Matrix password" : "Name"),
            ),
            onChanged: (v) => value = v,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text("Cancel"),
          ),
          FilledButton(
            onPressed: () {
              if (value.trim().isNotEmpty) {
                Navigator.pop(c, secret ? value : value.trim());
              }
            },
            child: Text(secret ? "Authenticate" : "Continue"),
          ),
        ],
      ),
    );
  }

  Future<void> rename([_Row? device]) => run(() async {
    final current = (device ?? _profile)?["name"] as String? ?? "";
    final value = await input(
      device == null ? "Display name" : "Rename device",
      current,
    );
    if (value == null || value == current || !mounted) return;
    if (device == null) {
      if (!await confirm(
        "Change Matrix profile?",
        "Other people may see your new name “$value”.",
        "Save",
      )) {
        return;
      }
      await (await _live.ready).updateDisplayName(name: value);
    } else {
      await (await _live.ready).renameSession(
        id: device["id"]! as String,
        name: value,
      );
    }
    await reload();
  });

  Future<void> avatar() => run(() async {
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1024,
      maxHeight: 1024,
    );
    if (file == null || !mounted) return;
    if (await file.length() > 5 * 1024 * 1024) {
      _info = "Choose a JPEG or PNG up to 5 MiB.";
      return;
    }
    final Uint8List bytes = await file.readAsBytes();
    if (!mounted) return;
    if (bytes.length < 8 ||
        !(bytes[0] == 0xff && bytes[1] == 0xd8 ||
            bytes[0] == 0x89 && bytes[1] == 0x50)) {
      _info = "Choose a JPEG or PNG image.";
      return;
    }
    final preview = MemoryImage(bytes);
    var valid = true;
    await precacheImage(preview, context, onError: (_, _) => valid = false);
    if (!valid) {
      _info = "Couldn’t preview that image.";
      return;
    }
    if (!mounted ||
        !await confirm(
          "Change profile photo?",
          "Others may see your new Matrix photo.",
          "Upload",
          image: Padding(
            padding: const EdgeInsets.all(12),
            child: CircleAvatar(radius: 52, backgroundImage: preview),
          ),
        )) {
      return;
    }
    await (await _live.ready).updateAvatar(bytes: bytes);
    AccountPhoto.refresh(_session);
    await reload();
  });

  Future<void> revoke(_Row row) => run(() async {
    final id = row["id"]! as String;
    if (row["current"] != false ||
        !await confirm(
          "Sign out another device?",
          "${row["name"] ?? "Unnamed device"}\n$id\n\nThis ends that session for ${_session.userId()}.",
          "Revoke",
        )) {
      return;
    }
    final api = await _live.ready;
    String? challenge;
    String? password;
    var dummy = false;
    for (var attempt = 0; attempt < 3; attempt++) {
      final result = jsonDecode(
        await api.revokeSession(
          id: id,
          session: challenge,
          password: password,
          dummy: dummy,
        ),
      ) as _Row;
      if (!mounted) return;
      challenge = result["session"] as String?;
      switch (result["stage"]) {
        case "done":
          await reload();
          _info = _devicesFailed || _devices!.any((d) => d["id"] == id)
              ? "Removal requested. Refresh to confirm."
              : "Session removed.";
          return;
        case "m.login.password":
          password = await input(
            "Confirm ${_session.userId()}",
            "",
            secret: true,
          );
          if (password == null) return;
          dummy = false;
        case "m.login.dummy":
          password = null;
          dummy = true;
        default:
          _info = "Your server requires another sign-in method. Manage this session in your account portal.";
          return;
      }
    }
    _info = "Authentication wasn’t confirmed. Try again.";
  });

  Future<void> logout() => run(() async {
    final user = _session.userId();
    final prefs = ref.read(deviceSettingsProvider);
    final opened = ref.read(cacheSealProvider)?.opened;
    final owner = ref.read(accountProvider.notifier);
    final login = _session;
    final router = GoRouter.maybeOf(context);
    final nav = Navigator.of(context);
    // An account without a server or anything stored for it on this device
    // (the offline preview's) has nothing to review or clear: it only ends.
    if (login is! LiveSession) {
      owner.signedOut(login);
      if (nav.mounted) nav.popUntil((route) => route.isFirst);
      router?.go("/");
      return;
    }
    if (!_remoteDone) {
      final book = ref.read(addressBookProvider(login));
      if (book.pending) {
        if (!await confirm(
          "Wait for contact sync?",
          "Cancel to stay signed in and finish syncing. Signing out discards unsynced contacts and pins.",
          "Continue signing out",
        )) {
          return;
        }
      }
      final text =
          prefs?.getKeys().where((k) => isAccountDraft(k, user)).length ?? 0;
      int? media;
      try {
        media = await MediaDrafts.count();
      } on Object {
        media = null;
      }
      if (!mounted ||
          !await confirm(
            "Sign out here?",
            "$user\n\nThis clears this login’s Matrix cache, keys, pending work and unsent drafts on this device. Make sure you can recover encrypted history.\n\nText drafts: $text\nMedia drafts: ${media ?? "unknown"}\n\nLocal iMessage history and its engine stay on this phone.",
            "Discard drafts and sign out",
          )) {
        return;
      }
      try {
        if (!mounted) return;
        setState(() => _signingOut = true);
        try {
          await stopMatrixDelivery(signingOut: _live);
        } on Object {
          // Never strand a user in a session. The service also checks scope.
        }
        await (await _live.ready).logoutHere();
        _remoteDone = true;
      } on Object {
        _signingOut = false;
        recoverMatrixDelivery(_live);
        _info = "The server hasn’t confirmed sign-out. Check your connection and retry.";
        return;
      }
    }
    await clearAccountPush();
    await MediaDrafts.discardAll();
    await ref.read(transcriptsProvider)?.clear();
    await purgeSettings(user);
    opened?.removeWhere((key, _) => isAccountCache(key, user));
    if (prefs != null) {
      for (final key in prefs.getKeys().where((k) => isAccountCache(k, user))) {
        if (!await prefs.remove(key)) {
          throw StateError("Could not clear local cache");
        }
      }
    }
    await purgeStore(user);
    owner.signedOut(login);
    if (nav.mounted) nav.popUntil((route) => route.isFirst);
    router?.go("/");
    finishLogout();
  });

  Widget device(_Row row) {
    final id = row["id"]! as String;
    final current = row["current"] == true;
    final seen = row["seen"] as int?;
    final activity = seen == null
        ? "Last activity unknown"
        : DateTime.fromMillisecondsSinceEpoch(seen).toString().split(".").first;
    return Column(
      children: [
        SettingsRow(
          "${row["name"] ?? "Unnamed device"}${current ? " · This device" : ""}",
          detail: "$id\n$activity",
        ),
        Wrap(
          children: [
            TextButton(
              onPressed: _busy ? null : () => rename(row),
              child: const Text("Rename"),
            ),
            if (!current)
              TextButton(
                onPressed: _busy ? null : () => revoke(row),
                child: const Text("Revoke"),
              ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final sync = ref.watch(syncStatusProvider(_session));
    final real = _session is LiveSession;
    final contacts = real ? ref.watch(addressBookProvider(_session)) : null;
    return PopScope(
      canPop: !_signingOut && !_remoteDone,
      child: Scaffold(
        appBar: AppBar(
          title: const Text("Account & devices"),
          actions: [
            IconButton(
              onPressed: _busy || _remoteDone ? null : refresh,
              icon: const Icon(Symbols.refresh_rounded),
              tooltip: "Refresh",
            ),
          ],
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              if (_busy) const LinearProgressIndicator(),
              if (_info case final String message)
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(message),
                ),
              if (!_remoteDone) ...[
                if (contacts != null)
                  SettingsGroup("Contacts", [
                    SettingsRow(
                      "Sync now",
                      detail: contacts.status,
                      onTap: _busy
                          ? null
                          : () => run(() async {
                              await contacts.sync();
                              if (contacts.locked && mounted) {
                                final key = await input(
                                  "Unlock encrypted contacts",
                                  "",
                                  secret: true,
                                  label: "Recovery key",
                                );
                                if (key != null) {
                                  await contacts.sync(recoveryKey: key);
                                }
                              }
                            }),
                    ),
                    if (!kIsWeb &&
                        defaultTargetPlatform == TargetPlatform.android)
                      SettingsRow(
                        "Import phone contacts",
                        detail: "Copy names, photos, numbers and emails into Loom. Changes in Loom stay separate from your phone book.",
                        onTap: _busy
                            ? null
                            : () => run(() async {
                                if (await confirm(
                                  "Import phone contacts?",
                                  "Loom will keep importing changes and sync contact details with your other devices using end-to-end encryption.",
                                  "Import",
                                )) {
                                  await contacts.importPhone();
                                  _info = "Phone contacts imported.";
                                }
                              }),
                      ),
                  ]),
                SettingsGroup("Matrix account", [
                  SettingsRow(
                    _session.userId(),
                    leading: AccountPhoto(session: _session, size: 42),
                    detail: _profile?["server"] as String?,
                  ),
                  if (real) ...[
                    SettingsRow(
                      "Display name",
                      detail: _profileFailed
                          ? "Couldn’t refresh profile"
                          : _profile?["name"] as String? ??
                                (_busy ? "Loading…" : "Not set"),
                      onTap: _busy ? null : rename,
                    ),
                    SettingsRow(
                      "Change profile photo",
                      detail: "JPEG or PNG · Visible to other people",
                      onTap: _busy ? null : avatar,
                    ),
                  ],
                  SettingsRow(
                    "Sync",
                    detail: sync.hasError ? "Failed" : sync.value ?? "Unknown",
                  ),
                ]),
                if (real && pushSupported && !_signingOut)
                  MatrixDeliveryControls(session: _live),
                SettingsGroup("Security", [
                  SettingsRow(
                    "This device",
                    detail:
                        _trust?.deviceId ??
                        _profile?["device"] as String? ??
                        "Unknown",
                  ),
                  SettingsRow(
                    "Trust",
                    detail: _trustFailed
                        ? "Couldn’t refresh trust"
                        : _trust == null
                        ? "Unknown"
                        : _trust!.deviceVerified
                        ? "Verified"
                        : "Unverified",
                  ),
                  SettingsRow(
                    "Key backup",
                    detail: _trustFailed
                        ? "Unavailable"
                        : _trust?.backup ?? "Unknown",
                  ),
                  SettingsRow(
                    "Recovery",
                    detail: _trustFailed
                        ? "Unavailable"
                        : _trust?.recovery ?? "Unknown",
                  ),
                  SettingsRow(
                    "Device verification",
                    detail: "Verify this device or restore with a recovery key",
                    onTap: _busy
                        ? null
                        : () async {
                            await context.openPage<void>(
                              VerificationPage(session: _session),
                            );
                            if (mounted) await refresh();
                          },
                  ),
                ]),
                if (real)
                  SettingsGroup("Sessions", [
                    if (_devicesFailed)
                      const SettingsRow(
                        "Couldn’t refresh devices",
                        detail: "Last known sessions may be outdated.",
                      ),
                    if (_devices != null)
                      for (final row in _devices!) device(row)
                    else if (!_devicesFailed)
                      const SettingsRow("Loading devices…"),
                  ]),
              ],
              SettingsGroup(null, [
                SettingsRow(
                  _remoteDone ? "Retry local cleanup" : "Sign out here",
                  detail: real ? "Review drafts and cached Matrix data" : null,
                  onTap: _busy ? null : logout,
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}
