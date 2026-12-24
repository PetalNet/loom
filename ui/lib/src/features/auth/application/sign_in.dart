import "package:hooks_riverpod/hooks_riverpod.dart";
// The FRB types live under the bridge package src, as in push.dart.
// ignore: implementation_imports
import "package:loom_spike/src/rust/api/loom.dart" show LoginServer;

import "../../session/data/live_session.dart";
import "../../session/domain/session.dart";

export "../../session/data/live_session.dart" show BrowserSignInCancelled;

/// What a homeserver signs in with. `browser`: on its own web page (OAuth
/// or SSO), through one of `providers` when it names any. `page` is the server
/// that page is on, which the server's own discovery may put elsewhere.
typedef SignInServer = ({
  String homeserver,
  bool password,
  bool browser,
  String? page,
  List<({String id, String name})> providers,
});

/// What the sign-in page signs in with. The page only knows this; the app
/// uses [LiveSignIn], and the offline preview and tests supply their own.
abstract interface class SignIn {
  /// Whether a Matrix password on any homeserver is offered. Without it the
  /// page is the emailed code alone.
  bool get passwords;

  /// A line under the form about this sign-in, before a code is asked for
  /// and once it is; null for none.
  String? note({required bool codeSent});

  /// The homeserver to sign [user] in to, found from a full Matrix ID or
  /// from [homeserver], and what it signs in with.
  Future<SignInServer> discover({required String user, String homeserver = ""});

  /// Signs in on [homeserver]'s own web page, opened in the browser. The
  /// page must be on [shown], the server the person was told of. Call
  /// at once from the tap. Waits until the browser comes back or
  /// [cancelBrowser], which makes it throw [BrowserSignInCancelled].
  Future<LoomSession> browser({
    required String homeserver,
    required String shown,
    String? provider,
  });

  /// Gives up on [browser], at any point before it completes.
  void cancelBrowser();

  /// Whether the last [browser] could not finish because the system closed
  /// Loom while the browser was open. True once for each.
  Future<bool> browserCutOff();

  Future<LoomSession> password({
    required String homeserver,
    required String user,
    required String password,
  });

  /// Sends a code to [email] and returns the request to pass to [code].
  Future<String> requestCode(String email);

  Future<LoomSession> code({required String request, required String code});
}

/// Sign-in against real servers through the core.
final class LiveSignIn implements SignIn {
  const new();

  @override
  bool get passwords => true;

  @override
  String? note({required bool codeSent}) => null;

  @override
  Future<SignInServer> discover({
    required String user,
    String homeserver = "",
  }) async {
    final LoginServer found = await LiveSession.discover(
      user: user,
      homeserver: homeserver,
    );
    return (
      homeserver: found.homeserver,
      password: found.password,
      browser: found.browser,
      page: found.page,
      providers: [for (final p in found.providers) (id: p.id, name: p.name)],
    );
  }

  @override
  Future<LoomSession> browser({
    required String homeserver,
    required String shown,
    String? provider,
  }) => LiveSession.browser(
    homeserver: homeserver,
    shown: shown,
    provider: provider,
  );

  @override
  void cancelBrowser() => LiveSession.cancelBrowser();

  @override
  Future<bool> browserCutOff() => LiveSession.browserCutOff();

  @override
  Future<LoomSession> password({
    required String homeserver,
    required String user,
    required String password,
  }) => LiveSession.password(
    homeserver: homeserver,
    user: user,
    password: password,
  );

  @override
  Future<String> requestCode(String email) => LiveSession.requestCode(email);

  @override
  Future<LoomSession> code({required String request, required String code}) =>
      LiveSession.login(request, code);
}

final signInProvider = Provider<SignIn>((_) => const LiveSignIn());
