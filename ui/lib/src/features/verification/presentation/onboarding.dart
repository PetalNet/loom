// After sign-in: unlock encrypted history before the inbox. Verify with
// another of the account's devices (one broadcast to all of them, emoji in
// verify_sheet.dart), else the recovery key, else skip for now.
import "dart:async";

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty, ObjectFlagProperty;
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";
import "package:shared_preferences/shared_preferences.dart";

import "../../../app/splash.dart";
import "../../../app/theme.dart";
import "../../../components/setup_page.dart";
import "../../../components/unfold.dart";
import "../../../shared/storage.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "recovery_setup.dart";
import "verify_sheet.dart";

/// Shows [child] once this device is verified or the user skipped; until
/// then, the verify step.
class VerifyGate extends HookConsumerWidget {
  const new({required this.child, super.key});
  final Widget child;

  static final _signedIn = Expando<E2eeStatus>();

  /// Reads whether [session] is verified, for sign-in to await while it
  /// still shows "Signing in…": the gate then opens on the unlock step or
  /// the inbox, with no splash between. A failure leaves the gate to ask
  /// again.
  static Future<void> prepare(LoomSession session) async {
    if (session.verification == null) return;
    try {
      _signedIn[session] = await session.e2EeStatus();
    } on Object catch (e) {
      debugPrint("Could not check verification at sign-in: $e");
    }
  }

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession s = ref.watch(currentSessionProvider);
    final SharedPreferences? store = ref.watch(deviceSettingsProvider);
    final ValueNotifier<LoomSession?> dismissed = useState<LoomSession?>(null);
    final Future<E2eeStatus>? checked = useMemoized(
      () => s.verification != null ? s.e2EeStatus() : null,
      [s],
    );
    final AsyncSnapshot<E2eeStatus> status = useFuture(
      checked,
      initialData: _signedIn[s],
      preserveState: false,
    );
    // The saved session record names this device before the core answers,
    // so a device already verified or skipped opens straight to the inbox
    // (#13).
    final String? saved = switch (s) {
      RestoringDevice(:final restoringDeviceId) => restoringDeviceId,
      _ => null,
    };
    final String? device = status.data?.deviceId ?? saved;
    final String? key = device == null || device.isEmpty
        ? null
        : "onboarding.verify.${s.userId()}.$device";
    Future<void> remember() async {
      if (key == null || store == null || store.getBool(key) == true) return;
      try {
        await store.setBool(key, true);
      } on Object catch (e) {
        debugPrint("Could not remember verification onboarding: $e");
      }
    }

    useEffect(() {
      if (status.data?.deviceVerified == true || dismissed.value == s) {
        unawaited(remember());
      }
      return null;
      // remember is a new closure every build; key and store are what it
      // reads, so they stay.
      // ignore_keys: remember, key, store
    }, [s, key, store, status.data, dismissed.value]);
    final DeviceVerification? verification = s.verification;
    if (verification == null) return child;
    Future<void> finish() async {
      if (c.mounted) dismissed.value = s;
    }

    final bool skip =
        dismissed.value == s ||
        status.hasError ||
        status.data?.deviceVerified == true ||
        (key != null && store?.getBool(key) == true);
    return IncomingVerification(
      key: ObjectKey(s),
      onVerified: finish,
      child: skip
          ? child
          : !status.hasData
          ? const Splash()
          : _VerifyStep(
              verification: verification,
              fresh: status.data?.hasIdentity == false,
              onDone: finish,
            ),
    );
  }
}

class _VerifyStep extends HookConsumerWidget {
  const new({
    required this.verification,
    required this.fresh,
    required this.onDone,
  });
  final DeviceVerification verification;

  /// Nobody has set encryption up for this account: there is no other
  /// device to ask and no recovery key to enter, only one to make (#257).
  final bool fresh;
  final Future<void> Function() onDone;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final bool typing = MediaQuery.viewInsetsOf(c).bottom > 0;
    final ValueNotifier<bool> useKey = useState(false);
    // Another app made this account's recovery key: setup found its backup
    // and made nothing, so the key is entered instead.
    final ValueNotifier<bool> hasKey = useState(false);
    final bool setup = fresh && !hasKey.value;
    final TextEditingController keyField = useTextEditingController();
    final ValueNotifier<bool> busy = useState(false);
    final ValueNotifier<String?> error = useState<String?>(null);

