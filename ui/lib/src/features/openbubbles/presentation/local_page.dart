import "dart:async";

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, FlagProperty;
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/confirm_dialog.dart";
import "../../../components/identity.dart";
import "../../../components/settings_rows.dart";
import "../../conversation/presentation/conversation_page.dart"
    show Conversation;
import "../../people/application/people.dart" show contactsProvider;
import "../../push/presentation/notification_settings.dart";
import "../../session/application/account.dart" show accountProvider;
import "../../session/domain/session.dart";
import "../../settings/application/control.dart";
import "../../transcripts/application/transcripts.dart";
import "../application/alerts.dart";
import "../application/contacts.dart";
import "../application/network.dart";
import "../data/mac_code.dart";
import "backup_section.dart";
import "cloud_page.dart";

const _badge = AccountMark(
  network: Network.imessage,
  scope: localApple,
  size: 34,
);

class LocalIMessagePage extends HookConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession? session = ref.watch(accountProvider).value;
    if (session == null) return const SizedBox.shrink();
    final OpenBubblesNetwork network = useListenable(
      ref.watch(openBubblesProvider),
    );
    return Scaffold(
      appBar: AppBar(title: const Text("iMessage"), centerTitle: true),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(28, 12, 28, 4),
              child: Row(
                spacing: 14,
                children: [
                  _badge,
                  Expanded(
                    child: Text(
                      "OpenBubbles chats stay on this phone, separate from Matrix and Beeper.",
                    ),
                  ),
                ],
              ),
            ),
            if (localAndroid) const _EngineSetup(),
            if (localAndroid)
              SettingsGroup("Messages in iCloud", [
                SettingsRow(
                  "Recover history",
                  detail: network.connected && network.historyScope != null
                      ? "Preview and import from a trusted Apple session"
                      : "Connect iMessage on this phone first",
                  leading: const Icon(Symbols.cloud_download_rounded),
                  onTap: !network.connected || network.historyScope == null
                      ? null
                      : () => c.openPage<void>(const CloudHistoryPage()),
                ),
              ]),
            if (network.historyFailed)
              SettingsGroup("Saved history", [
                SettingsRow(
                  "Couldn’t open saved chats",
                  detail: "Unlock this device and tap to retry.",
                  onTap: network.loadHistory,
                ),
              ])
            else
              const BackupSection(),
            if (localAndroid) const IMessageDelivery(),
            if (ref.watch(localIMessageProvider)) const _SignOut(),
            if (network.chats.isNotEmpty)
              SettingsGroup("Direct messages", [
                for (final route in network.chats.keys.toList().reversed)
                  LocalChatRow(route: route),
              ]),
          ],
        ),
      ),
    );
  }
}

/// Checking the local file and importing it never start the Apple worker.
/// Only the setup button in [_Connection] requests a connection.
class _EngineSetup extends StatefulWidget {
  const new();

  @override
  State<_EngineSetup> createState() => _EngineSetupState();
}

enum _Engine { checking, missing, importing, ready, unsupported, failed }

class _EngineSetupState extends State<_EngineSetup> {
  static const _channel = MethodChannel("dev.petalnet.loom/engine_file");
  static const _file = "OpenBubbles-1.15.0-arm64.loomengine";
  _Engine _state = _Engine.checking;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  Future<void> _check({bool afterImport = false}) async {
    try {
      final String? status = await _channel.invokeMethod<String>("status");
      if (!mounted) return;
      setState(() {
        _state = switch (status) {
          "ready" => _Engine.ready,
          "missing" ||
          "unsafe" ||
          "mismatch" ||
          "unreadable" => _Engine.missing,
          "unsupported" => _Engine.unsupported,
          _ => _Engine.failed,
        };
        _error = switch (status) {
          "unsafe" => "The saved engine has an unexpected size or permissions. Reimport the original file.",
          "mismatch" => "The saved engine failed its integrity check. Reimport the original file.",
          "unreadable" => "Android couldn’t open the saved engine. Unlock your phone and retry.",
          "missing" when afterImport =>
            "Loom couldn’t verify the saved file. Try importing it again.",
          _ => null,
        };
      });
    } on Object {
      if (mounted) setState(() => _state = _Engine.failed);
    }
  }

