import "package:flutter/foundation.dart";
import "package:flutter/services.dart";

const _channel = MethodChannel("dev.petalnet.loom/network");

final _listeners = <void Function({required bool kick})>[];

/// Listens for Android `ConnectivityManager.NetworkCallback` transitions
/// delivered on `dev.petalnet.loom/network`. Calls [onChange] with `kick: true`
/// when this monitor should kick the shared Rust `/sync` loop, and `kick: false`
/// when another engine or monitor already kicked it so this one only reconnects
/// its Dart stream if lost.
VoidCallback watchNetworkChanges(
  void Function({required bool kick}) onChange,
) {
  if (defaultTargetPlatform != TargetPlatform.android) return () {};
  _listeners.add(onChange);
  if (_listeners.length == 1) {
    _channel.setMethodCallHandler(_handle);
  }
  return () {
    _listeners.remove(onChange);
    if (_listeners.isEmpty) {
      _channel.setMethodCallHandler(null);
    }
  };
}

Future<void> _handle(MethodCall call) async {
  if (call.method != "changed") return;
  final kick = call.arguments != false;
  final List<void Function({required bool kick})> current = List.of(_listeners);
  for (var i = 0; i < current.length; i++) {
    current[i](kick: kick && i == 0);
  }
}
