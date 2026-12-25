// The way into Loom on made-up accounts, for a test phone: the welcome
// screen, both sign-ins, the unlock step and the choices after it, ending in
// the preview's inbox. Nothing is sent anywhere, and every start begins again
// from the welcome screen.
//
//   dart tool/build_apk.dart android-arm64 --test-app -t lib/preview_first_run.dart
import "dart:async";

import "package:flutter/widgets.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:shared_preferences/shared_preferences.dart";

import "src/app/app.dart";
import "src/features/auth/application/sign_in.dart";
import "src/features/preview/application/preview.dart";
import "src/features/preview/data/mock_session.dart";
import "src/features/session/domain/session.dart";
import "src/shared/storage.dart";

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final SharedPreferences settings = await SharedPreferences.getInstance();
  for (final String key in settings.getKeys()) {
    if (key.startsWith("onboarding.")) await settings.remove(key);
  }
  runApp(
    ProviderScope(
      overrides: [
        deviceSettingsProvider.overrideWithValue(settings),
        ...previewOverrides(MockLoom(), signedIn: false, signIn: _SignIn()),
      ],
      child: const LoomApp(),
    ),
  );
}

/// About as long as a server takes, so the waiting states are seen.
Future<void> _aMoment() =>
    Future<void>.delayed(const Duration(milliseconds: 900));

/// Servers of every kind sign-in handles, told apart by the name typed.
final class _SignIn implements SignIn {
  Completer<LoomSession>? _browser;

  @override
  bool get passwords => true;

  @override
  String? note({required bool codeSent}) => codeSent
      ? "Test app: the code is 123456. Any other is refused."
      : "Test app: nothing is sent, and any made-up address works. Matrix "
            "servers to try: example.org, both.example, web.example, "
            "moved.example, down.example. @new:example.org is a new "
            "account. The password “wrong” is refused.";

  @override
  Future<SignInServer> discover({
    required String user,
    String homeserver = "",
  }) async {
    await _aMoment();
    final String host = homeserver.isNotEmpty
        ? homeserver
        : user.contains(":")
        ? user.substring(user.indexOf(":") + 1)
        : throw StateError("no homeserver");
    if (host == "down.example") throw StateError("error sending request");
    final web = host == "web.example";
    return (
      homeserver: host == "moved.example"
          ? "https://matrix.elsewhere.example"
          : "https://$host",
      password: !web,
      browser: web || host == "both.example",
      page: web ? "account.web.example" : host,
      providers: host == "both.example"
          ? const [
              (id: "one", name: "Example ID"),
              (id: "two", name: "Works Login"),
            ]
          : const <({String id, String name})>[],
    );
  }

  @override
  Future<LoomSession> browser({
    required String homeserver,
    required String shown,
    String? provider,
  }) {
    // No browser is opened: the wait shows for a while, then ends as if the
    // person had signed in there.
    final back = Completer<LoomSession>();
    _browser = back;
    Timer(const Duration(seconds: 6), () {
      if (!back.isCompleted) back.complete(_Account());
    });
    return back.future;
  }

  @override
  void cancelBrowser() {
    final Completer<LoomSession>? back = _browser;
    if (back != null && !back.isCompleted) {
      back.completeError(const BrowserSignInCancelled());
    }
  }

  @override
  Future<bool> browserCutOff() async => false;

  @override
  Future<LoomSession> password({
    required String homeserver,
    required String user,
    required String password,
  }) async {
    await _aMoment();
    if (password == "wrong") throw StateError("M_FORBIDDEN");
    return _Account(isNew: user.startsWith("@new:"));
  }

  @override
  Future<String> requestCode(String email) async {
    await _aMoment();
    return "preview";
  }

  @override
  Future<LoomSession> code({
    required String request,
    required String code,
  }) async {
    await _aMoment();
    if (code != "123456") throw StateError("http 403");
    return _Account();
  }
}

/// The preview's inbox on a device that is still to be verified: against
/// another device, or, for one that [isNew], with a new recovery key.
class _Account extends MockLoom implements DeviceVerification {
  new({this.isNew = false})
    : super(typingDemo: true, longMessages: true, invites: previewInvites);
  final bool isNew;
  bool _verified = false;
  String _state = "requested";
  int _polls = 0;

  static const _emoji = [
    ("🐶", "Dog"),
    ("🌵", "Cactus"),
    ("🍕", "Pizza"),
    ("🚀", "Rocket"),
    ("🎸", "Guitar"),
    ("🔔", "Bell"),
    ("⚓", "Anchor"),
  ];

  @override
  DeviceVerification get verification => this;

  @override
  Future<E2eeStatus> e2EeStatus() async => E2eeStatus(
    deviceId: "PREVIEW",
    recovery: _verified ? "Enabled" : "Disabled",
    backup: _verified ? "Enabled" : "Unknown",
    crossSigningComplete: _verified,
    deviceVerified: _verified,
    hasIdentity: !isNew || _verified,
  );

  @override
  Future<void> recover({required String recoveryKey}) async {
    await _aMoment();
    if (recoveryKey == "wrong") throw StateError("Wrong key");
    _verified = true;
  }

  @override
  Future<RecoverySetup> setupRecovery({
    String? password,
    bool approved = false,
  }) async {
    await _aMoment();
    _verified = true;
    return const RecoverySetup(
      state: RecoverySetupState.done,
      recoveryKey: "EsTc 1234 abcd 5678 EFGH 9012 ijkl 3456",
    );
  }

  @override
  Future<String?> incomingVerification() async => null;

  @override
  Future<String> requestSelfVerification() async {
    _state = "requested";
    _polls = 0;
    return "flow";
  }

  /// The other device answers by itself after a few looks.
  @override
  Future<VerificationSnapshot> verificationState({
    required String flowId,
  }) async {
    if (_state == "requested" && ++_polls > 4) _state = "sas";
    final sas = _state == "sas";
    return VerificationSnapshot(
      state: _state,
      emoji: [
        if (sas)
          for (final (e, _) in _emoji) e,
      ],
      emojiNames: [
        if (sas)
          for (final (_, name) in _emoji) name,
      ],
    );
  }

  @override
  Future<void> verificationAction({
    required String flowId,
    required VerificationAction action,
  }) async {
    if (action == VerificationAction.confirmMatch) {
      _state = "done";
      _verified = true;
    }
    if (action == VerificationAction.cancel) _state = "cancelled";
  }

  @override
  Future<String> requestUserVerification({required String userId}) =>
      throw UnsupportedError("The test app has nobody to verify.");

  @override
  Future<UserTrust> trustOf({required String userId}) async =>
      const UserTrust(verified: false, canVerify: false);
}
