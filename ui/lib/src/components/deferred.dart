import "dart:async";

import "package:flutter/foundation.dart";
import "package:material_symbols_icons/symbols.dart";
import "package:material_ui/material_ui.dart";

import "empty_state.dart";

/// A part of the app the web build downloads apart from the first screen
/// (#73): a `deferred as` import's `loadLibrary`. Everywhere but the web it
/// is already in the app and loads at once.
class DeferredLibrary {
  new(this._fetch);
  final Future<void> Function() _fetch;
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
}

/// A screen from a [DeferredLibrary]. Once the library is in, [builder]'s
/// screen is there from the first frame; until then the page's own surface
/// shows, and a download that failed offers to try again.
class Deferred extends StatefulWidget {
  const new({required this.library, required this.builder, super.key});
  final DeferredLibrary library;

  /// Builds the screen. Runs only once [library] is ready.
  final WidgetBuilder builder;

  @override
  State<Deferred> createState() => _DeferredState();

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties
      ..add(DiagnosticsProperty<DeferredLibrary>("library", library))
      ..add(ObjectFlagProperty<WidgetBuilder>.has("builder", builder));
  }
}

class _DeferredState extends State<Deferred> {
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (!widget.library.ready) unawaited(load());
  }

  Future<void> load() async {
    try {
      await widget.library.load();
      if (mounted) setState(() => _failed = false);
    } on Object catch (e) {
      debugPrint("Could not load a screen: $e");
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext c) {
    if (widget.library.ready) return widget.builder(c);
    return Scaffold(
      appBar: _failed ? AppBar() : null,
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
          : null,
    );
  }
}
