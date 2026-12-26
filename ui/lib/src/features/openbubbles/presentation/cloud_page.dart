import "dart:async";

import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/confirm_dialog.dart";
import "../../../components/settings_rows.dart";
import "../application/network.dart";

/// Only the local preview opens automatically. A deliberate tap authorizes
/// fetching into encrypted staging, then a separate tap authorizes applying.
class CloudHistoryPage extends ConsumerStatefulWidget {
  const new({super.key});
  @override
  ConsumerState<CloudHistoryPage> createState() => _CloudHistoryState();
}

class _CloudHistoryState extends ConsumerState<CloudHistoryPage> {
  late final OpenBubblesNetwork _network = ref.read(openBubblesProvider);
  late final String? _scope = _network.historyScope;
  Wire? _snapshot;
  String? _running;
  String? _problem;
  String? _outcome;
  String? _sender;
  bool _pause = false;

  bool get _current =>
      _scope != null && _network.historyScope == _scope && _network.connected;

  @override
  void initState() {
    super.initState();
    final List<String> handles = _network.handles;
    if (handles.length == 1) _sender = handles.single;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(run("preview"));
    });
  }

  Future<Wire?> step(String command, [int offset = 0]) async {
    if (!mounted || !_current) return null;
    if (_network.busy) {
      _problem = "The bridge is busy. Try again in a moment.";
      return null;
    }
    final bool ok = await _network.request("cloud.$command", {
      "historyScope": _scope,
      if (command != "preview") "confirmed": true,
      if (command == "apply") ...{"offset": offset, "sender": _sender},
    });
    if (!mounted || !_current) return null;
    final Object? result = _network.state["cloudResult"];
    if (!ok || result is! Wire || result["scope"] != _scope) {
      _problem =
          _network.error ?? "Couldn’t verify the history for this account.";
      return null;
    }
    setState(() => _snapshot = result);
    return result;
  }

  Future<void> run(String command) async {
    if (_running != null || !_current) return;
    setState(() {
      _running = command;
      _pause = false;
      _problem = _outcome = null;
    });
    try {
      if (command == "next") {
        final Wire? status = await step("trust");
        if (status == null) return;
        if (status["trusted"] != true) {
          _problem = "This session doesn’t have Apple approval to read Messages in iCloud. Use a Mac export or an older OpenBubbles backup.";
          return;
        }
        while (mounted &&
            _current &&
            !_pause &&
            _snapshot?["complete"] != true) {
          if (await step("next") == null) return;
        }
      } else if (command == "apply") {
        var offset = 0;
        var applied = 0;
        var duplicates = 0;
        var linked = 0;
        var unresolved = 0;
        while (mounted && _current && !_pause) {
          final Wire? result = await step("apply", offset);
          if (result == null) return;
          applied += result["applied"]! as int;
          duplicates += result["duplicates"]! as int;
          linked += result["linked"] as int? ?? 0;
          unresolved += result["unresolved"]! as int;
          final Object? next = result["nextOffset"];
          if (next == null) {
            _outcome = [
              "$applied added",
              "$duplicates already saved",
              if (linked > 0)
                "$linked ${linked == 1 ? 'reply' : 'replies'} repaired",
              "$unresolved unsupported",
            ].join(" · ");
            return;
          }
          if (next is! int || next <= offset) throw const FormatException();
          offset = next;
        }
      } else {
        await step(command);
      }
      if (_pause) _outcome = "Paused. Completed pages are saved on this phone.";
    } on Object {
      _problem = "Couldn’t verify progress. Reopen recovery before continuing.";
    } finally {
      if (mounted) setState(() => _running = null);
    }
  }

  Future<void> discard() async {
    final bool sure = await context.confirm(
      title: "Discard preview?",
      action: "Discard",
      note: "This removes downloaded preview data from this phone. Imported chats and iCloud stay intact.",
    );
    if (sure && mounted) await run("discard");
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text("Recover history")),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _network,
          builder: (c, _) {
            if (!_current) {
              return const Center(
                child: Text("Reconnect iMessage and reopen recovery."),
              );
            }
            final Wire? data = _snapshot;
            final complete = data?["complete"] == true;
            final bool disabled = _running != null || _network.busy;
            final List<String> handles = _network.handles;
            Widget inset(List<Widget> children) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            );
            return ListView(
              padding: const EdgeInsets.only(top: 12, bottom: 32),
              children: [
                inset([
                  Text(
                    "Messages in iCloud",
                    style: Theme.of(c).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    "Download a private preview from Apple using this phone’s trusted session. Loom encrypts it locally. Nothing is sent to Matrix.",
                  ),
                ]),
                if (data != null)
                  SettingsGroup(null, [
                    for (final (key, label, icon) in [
                      ("chats", "Chats", Symbols.chat_rounded),
                      ("messages", "Messages", Symbols.message_rounded),
                      (
                        "attachments",
                        "Attachment references",
                        Symbols.attach_file_rounded,
                      ),
                      ("skipped", "Skipped records", Symbols.info_rounded),
                    ])
                      SettingsRow(
                        label,
                        leading: Icon(icon),
                        trailing: Text("${data[key] ?? 0}"),
                      ),
                  ]),
                inset([
                  const SizedBox(height: 16),
                  if (complete) ...[
                    const Text(
                      "Import supported direct messages as read-only history. Existing messages take priority. Groups and media files are excluded.",
                    ),
                    if (handles.length > 1) ...[
                      const SizedBox(height: 16),
                      const Text("Your address for records missing a sender"),
                      RadioGroup<String>(
                        groupValue: _sender,
                        onChanged: (v) {
                          if (!disabled) setState(() => _sender = v);
                        },
                        child: Column(
                          children: [
                            for (final handle in handles)
                              RadioListTile<String>(
                                value: handle,
                                enabled: !disabled,
                                title: Text(appleHandleLabel(handle)),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                  if (_running != null) ...[
                    const LinearProgressIndicator(),
                    const SizedBox(height: 12),
                    Text(switch (_running) {
                      "apply" => "Importing messages…",
                      "next" =>
                        "Checking Apple access and downloading ${data?["section"] ?? "history"}…",
                      _ => "Updating preview…",
                    }),
                  ],
                  if (_problem != null || _outcome != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          _problem ?? _outcome!,
                          style: TextStyle(
                            color: _problem != null ? cs.error : cs.onSurface,
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  if (_running == "next" || _running == "apply")
                    OutlinedButton(
                      onPressed: _pause
                          ? null
                          : () => setState(() => _pause = true),
                      child: Text(
                        _pause ? "Pausing…" : "Pause after this page",
                      ),
                    )
                  else if (_running == null) ...[
                    FilledButton(
                      onPressed:
                          disabled || (complete && !handles.contains(_sender))
                          ? null
                          : () => unawaited(
                              run(
                                data == null
                                    ? "preview"
                                    : complete
                                    ? "apply"
                                    : "next",
                              ),
                            ),
                      child: Text(
                        data == null
                            ? "Check saved preview"
                            : complete
                            ? "Import direct messages"
                            : "Download or resume preview",
                      ),
                    ),
                    if (data != null &&
                        (complete ||
                            [
                              "messages",
                              "chats",
                              "attachments",
                              "skipped",
                            ].any((key) => data[key] != 0)))
                      TextButton(
                        onPressed: disabled ? null : discard,
                        child: const Text("Discard preview"),
                      ),
                  ],
                ]),
              ],
            );
          },
        ),
      ),
    );
  }
}
