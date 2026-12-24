import "dart:async";

import "package:flutter/foundation.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/screens.dart";
import "../../../app/theme.dart";
import "../../../components/confirm_dialog.dart";
import "../application/sync.dart";
import "../domain/session.dart";

/// Asks to sign in again when [session]'s sync stops for good: on
/// [staleKeys] (#333), or on [signedOut] (#255).
///
/// Loom never clears a device's keys on its own. This only asks, once each
/// time sync stops, and the answer opens Account & devices: the one place
/// that signs out, with its own review of what leaving discards. Declining
/// leaves everything as it is, and that page keeps saying why sync stopped.
class SignInAgainPrompt extends ConsumerWidget {
  const new({required this.session, required this.child, super.key});
  final LoomSession session;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(syncStatusProvider(session), (before, now) {
      final String? status = now.value;
      if (!syncEnded(status) || before?.value == status) return;
      unawaited(_ask(context, status!));
    });
    return child;
  }

  Future<void> _ask(BuildContext context, String status) async {
    if (!context.mounted) return;
    final bool review = await context.confirm(
      title: "Sign in again?",
      action: "Continue",
      destructive: false,
      note:
          "${status == signedOut ? "Your server has ended this session, so Loom has "
                    "stopped syncing here." : "This device's encryption keys no longer match the ones your "
                    "server holds, so Loom has stopped syncing here."} "
          "Signing out and back in sets the device up again.\n\n"
          "Signing out removes this device's encryption keys, drafts and "
          "unsent messages. Encrypted messages whose keys are not in your "
          "key backup or on another device can't be read again.\n\n"
          "Nothing is removed yet: Continue opens Account & devices, where "
          "you sign out.",
    );
    if (!review || !context.mounted) return;
    await context.openPage<void>(
      settingsPage(session: session, initialPage: "account"),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<LoomSession>("session", session));
  }
}
