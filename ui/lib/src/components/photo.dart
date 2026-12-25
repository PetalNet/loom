import "dart:async";

import "package:flutter/foundation.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:hooks_riverpod/misc.dart" show ProviderBase;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";
import "../features/media/application/media.dart";
import "../features/people/application/address_book.dart";
import "../features/people/domain/app_profile.dart";
import "../features/session/application/account.dart";
import "../features/session/domain/session.dart";
import "../shared/debug.dart";
import "small_image.dart";

/// The side, in pixels, a photo is asked for to fill [size] dp. Row sizes
/// share one 96 px thumbnail; larger ones follow the screen's density.
int _photoPx(double size, double dpr) =>
    size <= 48 ? 96 : (size * dpr.clamp(2.0, 3.0)).round();

/// How long after each failed load a photo on screen asks again. A phone
/// that just woke up, or changed networks, fails the first ask; without
/// another one the picture stayed a letter until its row left the screen
/// (#118). After the last wait it stops, until the app is next opened.
const _askAgainAfter = [
  Duration(seconds: 3),
  Duration(seconds: 15),
  Duration(seconds: 60),
];

/// Asks for [request] again if its last load failed. Another widget showing
/// the same may have asked a moment ago.
void _askAgain<T>(WidgetRef ref, ProviderBase<AsyncValue<T>> request) {
  final AsyncValue<T> now = ref.read(request);
  if (now.hasError && !now.isLoading) ref.invalidate(request);
}

/// Asks for a failed [request] again while it is on screen: after each of the
/// waits in [_askAgainAfter], and whenever the app comes back to the front.
/// [failure] is the error it last ended in, null while it loads or once it
/// has loaded.
void _useAskAgain<T>(
  WidgetRef ref,
  ProviderBase<AsyncValue<T>>? request,
  Object? failure,
) {
  // How many times it has been asked for again.
  final ObjectRef<(Object?, int)> asked = useRef((request, 0));
  if (asked.value.$1 != request) asked.value = (request, 0);

  // Each failure is a new error object, so a load that fails again within
  // one frame still starts the next wait.
  useEffect(() {
    final int count = asked.value.$2;
    if (request == null || failure == null) return null;
    if (count >= _askAgainAfter.length) return null;
    final timer = Timer(_askAgainAfter[count], () {
      asked.value = (request, count + 1);
      _askAgain(ref, request);
    });
    return timer.cancel;
  }, [ref, request, failure]);
  useOnAppLifecycleStateChange((_, now) {
    if (now != AppLifecycleState.resumed) return;
    if (request == null || failure == null) return;
    asked.value = (request, 0);
    _askAgain(ref, request);
  });
}

/// The pictures [_tellUndecodable] has told of.
final _undecodable = <String>{};

/// Says in the device's log that the bytes of a picture arrived and are no
/// picture this device can show, so that a letter in its place can be told
/// from one still loading (#118). Only the kind of failure: the error and
/// [source] name the picture. Once for each, as a picture that cannot be
/// decoded says so on every build.
void _tellUndecodable(String source, Object error) {
  if (_undecodable.length >= 512) _undecodable.clear();
  if (!_undecodable.add(source)) return;
  debugPrint(
    "[loom] picture could not be decoded: "
    "${error is PictureTooLarge ? "too large" : "unreadable format"}",
  );
}

/// A Matrix avatar in a circle: [fallback] (the initial) until the 96 px
/// crop thumbnail arrives, then a short cross-fade to the photo.
///
/// A larger photo shows the cheap one first: while its own bytes load it
/// wears the 96 px thumbnail (or the [shownAt] size, when given) if that is
/// already in memory when it first shows, stretched, and the sharp photo
/// fades in over that. So nothing that is already cached ever waits behind
/// [fallback] (#405). It never downloads a stand-in, and never swaps to one
/// that turns up later: that would be two requests and two swaps for one
/// photo.
///
/// A load that fails is asked for again a few times while the photo is on
/// screen, and once more whenever the app comes back to the front.
class MatrixPhoto extends HookConsumerWidget {
  const new({
    required this.source,
    required this.size,
    required this.fallback,
    this.shownAt,
    super.key,
  });
  final String? source;
  final double size;
  final Widget fallback;

  /// A smaller size this photo is already on screen at, whose bytes can
  /// stand in while this size loads.
  final double? shownAt;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final String? src = source;
    final double dpr = MediaQuery.maybeDevicePixelRatioOf(c) ?? 2;
    final int px = _photoPx(size, dpr);
    Uint8List? bytes;
    MediaBytesProvider? request;
    Object? failure;
    if (contactPhotoField(src) case final field?) {
      bytes = ref.watch(
        addressBookProvider(session).select((book) => book.photoField(field)),
      );
    } else if (src != null) {
      final MediaBytesProvider photo = mediaBytesProvider(
        session,
        src,
        width: px,
        height: px,
      );
      ref.listen(photo, (_, next) {
        if (next.hasError) trace("avatar: ${next.error}");
      });
      final AsyncValue<Uint8List> load = ref.watch(photo);
      request = photo;
      if (load.hasError && !load.isLoading) failure = load.error;
      bytes = load.value;
      if (bytes?.isEmpty ?? false) bytes = null;
    }
    final key = "$src@$px";
    _useAskAgain(ref, request, failure);
    Widget undecodable(BuildContext _, Object error, StackTrace? _) {
      _tellUndecodable(src!, error);
      return fallback;
    }

