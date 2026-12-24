import "dart:async";
import "dart:js_interop";

import "package:flutter/foundation.dart";
import "package:flutter/gestures.dart";
import "package:flutter/rendering.dart";
import "package:flutter/widgets.dart";
import "package:web/web.dart" as web;

import "../components/small_image.dart";

/// Lays an invisible `<img>` of [bytes] over [child], which paints them, so
/// a right-click opens the browser's image menu (save, copy, open in a tab).
/// Flutter keeps painting the photo: a visible element sits outside the
/// canvas, so the blur behind the message menu would leave it sharp.
///
/// Phones keep long-press for Loom's own menu.
class NativeImage extends StatefulWidget {
  const new({required this.bytes, required this.child, super.key});
  final Uint8List bytes;
  final Widget child;

  @override
  State<NativeImage> createState() => _NativeImageState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(IntProperty("bytes", bytes.length));
  }
}

class _NativeImageState extends State<NativeImage> {
  final bool _phone = switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.iOS => true,
    _ => false,
  };
  web.HTMLImageElement? _image;
  String? _url;

  /// The browser decodes what it draws, so it is given only what the views
  /// here may decode too.
  Future<void> _load() async {
    if (_phone) return;
    final Uint8List bytes = widget.bytes;
    try {
      await checkPicture(bytes, most: photoPixels);
    } on Object {
      return;
    }
    if (!mounted || !identical(bytes, widget.bytes)) return;
    _url = web.URL.createObjectURL(
      web.Blob(
        [bytes.toJS].toJS,
        web.BlobPropertyBag(type: _rasterType(bytes)),
      ),
    );
    _image?.src = _url!;
  }

  void _revoke() {
    if (_url case final url?) web.URL.revokeObjectURL(url);
    _url = null;
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(NativeImage old) {
    super.didUpdateWidget(old);
    if (identical(old.bytes, widget.bytes)) return;
    _revoke();
    unawaited(_load());
  }

  @override
  void dispose() {
    _revoke();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_phone) return widget.child;
    return RawGestureDetector(
      // Takes the right-click from any Loom menu around the photo, whose
      // handler would close the browser's.
      gestures: {
        EagerGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
              () => EagerGestureRecognizer(
                allowedButtonsFilter: (b) => b == kSecondaryMouseButton,
              ),
              (_) {},
            ),
      },
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          widget.child,
          Positioned.fill(
            child: ExcludeFocus(
              child: ExcludeSemantics(
                child: HtmlElementView.fromTagName(
                  tagName: "img",
                  isVisible: false,
                  hitTestBehavior: PlatformViewHitTestBehavior.transparent,
                  onElementCreated: (element) {
                    _image = (element as web.HTMLImageElement)
                      ..alt = ""
                      // A native drag would take the mouse from panning.
                      ..draggable = false;
                    if (_url case final url?) _image!.src = url;
                    _image!.style
                      ..opacity = "0"
                      ..display = "block"
                      ..width = "100%"
                      ..height = "100%";
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The type the bytes themselves show, never the sender's: opened in a tab,
/// a blob URL has Loom's origin, where an SVG or HTML file could run scripts.
String _rasterType(Uint8List b) {
  bool at(int i, String magic) =>
      b.length >= i + magic.length &&
      String.fromCharCodes(b, i, i + magic.length) == magic;
  if (at(0, "\x89PNG")) return "image/png";
  if (at(0, "\xff\xd8\xff")) return "image/jpeg";
  if (at(0, "GIF8")) return "image/gif";
  if (at(0, "RIFF") && at(8, "WEBP")) return "image/webp";
  if (at(4, "ftypavif")) return "image/avif";
  return "application/octet-stream";
}
