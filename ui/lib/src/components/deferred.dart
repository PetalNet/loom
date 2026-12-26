import "dart:async";

import "package:flutter/foundation.dart";
import "package:material_color_utilities/material_color_utilities.dart"
    show Hct;
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "../app/theme.dart";
import "../app/wallpaper.dart";
import "empty_state.dart";

/// A part of the app the web build downloads apart from the first screen
/// (#73): a `deferred as` import's `loadLibrary`. Everywhere but the web it
/// is already in the app and loads at once.
class DeferredLibrary {
  new(this._fetch);
  Future<void> Function() _fetch;
  Future<void>? _loading;

  /// Whether the library's code can be used now, without waiting.
  bool get ready => _ready;
  bool _ready = false;

  /// Downloads the library once. A failed download is tried again by the
  /// next call.
  Future<void> load() => _loading ??= _run();

  Future<void> _run() async {
    try {
      await Future.sync(_fetch);
      _ready = true;
    } on Object {
      _loading = null;
      rethrow;
    }
  }

  /// Makes the library one that is not in yet and downloads through
  /// [network], until the function this returns puts the real one back.
  @visibleForTesting
  void Function() replace(Future<void> Function() network) {
    final Future<void> Function() real = _fetch;
    void use(Future<void> Function() fetch) {
      _fetch = fetch;
      _loading = null;
      _ready = false;
    }

    use(network);
    return () => use(real);
  }
}

/// A screen from a [DeferredLibrary]. Once the library is in, [builder]'s
/// screen is there from the first frame. Until then a page with a way back
/// shows, with a spinner once the wait is long enough to notice, and the
/// screen fades in over it when it arrives; a download that failed offers to
/// try again.
class Deferred extends StatefulWidget {
  const new({
    required this.library,
    required this.builder,
    this.dark = false,
    super.key,
  });
  final DeferredLibrary library;

  /// Whether the screen is one shown on black (the photo viewer), so the
  /// wait is too.
  final bool dark;

  /// Builds the screen. Runs only once [library] is ready.
  final WidgetBuilder builder;

  @override
  State<Deferred> createState() => _DeferredState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<DeferredLibrary>("library", library))
      ..add(FlagProperty("dark", value: dark, ifTrue: "dark"))
      ..add(ObjectFlagProperty<WidgetBuilder>.has("builder", builder));
  }
}

class _DeferredState extends State<Deferred> {
  /// A wait shorter than this shows no spinner: one that flashed by would
  /// be a flicker.
  static const _patience = Duration(milliseconds: 300);

  bool _failed = false;
  bool _slow = false;
  Timer? _waiting;

  @override
  void initState() {
    super.initState();
    if (!widget.library.ready) unawaited(load());
  }

  @override
  void dispose() {
    _waiting?.cancel();
    super.dispose();
  }

  Future<void> load() async {
    _waiting?.cancel();
    _waiting = Timer(_patience, () {
      if (mounted) setState(() => _slow = true);
    });
    try {
      await widget.library.load();
      _waiting?.cancel();
      if (mounted) setState(() => _failed = false);
    } on Object catch (e) {
      debugPrint("Could not load a screen: $e");
      _waiting?.cancel();
      if (mounted) {
        setState(() {
          _failed = true;
          _slow = false;
        });
      }
    }
  }

  Widget _wait(BuildContext c) {
    final page = Scaffold(
      // The way back, so a slow download never strands anyone here.
      appBar: AppBar(),
      body: _failed
          ? Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const EmptyState(
                  Symbols.cloud_off_rounded,
                  "Couldn't load this screen",
                  "Check your connection, then try again.",
                ),
                FilledButton.tonal(
                  onPressed: () {
                    setState(() => _failed = false);
                    unawaited(load());
                  },
                  child: const Text("Try again"),
                ),
              ],
            )
          : _slow
          ? Center(
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: c.motion,
                builder: (_, shown, spinner) =>
                    Opacity(opacity: shown, child: spinner),
                child: const CircularProgressIndicator(
                  semanticsLabel: "Loading",
                ),
              ),
            )
          : null,
    );
    if (!widget.dark) return page;
    final ThemeData theme = Theme.of(c);
    final ColorScheme scheme = ColorScheme.fromSeed(
      seedColor: theme.colorScheme.primary,
      brightness: Brightness.dark,
      // From a grey wallpaper, a seeded scheme would make up a hue.
      dynamicSchemeVariant:
          greyish(Hct.fromInt(theme.colorScheme.primary.toARGB32()).chroma)
          ? DynamicSchemeVariant.monochrome
          : DynamicSchemeVariant.tonalSpot,
    ).copyWith(surface: Colors.black);
    return Theme(
      data: theme.copyWith(
        colorScheme: scheme,
        scaffoldBackgroundColor: Colors.black,
        appBarTheme: theme.appBarTheme.copyWith(
          backgroundColor: Colors.black,
          foregroundColor: scheme.onSurface,
        ),
      ),
      child: page,
    );
  }

  @override
  Widget build(BuildContext c) {
    final bool ready = widget.library.ready;
    // The screen fades in over the wait; nothing swaps in a single frame.
    // A screen that was ready from the start is simply there.
    return AnimatedSwitcher(
      duration: c.motion,
      layoutBuilder: (current, previous) =>
          Stack(fit: StackFit.expand, children: [...previous, ?current]),
      child: KeyedSubtree(
        key: ValueKey(ready),
        child: ready ? widget.builder(c) : _wait(c),
      ),
    );
  }
}
