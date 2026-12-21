import 'dart:isolate';
import 'package:loom_openbubbles_frb/src/platform_types/platform_types.dart';

export 'dart:ffi' show NativePort;
export 'dart:isolate';

/// {@macro flutter_rust_bridge.internal}
ReceivePort broadcastPort(String channelName) => ReceivePort(channelName);

/// {@macro flutter_rust_bridge.internal}
String serializeNativePort(NativePortType port) => port.toString();
