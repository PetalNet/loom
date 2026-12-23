import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        ObjectFlagProperty,
        StringProperty,
        kDebugMode;
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/knot/knot.dart";
import "../../../shared/debug.dart";
import "../../preview/data/mock_session.dart"
    show beeperLogin, beeperRequestCode;
import "../../session/data/live_session.dart";
import "../../session/domain/session.dart";
import "../../verification/presentation/onboarding.dart";

/// The sign-in steps that can fail, each with its own fallback text.
enum SignInStep { password, requestCode, code }

/// Short text for a failed sign-in, in the composer-error style. The core's
/// error (anyhow chains, HTTP bodies) never reaches the screen; it goes to
/// the debug log instead.
String signInError(Object e, SignInStep step) {
  final s = e.toString().toLowerCase();
  bool any(List<String> words) => words.any(s.contains);
  if (any(["m_forbidden", "invalid username or password"])) {
    // Servers don't say whether the account exists.
    return step == SignInStep.code
        ? "Wrong or expired code"
        : "Wrong Matrix ID or password";
  }
  if (s.contains("m_user_deactivated")) return "This account is deactivated";
  if (any(["m_limit_exceeded", "429"])) {
    return "Too many tries. Wait a minute and try again.";
  }
  if (any(["m_unrecognized", "unknown login type", "unsupported login"])) {
    return "This server needs a different sign-in";
  }
  if (s.contains("no homeserver")) {
    return _fullMatrixId;
  }
  if (any([
    "discovery",
    "login flows",
    "error sending request",
    "failed to fetch",
    "networkerror",
    "dns",
    "connect",
    "timed out",
    "timeout",
    "invalid server name",
    "well-known",
    "builder error",
  ])) {
    return "Can't reach that server";
  }
  return switch (step) {
    SignInStep.code when s.contains("http 4") => "Wrong or expired code",
    SignInStep.requestCode => "Couldn't send a code. Try again.",
    _ => "Couldn't sign in. Try again.",
  };
}

const _fullMatrixId = "Enter your full Matrix ID, like @you:example.org";

/// The shape of a full Matrix ID. The server judges the characters: older
/// accounts can have uppercase letters and symbols.
final _matrixId = RegExp(r"^@[^\s:]+:[^\s:]\S*$");

final _email = RegExp(r"^[^@\s]+@[^@\s]+\.[^@\s]+$");

/// `beeper.com` or a host under it, as a server name or a URL.
final _beeperServer = RegExp(
  r"^(https?://)?([^/]+\.)?beeper\.com/?$",
  caseSensitive: false,
);

/// Sign-in. Live: a password on any homeserver, found from a full Matrix ID
/// through `.well-known`, or Beeper's emailed code when the user picks it,
/// offered for a Beeper server or an email address in place of the Matrix ID.
/// Preview: the Beeper code screen with the fixed code 123456, no email sent.
class LoginPage extends HookWidget {
  const new({
    super.key,
    this.live = false,
    this.initialError,
    this.onSession,
    this.onPreview,
  });
  final bool live;
  final String? initialError;
  final ValueChanged<LoomSession>? onSession;

  /// Starts the offline preview. Debug builds only.
  final VoidCallback? onPreview;

  /// Always true outside debug builds, which compiles the preview's sign-in
  /// and its fixture account out of them.
  bool get _live => !kDebugMode || live;

