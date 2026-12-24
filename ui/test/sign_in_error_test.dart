import "package:checks/checks.dart";
import "package:flutter_test/flutter_test.dart";
import "package:loom_ui_shell/src/features/auth/presentation/login_page.dart";

// Error texts shaped as the core reports them (FRB AnyhowException).
void main() {
  test("sign-in errors become short text, never the core's", () {
    check(
      signInError(
        "AnyhowException(m.login.password\n\nCaused by:\n    the server returned an error: [403 / M_FORBIDDEN] Invalid username or password)",
        SignInStep.password,
      ),
    ).equals("Wrong Matrix ID or password");
    check(
      signInError(
        "AnyhowException(discovery\n\nCaused by:\n    error sending request for url (https://mx.beeper.com/.well-known/matrix/client))",
        SignInStep.password,
      ),
    ).equals("Can't reach that server");
    check(
      signInError(
        "AnyhowException(POST /user/login/response: HTTP 400 Bad Request: {})",
        SignInStep.code,
      ),
    ).equals("Wrong or expired code");
    check(
      signInError(
        "AnyhowException(homeserver: an @ in the address)",
        SignInStep.password,
      ),
    ).equals("Enter the server's address without an @");
    check(signInError("AnyhowException(something new)", SignInStep.requestCode))
        .equals("Couldn't send a code. Try again.");
    check(
      signInError(
        "[429 / M_LIMIT_EXCEEDED] Too Many Requests",
        SignInStep.password,
      ),
    ).equals("Too many tries. Wait a minute and try again.");
  });

  test("a sign-in in the browser fails in words about the browser", () {
    for (final (error, text) in [
      ("Bad state: pop-up blocked", "Allow pop-ups for Loom, then try again"),
      ("Bad state: no browser to sign in with", "No browser to sign in with"),
      (
        "AnyhowException(oauth: authorization code grant failed: access_denied)",
        "Sign-in was cancelled",
      ),
      (
        "AnyhowException(oauth: authorization cancelled by the user)",
        "Sign-in was cancelled",
      ),
      (
        "AnyhowException(browser sign-in: the server's address is not one you typed)",
        "That server points to an address you didn't type. "
            "Enter the homeserver itself.",
      ),
      (
        "AnyhowException(oauth: client registration failed: invalid_redirect_uri)",
        "This server needs a different sign-in",
      ),
      (
        "AnyhowException(browser sign-in: the server's sign-in page is not https)",
        "This server needs a different sign-in",
      ),
      (
        "AnyhowException(discovery\n\nCaused by:\n    error sending request)",
        "Can't reach that server",
      ),
      ("AnyhowException(something new)", "Couldn't sign in. Try again."),
    ]) {
      check(
        because: error,
        signInError(error, SignInStep.browser),
      ).equals(text);
    }
  });
}
