import "dart:async";

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        ObjectFlagProperty,
        StringProperty,
        kDebugMode;
import "package:flutter/services.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:flutter_svg/flutter_svg.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/network_mark.dart";
import "../../../components/setup_page.dart";
import "../../../components/unfold.dart";
import "../../../shared/debug.dart";
import "../../../shared/shown_id.dart";
import "../../onboarding/application/first_run.dart";
import "../../session/domain/session.dart";
import "../../verification/presentation/onboarding.dart";
import "../application/sign_in.dart";
import "welcome.dart";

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

/// The kinds of account the welcome screen asks between.
enum _Account { beeper, matrix }

/// Sign-in through the injected [SignIn]. [Welcome] asks which account it is
/// with: Beeper's emailed code, or a password on any homeserver, found from a
/// full Matrix ID through `.well-known`. The Matrix form still offers the code
/// for a Beeper server or an email address in place of the Matrix ID. A
/// [SignIn] without passwords gets the code alone, with no welcome.
///
/// Back goes from the code to the email address, and from a form to the
/// welcome screen.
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
    final bool typing = MediaQuery.viewInsetsOf(c).bottom > 0;
    final ValueNotifier<_Account?> account = useState<_Account?>(
      signIn.passwords ? null : _Account.beeper,
    );
    final beeper = account.value == _Account.beeper;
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
    final bool verify = beeper && request.value != null;
    final ValueNotifier<bool> resent = useState(false);
    // Where the code went, whatever the field came to say while it was sent.
    final ObjectRef<String> sentTo = useRef("");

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
    final bool offersBrowser = !beeper && (offered?.browser ?? false);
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
      if (beeper || lookedUp.isEmpty || known) return null;
      final pause = Timer(
        const Duration(milliseconds: 700),
        () => lookup.value(),
      );
      return pause.cancel;
    }, [lookedUp, beeper, known, lookup]);

    Future<void> done(LoomSession session) async {
      await VerifyGate.prepare(session);
      if (!c.mounted) return;
      // The steps after sign-in are for an account new to this device (#446).
      beginFirstRun(ref, session);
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
      final SignInStep step = !beeper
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
        if (!beeper) {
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
          final String address = email.text.trim();
          if (!_email.hasMatch(address)) {
            throw const FormatException("Enter an email address");
          }
          final String id = await signIn.requestCode(address);
          if (c.mounted) {
            FocusScope.of(c).unfocus();
            sentTo.value = address;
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
        final LoomSession session = await signIn.browser(
          homeserver: homeserver,
          shown: shown,
          provider: provider,
        );
        // Signed in: there is no longer a wait for Back to give up on.
        if (c.mounted) waiting.value = false;
        await done(session);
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

    /// Sends another code, for one that never came or ran out.
    Future<void> resend() async {
      if (busy.value) return;
      error.value = null;
      resent.value = false;
      busy.value = true;
      try {
        final String id = await signIn.requestCode(sentTo.value);
        if (c.mounted) {
          request.value = id;
          code.clear();
          resent.value = true;
        }
      } on Object catch (e) {
        trace("sign-in failed: $e");
        if (c.mounted) {
          error.value = (
            field: code,
            text: signInError(e, SignInStep.requestCode),
          );
        }
      } finally {
        if (c.mounted) busy.value = false;
      }
    }

    void show(_Account? next) {
      // The next step's own field can then take the keyboard.
      FocusManager.instance.primaryFocus?.unfocus();
      error.value = null;
      password.clear();
      showPassword.value = false;
      account.value = next;
    }

    void changeEmail() {
      FocusManager.instance.primaryFocus?.unfocus();
      error.value = null;
      request.value = null;
      resent.value = false;
      code.clear();
    }

    final welcome = account.value == null;
    // Where Back leaves the page rather than going a step back in it. While
    // an answer is on its way there is nothing to go back to, except from
    // the browser, whose wait can be given up.
    final bool leaves =
        welcome || !signIn.passwords && !verify || busy.value && !waiting.value;
    void back() {
      if (waiting.value) signIn.cancelBrowser();
      verify ? changeEmail() : show(null);
    }

    // The buttons keep their last shape while they fold away.
    final ObjectRef<SignInServer?> drawn = useRef<SignInServer?>(null);
    if (offersBrowser) drawn.value = offered;
    final List<({String id, String name})> providers =
        drawn.value?.providers ?? const [];
    final bool alone = !(drawn.value?.password ?? true);
    final String? page = drawn.value?.page;
    final String homeserver = _hostOf(offered?.homeserver ?? "");
    Widget browserButton(String label, String? provider) {
      final VoidCallback? onPressed = busy.value
          ? null
          : () => unawaited(viaBrowser(provider));
      final child = Text(label, textAlign: TextAlign.center);
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        // The one way in is the page's main button; beside a password it
        // is the quieter of the two.
        child: alone
            ? FilledButton(
                onPressed: onPressed,
                style: setupButton,
                child: child,
              )
            : FilledButton.tonal(
                onPressed: onPressed,
                style: setupButton,
                child: child,
              ),
      );
    }

    Widget field(
      String label,
      TextEditingController controller, {
      String? hint,
      bool secret = false,
      bool first = false,
      bool last = false,
      bool digits = false,
      TextInputType? keyboard,
      List<TextInputFormatter>? formatters,
      Iterable<String>? autofill,
      ValueChanged<String>? onChanged,
    }) {
      final failed = error.value?.field == controller;
      final TextStyle? wide = digits
          ? figures.merge(type(28, FontWeight.w600).copyWith(letterSpacing: 12))
          : null;
      return Padding(
        // Keeps focus in place when the homeserver field comes or goes.
        key: ValueKey(label),
        // M3's least space between text fields.
        padding: const EdgeInsets.only(bottom: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 18),
              child: Text(label, style: type(14, FontWeight.w600)),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: controller,
              autofocus: first,
              style: wide,
              textAlign: digits ? TextAlign.center : TextAlign.start,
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
              onChanged: onChanged,
              onSubmitted: last ? (_) => proceed() : null,
              decoration: InputDecoration(
                hintText: hint,
                hintStyle: wide?.copyWith(color: c.muted.withValues(alpha: .4)),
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
                    : failed && !digits
                    ? const Icon(Symbols.error_rounded, fill: 1)
                    : null,
              ),
            ),
          ],
        ),
      );
    }

    Widget proceedButton(String label) => FilledButton(
      onPressed: busy.value ? null : proceed,
      style: setupButton,
      child: Text(label),
    );

    final cutOffNote = Unfold(
      open: cutOff.value && !waiting.value,
      child: const Padding(
        padding: EdgeInsets.only(top: 24),
        child: SetupNote(
          Symbols.info_rounded,
          "Your last sign-in did not finish. Loom was closed while your "
          "browser was open, so please start it again.",
          tone: SetupTone.raised,
        ),
      ),
    );

    // Under the first screen's own buttons, whichever screen that is.
    final List<Widget> extras = [
      if (initialError case final message?)
        Padding(
          padding: const EdgeInsets.only(top: 24),
          child: SetupNote(
            Symbols.error_rounded,
            message,
            tone: SetupTone.error,
          ),
        ),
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
    ];

    List<Widget> codeStep() => [
      SetupHeading(
        typing: typing,
        mark: const Icon(Symbols.mark_email_read_rounded),
        title: "Enter your code",
        line: "Code sent to ${sentTo.value}",
      ),
      const SizedBox(height: 32),
      field(
        "Six-digit code",
        code,
        hint: "000000",
        first: true,
        last: true,
        digits: true,
        keyboard: TextInputType.number,
        formatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(6),
        ],
        autofill: const [AutofillHints.oneTimeCode],
        // Typed, pasted or filled in whole, there is nothing left to press.
        onChanged: (text) {
          if (text.length == 6) unawaited(proceed());
        },
      ),
      proceedButton(busy.value ? "One moment…" : "Sign in"),
      const SizedBox(height: 8),
      Wrap(
        alignment: WrapAlignment.center,
        children: [
          TextButton(
            onPressed: busy.value ? null : resend,
            child: Text(resent.value ? "New code sent" : "Send a new code"),
          ),
          TextButton(
            onPressed: busy.value ? null : changeEmail,
            child: const Text("Change email"),
          ),
        ],
      ),
      const SizedBox(height: 16),
      const SetupNote(
        Symbols.lock_rounded,
        "Anyone with this code can sign in as you, so don't share it.",
      ),
    ];

    List<Widget> emailStep() => [
      SetupHeading(
        typing: typing,
        mark: SvgPicture.asset("assets/badges/beeper.svg", width: 36),
        title: "Sign in with Beeper",
        line: "Beeper emails you a six-digit code. No password needed.",
      ),
      const SizedBox(height: 32),
      field(
        "Email address",
        email,
        hint: "you@example.org",
        first: true,
        last: true,
        keyboard: TextInputType.emailAddress,
        autofill: const [AutofillHints.email],
      ),
      proceedButton(busy.value ? "Sending your code…" : "Continue"),
      if (signIn.passwords)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: TextButton(
            onPressed: busy.value ? null : () => show(_Account.matrix),
            child: const Text("Use a Matrix account instead"),
          ),
        ),
      const SizedBox(height: 16),
      const SetupNote(
        Symbols.lock_rounded,
        "Your email and code go straight to Beeper, never through a Loom "
        "server.",
      ),
    ];

    List<Widget> matrixStep() => [
      SetupHeading(
        typing: typing,
        mark: const Mark(Network.matrix, size: 36),
        title: "Sign in with Matrix",
        line: "Your account on any homeserver.",
      ),
      cutOffNote,
      const SizedBox(height: 32),
      field(
        "Matrix ID",
        user,
        hint: "@you:example.org",
        first: true,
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
        // The homeserver field above comes and goes; without a key this
        // would take over the state of whatever moved into its place.
        key: const ValueKey("password"),
        open: asksPassword,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            field(
              "Password",
              password,
              secret: true,
              last: true,
              autofill: const [AutofillHints.password],
            ),
            if (homeserver.isNotEmpty && homeserver != named)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: SetupNote(
                  Symbols.dns_rounded,
                  sendsTo.value == lookedUp
                      ? "Your account signs in to ${shownId(homeserver)}. "
                            "Press Sign in again to send your password there."
                      : "Signs in to ${shownId(homeserver)}",
                  tone: SetupTone.raised,
                ),
              ),
            proceedButton(
              busy.value && !waiting.value ? "Signing in…" : "Sign in",
            ),
          ],
        ),
      ),
      Unfold(
        key: const ValueKey("browser"),
        open: offersBrowser,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (page != null && page != named)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: SetupNote(
                  Symbols.open_in_new_rounded,
                  "Opens ${shownId(page)}",
                  tone: SetupTone.raised,
                ),
              ),
            if (providers.isEmpty)
              browserButton("Continue with SSO", null)
            else
              for (final p in providers)
                browserButton("Continue with ${p.name}", p.id),
            Unfold(
              open: waiting.value,
              child: Padding(
                padding: const EdgeInsets.only(top: 12),
                child: SetupNote(
                  Symbols.open_in_browser_rounded,
                  "Finish signing in in your browser.",
                  tone: SetupTone.raised,
                  action: TextButton(
                    onPressed: signIn.cancelBrowser,
                    child: const Text("Cancel"),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      if (offerBeeper)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: TextButton(
            onPressed: busy.value
                ? null
                : () {
                    if (_email.hasMatch(typed)) email.text = typed;
                    show(_Account.beeper);
                  },
            child: const Text("Use a Beeper email instead"),
          ),
        ),
    ];

    return PopScope(
      canPop: leaves,
      onPopInvokedWithResult: (left, _) {
        if (!left) back();
      },
      child: Scaffold(
        appBar: welcome
            ? null
            : AppBar(
                automaticallyImplyLeading: false,
                leading: signIn.passwords || verify
                    ? BackButton(onPressed: leaves ? null : back)
                    : null,
              ),
        body: SafeArea(
          top: welcome,
          child: AutofillGroup(
            child: AnimatedSwitcher(
              duration: c.motion,
              switchInCurve: swift,
              transitionBuilder: (child, shown) => FadeTransition(
                opacity: shown,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, .02),
                    end: Offset.zero,
                  ).animate(shown),
                  child: child,
                ),
              ),
              child: welcome
                  ? Welcome(
                      onBeeper: () => show(_Account.beeper),
                      onMatrix: () => show(_Account.matrix),
                      notes: [cutOffNote, ...extras],
                    )
                  : Align(
                      key: ValueKey((account.value, verify)),
                      alignment: Alignment.topCenter,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 440),
                        child: ListView(
                          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                          children: [
                            ...verify
                                ? codeStep()
                                : beeper
                                ? emailStep()
                                : matrixStep(),
                            if (!signIn.passwords && !verify) ...extras,
                            if (signIn.note(codeSent: verify) case final note?)
                              Padding(
                                padding: const EdgeInsets.only(top: 16),
                                child: SetupNote(Symbols.info_rounded, note),
                              ),
                          ],
                        ),
                      ),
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