  Future<void> _pick() async {
    if (_state != _Engine.missing) return;
    setState(() {
      _state = _Engine.importing;
      _error = null;
    });
    try {
      final bool? imported = await _channel.invokeMethod<bool>("import");
      if (!mounted) return;
      if (imported == true) {
        await _check(afterImport: true);
      } else {
        setState(() => _state = _Engine.missing);
      }
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _state = _Engine.missing;
        _error = error is PlatformException && error.code == "wrong_engine"
            ? "That file doesn’t match the required OpenBubbles engine. Choose the file named above."
            : "Loom couldn’t import the engine. Check the file and try again.";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_state == _Engine.ready) return const _Connection();
    return SettingsGroup("Live messaging", [
      switch (_state) {
        _Engine.unsupported => const SettingsRow(
          "Live messaging requires an ARM64 Android phone",
          detail: "You can still read chat backups here.",
        ),
        _Engine.failed => SettingsRow(
          "Couldn’t check the OpenBubbles engine",
          detail: "Tap to retry.",
          onTap: () {
            setState(() => _state = _Engine.checking);
            unawaited(_check());
          },
        ),
        _Engine.missing => SettingsRow(
          "Import OpenBubbles engine",
          detail:
              "Choose $_file on this phone. Loom verifies and saves it for future use. You can read backups without it.",
          onTap: _pick,
        ),
        _ => SettingsRow(
          _state == _Engine.importing
              ? "Importing engine…"
              : "Checking engine…",
          leading: const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      },
      if (_error case final message? when _state == _Engine.missing)
        Semantics(
          liveRegion: true,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              message,
              style: type(
                14,
                FontWeight.w500,
                Theme.of(context).colorScheme.error,
              ),
            ),
          ),
        ),
    ]);
  }
}

/// Signs just iMessage out of this phone, offered while a login or anything
/// it saved is here. The connection may be stopped and the engine missing, so
/// it stands apart from both.
class _SignOut extends HookConsumerWidget {
  const new();
  static const _transcripts = "Voice note transcripts are";

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final OpenBubblesNetwork n = useListenable(ref.watch(openBubblesProvider));
    final ValueNotifier<bool> saved = useState(false);
    final ValueNotifier<String?> failed = useState(
      ref.read(transcriptsProvider)?.leftover ?? false ? _transcripts : null,
    );
    final ValueNotifier<bool> leaving = useState(false);
    // What is in memory for certain. Setup can be under way with nothing
    // signed in yet, and after a restart there may be a login nothing here
    // knows of, so the phone is asked too, again at every step.
    final bool known =
        n.connected || n.historyScope != null || n.backup != null;
    final String stage = n.stage;
    useEffect(() {
      if (known || n.signingOut) return null;
      var current = true;
      unawaited(
        n.hasSavedData().then((found) {
          if (current && n.stage == stage) saved.value = found;
        }),
      );
      return () => current = false;
    }, [n, n.signingOut, stage, known]);
    final bool here =
        known || saved.value || failed.value != null || n.signingOut;

    /// Asks first, also about the transcripts if there are [any].
    Future<bool> confirmed({required bool any}) => c.confirm(
      title: "Sign out of iMessage?",
      action: "Sign out",
      icon: Symbols.logout_rounded,
      network: Network.imessage,
      note:
          "Your Apple sign-in, registration, saved messages, imported history and iMessage drafts are removed from this phone. Your Matrix account stays signed in.${any ? " Voice note transcripts are removed too, including those of your Matrix chats." : ""}",
    );

    Future<void> signOut() async {
      final Transcripts? transcripts = ref.read(transcriptsProvider);
      // Saved under hashes, so iMessage's can't be told from the others.
      bool any = await transcripts?.any() ?? false;
      if (!c.mounted || !await confirmed(any: any)) return;
      // One may have been made while the question was open.
      if (!any && (await transcripts?.any() ?? false)) {
        any = true;
        if (!c.mounted || !await confirmed(any: any)) return;
      }
      if (c.mounted) {
        failed.value = null;
        leaving.value = true;
      }
      var left = "iMessage is";
      try {
        await n.signOut();
        if (c.mounted) saved.value = false;
        // Only now, so that a failed sign-out costs no Matrix chat anything.
        left = _transcripts;
        if (any || (transcripts?.leftover ?? false)) await transcripts?.clear();
      } on Object {
        if (c.mounted) failed.value = left;
      } finally {
        if (c.mounted) leaving.value = false;
      }
    }

    return SettingsGroup(null, [
      SettingsReveal(
        show: here,
        child: SettingsRow(
          "Sign out of iMessage",
          detail: leaving.value || n.signingOut
              ? "Removing it from this phone…"
              : "Removes it from this phone",
          leading: const Icon(Symbols.logout_rounded),
          onTap: leaving.value || n.working ? null : signOut,
        ),
      ),
      SettingsReveal(
        show: failed.value != null,
        child: Semantics(
          liveRegion: true,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              "Couldn’t finish signing out. ${failed.value ?? "iMessage is"} still on this phone. Try again.",
              style: type(14, FontWeight.w500, Theme.of(c).colorScheme.error),
            ),
          ),
        ),
      ),
    ]);
  }
}

