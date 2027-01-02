import "dart:async";

import "package:flutter_test/flutter_test.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_bridge.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_engine_generated.dart"
    as u;

class _Backend implements OpenBubblesRuntimeBackend {
  final events = StreamController<u.PushMessage>();
  late final stream = StreamIterator(events.stream);
  final called = Completer<void>();
  final done = Completer<void>();
  bool disposed = false;
  @override
  Future<void> reregister() {
    called.complete();
    return done.future;
  }

  @override
  Future<u.PushMessage?> next() async =>
      await stream.moveNext() ? stream.current : null;
  @override
  Future<List<String>> currentHandles() async => ["mailto:live@example.org"];
  @override
  void stopPolling() {
    unawaited(events.close());
  }

  @override
  void dispose() {
    disposed = true;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  test(
    "the same client receives retry and renewed handles during manual refresh",
    () async {
      final backend = _Backend();
      final states = <String>[];
      final back = Completer<List<String>>();
      final runtime = OpenBubblesRuntime.withBackend(
        backend: backend,
        onMessage: (_) async => fail("message"),
        onSendConfirm: (_, _, {error}) async => fail("send"),
        onFailure: (code) async => fail(code),
        onConnectionState: (state, handles) async {
          states.add(state);
          if (state == "connected") back.complete(handles);
        },
      );
      final Future<void> work = runtime.reregister();
      await backend.called.future;
      backend.events.add(
        u.PushMessage.registrationState(
          u.RegisterState.failed(retryWait: BigInt.one, error: "offline"),
        ),
      );
      backend.events.add(
        const u.PushMessage.registrationState(
          u.RegisterState.registered(nextS: 123),
        ),
      );
      expect(await back.future, ["mailto:live@example.org"]);
      expect(states, ["connecting", "connected"]);
      final Future<void> stopping = runtime.dispose();
      expect(backend.disposed, isFalse);
      backend.done.complete();
      await expectLater(work, throwsA(isA<OpenBubblesSessionException>()));
      await stopping;
      expect(backend.disposed, isTrue);
    },
  );
}