  @override
  Widget build(BuildContext c) {
    final beeper = useState(!_live);
    final server = useTextEditingController();
    final user = useTextEditingController();
    final password = useTextEditingController();
    final email = useTextEditingController();
    final code = useTextEditingController();
    final request = useState<String?>(null);
    // Shown on the field it is about.
    final error = useState<({TextEditingController field, String text})?>(null);
    final busy = useState(false);
    final showPassword = useState(false);
    final verify = beeper.value && request.value != null;

    // A full Matrix ID names its homeserver. The field is for a bare username
    // and for an ID whose lookup failed.
    final typed = useValueListenable(user).text.trim();
    final lookupFailed = useState<String?>(null);
    final askServer =
        typed.isNotEmpty &&
        (!typed.startsWith("@") || lookupFailed.value == typed);
    final serverText = useValueListenable(server).text.trim();
    final typedServer = askServer ? serverText : "";
    final offerBeeper =
        _email.hasMatch(typed) ||
        _beeperServer.hasMatch(
          typedServer.isEmpty && typed.startsWith("@")
              ? typed.substring(typed.indexOf(":") + 1)
              : typedServer,
        );

    /// The homeserver URL to sign [account] in to. A server typed in the
    /// visible homeserver field wins over the Matrix ID's.
    Future<String> discover(String account) async {
      final found =
          await LiveSession.discover(
            user: typedServer.isEmpty ? account : "",
            homeserver: typedServer,
          ).catchError((Object e, StackTrace stack) {
            if (c.mounted) lookupFailed.value = account;
            Error.throwWithStackTrace(e, stack);
          });
      if (c.mounted && typedServer.isEmpty) lookupFailed.value = null;
      if (!found.password) {
        throw const FormatException("This server needs a different sign-in");
      }
      return found.homeserver;
    }

    Future<void> done(LoomSession session) async {
      await VerifyGate.prepare(session);
      if (!c.mounted) return;
      if (onSession case final onSession?) {
        onSession(session);
      } else {
        Navigator.pop(c, session);
      }
    }

    Future<void> proceed() async {
      if (busy.value) return;
      error.value = null;
      busy.value = true;
      final step = !beeper.value
          ? SignInStep.password
          : request.value == null
          ? SignInStep.requestCode
          : SignInStep.code;
      var field = switch (step) {
        SignInStep.password => user,
        SignInStep.requestCode => email,
        SignInStep.code => code,
      };
      try {
        if (!beeper.value) {
          final account = user.text.trim();
          if (account.isEmpty) {
            throw const FormatException("Enter your Matrix ID");
          }
          if (account.startsWith("@") && !_matrixId.hasMatch(account)) {
            throw const FormatException(_fullMatrixId);
          }
          if (password.text.isEmpty) {
            field = password;
            throw const FormatException("Enter your password");
          }
          if (typedServer.isNotEmpty) field = server;
          final homeserver = await discover(account);
          if (!c.mounted) return;
          field = password;
          await done(
            await LiveSession.password(
              homeserver: homeserver,
              user: account,
              password: password.text,
            ),
          );
        } else if (request.value == null) {
          if (!_email.hasMatch(email.text.trim())) {
            throw const FormatException("Enter an email address");
          }
          final id = _live
              ? await LiveSession.requestCode(email.text.trim())
              : await beeperRequestCode(email: email.text.trim());
          if (c.mounted) {
            FocusScope.of(c).unfocus();
            request.value = id;
          }
        } else {
          await done(
            _live
                ? await LiveSession.login(request.value!, code.text.trim())
                : await beeperLogin(
                    dataDir: "preview",
                    request: request.value!,
                    code: code.text,
                  ),
          );
        }
      } on FormatException catch (e) {
        if (c.mounted) error.value = (field: field, text: e.message);
      } on Object catch (e) {
        trace("sign-in failed: $e");
        if (c.mounted) {
          error.value = (field: field, text: signInError(e, step));
        }
      } finally {
        if (c.mounted) busy.value = false;
      }
    }

    Widget field(
      String label,
      TextEditingController controller, {
      String? hint,
      bool secret = false,
      bool last = false,
      TextInputType? keyboard,
      List<TextInputFormatter>? formatters,
      Iterable<String>? autofill,
    }) {
      final failed = error.value?.field == controller;
      return Padding(
        // Keeps focus in place when the homeserver field comes or goes.
        key: ValueKey(label),
        // M3's least space between text fields.
        padding: const EdgeInsets.only(bottom: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(label, style: type(14, FontWeight.w600)),
            const SizedBox(height: 8),
            TextField(
              controller: controller,
              obscureText: secret && !showPassword.value,
              autocorrect: false,
              // A shown password must not reach the keyboard's dictionary.
              enableSuggestions: !secret,
              keyboardType: keyboard,
              inputFormatters: formatters,
              autofillHints: autofill,
              textInputAction: last
                  ? TextInputAction.done
                  : TextInputAction.next,
              onSubmitted: last ? (_) => proceed() : null,
              decoration: InputDecoration(
                hintText: hint,
                errorText: failed ? error.value?.text : null,
                errorMaxLines: 3,
                // The toggle stays on a failed password, to check for typos.
                suffixIcon: secret
                    ? IconButton(
                        tooltip: showPassword.value
                            ? "Hide password"
                            : "Show password",
                        onPressed: () =>
                            showPassword.value = !showPassword.value,
                        icon: Icon(
                          showPassword.value
                              ? Symbols.visibility_off_rounded
                              : Symbols.visibility_rounded,
                        ),
                      )
                    : failed
                    ? const Icon(Symbols.error_rounded, fill: 1)
                    : null,
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: AutofillGroup(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(24, 34, 24, 24),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: verify || beeper.value
                        ? Icon(
                            verify
                                ? Symbols.mark_email_read_rounded
                                : Symbols.mail_rounded,
                            size: 40,
                          )
                        : const Knot(size: 48),
                  ),
                  const SizedBox(height: 32),
                  Text(
                    verify ? "Enter your code" : "Sign in to Loom",
                    style: type(36, FontWeight.w500),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    verify
                        ? "${_live ? "Code sent to" : "Preview code for"} ${email.text.trim()}"
                        : beeper.value
                        ? "Continue with your Beeper email address."
                        : "Use your Matrix account.",
                    style: type(16, FontWeight.w400, c.muted),
                  ),
                  const SizedBox(height: 32),
                  if (!beeper.value) ...[
                    field(
                      "Matrix ID",
                      user,
                      hint: "@you:example.org",
                      autofill: const [AutofillHints.username],
                    ),
                    if (askServer)
                      field(
                        "Homeserver",
                        server,
                        hint: "example.org",
                        keyboard: TextInputType.url,
                        autofill: const [AutofillHints.url],
                      ),
                    field(
                      "Password",
                      password,
                      secret: true,
                      last: true,
                      autofill: const [AutofillHints.password],
                    ),
                  ] else if (verify)
                    field(
                      "Six-digit code",
                      code,
                      hint: "000000",
                      last: true,
                      keyboard: TextInputType.number,
                      formatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(6),
                      ],
                      autofill: const [AutofillHints.oneTimeCode],
                    )
                  else
                    field(
                      "Email address",
                      email,
                      hint: "you@example.org",
                      last: true,
                      keyboard: TextInputType.emailAddress,
                      autofill: const [AutofillHints.email],
                    ),
                  FilledButton(
                    onPressed: busy.value ? null : proceed,
                    style: FilledButton.styleFrom(
                      backgroundColor: blue,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 50),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    child: Text(
                      busy.value
                          ? "Signing in…"
                          : verify || !beeper.value
                          ? "Open inbox"
                          : "Continue",
                    ),
                  ),
                  if (verify)
                    TextButton(
                      onPressed: () {
                        request.value = null;
                        error.value = null;
                        code.clear();
                      },
                      child: const Text("Change email"),
                    ),
                  if (_live && !verify && (beeper.value || offerBeeper))
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(
                          child: TextButton(
                            onPressed: busy.value
                                ? null
                                : () {
                                    if (!beeper.value &&
                                        _email.hasMatch(typed)) {
                                      email.text = typed;
                                    }
                                    beeper.value = !beeper.value;
                                    error.value = null;
                                  },
                            child: Text(
                              beeper.value
                                  ? "Use a Matrix password instead"
                                  : "Use a Beeper email instead",
                            ),
                          ),
                        ),
                        if (!beeper.value) const _EmailCodeInfo(),
                      ],
                    ),
                  const SizedBox(height: 20),
                  if (initialError case final message?) Text(message),
                  if (kDebugMode && onPreview != null)
                    TextButton(
                      onPressed: busy.value ? null : onPreview,
                      child: const Text("Explore offline preview"),
                    ),
                  if (!_live)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Symbols.science_rounded,
                          size: 16,
                          color: c.muted,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            verify
                                ? "Use 123456 in this preview."
                                : "UI preview. No email will be sent.",
                            style: type(13, FontWeight.w400, c.muted),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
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
      ..add(DiagnosticsProperty<bool>("live", live))
      ..add(StringProperty("initialError", initialError))
      ..add(
        ObjectFlagProperty<ValueChanged<LoomSession>?>.has(
          "onSession",
          onSession,
        ),
      )
      ..add(ObjectFlagProperty<VoidCallback?>.has("onPreview", onPreview));
  }
}

/// How safe Beeper's emailed code is, in an M3 rich tooltip: on hover, on
/// keyboard focus, or on a tap until the next one.
class _EmailCodeInfo extends HookWidget {
  const new();

  @override
  Widget build(BuildContext c) {
    final tooltip = useMemoized(GlobalKey<TooltipState>.new);
    final ThemeData(:colorScheme, :textTheme) = Theme.of(c);
    return Tooltip(
      key: tooltip,
      richMessage: TextSpan(
        children: [
          TextSpan(
            text: "Email code security\n",
            style: textTheme.titleSmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const TextSpan(
            text:
                "Your email and code go straight to Beeper, never through a "
                "Loom server. Anyone with the code can sign in as you, so "
                "don't share it.",
          ),
        ],
      ),
      textStyle: textTheme.bodyMedium?.copyWith(
        color: colorScheme.onSurfaceVariant,
      ),
      constraints: const BoxConstraints(maxWidth: 320),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        boxShadow: kElevationToShadow[3],
      ),
      exitDuration: const Duration(milliseconds: 1500),
      triggerMode: TooltipTriggerMode.manual,
      showOnFocus: true,
      child: IconButton(
        onPressed: () => tooltip.currentState?.ensureTooltipVisible(),
        iconSize: 20,
        color: colorScheme.onSurfaceVariant,
        icon: const Icon(
          Symbols.info_rounded,
          semanticLabel: "About email code security",
        ),
      ),
    );
  }
}