class _Connection extends HookConsumerWidget {
  const new();
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final OpenBubblesNetwork n = useListenable(ref.watch(openBubblesProvider));
    final bool busy = n.busy || n.signingOut;
    final TextEditingController key = useTextEditingController();
    final TextEditingController user = useTextEditingController();
    final TextEditingController password = useTextEditingController();
    final TextEditingController code = useTextEditingController();
    final ValueNotifier<String?> problem = useState<String?>(null);
    final String stage = n.stage;
    Widget input(
      String label,
      TextEditingController controller, {
      bool secret = false,
    }) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: TextField(
        controller: controller,
        enabled: !busy,
        decoration: InputDecoration(labelText: label),
        obscureText: secret,
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
      ),
    );
    Widget action(String label, String type, [Wire Function()? payload]) =>
        SettingsRow(
          label,
          onTap: busy
              ? null
              : () {
                  problem.value = null;
                  try {
                    final Map<String, Object?> fields =
                        payload?.call() ?? <String, Object?>{};
                    unawaited(n.request(type, fields));
                  } on FormatException catch (e) {
                    problem.value = e.message;
                  }
                },
        );
    return SettingsGroup(
      n.connected ? "Connected on this phone" : "Local connection",
      [
        if (stage == "stopped")
          action("Set up or reconnect iMessage", "restore")
        else if (stage == "needs_hardware") ...[
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              "Paste the full registration key from OpenBubbles on your Mac. Keep this key private.",
            ),
          ),
          input("Mac registration key", key, secret: true),
          action("Use this Mac", "configure", () {
            final String hardware = macPrototype(key.text);
            key.clear();
            return {"hardware": hardware};
          }),
        ] else if (stage == "needs_login") ...[
          if (n.state["savedSignIn"] == true)
            action("Continue saved sign-in", "resume_sign_in"),
          input("Apple Account", user),
          input("Password", password, secret: true),
          action("Sign in with Apple Account", "sign_in", () {
            if (user.text.trim().isEmpty || password.text.isEmpty) {
              throw const FormatException(
                "Enter your Apple Account and password.",
              );
            }
            final String value = password.text;
            password.clear();
            return {"username": user.text.trim(), "password": value};
          }),
        ] else if (stage == "trusted_device_code" || stage == "sms_code") ...[
          input("Verification code", code, secret: true),
          action("Verify", "verify_code", () {
            final String value = code.text.trim();
            if (!RegExp(r"^[0-9]{6}$").hasMatch(value)) {
              throw const FormatException(
                "Enter the six-digit verification code.",
              );
            }
            code.clear();
            return {"code": value};
          }),
          if (stage == "trusted_device_code")
            action("Use a trusted phone number", "sms_alternative"),
        ] else if (stage == "trusted_phone_choice") ...[
          for (final phone
              in (n.state["trustedPhones"]! as List<Object?>).whereType<Wire>())
            action(
              "Send code to ${phone['display']}",
              "choose_phone",
              () => {"phoneId": phone["id"]},
            ),
        ] else if (stage == "terms") ...[
          if (n.state["termsHtml"] case final String terms
              when terms.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.all(16),
              child: SelectableText(terms),
            ),
            action("Accept Apple terms", "accept_terms"),
          ] else
            action("Review Apple terms", "request_terms"),
        ] else if (stage == "ready_to_register")
          action("Register iMessage", "register")
        else if (stage == "ready_to_restore")
          action("Restore registration", "restore")
        else if (n.connected) ...[
          for (final h in n.handles)
            SettingsRow(
              appleHandleLabel(h),
              detail: "New iMessage",
              leading: const Icon(Symbols.edit_square_rounded),
              onTap: () => c.openPage<void>(DirectPage(sender: h)),
            ),
        ] else if (stage == "extra_step")
          const SettingsRow(
            "Additional verification required",
            detail: "Complete the account check with Apple, then reconnect.",
          )
        else if (stage == "registered")
          const SettingsRow("Waiting for the local connection"),
        if (busy) const LinearProgressIndicator(),
        if (problem.value ?? n.error case final warning?)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              warning,
              style: TextStyle(color: Theme.of(c).colorScheme.error),
            ),
          ),
        if (n.state["historyUnavailable"] == true)
          const SettingsRow(
            "Live history unavailable",
            detail: "New messages may not be saved. Unlock this phone and reconnect.",
          ),
        if (n.connected)
          SettingsRow(
            "Clear connection history",
            detail:
                "Remove live and recovered iCloud messages from this phone.",
            onTap: busy
                ? null
                : () async {
                    final String? scope = n.historyScope;
                    if (await _confirmClearHistory(c) &&
                        c.mounted &&
                        n.connected &&
                        n.historyScope == scope) {
                      await n.request("clearHistory");
                    }
                  },
          ),
        if (stage != "stopped")
          SettingsRow(
            "Stop connection",
            detail: "Closes live chats. Your registration, encrypted messages and imported history stay on this phone.",
            onTap: busy
                ? null
                : () async {
                    password.clear();
                    key.clear();
                    code.clear();
                    user.clear();
                    problem.value = null;
                    // Stop polling immediately, including when Android cannot
                    // save or report its background delivery preference.
                    final Future<bool> stopped = n.request("stop");
                    try {
                      await pauseIMessageBackground();
                    } on Object {
                      if (c.mounted) {
                        problem.value = "Couldn’t confirm background delivery is off. Check Background delivery.";
                      }
                    }
                    await stopped;
                  },
          ),
      ],
    );
  }
}

