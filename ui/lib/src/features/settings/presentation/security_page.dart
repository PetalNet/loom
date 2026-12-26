import "dart:async";

import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/settings_rows.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../../verification/application/e2ee_status.dart";
import "../../verification/presentation/verification_page.dart";
import "../application/account_service.dart";
import "account_sessions.dart";

/// Settings › Security (#418), the one place for what protects the account:
/// this device's verification with its key backup and recovery, and the
/// devices signed in ([AccountSessions]). A chat's lock card opens it too.
class SecurityPage extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<SecurityPage> createState() => _SecurityState();
}

class _SecurityState extends ConsumerState<SecurityPage> {
  late final LoomSession _session = ref.read(currentSessionProvider);
  late final AccountService? _service = ref.read(
    accountServiceProvider(_session),
  );
  List<AccountRow>? _devices;
  bool _devicesFailed = false;

  /// Counts the requests for the devices, to tell the latest one's answer.
  int _request = 0;

  /// The answer there is was given before this page opened.
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadDevices());
    // Answered already, for the Settings list, maybe a while ago. Asked again
    // once this page is built: a provider can't change while widgets are.
    if (_asking = !ref.read(e2eeStatusProvider(_session)).isLoading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.invalidate(e2eeStatusProvider(_session));
        setState(() => _asking = false);
      });
    }
  }

  Future<void> _loadDevices() async {
    final AccountService? service = _service;
    if (service == null) return;
    final int request = ++_request;
    List<AccountRow>? devices;
    try {
      devices = await service.devices();
    } on Object {
      // The last list there was stays.
    }
    if (!mounted || request != _request) return;
    setState(() {
      _devices = devices ?? _devices;
      _devicesFailed = devices == null;
    });
  }

  /// Opens [page], and asks afresh for what it may have changed.
  Future<void> _open(Widget page) async {
    await context.openPage<void>(page);
    if (!mounted) return;
    ref.invalidate(e2eeStatusProvider(_session));
    await _loadDevices();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final AsyncValue<E2eeStatus> status = ref.watch(
      e2eeStatusProvider(_session),
    );
    final E2eeStatus? trust = _asking ? null : status.latest;
    final bool? verified = trust?.deviceVerified;
    return Scaffold(
      appBar: AppBar(title: const Text("Security")),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            SettingsGroup(null, [
              SettingsRow(
                verified == null
                    ? "Device verification"
                    : verified
                    ? "This device is verified"
                    : "This device isn’t verified",
                leading: CircleAvatar(
                  radius: 18,
                  backgroundColor: verified ?? false
                      ? colors.primaryContainer
                      : colors.errorContainer,
                  foregroundColor: verified ?? false
                      ? colors.onPrimaryContainer
                      : colors.onErrorContainer,
                  child: Icon(
                    verified ?? false
                        ? Symbols.verified_user_rounded
                        : Symbols.gpp_maybe_rounded,
                    size: 20,
                  ),
                ),
                detail: _asking || status.isLoading
                    ? "Checking…"
                    : trust == null
                    ? "Couldn’t check. Open to verify or restore."
                    : trust.words(
                        ref.watch(keyUploadProvider(_session)).latest,
                      ),
                onTap: () => _open(const VerificationPage()),
              ),
              if (_service case final service?)
                SettingsRow(
                  "Devices",
                  leading: CircleAvatar(
                    radius: 18,
                    backgroundColor: colors.secondaryContainer,
                    foregroundColor: colors.onSecondaryContainer,
                    child: const Icon(Symbols.devices_rounded, size: 20),
                  ),
                  detail: switch (_devices?.length) {
                    null when _devicesFailed => "Couldn’t load",
                    null => "Checking…",
                    1 => "Only this device is signed in",
                    final int n => "$n signed in",
                  },
                  onTap: () => _open(
                    AccountSessions(service: service, initial: _devices),
                  ),
                ),
            ]),
          ],
        ),
      ),
    );
  }
}
