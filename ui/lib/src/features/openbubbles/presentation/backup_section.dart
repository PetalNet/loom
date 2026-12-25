import "dart:async";

import "package:flutter/foundation.dart" show defaultTargetPlatform, kIsWeb;
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/settings_rows.dart";
import "../application/network.dart";
import "../data/backup.dart";
import "history.dart";

const _picker = MethodChannel("dev.petalnet.loom/openbubbles_backup");

Stream<List<int>> _chunks(bool Function() active) async* {
  while (active()) {
    final Uint8List? chunk = await _picker.invokeMethod<Uint8List>("read");
    if (chunk == null) return;
    yield chunk;
  }
}

Future<Backup?> pickOpenBubblesBackup({required bool Function() active}) async {
  if (await _picker.invokeMethod<bool>("pick") != true) return null;
  try {
    if (!active()) return null;
    final Backup backup = await readBackup(_chunks(active));
    if (backup.chats.isEmpty) {
      // Chats with no importable messages are omitted by the decoder.
      final int skipped = backup.skipped;
      throw FormatException(
        skipped == 0
            ? "No iMessage history to import."
            : "No iMessage history to import. "
                  "$skipped ${skipped == 1 ? 'message was' : 'messages were'} skipped.",
      );
    }
    return backup;
  } finally {
    await _picker.invokeMethod<void>("release");
  }
}

class BackupSection extends HookConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const SizedBox.shrink();
    }
    final OpenBubblesNetwork network = useListenable(
      ref.watch(openBubblesProvider),
    );
    final Backup? backup = network.backup;
    final ValueNotifier<bool> working = useState(false);
    final ValueNotifier<String?> problem = useState<String?>(null);

    Future<void> change({bool clear = false}) async {
      if (working.value) return;
      final int login = network.login;
      working.value = true;
      problem.value = null;
      try {
        final Backup? next = clear
            ? null
            : await pickOpenBubblesBackup(active: () => c.mounted);
        if (!c.mounted || (!clear && next == null)) return;
        if (backup != null) {
          final bool? confirmed = await showDialog<bool>(
            context: c,
            builder: (context) => AlertDialog(
              title: Text(
                clear ? "Remove saved history?" : "Replace saved history?",
              ),
              content: Text(
                clear
                    ? "Loom will remove the imported chats from this device. The original backup stays intact."
                    : "Loom will replace the imported chats on this device with the selected backup. Both original files stay intact.",
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text("Cancel"),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(clear ? "Remove" : "Replace"),
                ),
              ],
            ),
          );
          if (!c.mounted || confirmed != true) return;
        }
        if (network.signingOut || network.login != login) {
          problem.value = "iMessage was signed out, so nothing was imported.";
          return;
        }
        if (network.backup != backup) {
          problem.value = "Saved history changed. Try again.";
          return;
        }
        await network.replaceBackup(next, login: login);
      } on FormatException catch (error) {
        if (c.mounted) problem.value = error.message;
      } on Object {
        if (c.mounted) {
          problem.value = clear
              ? "Couldn’t remove history. Try again."
              : "Couldn’t open or save this backup. Try again.";
        }
      } finally {
        if (c.mounted) working.value = false;
      }
    }

    return SettingsGroup("Local backup", [
      if (backup != null)
        SettingsRow(
          "View history",
          detail:
              "${backup.chats.length} ${backup.chats.length == 1 ? 'chat' : 'chats'} · Read-only",
          leading: const Icon(Symbols.history_rounded),
          onTap: working.value
              ? null
              : () =>
                    unawaited(c.openPage<void>(BackupHistory(backup: backup))),
        ),
      SettingsRow(
        backup == null ? "Import chat backup" : "Replace backup",
        detail: "Choose a legacy OpenBubbles or Loom Mac export. Text stays encrypted on this phone. Media files are excluded.",
        leading: const Icon(Symbols.file_open_rounded),
        onTap: working.value || network.signingOut
            ? null
            : () => unawaited(change()),
      ),
      if (backup != null)
        SettingsRow(
          "Remove from Loom",
          leading: const Icon(Symbols.delete_outline_rounded),
          onTap: working.value || network.signingOut
              ? null
              : () => unawaited(change(clear: true)),
        ),
      if (working.value)
        const LinearProgressIndicator(semanticsLabel: "Updating history"),
      if (problem.value case final error?)
        Semantics(
          liveRegion: true,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              error,
              style: type(14, FontWeight.w500, Theme.of(c).colorScheme.error),
            ),
          ),
        ),
    ]);
  }
}
