// Photos sent together, drawn as one stack in the timeline (#399, #62), the
// way Beeper groups them: it takes far less room than a tile per photo.
import "dart:math" as math;

import "package:flutter/foundation.dart"
    show
        DiagnosticPropertiesBuilder,
        DiagnosticsProperty,
        IterableProperty,
        ObjectFlagProperty;
import "package:flutter/gestures.dart" show PointerDeviceKind;
import "package:material_ui/material_ui.dart";

import "../../../app/theme.dart";
import "../../session/domain/session.dart";
import "message_parts.dart";

/// A stack shows at most this many photos; the last one counts the rest.
const stackShown = 5;

/// The space between two photos of a stack.
const stackGap = 2.0;

/// Where each shown photo of a stack of [count] sits in a box [width] wide,
/// oldest first: two side by side, three as one large and two small, four
/// as a square, and five or more as two over three.
List<Rect> stackLayout(int count, double width) {
  final half = (width - stackGap) / 2;
  final third = (width - stackGap * 2) / 3;
  switch (count) {
    case 2:
      return [
        Rect.fromLTWH(0, 0, half, half),
        Rect.fromLTWH(half + stackGap, 0, half, half),
      ];
    case 3:
      final height = third * 2 + stackGap;
      final big = width - stackGap - third;
      return [
        Rect.fromLTWH(0, 0, big, height),
        Rect.fromLTWH(big + stackGap, 0, third, third),
        Rect.fromLTWH(big + stackGap, third + stackGap, third, third),
      ];
    case 4:
      return [
        for (var i = 0; i < 4; i++)
          Rect.fromLTWH(
            i.isEven ? 0 : half + stackGap,
            i < 2 ? 0 : half + stackGap,
            half,
            half,
          ),
      ];
    default:
      return [
        Rect.fromLTWH(0, 0, half, half),
        Rect.fromLTWH(half + stackGap, 0, half, half),
        for (var i = 0; i < 3; i++)
          Rect.fromLTWH(i * (third + stackGap), half + stackGap, third, third),
      ];
  }
}

/// Two or more photos or videos as one rounded block. Each opens on a tap
/// and takes its own long press, so a reaction or a reply still goes to the
/// photo under the finger.
class PhotoStack extends StatelessWidget {
  const new({
    required this.session,
    required this.photos,
    required this.onOpen,
    required this.onMenu,
    super.key,
  }) : assert(photos.length > 1, "one photo is a tile, not a stack");
  final LoomSession session;

  /// Oldest first; every one has media.
  final List<Event> photos;

  /// Opens the photo in the lightbox.
  final ValueChanged<Event> onOpen;

  /// The message menu for one photo, anchored to its cell.
  final void Function(Event photo, BuildContext cell) onMenu;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(IterableProperty<String>("photos", photos.map((e) => e.id)))
      ..add(ObjectFlagProperty<ValueChanged<Event>>.has("onOpen", onOpen))
      ..add(
        ObjectFlagProperty<void Function(Event, BuildContext)>.has(
          "onMenu",
          onMenu,
        ),
      );
  }

  @override
  Widget build(BuildContext c) {
    final width = MediaView.tileWidth(c);
    final cells = stackLayout(photos.length, width);
    final height = cells.fold<double>(0, (h, r) => math.max(h, r.bottom));
    final more = photos.length - cells.length;
    final line = Theme.of(c).colorScheme.outlineVariant;
    // A corner on the stack's own outline is as round as a lone tile's; one
    // that meets another photo is nearly square.
    Radius corner({required bool outer}) => Radius.circular(outer ? 20 : 4);
    return SizedBox(
      width: width,
      height: height,
      child: Stack(
        children: [
          for (final (i, box) in cells.indexed)
            Positioned.fromRect(
              rect: box,
              child: () {
                final photo = photos[i];
                final left = box.left < 1;
                final top = box.top < 1;
                final right = box.right > width - 1;
                final bottom = box.bottom > height - 1;
                final shape = BorderRadius.only(
                  topLeft: corner(outer: left && top),
                  topRight: corner(outer: right && top),
                  bottomLeft: corner(outer: left && bottom),
                  bottomRight: corner(outer: right && bottom),
                );
                final hidden = i == cells.length - 1 ? more : 0;
                return Semantics(
                  button: true,
                  label: hidden > 0
                      ? "Photo ${i + 1} of ${photos.length}, "
                            "and $hidden more"
                      : "Photo ${i + 1} of ${photos.length}",
                  child: Builder(
                    builder: (cell) => GestureDetector(
                      // A finger's hold, as on a bubble; a mouse uses the
                      // row's own menu.
                      supportedDevices: const {
                        PointerDeviceKind.touch,
                        PointerDeviceKind.stylus,
                        PointerDeviceKind.invertedStylus,
                        PointerDeviceKind.unknown,
                      },
                      onLongPress: () => onMenu(photo, cell),
                      child: ClipRRect(
                        borderRadius: shape,
                        // The same hairline as a lone tile, on each photo's
                        // own shape.
                        child: DecoratedBox(
                          position: DecorationPosition.foreground,
                          decoration: BoxDecoration(
                            border: Border.all(color: line),
                            borderRadius: shape,
                          ),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              MediaView(
                                key: ValueKey((photo.roomId, photo.id)),
                                session: session,
                                media: photo.media!,
                                cell: box.size,
                                onOpen: () => onOpen(photo),
                              ),
                              if (hidden > 0)
                                IgnorePointer(
                                  child: ColoredBox(
                                    color: const Color(0x99000000),
                                    child: Center(
                                      child: Text(
                                        "+$hidden",
                                        style: type(
                                          22,
                                          FontWeight.w600,
                                          Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }(),
            ),
        ],
      ),
    );
  }
}
