import "dart:async";
import "dart:js_interop";
import "dart:ui";

import "package:web/web.dart" as web;

/// The unread dot goes onto favicon.png here, so there is no second set of
/// icon files to render, deploy or let through a login proxy.
const void Function({
  required bool unread,
  required Color light,
  required Color dark,
})
showTabUnread = _show;

/// The icon's side in pixels, favicon.png's own.
const _size = 32;

bool _unread = false;
Color _light = const Color(0x00000000);
Color _dark = const Color(0x00000000);

/// Whether the browser, and so its tab strip, is dark.
final web.MediaQueryList _darkBrowser = web.window.matchMedia(
  "(prefers-color-scheme: dark)",
)..addEventListener("change", ((web.Event _) => unawaited(_apply())).toJS);
Future<web.HTMLImageElement>? _icon;

/// The badged link in the page and its dot's colour, while there is one.
web.HTMLLinkElement? _badged;
Color? _shown;

/// index.html's own icon links, while the badged one stands in for them.
List<web.Element> _plain = const [];

void _show({required bool unread, required Color light, required Color dark}) {
  _unread = unread;
  _light = light;
  _dark = dark;
  unawaited(_apply());
}

Future<void> _apply() async {
  final web.HTMLImageElement icon;
  try {
    icon = await (_icon ??= _load());
  } on Object {
    // The icon stays as it is, and the next change tries again.
    _icon = null;
    return;
  }
  // Read after the wait: the last word wins.
  final Color color = _darkBrowser.matches ? _dark : _light;
  final Color? wanted = _unread ? color : null;
  if (wanted == _shown) return;
  final web.HTMLHeadElement head = web.document.head!;
  if (_shown == null) {
    final web.NodeList links = head.querySelectorAll('link[rel="icon"]');
    _plain = [
      for (var i = 0; i < links.length; i++) links.item(i)! as web.Element,
    ];
    // A browser picks among all the icon links, so the plain ones must go.
    for (final web.Element link in _plain) {
      link.remove();
    }
  }
  _badged?.remove();
  if (wanted == null) {
    _badged = null;
    void back(web.Element link) => head.appendChild(link);
    _plain.forEach(back);
  } else {
    head.appendChild(_badged = _draw(icon, wanted));
  }
  _shown = wanted;
}

Future<web.HTMLImageElement> _load() async {
  final image = web.HTMLImageElement()..src = "favicon.png";
  await image.decode().toDart;
  return image;
}

web.HTMLLinkElement _draw(web.HTMLImageElement icon, Color color) {
  final canvas = web.HTMLCanvasElement()
    ..width = _size
    ..height = _size;
  final context = canvas.getContext("2d")! as web.CanvasRenderingContext2D
    ..drawImage(icon, 0, 0, _size, _size);
  void dot(double radius) => context
    ..beginPath()
    ..arc(_size - 8, 8, radius, 0, 6.2832)
    ..fill();
  // A clear ring parts the dot from the knot's thread on any tab colour.
  context.globalCompositeOperation = "destination-out";
  dot(10);
  final String rgb = (color.toARGB32() & 0xffffff)
      .toRadixString(16)
      .padLeft(6, "0");
  context
    ..globalCompositeOperation = "source-over"
    ..fillStyle = "#$rgb".toJS;
  dot(7.5);
  return web.HTMLLinkElement()
    ..rel = "icon"
    ..type = "image/png"
    ..href = canvas.toDataURL();
}
