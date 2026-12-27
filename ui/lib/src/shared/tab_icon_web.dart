import "dart:async";
import "dart:js_interop";

import "package:web/web.dart" as web;

/// The unread dot goes onto favicon.png here, so there is no second set of
/// icon files to render, deploy or let through a login proxy.
const void Function({required bool unread}) showTabUnread = _show;

/// The icon's side in pixels, favicon.png's own.
const _size = 32;

bool _unread = false;
Future<web.HTMLLinkElement>? _badged;

/// index.html's own icon links, while the badged one stands in for them.
List<web.Element> _plain = const [];

void _show({required bool unread}) {
  _unread = unread;
  unawaited(_apply());
}

Future<void> _apply() async {
  final web.HTMLLinkElement badged;
  try {
    badged = await (_badged ??= _draw());
  } on Object {
    // The icon stays as it is, and the next change tries again.
    _badged = null;
    return;
  }
  // [_unread] is read after the wait: the last word wins.
  if (_unread == badged.isConnected) return;
  final web.HTMLHeadElement head = web.document.head!;
  if (_unread) {
    final web.NodeList links = head.querySelectorAll('link[rel="icon"]');
    _plain = [
      for (var i = 0; i < links.length; i++) links.item(i)! as web.Element,
    ];
    // A browser picks among all the icon links, so the plain ones must go.
    for (final web.Element link in _plain) {
      link.remove();
    }
    head.appendChild(badged);
  } else {
    badged.remove();
    void back(web.Element link) => head.appendChild(link);
    _plain.forEach(back);
  }
}

Future<web.HTMLLinkElement> _draw() async {
  final image = web.HTMLImageElement()..src = "favicon.png";
  await image.decode().toDart;
  final canvas = web.HTMLCanvasElement()
    ..width = _size
    ..height = _size;
  final context = canvas.getContext("2d")! as web.CanvasRenderingContext2D
    ..drawImage(image, 0, 0, _size, _size);
  void dot(double radius) => context
    ..beginPath()
    ..arc(_size - 8, 8, radius, 0, 6.2832)
    ..fill();
  // A clear ring parts the dot from the knot's thread on any tab colour.
  context.globalCompositeOperation = "destination-out";
  dot(10);
  context
    ..globalCompositeOperation = "source-over"
    // Red on every theme: the tab strip is the browser's, and the knot
    // already has the app's blues.
    ..fillStyle = "#f5455c".toJS;
  dot(7.5);
  return web.HTMLLinkElement()
    ..rel = "icon"
    ..type = "image/png"
    ..href = canvas.toDataURL();
}
