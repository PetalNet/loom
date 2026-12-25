// Turning encryption on for an account no client has set it up for (#257):
// Loom makes the account's keys and a recovery key, and shows the key once.
import "dart:async";

import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/loom_dialog.dart";
import "../../../components/setup_page.dart";
import "../../../shared/debug.dart";
import "../../../shared/open_page.dart";
import "../../../shared/shown_id.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "verify_sheet.dart";

/// How the setup dialog closed: with nothing made, with a new recovery key
/// shown, or on an account whose key another app made, to enter instead.
enum RecoverySetupResult { none, done, hasKey }

extension RecoverySetupSheet on BuildContext {
  /// Sets up recovery in a dialog and shows the new key. It stays open
  /// while the key is made and until the person says they saved it: the
  /// key is shown this once.
  Future<RecoverySetupResult> showRecoverySetup() async =>
      await showLoomDialog<RecoverySetupResult>(
        context: this,
        barrierDismissible: false,
        useRootNavigator: true,
        builder: (_) => const _RecoverySetup(),
      ) ??
      RecoverySetupResult.none;
}

enum _Step { intro, password, browser, key, exists, unsupported, failed }

/// How approving the new keys on the server's page has gone.
enum _Approval { asked, opened, missing, noBrowser }

class _RecoverySetup extends HookConsumerWidget {
  const new();

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final ColorScheme cs = Theme.of(c).colorScheme;
    final ValueNotifier<_Step> step = useState(_Step.intro);
    final ValueNotifier<bool> busy = useState(false);
    final ValueNotifier<String?> key = useState<String?>(null);
    final ValueNotifier<bool> wrong = useState(false);
    final ValueNotifier<bool> copied = useState(false);
    final TextEditingController password = useTextEditingController();
    // The server's page to approve the keys on, and how that has gone.
    final ValueNotifier<String?> page = useState<String?>(null);
    final ValueNotifier<_Approval> approval = useState(_Approval.asked);
    // The server it was on when first shown.
    final ObjectRef<String?> firstHost = useRef<String?>(null);
    // Whether the setup that failed was of keys the person had approved.
    final ValueNotifier<bool> wasApproved = useState(false);

    Future<void> run({String? withPassword, bool approved = false}) async {
      if (busy.value) return;
      busy.value = true;
      try {
        final RecoverySetup r = await session.setupRecovery(
          password: withPassword,
          approved: approved,
        );
        if (!c.mounted) return;
        switch (r.state) {
          case RecoverySetupState.done:
            key.value = r.recoveryKey;
            step.value = _Step.key;
          case RecoverySetupState.passwordNeeded:
            wrong.value = withPassword != null;
            step.value = _Step.password;
          case RecoverySetupState.approvalNeeded:
            page.value = r.page;
            firstHost.value ??= shownHost(r.page!);
            approval.value = approved ? _Approval.missing : _Approval.asked;
            step.value = _Step.browser;
          case RecoverySetupState.exists:
            step.value = _Step.exists;
          case RecoverySetupState.unsupported:
            step.value = _Step.unsupported;
        }
      } on Object catch (e) {
        trace("recovery setup: $e");
        if (!c.mounted) return;
        wasApproved.value = approved;
        step.value = _Step.failed;
      } finally {
        if (c.mounted) busy.value = false;
      }
    }

    Future<void> openApproval() async {
      final bool opened = await openPage(page.value!);
      if (!c.mounted) return;
      approval.value = opened ? _Approval.opened : _Approval.noBrowser;
    }

    void close() => Navigator.pop(
      c,
      key.value != null
          ? RecoverySetupResult.done
          : step.value == _Step.exists
          ? RecoverySetupResult.hasKey
          : RecoverySetupResult.none,
    );

