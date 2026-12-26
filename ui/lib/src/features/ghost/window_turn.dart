import "dart:isolate";
import "dart:ui" show IsolateNameServer;

import "package:clock/clock.dart";

/// Waits until no other window is in the turn called [name], and holds them up
/// until what this returns is called.
///
/// Android's windows have an engine each, which share nothing of Dart's but
/// the names of their ports: only one port can have a name. A window that has
/// one for longer than [patience] was closed in its turn.
Future<void Function()> windowTurn(
  String name, {
  required Duration patience,
}) async {
  final port = ReceivePort();
  SendPort? holder;
  DateTime since = clock.now();
  while (!IsolateNameServer.registerPortWithName(port.sendPort, name)) {
    final SendPort? now = IsolateNameServer.lookupPortByName(name);
    if (now != holder) {
      holder = now;
      since = clock.now();
    } else if (clock.now().difference(since) > patience) {
      IsolateNameServer.removePortNameMapping(name);
      continue;
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  return () {
    // Unless another window has taken this one for closed.
    if (IsolateNameServer.lookupPortByName(name) == port.sendPort) {
      IsolateNameServer.removePortNameMapping(name);
    }
    port.close();
  };
}
