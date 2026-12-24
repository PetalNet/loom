import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:loom_openbubbles_frb/flutter_rust_bridge_for_generated_io.dart'
    show ExternalLibrary;

import 'src/upstream/frb_generated.dart';
import 'src/upstream/api/api.dart' as upstream;

/// The private OpenBubbles engine owns every object allocated by its bindings.
/// Its Rust handles must never enter Loom's separately compiled Rust library.
/// Only plain, typed message data may cross that provider boundary.
class LoomOpenBubblesEngine {
  LoomOpenBubblesEngine._(this.instanceId, this.statePath);

  final String instanceId;

  /// App-private, backup-excluded state directory chosen by Android. The engine
  /// uses its own original persistence format, separate from Loom's local store.
  final String statePath;

  static const _platform = MethodChannel('dev.petalcat.loom/openbubbles');
  static final _canonicalId = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  static String? _owner;
  static Future<LoomOpenBubblesEngine>? _initializing;

  /// Loads the exact pinned ABI, then installs Android Keystore callbacks.
  /// This creates neither an Apple connection nor an Apple sign-in session.
  /// A native initialization failure remains failed until process restart;
  /// upstream's global Keystore cannot safely be initialized a second time.
  static Future<LoomOpenBubblesEngine> initialize({
    required String instanceId,
  }) {
    if (!_canonicalId.hasMatch(instanceId) ||
        instanceId == '00000000-0000-0000-0000-000000000000') {
      return Future.error(
        ArgumentError('Invalid local connection identifier.'),
      );
    }
    if (!Platform.isAndroid) {
      return Future.error(
        UnsupportedError('The private engine is Android only.'),
      );
    }
    if (_owner != null && _owner != instanceId) {
      return Future.error(
        StateError('Another local iMessage connection owns this engine.'),
      );
    }
    _owner = instanceId;
    return _initializing ??= _initialize(instanceId);
  }

  static Future<LoomOpenBubblesEngine> _initialize(String instanceId) async {
    // Original FRB 2.3 checks both version and Rust content hash here. Never use
    // forceSameCodegenVersion/skip checks to load a different installed engine.
    final library = await _platform.invokeMethod<String>('verifiedEngine');
    if (library == null || !library.startsWith('/')) {
      throw StateError('A verified iMessage engine is required.');
    }
    await RustLib.init(externalLibrary: ExternalLibrary.open(library));
    final path = await _platform.invokeMethod<String>('initializeKeystore', {
      'instanceId': instanceId,
    });
    if (path == null || path.isEmpty) {
      throw StateError('The native engine did not open its local state.');
    }
    // This private diagnostic build uses the original engine's bounded logger
    // to inspect Apple per-device send responses that its FFI does not expose.
    // Initialize exactly once: upstream's global logger cannot be reinstalled.
    // Normal builds keep message/account diagnostics disabled.
    if (const bool.fromEnvironment('LOOM_NATIVE_SEND_DIAGNOSTICS')) {
      await upstream.doFirstTimeInit(path: path);
    }
    return LoomOpenBubblesEngine._(instanceId, path);
  }
}
