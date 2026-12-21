import "dart:async";

import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";

import "../../../../chat_preferences.dart";
import "../../../../control.dart";
import "../../../../ghost.dart";
import "../../../../identity.dart";
import "../../../../providers.dart" show accountProvider;
import "../../../../reaction_people.dart";
import "../../../../style.dart";
import "../application/network.dart";
import "../data/mac_code.dart";
import "backup_section.dart";
import "message_actions.dart";

LoomSession? _current(WidgetRef ref) =>
    ref.watch(accountProvider.exists) ? ref.watch(accountProvider).value : null;

Widget _badge(LoomSession? session) => session == null
    ? const Mark(Network.imessage, size: 34)
    : AccountMark(
        session: session,
        network: Network.imessage,
        scope: localApple,
        size: 34,
      );

class LocalIMessagePage extends HookConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final network = useListenable(ref.watch(openBubblesProvider));
    final session = _current(ref);
    return Scaffold(
      appBar: AppBar(
        title: const Text("iMessage"),
        centerTitle: true,
        actions: [
          if (session != null) GhostChip(session: session, scope: localApple),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(28, 12, 28, 4),
              child: Row(
                spacing: 14,
                children: [
                  _badge(session),
                  const Expanded(
                    child: Text(
                      "OpenBubbles chats stay on this phone, separate from Matrix and Beeper.",
                    ),
                  ),
                ],
              ),
            ),
            if (localAndroid) const _EngineSetup(),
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
      final status = await _channel.invokeMethod<String>("status");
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
      final imported = await _channel.invokeMethod<bool>("import");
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

class _Connection extends HookConsumerWidget {
  const new();
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final n = useListenable(ref.watch(openBubblesProvider));
    final key = useTextEditingController();
    final user = useTextEditingController();
    final password = useTextEditingController();
    final code = useTextEditingController();
    final problem = useState<String?>(null);
    final stage = n.stage;
    Widget input(
      String label,
      TextEditingController controller, {
      bool secret = false,
    }) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: TextField(
        controller: controller,
        enabled: !n.busy,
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
          onTap: n.busy
              ? null
              : () {
                  problem.value = null;
                  try {
                    final fields = payload?.call() ?? <String, Object?>{};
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
            final hardware = macPrototype(key.text);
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
            final value = password.text;
            password.clear();
            return {"username": user.text.trim(), "password": value};
          }),
        ] else if (stage == "trusted_device_code" || stage == "sms_code") ...[
          input("Verification code", code, secret: true),
          action("Verify", "verify_code", () {
            final value = code.text.trim();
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
        if (n.busy) const LinearProgressIndicator(),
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
            "Clear live message history",
            detail: "Remove this connection’s messages from this phone.",
            onTap: n.busy
                ? null
                : () async {
                    final scope = n.historyScope;
                    if (await confirmDeletion(c, history: true) &&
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
            onTap: n.busy
                ? null
                : () {
                    password.clear();
                    key.clear();
                    code.clear();
                    user.clear();
                    problem.value = null;
                    unawaited(n.request("stop"));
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
    return SettingsRow(
      appleHandleLabel(route.peer),
      detail: "iMessage · ${appleHandleLabel(route.sender)}",
      leading: _badge(_current(ref)),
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
  const new({required this.sender, super.key, this.peer, this.otherHistory});
  final VoidCallback? otherHistory;
  final String sender;
  final String? peer;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final n = useListenable(ref.watch(openBubblesProvider));
    final target = useState(peer);
    final session = _current(ref);
    final pendingFavorites = useMemoized(() => <(String, String)>{});
    final to = useTextEditingController();
    final draft = useTextEditingController();
    final invalid = useState(false);
    final sending = useState(false);
    final reply = useState<String?>(null);
    final problem = useState<String?>(null);
    final scope = useMemoized(() => n.historyScope, [n]);
    final recipient = target.value;
    final route = (sender: sender, peer: recipient ?? "");
    if (scope != n.historyScope) {
      return Scaffold(
        appBar: AppBar(title: const Text("iMessage")),
        body: const Center(
          child: Text("The connection changed. Reopen this chat."),
        ),
      );
    }
    final messages = n.chats[route];
    final rows = messages?.values.toList().reversed.toList() ?? const <Wire>[];
    final colors = Theme.of(c).colorScheme;
    final online =
        n.connected && n.handles.contains(sender) && n.historyScope == scope;

    Future<void> act(
      Wire row, {
      String? explicit,
      bool favorite = false,
    }) async {
      if (sending.value || !online || !canRespond(row)) return;
      final id = row["id"]! as String;
      final settings = reactionsFor(ref, session, localApple);
      var choice = explicit;
      if (favorite) {
        if (settings.favorite.isEmpty) return;
        final key = tapbacks.entries
            .where((e) => e.value == settings.favorite)
            .firstOrNull
            ?.key;
        final mine =
            (n.chats[route]?[id]?["reactions"] as Wire?)?[route.sender];
        if (key != null && mine == key) return;
        if (mine == null && key != null) {
          if (!pendingFavorites.add((id, key))) return;
          choice = key;
        }
      }
      final action =
          choice ??
          await messageMenu(c, row, sender, shortcuts: settings.quick);
      if (!c.mounted || action == null || n.historyScope != scope) return;
      problem.value = null;
      if (action == "reply") {
        reply.value = id;
        return;
      }
      String? edited;
      if (action == "unsend") {
        if (!await confirmDeletion(c, history: false)) return;
      } else if (action == "edit") {
        edited = await editMessage(c, row["text"]! as String);
        if (edited == null) return;
      }
      if (!c.mounted || n.historyScope != scope || sending.value) return;
      sending.value = true;
      final reaction = tapbacks.containsKey(action);
      if (reaction && (!favorite || choice == null)) {
        pendingFavorites.removeWhere((item) => item.$1 == id);
      }
      final success = await n.changeMessage(
        route,
        id,
        reaction ? "reaction" : action,
        reaction: reaction ? action : null,
        text: edited,
      );
      if (!c.mounted) return;
      sending.value = false;
      if (!success && n.error == null) {
        problem.value = "Message changed or unavailable. Check the chat before trying again.";
      }
    }

    return Scaffold(
      appBar: AppBar(
        actions: [
          if (session != null) GhostChip(session: session, scope: localApple),
          if (otherHistory case final open?)
            TextButton(
              onPressed: () {
                Navigator.of(c).pop();
                open();
              },
              child: const Text("Other chats"),
            ),
        ],
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              recipient == null ? "New iMessage" : appleHandleLabel(recipient),
            ),
            Text(
              "From ${appleHandleLabel(sender)}",
              style: type(12, FontWeight.w500, c.muted),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (recipient == null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: TextField(
                  controller: to,
                  decoration: InputDecoration(
                    labelText: "To",
                    hintText: "Email or +country code and number",
                    errorText: invalid.value
                        ? "Enter another person’s email or international number."
                        : null,
                  ),
                ),
              ),
            Expanded(
              child: ListView.builder(
                reverse: true,
                itemCount: rows.length,
                padding: const EdgeInsets.all(16),
                itemBuilder: (c, i) {
                  final row = rows[i];
                  final mine = row["mine"] == true;
                  final unsent = row["unsent"] == true;
                  final responses = <String, List<String>>{};
                  if (row["reactions"] case final Wire reactions when !unsent) {
                    for (final entry in reactions.entries) {
                      if (tapbacks[entry.value] case final emoji?) {
                        (responses[emoji] ??= []).add(entry.key);
                      }
                    }
                  }
                  return GestureDetector(
                    onDoubleTap: online && canRespond(row)
                        ? () => act(row, favorite: true)
                        : null,
                    onLongPress: online && canRespond(row)
                        ? () => act(row)
                        : null,
                    child: Align(
                      alignment: mine
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: Container(
                        constraints: BoxConstraints(
                          maxWidth: MediaQuery.sizeOf(c).width * .76,
                        ),
                        margin: const EdgeInsets.symmetric(vertical: 3),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: mine
                              ? colors.primary
                              : colors.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (row["replyTo"] case final String parent
                                when !unsent)
                              Text(
                                "↪ ${quoteText(messages?[parent])}",
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: type(
                                  13,
                                  FontWeight.w500,
                                  mine ? colors.onPrimary : c.muted,
                                ),
                              ),
                            Text(
                              quoteText(row),
                              style: bubbleText(
                                mine ? colors.onPrimary : colors.onSurface,
                              ),
                            ),
                            if (responses.isNotEmpty)
                              Wrap(
                                children: [
                                  for (final group in responses.entries)
                                    GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: online && canRespond(row)
                                          ? () => act(
                                              row,
                                              explicit: tapbacks.entries
                                                  .firstWhere(
                                                    (e) => e.value == group.key,
                                                  )
                                                  .key,
                                            )
                                          : null,
                                      onSecondaryTap: () => showReactionPeople(
                                        c,
                                        emoji: group.key,
                                        senders: group.value,
                                        self: route.sender,
                                      ),
                                      onLongPress: () => showReactionPeople(
                                        c,
                                        emoji: group.key,
                                        senders: group.value,
                                        self: route.sender,
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.all(6),
                                        child: Text(
                                          group.value.length == 1
                                              ? group.key
                                              : "${group.key} ${group.value.length}",
                                          style: type(
                                            14,
                                            FontWeight.w500,
                                            mine
                                                ? colors.onPrimary
                                                : colors.onSurface,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),

                            Text(
                              [
                                TimeOfDay.fromDateTime(
                                  DateTime.fromMillisecondsSinceEpoch(
                                    row["time"]! as int,
                                  ),
                                ).format(c),
                                if (!unsent && row["edited"] == true) "Edited",
                                if (row["actionError"] != null)
                                  "Change unconfirmed. Check before retrying."
                                else if (row["pendingAction"] != null)
                                  "Change pending",
                                if (mine && !unsent)
                                  switch (row["status"]) {
                                    "submitted" => "Submitted",
                                    "sending" => "Sending",
                                    _ => "Unconfirmed",
                                  },
                              ].join(" · "),
                              style: type(
                                11,
                                FontWeight.w500,
                                mine ? colors.onPrimary : c.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            if (n.state["historyUnavailable"] == true)
              const Text(
                "Live history unavailable. Messages may not be saved.",
              ),
            if (problem.value ?? n.error case final error?)
              Semantics(
                liveRegion: true,
                child: Text(error, style: TextStyle(color: colors.error)),
              ),
            if (reply.value case final id?)
              ListTile(
                leading: const Icon(Symbols.reply_rounded),
                title: const Text("Replying to"),
                subtitle: Text(
                  quoteText(messages?[id]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  tooltip: "Cancel reply",
                  onPressed: sending.value ? null : () => reply.value = null,
                  icon: const Icon(Symbols.close_rounded),
                ),
              ),
            if (!online) const Text("Reconnect iMessage to send."),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: draft,
                      minLines: 1,
                      maxLines: 5,
                      enabled: online && !sending.value,
                      decoration: const InputDecoration(hintText: "iMessage"),
                    ),
                  ),
                  IconButton.filled(
                    tooltip: "Send iMessage",
                    icon: const Icon(Symbols.arrow_upward_rounded),
                    onPressed: !online || sending.value
                        ? null
                        : () async {
                            final dest = recipient ?? address(to.text);
                            if (dest == null ||
                                n.handles.any(
                                  (h) => h.toLowerCase() == dest.toLowerCase(),
                                )) {
                              invalid.value = true;
                              return;
                            }
                            if (draft.text.trim().isEmpty) return;
                            if (n.historyScope != scope || sending.value) {
                              return;
                            }
                            problem.value = null;
                            target.value = dest;
                            sending.value = true;
                            final sent = await n.send(
                              (
                                sender: sender,
                                peer: dest,
                              ),
                              draft.text,
                              replyTo: reply.value,
                            );
                            if (!c.mounted) return;
                            sending.value = false;
                            if (sent) {
                              draft.clear();
                              reply.value = null;
                            } else if (n.error == null) {
                              problem.value = "Couldn’t send. Check the message and connection.";
                            }
                          },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(
        ObjectFlagProperty<VoidCallback?>.has("otherHistory", otherHistory),
      )
      ..add(
        FlagProperty("hasSender", value: sender.isNotEmpty, ifTrue: "yes"),
      )
      ..add(FlagProperty("newChat", value: peer == null, ifTrue: "yes"));
  }
}
