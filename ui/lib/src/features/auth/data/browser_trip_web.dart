import "dart:async";
import "dart:js_interop";

import "package:web/web.dart" as web;

/// One trip to the homeserver's sign-in page and back (#255), on the web:
/// the page opens in a new tab, and comes back to `signin.html` beside the
/// app, which hands this tab the answer and closes itself. Only pages of
/// this origin can reach the channel between them.
final class BrowserTrip {
  new _(this._tab);

  /// Call at once from the tap that asks for the sign-in: a browser only
  /// lets a tap open a tab, not the work that follows it.
  factory start() {
    final web.Window? tab = web.window.open("", "_blank");
    // The sign-in page gets no handle on this tab.
    tab?.opener = null;
    final trip = BrowserTrip._(tab);
    trip._channel.onmessage = ((web.MessageEvent event) {
      final JSAny? data = event.data;
      if (data.isA<JSString>() && !trip._callbacks.isClosed) {
        trip._callbacks.add((data! as JSString).toDart);
      }
    }).toJS;
    return trip;
  }

  final web.Window? _tab;
  final _channel = web.BroadcastChannel("loom-signin");
  final _callbacks = StreamController<String>();
  var _sent = false;

  static Uri get _base {
    final Uri base = Uri.parse(web.document.baseURI);
    return Uri(
      scheme: base.scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: base.path,
    );
  }

  /// The page beside the app that the sign-in comes back to.
  String get redirect => _base.resolve("signin.html").toString();

  /// Where this copy of the app lives, which an OAuth server shows beside
  /// the app's name and checks [redirect] against.
  String get clientUri => _base.resolve("./").toString();

  /// What the browser came back with, each time it does.
  Stream<String> get callbacks => _callbacks.stream;

  bool get closed => _callbacks.isClosed;

  /// Shows the sign-in page in the tab [BrowserTrip.start] opened.
  Future<void> open(String url) async {
    final web.Window? tab = _tab;
    if (tab == null) throw StateError("pop-up blocked");
    tab.location.href = url;
    _sent = true;
  }

  void close() {
    if (closed) return;
    _channel.close();
    // An empty tab is only in the way.
    if (!_sent) _tab?.close();
    unawaited(_callbacks.close());
  }
}
