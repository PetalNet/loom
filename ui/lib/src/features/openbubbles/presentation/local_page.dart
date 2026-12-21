import "dart:async";

import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";

import "../../../../ago.dart";
import "../../../../chat_preferences.dart";
import "../../../../control.dart";
import "../../../../ghost.dart";
import "../../../../identity.dart";
import "../../../../notification_settings.dart";
import "../../../../providers.dart" show accountProvider;
import "../../../../reaction_people.dart";
import "../../../../style.dart";
import "../../conversation/presentation/chat_visuals.dart";
import "../../conversation/presentation/jump_controls.dart";
import "../application/alerts.dart";
import "../application/contacts.dart";
import "../application/network.dart";
import "../data/mac_code.dart";
import "backup_section.dart";
import "chat_row.dart";
import "cloud_page.dart";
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
            if (localAndroid)
              SettingsGroup("Notifications", [
                backgroundDeliveryRow(c, session),
              ]),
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
            "Clear connection history",
            detail:
                "Remove live and recovered iCloud messages from this phone.",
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
                : () async {
                    password.clear();
                    key.clear();
                    code.clear();
                    user.clear();
                    problem.value = null;
                    // Stop polling immediately, including when Android cannot
                    // save or report its background delivery preference.
                    final stopped = n.request("stop");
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
  const new({
    required this.sender,
    super.key,
    this.peer,
    this.contact,
    this.otherHistory,
  });
  final Contact? contact;
  final VoidCallback? otherHistory;
  final String sender;
  final String? peer;
  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final n = useListenable(ref.watch(openBubblesProvider));
    final target = useState(peer);
    final scroll = useScrollController();
    final focus = useFocusNode();
    final draftReady = useState(false);
    final jump = useState(false);
    useEffect(() {
      void measure() {
        final up = scroll.hasClients && scroll.offset > 160;
        jump.value = up;
      }

      scroll.addListener(measure);
      return () => scroll.removeListener(measure);
    }, const []);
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
    useVisibleIMessage(c, sender, scope == n.historyScope ? recipient : null);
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
    final name =
        contact?.name ??
        (recipient == null ? "New iMessage" : appleHandleLabel(recipient));
    DateTime date(Wire row) =>
        DateTime.fromMillisecondsSinceEpoch(row["time"]! as int);
    final networkName = session == null
        ? "iMessage"
        : ref.watch(controlProvider(session)).local("name", localApple)
                  as String? ??
              "iMessage";
    final latest = rows.where((row) => row["mine"] != true).firstOrNull;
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
        focus.requestFocus();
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
        toolbarHeight: 64,
        titleSpacing: 0,
        actions: [
          if (otherHistory case final open?)
            IconButton(
              tooltip: "Other chats",
              icon: const Icon(Symbols.swap_horiz_rounded),
              onPressed: () {
                Navigator.of(c).pop();
                open();
              },
            ),
          IconButton(
            tooltip: "Chat settings",
            icon: const Icon(Symbols.tune_rounded),
            onPressed: () => c.openPage<void>(const LocalIMessagePage()),
          ),
          IconButton(
            tooltip: "Chat info",
            icon: const Icon(Symbols.info_rounded),
            onPressed: () => showDialog<void>(
              context: c,
              builder: (context) => AlertDialog(
                title: Text(name),
                content: Text(
                  [
                    if (recipient != null) appleHandleLabel(recipient),
                    "From ${appleHandleLabel(sender)}",
                    "iMessage · On this device",
                  ].join("\n"),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text("Done"),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 4),
        ],
        title: Row(
          children: [
            if (session != null)
              Avatar(
                contact ?? localContact(name),
                size: 44,
                active: localApple,
              )
            else
              const Mark(Network.imessage, size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: type(20),
                  ),
                  if (latest != null && online)
                    Ago(
                      date(latest),
                      prefix: "Active on $networkName · ",
                      style: type(12, FontWeight.w400, c.muted),
                    )
                  else
                    Text(
                      online ? "From ${appleHandleLabel(sender)}" : "Offline",
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: type(12, FontWeight.w400, c.muted),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (session != null) GhostChip(session: session, scope: localApple),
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
              child: Stack(
                children: [
                  ListView.builder(
                    controller: scroll,
                    physics: const BouncingScrollPhysics(),
                    reverse: true,
                    itemCount: rows.length,
                    padding: const EdgeInsets.all(16),
                    itemBuilder: (c, i) {
                      final row = rows[i];
                      final mine = row["mine"] == true;
                      final unsent = row["unsent"] == true;
                      final responses = <String, List<String>>{};
                      if (row["reactions"] case final Wire reactions
                          when !unsent) {
                        for (final entry in reactions.entries) {
                          if (tapbacks[entry.value] case final emoji?) {
                            (responses[emoji] ??= []).add(entry.key);
                          }
                        }
                      }
                      final time = date(row);
                      final prev = i + 1 < rows.length ? rows[i + 1] : null;
                      final next = i > 0 ? rows[i - 1] : null;
                      bool joins(Wire? other) =>
                          other != null &&
                          other["sender"] == row["sender"] &&
                          sameRunTime(date(other), time);
                      final historical =
                          row["restored"] == true ||
                          row["status"] == "historical";
                      final active = !historical && online && canRespond(row);
                      return localMessage(
                        c,
                        id: row["id"]! as String,
                        mine: mine,
                        time: time,
                        previous: prev == null ? null : date(prev),
                        joinsPrevious: joins(prev),
                        joinsNext: joins(next) && next?["reactions"] == null,
                        body: quoteText(row),
                        quote: !unsent && row["replyTo"] is String
                            ? quoteText(messages?[row["replyTo"]])
                            : null,
                        status: historical
                            ? "History"
                            : !mine
                            ? "Received"
                            : unsent
                            ? "Unsent"
                            : switch (row["status"]) {
                                "submitted" => "Submitted",
                                "sending" => "Sending…",
                                _ => "Unconfirmed",
                              },
                        edited: !unsent && row["edited"] == true,
                        notice: row["actionError"] != null
                            ? "Change unconfirmed. Check before retrying."
                            : row["pendingAction"] != null
                            ? "Change pending"
                            : !mine ||
                                  historical ||
                                  unsent ||
                                  row["status"] == "submitted"
                            ? null
                            : row["status"] == "sending"
                            ? "Sending…"
                            : "Unconfirmed",
                        onReply: active
                            ? () => act(row, explicit: "reply")
                            : null,
                        onDoubleTap: active
                            ? () => act(row, favorite: true)
                            : null,
                        onMenu: active ? () => act(row) : null,
                        reactions: [
                          for (final entry in responses.entries)
                            (
                              key: entry.key,
                              count: entry.value.length,
                              first: entry.value.first,
                              mine: entry.value.contains(sender),
                              step: null,
                            ),
                        ],
                        onInspect: (emoji) => unawaited(
                          showReactionPeople(
                            c,
                            emoji: emoji,
                            senders: responses[emoji]!,
                            self: sender,
                          ),
                        ),
                        onToggle: (emoji) {
                          if (!active) return;
                          unawaited(
                            act(
                              row,
                              explicit: tapbacks.entries
                                  .firstWhere((e) => e.value == emoji)
                                  .key,
                            ),
                          );
                        },
                      );
                    },
                  ),
                  const ScrollEdgeFade(extent: 16),
                  const ScrollEdgeFade(extent: 16, bottom: true),
                  if (jump.value)
                    Positioned(
                      right: 16,
                      bottom: 36,
                      child: JumpDown(
                        count: 0,
                        onTap: () => scroll.animateTo(
                          0,
                          duration: const Duration(milliseconds: 250),
                          curve: Curves.easeOut,
                        ),
                      ),
                    ),
                ],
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
            if (!online) const Text("Reconnect iMessage to send."),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
              child: composerSurface(
                c,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (reply.value case final id?)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
                        child: Row(
                          spacing: 6,
                          children: [
                            Icon(
                              Symbols.reply_rounded,
                              size: 16,
                              color: c.muted,
                            ),
                            Text(
                              "Replying to",
                              style: type(13, FontWeight.w500, c.muted),
                            ),
                            Expanded(
                              child: Text(
                                quoteText(messages?[id]),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: type(13, FontWeight.w400, c.muted),
                              ),
                            ),
                            IconButton(
                              tooltip: "Cancel reply",
                              visualDensity: VisualDensity.compact,
                              iconSize: 18,
                              onPressed: sending.value
                                  ? null
                                  : () => reply.value = null,
                              icon: const Icon(Symbols.close_rounded),
                            ),
                          ],
                        ),
                      ),
                    composerField(
                      c,
                      controller: draft,
                      focusNode: focus,
                      readOnly: !online || sending.value,
                      onChanged: (value) =>
                          draftReady.value = value.trim().isNotEmpty,
                      actions: composerButton(
                        c,
                        tip: "Send iMessage",
                        icon: Symbols.arrow_upward_rounded,
                        action: !online || sending.value || !draftReady.value
                            ? null
                            : () async {
                                final dest = recipient ?? address(to.text);
                                if (dest == null ||
                                    n.handles.any(
                                      (h) =>
                                          h.toLowerCase() == dest.toLowerCase(),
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
                                  draftReady.value = false;
                                  reply.value = null;
                                } else if (n.error == null) {
                                  problem.value = "Couldn’t send. Check the message and connection.";
                                }
                              },
                      ),
                    ),
                  ],
                ),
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
        FlagProperty("hasContact", value: contact != null, ifTrue: "yes"),
      )
      ..add(
        FlagProperty("hasSender", value: sender.isNotEmpty, ifTrue: "yes"),
      )
      ..add(FlagProperty("newChat", value: peer == null, ifTrue: "yes"));
  }
}
