import "dart:async";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        ObjectFlagProperty,
        StringProperty,
        kDebugMode;
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/knot/knot.dart";
import "../../../components/unfold.dart";
import "../../../shared/debug.dart";
import "../../../shared/shown_id.dart";
import "../../session/domain/session.dart";
import "../../verification/presentation/onboarding.dart";
import "../application/sign_in.dart";

/// The sign-in steps that can fail, each with its own fallback text.
enum SignInStep { password, browser, requestCode, code }

/// Short text for a failed sign-in, in the composer-error style. The core's
/// error (anyhow chains, HTTP bodies) never reaches the screen; it goes to
/// the debug log instead.
String signInError(Object e, SignInStep step) {
  final String s = e.toString().toLowerCase();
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
  if (s.contains("an @ in the address")) {
    return "Enter the server's address without an @";
  }
  if (s.contains("not one you typed")) {
    return "That server points to an address you didn't type. "
        "Enter the homeserver itself.";
  }
  if (step == SignInStep.browser) {
    if (s.contains("pop-up blocked")) {
      return "Allow pop-ups for Loom, then try again";
    }
    if (s.contains("no browser")) return "No browser to sign in with";
    if (any(["access_denied", "cancelled by the user"])) {
      return "Sign-in was cancelled";
    }
    if (s.contains("that was shown")) {
      return "The sign-in page moved. Check the server and try again.";
    }
    if (any([
      "registration",
      "not https",
      "not on the homeserver",
      "only safe in the web app",
    ])) {
      return "This server needs a different sign-in";
    }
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

/// The host, and any port, of a server name or a URL, as the core names it.
String _hostOf(String server) {
  final String text = server.trim().toLowerCase();
  final Uri? uri = Uri.tryParse(text.contains("://") ? text : "https://$text");
  if (uri == null) return text;
  return uri.hasPort ? "${uri.host}:${uri.port}" : uri.host;
}

/// `beeper.com` or a host under it, as a server name or a URL.
final _beeperServer = RegExp(
  r"^(https?://)?([^/]+\.)?beeper\.com/?$",
  caseSensitive: false,
);

/// Sign-in through the injected [SignIn]: a password on any homeserver, found
/// from a full Matrix ID through `.well-known`, or Beeper's emailed code when
/// the user picks it, offered for a Beeper server or an email address in
/// place of the Matrix ID. A [SignIn] without passwords gets the code alone.
///
/// A homeserver that signs in on its own web page (OAuth or SSO, #255) gets
/// a button for that, or one for each provider it names: beside the
/// password when it takes both, in its place when it takes none.
class LoginPage extends HookConsumerWidget {
  const new({
    super.key,
    this.initialError,
    this.onSession,
    this.onPreview,
    this.onReplyLines,
  });
  final String? initialError;
  final ValueChanged<LoomSession>? onSession;

  /// Starts the offline preview. Debug builds only.
  final VoidCallback? onPreview;

  /// Opens the reply-line comparison (#350). Debug builds only.
  final VoidCallback? onReplyLines;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final SignIn signIn = ref.watch(signInProvider);
    final ValueNotifier<bool> beeper = useState(!signIn.passwords);
    final TextEditingController server = useTextEditingController();
    final TextEditingController user = useTextEditingController();
    final TextEditingController password = useTextEditingController();
    final TextEditingController email = useTextEditingController();
    final TextEditingController code = useTextEditingController();
    final ValueNotifier<String?> request = useState<String?>(null);
    // Shown on the field it is about.
    final ValueNotifier<({TextEditingController field, String text})?> error =
        useState<({TextEditingController field, String text})?>(null);
    final ValueNotifier<bool> busy = useState(false);
    final ValueNotifier<bool> showPassword = useState(false);
    final bool verify = beeper.value && request.value != null;

    // A full Matrix ID names its homeserver. The field is for a bare username
    // and for an ID whose lookup failed.
    final String typed = useValueListenable(user).text.trim();
    final ValueNotifier<String?> lookupFailed = useState<String?>(null);
    final bool askServer =
        typed.isNotEmpty &&
        (!typed.startsWith("@") || lookupFailed.value == typed);
    final String serverText = useValueListenable(server).text.trim();
    final typedServer = askServer ? serverText : "";
    final bool offerBeeper =
        _email.hasMatch(typed) ||
        _beeperServer.hasMatch(
          typedServer.isEmpty && typed.startsWith("@")
              ? typed.substring(typed.indexOf(":") + 1)
              : typedServer,
        );

    // What the server named so far signs in with, looked up when typing
    // pauses, so the page offers what will work before anything is sent.
    final lookedUp = typedServer.isNotEmpty
        ? "\n$typedServer"
        : _matrixId.hasMatch(typed)
        ? typed
        : "";
    final ValueNotifier<({String of, SignInServer server})?> found =
        useState<({String of, SignInServer server})?>(null);
    final SignInServer? offered = found.value?.of == lookedUp
        ? found.value?.server
        : null;
    final bool offersBrowser = !beeper.value && (offered?.browser ?? false);
    // Without a password to take, the fields for one would do nothing.
    final bool asksPassword = !offersBrowser || offered!.password;
    // The server that was typed. Its own discovery can name any other to
    // take the sign-in, and then the page says which.
    final String named = _hostOf(
      typedServer.isNotEmpty
          ? typedServer
          : typed.substring(typed.indexOf(":") + 1),
    );
    // The lookup that stopped a sign-in to show which server takes it.
    final ValueNotifier<String?> sendsTo = useState<String?>(null);
    // Loom was closed while the last sign-in had the browser open.
    final ValueNotifier<bool> cutOff = useState(false);
    useEffect(() {
      signIn.browserCutOff().then((it) {
        if (it && c.mounted) cutOff.value = true;
      }).ignore();
      return null;
    }, [signIn]);
    // The browser has the sign-in page open and has not come back.
    final ValueNotifier<bool> waiting = useState(false);

    /// The server to sign [account] in to. A server typed in the visible
    /// homeserver field wins over the Matrix ID's. A lookup the user asked
    /// for ([asked]) that fails brings up the homeserver field.
    Future<SignInServer> discover(String account, {bool asked = true}) async {
      final of = lookedUp;
      final SignInServer server = await signIn
          .discover(
            user: typedServer.isEmpty ? account : "",
            homeserver: typedServer,
          )
          .catchError((Object e, StackTrace stack) {
            if (c.mounted && asked) lookupFailed.value = account;
            Error.throwWithStackTrace(e, stack);
          });
      if (c.mounted) {
        if (typedServer.isEmpty && asked) lookupFailed.value = null;
        found.value = (of: of, server: server);
      }
      return server;
    }

    // The newest build's lookup, for the timer below to call.
    final ObjectRef<VoidCallback> lookup = useRef<VoidCallback>(() {})
      ..value = () => unawaited(
        // A failed lookup says so when the user asks to sign in.
        discover(typed, asked: false).then((_) {}, onError: (Object _) {}),
      );
    final known = found.value?.of == lookedUp;
    useEffect(() {
      if (beeper.value || lookedUp.isEmpty || known) return null;
      final pause = Timer(
        const Duration(milliseconds: 700),
        () => lookup.value(),
      );
      return pause.cancel;
    }, [lookedUp, beeper.value, known, lookup]);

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
      final SignInStep step = !beeper.value
          ? SignInStep.password
          : request.value == null
          ? SignInStep.requestCode
          : SignInStep.code;
      TextEditingController field = switch (step) {
        SignInStep.password || SignInStep.browser => user,
        SignInStep.requestCode => email,
        SignInStep.code => code,
      };
      try {
        if (!beeper.value) {
          final String account = user.text.trim();
          if (account.isEmpty) {
            throw const FormatException("Enter your Matrix ID");
          }
          if (account.startsWith("@") && !_matrixId.hasMatch(account)) {
            throw const FormatException(_fullMatrixId);
          }
          final String secret = password.text;
          if (secret.isEmpty) {
            field = password;
            throw const FormatException("Enter your password");
          }
          // Typed since this page was last drawn: what it shows, and
          // `offered`, are about another account or server.
          if (account != typed || server.text.trim() != serverText) return;
          if (typedServer.isNotEmpty) field = server;
          final String typedAt = server.text;
          // The server on screen, if one is: the lookup is not made again,
          // so a second answer can't send the password anywhere else.
          final SignInServer found = offered ?? await discover(account);
          // The fields stay open during the lookup. What is typed there since
          // is for another try, and never for the server just found.
          if (!c.mounted ||
              user.text.trim() != account ||
              server.text != typedAt ||
              password.text != secret) {
            return;
          }
          if (!found.password) {
            // The page has just changed to offer the browser, if it can.
            if (found.browser) return;
            throw const FormatException(
              "This server needs a different sign-in",
            );
          }
          // Pressed before the page could say that another server than the
          // one typed takes the password. It does now; nothing is sent
          // until the button is pressed again.
          if (offered == null && _hostOf(found.homeserver) != named) {
            sendsTo.value = lookedUp;
            return;
          }
          field = password;
          await done(
            await signIn.password(
              homeserver: found.homeserver,
              user: account,
              password: secret,
            ),
          );
        } else if (request.value == null) {
          if (!_email.hasMatch(email.text.trim())) {
            throw const FormatException("Enter an email address");
          }
          final String id = await signIn.requestCode(email.text.trim());
          if (c.mounted) {
            FocusScope.of(c).unfocus();
            request.value = id;
          }
        } else {
          await done(
            await signIn.code(request: request.value!, code: code.text.trim()),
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

    /// Signs in on the server's own page, in the browser. Opens it at
    /// once, inside the tap, then waits for it to come back.
    Future<void> viaBrowser(String? provider) async {
      final String? homeserver = offered?.homeserver;
      final String? shown = offered?.page;
      if (busy.value || homeserver == null || shown == null) return;
      // Typed since this page was last drawn, as in `proceed`.
      if (user.text.trim() != typed || server.text.trim() != serverText) return;
      error.value = null;
      busy.value = true;
      waiting.value = true;
      try {
        await done(
          await signIn.browser(
            homeserver: homeserver,
            shown: shown,
            provider: provider,
          ),
        );
      } on BrowserSignInCancelled {
        // The user's own choice needs no message.
      } on Object catch (e) {
        trace("sign-in failed: $e");
        if (c.mounted) {
          error.value = (
            field: typedServer.isEmpty ? user : server,
            text: signInError(e, SignInStep.browser),
          );
        }
      } finally {
        if (c.mounted) {
          busy.value = false;
          waiting.value = false;
        }
      }
    }

    // Leaving the page gives up on the browser.
    useEffect(() => signIn.cancelBrowser, [signIn]);

    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(4),
    );
    // The buttons keep their last shape while they fold away.
    final ObjectRef<SignInServer?> drawn = useRef<SignInServer?>(null);
    if (offersBrowser) drawn.value = offered;
    final List<({String id, String name})> providers =
        drawn.value?.providers ?? const [];
    final bool alone = !(drawn.value?.password ?? true);
    final String? page = drawn.value?.page;
    final String homeserver = _hostOf(offered?.homeserver ?? "");
    Widget elsewhere(String text) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Text(text, style: type(14, FontWeight.w400, c.muted)),
    );
    Widget browserButton(String label, String? provider) {
      void onPressed() => unawaited(viaBrowser(provider));
      final child = Text(label, textAlign: TextAlign.center);
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        // The one way in is the page's main button; beside a password it
        // is the quieter of the two.
        child: !alone
            ? OutlinedButton(
                onPressed: busy.value ? null : onPressed,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 50),
                  shape: shape,
                ),
                child: child,
              )
            : FilledButton(
                onPressed: busy.value ? null : onPressed,
                style: FilledButton.styleFrom(
                  backgroundColor: blue,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(0, 50),
                  shape: shape,
                ),
                child: child,
              ),
      );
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
                        ? "Code sent to ${email.text.trim()}"
                        : beeper.value
                        ? "Continue with your Beeper email address."
                        : "Use your Matrix account.",
                    style: type(16, FontWeight.w400, c.muted),
                  ),
                  Unfold(
                    open: cutOff.value && !waiting.value,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 24),
                      child: Text(
                        "Your last sign-in did not finish. Loom was closed "
                        "while your browser was open, so please start it "
                        "again.",
                        style: type(16),
                      ),
                    ),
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
                    Unfold(
                      open: asksPassword,
                      child: field(
                        "Password",
                        password,
                        secret: true,
                        last: true,
                        autofill: const [AutofillHints.password],
                      ),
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
                  Unfold(
                    open: asksPassword,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (!beeper.value &&
                            homeserver.isNotEmpty &&
                            homeserver != named)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: elsewhere(
                              sendsTo.value == lookedUp
                                  ? "Your account signs in to ${shownId(homeserver)}. "
                                        "Press Open inbox again to send your "
                                        "password there."
                                  : "Signs in to ${shownId(homeserver)}",
                            ),
                          ),
                        FilledButton(
                          onPressed: busy.value ? null : proceed,
                          style: FilledButton.styleFrom(
                            backgroundColor: blue,
                            foregroundColor: Colors.white,
                            minimumSize: const Size(0, 50),
                            shape: shape,
                          ),
                          child: Text(
                            busy.value && !waiting.value
                                ? "Signing in…"
                                : verify || !beeper.value
                                ? "Open inbox"
                                : "Continue",
                          ),
                        ),
                      ],
                    ),
                  ),
                  Unfold(
                    open: offersBrowser,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (page != null && page != named)
                          elsewhere("Opens ${shownId(page)}"),
                        if (providers.isEmpty)
                          browserButton("Continue with SSO", null)
                        else
                          for (final p in providers)
                            browserButton("Continue with ${p.name}", p.id),
                        Unfold(
                          open: waiting.value,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    "Finish signing in in your browser.",
                                    style: type(14, FontWeight.w400, c.muted),
                                  ),
                                ),
                                TextButton(
                                  onPressed: signIn.cancelBrowser,
                                  child: const Text("Cancel"),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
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
                  if (signIn.passwords &&
                      !verify &&
                      (beeper.value || offerBeeper))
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
                  if (kDebugMode && onReplyLines != null)
                    TextButton(
                      onPressed: busy.value ? null : onReplyLines,
                      child: const Text("Compare reply lines"),
                    ),
                  if (signIn.note(codeSent: verify) case final note?)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Symbols.info_rounded, size: 16, color: c.muted),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            note,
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
      ..add(StringProperty("initialError", initialError))
      ..add(
        ObjectFlagProperty<ValueChanged<LoomSession>?>.has(
          "onSession",
          onSession,
        ),
      )
      ..add(ObjectFlagProperty<VoidCallback?>.has("onPreview", onPreview))
      ..add(
        ObjectFlagProperty<VoidCallback?>.has("onReplyLines", onReplyLines),
      );
  }
}

/// How safe Beeper's emailed code is, in an M3 rich tooltip: on hover, on
/// keyboard focus, or on a tap until the next one.
class _EmailCodeInfo extends HookWidget {
  const new();

  @override
  Widget build(BuildContext c) {
    final GlobalKey<TooltipState> tooltip = useMemoized(
      GlobalKey<TooltipState>.new,
    );
    final ThemeData(:ColorScheme colorScheme, :TextTheme textTheme) = Theme.of(
      c,
    );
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
