import 'package:loom_openbubbles_frb/src/generalized_isolate/generalized_isolate.dart';
import 'package:loom_openbubbles_frb/src/platform_types/platform_types.dart';
import 'package:loom_openbubbles_frb/src/utils/port_generator.dart';
import 'package:meta/meta.dart';

/// {@macro flutter_rust_bridge.internal}
abstract class BaseLazyPortManager {
  /// {@macro flutter_rust_bridge.only_for_generated_code}
  NativePortType get port => _port.sendPort.nativePort;
  late final _port = _initPort();

  /// {@macro flutter_rust_bridge.only_for_generated_code}
  ReceivePort _initPort() {
    final port = broadcastPort(BaseLazyPortIdGenerator.create());
    port.listen(onData);
    return port;
  }

  /// {@macro flutter_rust_bridge.only_for_generated_code}
  void dispose() => _port.close();

  /// {@macro flutter_rust_bridge.internal}
  @protected
  void onData(Object? message);
}