    Future<void> recover() async {
      if (busy.value || keyField.text.trim().isEmpty) return;
      busy.value = true;
      error.value = null;
      try {
        await session.recover(recoveryKey: keyField.text.trim());
      } on Object {
        if (c.mounted) {
          error.value = "That key didn't work. Check it and try again.";
        }
        return;
      } finally {
        if (c.mounted) busy.value = false;
      }
      if (c.mounted) await onDone();
    }

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    // Level with the sign-in forms, which have an app bar.
                    padding: const EdgeInsets.fromLTRB(
                      24,
                      kToolbarHeight + 8,
                      24,
                      16,
                    ),
                    children: [
                      SetupHeading(
                        typing: typing,
                        mark: Icon(
                          setup ? Symbols.key_rounded : Symbols.lock_rounded,
                        ),
                        title: setup
                            ? "Protect your messages"
                            : "Unlock your messages",
                        line: setup
                            ? "Set up recovery so your encrypted chats come "
                                  "with you to a new device."
                            : "Confirm it's you so Loom can read your "
                                  "encrypted chats.",
                      ),
                      const SizedBox(height: 32),
                      if (setup) ...[
                        FilledButton(
                          style: setupButton,
                          onPressed: () async {
                            final RecoverySetupResult made = await c
                                .showRecoverySetup();
                            if (!c.mounted) return;
                            if (made == RecoverySetupResult.done) {
                              await onDone();
                            }
                            if (made == RecoverySetupResult.hasKey) {
                              hasKey.value = useKey.value = true;
                            }
                          },
                          child: const Text("Set up recovery"),
                        ),
                        const SizedBox(height: 16),
                        const SetupNote(
                          Symbols.info_rounded,
                          "Loom makes a recovery key for this account and "
                          "shows it once, for you to save.",
                        ),
                      ],
                      if (!fresh) ...[
                        FilledButton(
                          style: setupButton,
                          onPressed: busy.value
                              ? null
                              : () async {
                                  if (await c.showVerification(verification) &&
                                      c.mounted) {
                                    await onDone();
                                  }
                                },
                          child: const Text("Verify with another device"),
                        ),
                        const SizedBox(height: 16),
                        const SetupNote(
                          Symbols.devices_rounded,
                          "Open Beeper or Loom on a device where you're "
                          "signed in and accept the request there.",
                        ),
                        const SizedBox(height: 24),
                      ],
                      if (!setup) ...[
                        Unfold(
                          open: !useKey.value,
                          child: FilledButton.tonal(
                            style: setupButton,
                            onPressed: () => useKey.value = true,
                            child: const SizedBox(
                              width: double.infinity,
                              child: Text(
                                "Use recovery key",
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ),
                        ),
                        if (useKey.value) ...[
                          Padding(
                            padding: const EdgeInsetsDirectional.only(
                              start: 18,
                              bottom: 8,
                            ),
                            child: Text(
                              "Recovery key",
                              style: type(14, FontWeight.w600),
                            ),
                          ),
                          TextField(
                            controller: keyField,
                            style: figures,
                            enabled: !busy.value,
                            autofocus: true,
                            obscureText: true,
                            autocorrect: false,
                            enableSuggestions: false,
                            onSubmitted: (_) => recover(),
                            decoration: InputDecoration(
                              hintText: "The key you saved when you set up",
                              errorText: error.value,
                              errorMaxLines: 3,
                            ),
                          ),
                          const SizedBox(height: 16),
                          FilledButton(
                            style: setupButton,
                            onPressed: busy.value ? null : recover,
                            child: Text(busy.value ? "Unlocking…" : "Unlock"),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                  child: Column(
                    children: [
                      TextButton(
                        onPressed: busy.value ? null : onDone,
                        child: const Text("Skip for now"),
                      ),
                      Text(
                        "You can do this later in Settings › Device "
                        "verification.",
                        textAlign: TextAlign.center,
                        style: type(13, FontWeight.w400, c.muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(
        DiagnosticsProperty<DeviceVerification>("verification", verification),
      )
      ..add(DiagnosticsProperty<bool>("fresh", fresh))
      ..add(ObjectFlagProperty<Future<void> Function()>.has("onDone", onDone));
  }
}
