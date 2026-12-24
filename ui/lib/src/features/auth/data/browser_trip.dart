import "dart:async";

import "package:flutter/services.dart";
import "package:url_launcher/url_launcher.dart";

const _channel = MethodChannel("dev.petalnet.loom/sign_in");

/// One trip to the homeserver's sign-in page and back (#255), on Android:
/// the page opens in the browser, and the browser returns through Loom's
/// own URL scheme, which MainActivity passes on here.
///
/// Another app can claim the same scheme. An OAuth code it catches is no
/// use without the PKCE verifier the core keeps, and the core takes only a
/// callback carrying the state it sent out.
final class BrowserTrip {
  new _();

  /// Call at once from the tap that asks for the sign-in.
  factory start() {
    final trip = BrowserTrip._();
    _channel.setMethodCallHandler((call) async {
      if (call case MethodCall(method: "callback", :final String arguments)) {
        trip._arrived(arguments);
      }
    });
    _await(true);
    return trip;
  }

  /// Tells MainActivity whether to pass callbacks on: it drops them while no
  /// sign-in waits.
  static void _await(bool waiting) => unawaited(
    _channel
        .invokeMethod<void>("await", waiting)
        .then((_) {}, onError: (Object _) {}),
  );

  final _callbacks = StreamController<String>();

  /// The scheme is the reverse of [clientUri]'s host, as OAuth servers
  /// require of an app's own scheme (MSC2966).
  /// "Loom Test" has its own, so neither app is offered the other's.
  String get redirect => const bool.fromEnvironment("LOOM_TEST_APP")
      ? "io.github.petalnet.loom.test:/signin"
      : "io.github.petalnet.loom:/signin";

  /// Loom's home page, which an OAuth server shows beside the app's name.
  String get clientUri => "https://petalnet.github.io/loom/";

  /// What the browser came back with, each time it does.
  Stream<String> get callbacks => _callbacks.stream;

  bool get closed => _callbacks.isClosed;

  void _arrived(String callback) {
    if (!_callbacks.isClosed) _callbacks.add(callback);
  }

  /// Shows the sign-in page.
  Future<void> open(String url) async {
    // The browser's own task: Loom's stays as it is to come back to.
    if (!await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    )) {
      throw StateError("no browser to sign in with");
    }
  }

  void close() {
    // A newer trip may be the one listening by now.
    if (closed) return;
    _await(false);
    _channel.setMethodCallHandler(null);
    unawaited(_callbacks.close());
  }
}
