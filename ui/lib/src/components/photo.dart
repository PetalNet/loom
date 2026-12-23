import "dart:async";

import "package:flutter/foundation.dart";
import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";
import "../features/media/application/media.dart";
import "../features/people/application/address_book.dart";
import "../features/people/domain/app_profile.dart";
import "../features/session/domain/session.dart";
import "../shared/debug.dart";

/// The side, in pixels, a photo is asked for to fill [size] dp. Row sizes
/// share one 96 px thumbnail; larger ones follow the screen's density.
int _photoPx(double size, double dpr) =>
    size <= 48 ? 96 : (size * dpr.clamp(2.0, 3.0)).round();

/// A Matrix avatar in a circle: [fallback] (the initial) until the 96 px
/// crop thumbnail arrives, then a short cross-fade to the photo.
///
/// A larger photo shows the cheap one first: while its own bytes load it
/// wears the 96 px thumbnail the lists already have (and the [shownAt]
/// size, when given), stretched, and the sharp photo fades in over that.
/// So nothing that is already cached ever waits behind [fallback] (#405).
class MatrixPhoto extends HookConsumerWidget {
  const new({
    required this.session,
    required this.source,
    required this.size,
    required this.fallback,
    this.shownAt,
    super.key,
  });
  final LoomSession session;
  final String? source;
  final double size;
  final Widget fallback;

  /// A smaller size this photo is already on screen at, whose bytes can
  /// stand in while this size loads.
  final double? shownAt;

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final src = source;
    final dpr = MediaQuery.maybeDevicePixelRatioOf(c) ?? 2;
    final px = _photoPx(size, dpr);
    Uint8List? bytes;
    Uint8List? cheap;
    if (contactPhotoField(src) case final field?) {
      bytes = ref.watch(
        addressBookProvider(session).select((book) => book.photoField(field)),
      );
    } else if (src != null) {
      final photo = mediaBytesProvider(session, src, width: px, height: px);
      ref.listen(photo, (_, next) {
        if (next.hasError) trace("avatar: ${next.error}");
      });
      bytes = ref.watch(photo).value;
      if (bytes?.isEmpty ?? false) bytes = null;
      if (bytes == null) {
        // The best smaller version that is ready, largest first.
        final smaller = {
          if (shownAt case final at?) _photoPx(at, dpr),
          96,
        }.where((side) => side < px).toList()..sort((a, b) => b - a);
        for (final side in smaller) {
          final ready = ref
              .watch(
                mediaBytesProvider(session, src, width: side, height: side),
              )
              .value;
          if (cheap == null && ready != null && ready.isNotEmpty) cheap = ready;
        }
      }
    }
    final key = "$src@$px";
    // The stand-in stays under the sharp photo while that fades in.
    final held = useRef<(String, Uint8List)?>(null);
    if (cheap != null) held.value = (key, cheap);
    final low = held.value?.$1 == key ? held.value!.$2 : null;
    // Already loaded when this source first showed here: no fade, so
    // scrolling back never flickers.
    // ignore_keys: bytes, key
    final cached = useMemoized(() => bytes != null, [key]);
    final photo = bytes == null
        ? null
        : Image.memory(
            bytes,
            key: ValueKey(key),
            width: size,
            height: size,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => fallback,
          );
    if (cached) return photo!;
    final fade = c.motion == Duration.zero
        ? Duration.zero
        : const Duration(milliseconds: 200);
    return AnimatedSwitcher(
      duration: fade,
      child: low != null
          ? Stack(
              key: ValueKey("$key cheap"),
              alignment: Alignment.center,
              children: [
                Image.memory(
                  low,
                  width: size,
                  height: size,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => fallback,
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
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(StringProperty("source", source))
      ..add(DoubleProperty("size", size))
      ..add(DoubleProperty("shownAt", shownAt));
  }
}

/// This account's photo, or the person placeholder until it loads (or when
/// there is none).
class AccountPhoto extends HookWidget {
  const new({required this.session, required this.size, super.key});
  final LoomSession session;
  final double size;

  static final _sources = Expando<Future<String?>>();
  static void refresh(LoomSession session) => _sources[session] = null;

  @override
  Widget build(BuildContext c) {
    final source = useFuture(
      _sources[session] ??= session.ownAvatar().catchError((Object _) => null),
    ).data;
    final placeholder = CircleAvatar(
      radius: size / 2,
      backgroundColor: Theme.of(c).colorScheme.primaryContainer,
      child: Icon(Symbols.person_rounded, size: size * .56),
    );
    return SizedBox.square(
      dimension: size,
      child: ClipOval(
        child: MatrixPhoto(
          session: session,
          source: source,
          size: size,
          fallback: placeholder,
        ),
      ),
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<LoomSession>("session", session))
      ..add(DoubleProperty("size", size));
  }
}
