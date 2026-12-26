import "dart:isolate";
import "dart:ui" show IsolateNameServer;

/// A window's turn: whether it still has it, and what ends it.
typedef WindowTurn = ({bool Function() held, void Function() done});

const _step = Duration(milliseconds: 20);

/// Waits until no other window is in the turn called [name], and holds them up
/// until the turn this returns is done.
///
/// Android's windows have an engine each, which share nothing of Dart's but
/// the names of their ports: only one port can have a name. A window that has
/// one for longer than [patience] was closed in its turn, or is stuck: it has
/// to look whether it still holds the turn before it uses it.
///
/// The patience is counted in this window's own waits, not read off a clock.
/// While the phone holds the app still, no window gets on with its turn, and
/// none waits either.
Future<WindowTurn> windowTurn(String name, {required Duration patience}) async {
  final port = ReceivePort();
  SendPort? holder;
  Duration waited = Duration.zero;
  while (!IsolateNameServer.registerPortWithName(port.sendPort, name)) {
    final SendPort? now = IsolateNameServer.lookupPortByName(name);
    if (now != holder) {
      holder = now;
      waited = Duration.zero;
    } else if (waited > patience) {
      IsolateNameServer.removePortNameMapping(name);
      continue;
    }
    await Future<void>.delayed(_step);
    waited += _step;
  }
  bool held() => IsolateNameServer.lookupPortByName(name) == port.sendPort;
  return (
    held: held,
    done: () {
      // Unless another window has taken this one for closed.
      if (held()) IsolateNameServer.removePortNameMapping(name);
      port.close();
    },
  );
}
