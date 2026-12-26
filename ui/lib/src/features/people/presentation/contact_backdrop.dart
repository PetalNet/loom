import "dart:math" as math;
import "dart:typed_data";

import "package:flutter/foundation.dart"
    show DiagnosticPropertiesBuilder, DiagnosticsProperty;
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../../components/small_image.dart";
import "../../session/application/account.dart";
import "../../session/domain/session.dart";
import "../application/address_book.dart";

/// The size the contact page shows a photo at, so the viewer and the edit
/// page can open on the bytes already on screen there.
const contactPhotoSize = 86.0;

/// The one background of every contact screen: the contact's banner, or the
/// tint of their colour, at the top of the page's surface.
///
/// It scrolls with the page, one for one, by following the page's own
/// vertical scrolling, so a screen only has to sit inside it with a
/// transparent [Scaffold]. The contact page, the photo and banner viewer,
/// the details editor and the networks page all use it, so moving between
/// them never changes the background.
class ContactBackdrop extends ConsumerStatefulWidget {
  const new({required this.contact, required this.child, super.key});

  final Contact contact;
  final Widget child;

  /// The key of the part that moves, for tests.
  static const pictureKey = ValueKey<String>("contact-backdrop-picture");

  @override
  ConsumerState<ContactBackdrop> createState() => _ContactBackdropState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<Contact>("contact", contact));
  }
}

class _ContactBackdropState extends ConsumerState<ContactBackdrop> {
  final _offset = ValueNotifier<double>(0);

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  /// Follows the page's own list: not one nested in it, nor a sideways one.
  void _follow(ScrollMetrics metrics, int depth) {
    if (depth != 0 || metrics.axis != Axis.vertical) return;
    _offset.value = math.max(0, metrics.pixels);
  }

  @override
  Widget build(BuildContext context) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final ColorScheme cs = Theme.of(context).colorScheme;
    final AddressBook book = ref.watch(addressBookProvider(session));
    final Uint8List? banner = book.banner(book.store.root(widget.contact.id));
    final double topInset = MediaQuery.paddingOf(context).top;

    final Widget picture;
    if (banner != null) {
      picture = Stack(
        fit: StackFit.expand,
        children: [
          Image(
            image: SmallImage(banner, side: 1200),
            fit: BoxFit.cover,
            gaplessPlayback: true,
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.0, 0.34, 0.66, 0.88, 1.0],
                colors: [
                  cs.surface.withValues(alpha: 0.48),
                  cs.surface.withValues(alpha: 0.14),
                  cs.surface.withValues(alpha: 0.52),
                  cs.surface.withValues(alpha: 0.92),
                  cs.surface,
                ],
              ),
            ),
          ),
        ],
      );
    } else {
      picture = DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0, -0.82),
            radius: 1.05,
            colors: [
              nameHue(widget.contact.id).withValues(alpha: 0.22),
              cs.surface.withValues(alpha: 0),
            ],
          ),
        ),
      );
    }

    return ColoredBox(
      color: cs.surface,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: (banner != null ? 256 : 240) + topInset,
            child: IgnorePointer(
              child: ValueListenableBuilder<double>(
                valueListenable: _offset,
                builder: (context, y, child) =>
                    Transform.translate(offset: Offset(0, -y), child: child),
                child: RepaintBoundary(
                  key: ContactBackdrop.pictureKey,
                  child: picture,
                ),
              ),
            ),
          ),
          NotificationListener<ScrollMetricsNotification>(
            onNotification: (n) {
              _follow(n.metrics, n.depth);
              return false;
            },
            child: NotificationListener<ScrollNotification>(
              onNotification: (n) {
                _follow(n.metrics, n.depth);
                return false;
              },
              child: widget.child,
            ),
          ),
        ],
      ),
    );
  }
}