class LocalChatRow extends ConsumerWidget {
  const new({required this.route, super.key});
  final Direct route;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession? session = ref.watch(accountProvider).value;
    if (session == null) return const SizedBox.shrink();
    return SettingsRow(
      appleHandleLabel(route.peer),
      detail: "iMessage · ${appleHandleLabel(route.sender)}",
      leading: _badge,
      onTap: () =>
          c.openPage<void>(DirectPage(sender: route.sender, peer: route.peer)),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(
      FlagProperty("hasRoute", value: route.peer.isNotEmpty, ifTrue: "yes"),
    );
  }
}

class DirectPage extends HookConsumerWidget {
  const new({required this.sender, super.key, this.peer});
  final String sender;
  final String? peer;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession? session = ref.watch(accountProvider).value;
    if (session == null) return const SizedBox.shrink();
    final OpenBubblesNetwork n = useListenable(ref.watch(openBubblesProvider));
    final ValueNotifier<String?> target = useState(peer);
    final TextEditingController to = useTextEditingController();
    final ValueNotifier<bool> invalid = useState(false);
    final String? scope = useMemoized(() => n.historyScope, [n]);
    final String? recipient = target.value;
    final ({String peer, String sender}) route = (
      sender: sender,
      peer: recipient ?? "",
    );
    final String id = localRoomId(route, scope);
    final Contact? person = recipient == null
        ? null
        : ref
              .watch(contactsProvider(session))
              .value
              ?.where((p) => p.routes.any((r) => r.roomId == id))
              .firstOrNull;
    useEffect(() {
      if (peer != null || recipient == null) return null;
      return () => scheduleMicrotask(() => n.releaseDirect(route, scope));
    }, [n, peer, recipient, route, scope]);
    if (recipient == null && scope == n.historyScope) {
      void choose() {
        final String? dest = address(to.text);
        if (dest == null || !n.beginDirect((sender: sender, peer: dest))) {
          invalid.value = true;
          return;
        }
        target.value = dest;
      }

      return Scaffold(
        appBar: AppBar(title: const Text("New iMessage")),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              TextField(
                controller: to,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: "Phone number or email",
                  helperText: "From ${appleHandleLabel(sender)}",
                  errorText: invalid.value
                      ? "Check the address and connection."
                      : null,
                ),
                onChanged: (_) => invalid.value = false,
                onSubmitted: (_) => choose(),
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: choose, child: const Text("Continue")),
            ],
          ),
        ),
      );
    }
    if (person == null || scope != n.historyScope) {
      return Scaffold(
        appBar: AppBar(title: const Text("iMessage")),
        body: const Center(
          child: Text("Conversation unavailable. Reopen this chat."),
        ),
      );
    }
    return Conversation(key: ValueKey(id), person: person, initialRoom: id);
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(FlagProperty("hasSender", value: sender.isNotEmpty, ifTrue: "yes"))
      ..add(FlagProperty("newChat", value: peer == null, ifTrue: "yes"));
  }
}

Future<bool> _confirmClearHistory(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text("Clear connection history?"),
        content: const Text(
          "Remove live messages and imported iCloud messages for this connection from this phone. File backups, iCloud previews and other devices are unaffected.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text("Cancel"),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(c).colorScheme.error,
              foregroundColor: Theme.of(c).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(c, true),
            child: const Text("Clear history"),
          ),
        ],
      ),
    ) ??
    false;