    // The best smaller version already in memory, largest first.
    ({Uint8List bytes, int side})? standIn() {
      if (bytes != null || src == null || contactPhotoField(src) != null) {
        return null;
      }
      final List<int> smaller = {
        if (shownAt case final at?) _photoPx(at, dpr),
        96,
      }.where((side) => side < px).toList()..sort((a, b) => b - a);
      for (final side in smaller) {
        final MediaBytesProvider small = mediaBytesProvider(
          session,
          src,
          width: side,
          height: side,
        );
        // Only one something else already asked for: reading a provider
        // that does not exist would start the download.
        if (!ref.read(small.exists)) continue;
        final Uint8List? ready = ref.read(small).value;
        // At its own side it is decoded already, for what shows it now, and
        // so is there in the very first frame.
        if (ready != null && ready.isNotEmpty) {
          return (bytes: ready, side: side);
        }
      }
      return null;
    }

    // Picked once, when this photo first shows, and kept under the sharp
    // photo while that fades in.
    // ignore_keys: standIn, key
    final ({Uint8List bytes, int side})? low = useMemoized(standIn, [key]);
    // Already loaded when this source first showed here: no fade, so
    // scrolling back never flickers.
    // ignore_keys: bytes, key
    final bool cached = useMemoized(() => bytes != null, [key]);
    final Image? photo = bytes == null
        ? null
        : Image(
            image: SmallImage(bytes, side: px),
            key: ValueKey(key),
            width: size,
            height: size,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: undecodable,
          );
    if (cached) return photo!;
    final Duration fade = c.motion == Duration.zero
        ? Duration.zero
        : const Duration(milliseconds: 200);
    return AnimatedSwitcher(
      duration: fade,
      child: low != null
          ? Stack(
              key: ValueKey("$key cheap"),
              alignment: Alignment.center,
              children: [
                Image(
                  image: SmallImage(low.bytes, side: low.side),
                  width: size,
                  height: size,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: undecodable,
                ),
                AnimatedOpacity(
                  opacity: photo == null ? 0 : 1,
                  duration: fade,
                  child: photo ?? SizedBox.square(dimension: size),
                ),
              ],
            )
          : photo ?? KeyedSubtree(key: const ValueKey(0), child: fallback),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(StringProperty("source", source))
      ..add(DoubleProperty("size", size))
      ..add(DoubleProperty("shownAt", shownAt));
  }
}

/// This account's photo, or the person placeholder until it loads (or when
/// there is none). Which photo it is, is asked for again like the photo
/// itself when that failed.
class AccountPhoto extends HookConsumerWidget {
  const new({required this.size, super.key});
  final double size;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final LoomSession session = ref.watch(currentSessionProvider);
    final OwnAvatarProvider request = ownAvatarProvider(session);
    final AsyncValue<String?> source = ref.watch(request);
    _useAskAgain(
      ref,
      request,
      source.hasError && !source.isLoading ? source.error : null,
    );
    final placeholder = CircleAvatar(
      radius: size / 2,
      backgroundColor: Theme.of(c).colorScheme.primaryContainer,
      child: Icon(Symbols.person_rounded, size: size * .56),
    );
    return SizedBox.square(
      dimension: size,
      child: ClipOval(
        child: MatrixPhoto(
          source: source.value,
          size: size,
          fallback: placeholder,
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DoubleProperty("size", size));
  }
}

/// The way into Settings: this account's photo inside a ring, the way
/// Google apps mark their account button, so the picture reads as a control
/// and not as decoration. [AccountPhoto] alone stays plain wherever the
/// photo is not a button.
class AccountButton extends StatelessWidget {
  const new({required this.onPressed, super.key});
  final VoidCallback onPressed;

  /// The ring's outer width: a 28 dp photo, a 2 dp gap and the 2 dp ring.
  static const double extent = 36;

  @override
  Widget build(BuildContext c) => IconButton(
    tooltip: "Account and Settings",
    onPressed: onPressed,
    // The stock 8 dp padding would squash the ring inside a 48 dp bar.
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 48, height: 48),
    icon: Container(
      width: extent,
      height: extent,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: Theme.of(c).colorScheme.primary, width: 2),
      ),
      child: const AccountPhoto(size: extent - 8),
    ),
  );

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(
      ObjectFlagProperty<VoidCallback>.has("onPressed", onPressed),
    );
  }
}