    final List<Widget> body = switch (step.value) {
      _Step.intro => [
        verifyHeader(
          cs,
          Symbols.key_rounded,
          "Set up recovery",
          "Loom makes a recovery key for this account. It unlocks your "
              "encrypted chats on a new device, and lets you verify people.",
        ),
        verifyPill(
          busy.value ? "Creating your key…" : "Create recovery key",
          busy.value ? null : run,
        ),
        verifyPill("Not now", busy.value ? null : close, tonal: true),
      ],
      _Step.password => [
        verifyHeader(
          cs,
          Symbols.lock_rounded,
          "Confirm it's you",
          "Your server asks for your account password before it saves "
              "new keys.",
        ),
        TextField(
          controller: password,
          enabled: !busy.value,
          autofocus: true,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          onSubmitted: (v) => run(withPassword: v),
          decoration: InputDecoration(
            hintText: "Account password",
            errorText: wrong.value ? "That password didn't work." : null,
            fillColor: cs.surfaceContainerHighest,
          ),
        ),
        verifyPill(
          busy.value ? "Creating your key…" : "Continue",
          busy.value ? null : () => run(withPassword: password.text),
        ),
        verifyPill("Cancel", busy.value ? null : close, tonal: true),
      ],
      _Step.browser => [
        verifyHeader(
          cs,
          Symbols.open_in_browser_rounded,
          "Approve it in your browser",
          switch (approval.value) {
            _Approval.asked || _Approval.opened =>
              "Your server asks you to approve new keys on its own page. "
                  "Then come back here.",
            _Approval.missing =>
              "Your server hasn't had your approval yet. Open the page "
                  "again and approve the new keys there.",
            _Approval.noBrowser => "Loom couldn't open a browser. Try again.",
          },
        ),
        SetupNote(
          Symbols.open_in_new_rounded,
          opensPage(page.value!, before: firstHost.value),
          tone: shownHost(page.value!) == firstHost.value
              ? SetupTone.raised
              : SetupTone.error,
        ),
        verifyPill(
          "Open page",
          busy.value ? null : openApproval,
          tonal: approval.value == _Approval.opened,
        ),
        verifyPill(
          busy.value ? "Creating your key…" : "I approved it",
          busy.value ? null : () => run(approved: true),
          tonal: approval.value != _Approval.opened,
        ),
        verifyPill("Cancel", busy.value ? null : close, tonal: true),
      ],
      _Step.key => [
        verifyHeader(
          cs,
          Symbols.key_rounded,
          "Save your recovery key",
          "This is the only time Loom shows it. Keep it in a password "
              "manager: without it, a new device can't read your old "
              "messages.",
          tint: cs.primary,
        ),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(24),
          ),
          child: SelectableText(
            key.value ?? "",
            textAlign: TextAlign.center,
            style: type(16, FontWeight.w500, cs.onSurface).merge(figures),
          ),
        ),
        verifyPill(copied.value ? "Copied" : "Copy key", () async {
          await Clipboard.setData(ClipboardData(text: key.value ?? ""));
          if (c.mounted) copied.value = true;
        }, tonal: true),
        verifyPill("I saved it", close),
      ],
      _Step.exists => [
        verifyHeader(
          cs,
          Symbols.key_rounded,
          "This account has a recovery key",
          "Another app already keeps a backup of this account's keys. "
              "Enter the recovery key you saved there to unlock your "
              "messages here.",
        ),
        verifyPill("Enter recovery key", close),
      ],
      _Step.unsupported => [
        verifyHeader(
          cs,
          Symbols.error_rounded,
          "Can't set up recovery here",
          "Your server approves new keys in a way Loom can't open yet. Set "
              "up recovery in another Matrix app, then enter the key here.",
          tint: cs.error,
        ),
        verifyPill("Close", close, tonal: true),
      ],
      _Step.failed => [
        verifyHeader(
          cs,
          Symbols.error_rounded,
          "Recovery isn't set up",
          "Loom couldn't finish making your recovery key. Check your "
              "connection and try again.",
          tint: cs.error,
        ),
        verifyPill("Try again", () {
          // The core still has an approval the server never answered.
          final bool approved = wasApproved.value;
          step.value = approved ? _Step.browser : _Step.intro;
          unawaited(run(approved: approved));
        }),
        verifyPill("Close", close, tonal: true),
      ],
    };
    // The system back button is the step's quiet button, and does nothing
    // while the key is being made or is on screen: leaving then would lose
    // the only showing of it.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !busy.value && step.value != _Step.key) close();
      },
      child: SafeArea(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: body,
            ),
          ),
        ),
      ),
    );
  }
}
