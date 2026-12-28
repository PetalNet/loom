import "dart:async";
import "dart:typed_data";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/media/data/voice_recorder.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart"
    show Contact;
import "package:material_ui/material_ui.dart";
import "package:path_provider_platform_interface/path_provider_platform_interface.dart";
import "package:record_platform_interface/record_platform_interface.dart";

const _carMic = InputDevice(
  id: "car",
  label: "Car",
  type: InputDeviceType.bluetoothSco,
);
const _phoneMic = InputDevice(
  id: "phone",
  label: "Phone",
  type: InputDeviceType.builtIn,
);

/// A phone with a car connected: its own microphone hears, and the car's
/// hears [car] dBFS. Android records from the car unless told otherwise.
class _Phone extends RecordPlatform {
  double car = -160;
  double phone = -20;
  List<InputDevice> inputs = const [_phoneMic, _carMic];

  /// What each capture was started with, oldest first.
  final started = <RecordConfig>[];
  final open = <String>{};
  StreamController<Uint8List>? samples;
  StreamController<RecordState>? states;

  double get _level =>
      started.last.device?.id != "phone" && inputs.contains(_carMic)
      ? car
      : phone;

  @override
  Future<void> create(String recorderId) async => open.add(recorderId);
  @override
  Future<void> dispose(String recorderId) async => open.remove(recorderId);
  @override
  Future<bool> hasPermission(String recorderId, {bool request = true}) async =>
      true;
  @override
  Future<List<InputDevice>> listInputDevices(String recorderId) async => inputs;
  @override
  Future<void> start(
    String recorderId,
    RecordConfig config, {
    required String path,
  }) async => started.add(config);
  @override
  Future<Stream<Uint8List>> startStream(
    String recorderId,
    RecordConfig config,
  ) async {
    started.add(config);
    return (samples = StreamController<Uint8List>()).stream;
  }

  @override
  Stream<RecordState> onStateChanged(String recorderId) =>
      (states = StreamController<RecordState>.broadcast()).stream;
  @override
  Future<bool> isRecording(String recorderId) async => true;
  @override
  Future<bool> isPaused(String recorderId) async => false;
  @override
  Future<Amplitude> getAmplitude(String recorderId) async =>
      Amplitude(current: _level, max: _level);
  @override
  Future<String?> stop(String recorderId) async => "/nowhere/note.m4a";
  @override
  Future<void> cancel(String recorderId) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Paths extends PathProviderPlatform {
  @override
  Future<String?> getTemporaryPath() async => "/nowhere";
}

void main() {
  late _Phone phone;
  late List<MicEvent> events;
  setUp(() {
    final RecordPlatform real = RecordPlatform.instance;
    final PathProviderPlatform paths = PathProviderPlatform.instance;
    RecordPlatform.instance = phone = _Phone();
    PathProviderPlatform.instance = _Paths();
    VoiceRecorder.forgetDeafMicrophones();
    events = [];
    addTearDown(() {
      RecordPlatform.instance = real;
      PathProviderPlatform.instance = paths;
    });
  });

  /// The recorder plugin's own work finishes on the real event loop.
  Future<void> real(WidgetTester t) async {
    for (var i = 0; i < 5; i++) {
      await t.runAsync(pumpEventQueue);
      await t.pump();
    }
  }

  Future<T> done<T>(WidgetTester t, Future<T> work) async {
    await real(t);
    return await work;
  }

  Future<void> wait(WidgetTester t) async {
    await t.pump(bluetoothMicWait);
    await real(t);
  }

  testWidgets("a silent car mic gives way to the phone's", (t) async {
    final mic = VoiceRecorder();
    check(await done(t, mic.start(onEvent: events.add))).isTrue();
    await wait(t);
    check(phone.started.map((c) => c.device?.id)).deepEquals([null, "phone"]);
    check(events).deepEquals([MicEvent.phone]);
    await done(t, mic.cancel());
    await done(t, mic.dispose());
  });

  testWidgets("a car mic that hears is left alone", (t) async {
    phone.car = -30;
    final mic = VoiceRecorder();
    await done(t, mic.start(onEvent: events.add));
    await wait(t);
    check(phone.started).length.equals(1);
    check(events).isEmpty();
    await done(t, mic.cancel());
    await done(t, mic.dispose());
  });

  testWidgets("a silent car mic isn't tried again", (t) async {
    final first = VoiceRecorder();
    await done(t, first.start());
    await wait(t);
    await done(t, first.cancel());
    final next = VoiceRecorder();
    await done(t, next.start());
    check(phone.started.last.device?.id).equals("phone");
    await done(t, next.cancel());
    await done(t, first.dispose());
    await done(t, next.dispose());
  });

  testWidgets("dictation goes on from the phone's mic, in the same stream", (
    t,
  ) async {
    final mic = VoiceRecorder();
    final Stream<Uint8List> words = (await done(
      t,
      mic.listen(16000, onEvent: events.add),
    ))!;
    final heard = <int>[];
    var ended = false;
    words.listen(
      (chunk) => heard.add(chunk.length),
      onDone: () => ended = true,
    );
    phone.samples!.add(Uint8List(4));
    await wait(t);
    check(phone.started.last.device?.id).equals("phone");
    phone.samples!.add(Uint8List.fromList([0, 64, 0, 192, 0, 64]));
    await t.pump();
    check(heard).deepEquals([4, 6]);
    check(ended).isFalse();
    check(events).deepEquals([MicEvent.phone]);
    await done(t, mic.stopListening());
    check(mic.silent).isFalse();
    await done(t, mic.dispose());
  });

  testWidgets("a recording of nothing is refused", (t) async {
    phone
      ..inputs = const [_phoneMic]
      ..phone = -160;
    final mic = VoiceRecorder();
    await done(t, mic.start());
    await wait(t);
    check(phone.started).length.equals(1);
    Object? thrown;
    unawaited(mic.stop().then<void>((_) {}, onError: (Object e) => thrown = e));
    await real(t);
    check(thrown).isA<SilentMicrophone>();
    await done(t, mic.dispose());
  });

  testWidgets("a take lets go of the microphone when it ends", (t) async {
    phone.car = -30;
    final mic = VoiceRecorder();
    await done(t, mic.start());
    check(phone.open).length.equals(1);
    await done(t, mic.cancel());
    check(phone.open).isEmpty();
    await done(t, mic.dispose());
  });

  // Android's defaults pause the recorder for a spoken direction, or when a
  // headset drops, and Loom has no paused state to show for it.
  testWidgets("other sounds and lost devices don't pause the recorder", (
    t,
  ) async {
    final mic = VoiceRecorder();
    await done(t, mic.start());
    await done(t, mic.cancel());
    await done(t, mic.listen(16000));
    await done(t, mic.stopListening());
    check(phone.started).length.equals(2);
    for (final RecordConfig config in phone.started) {
      check(config.audioInterruption).equals(AudioInterruptionMode.none);
      check(config.audioRouteChange).equals(AudioRouteChangeMode.follow);
    }
    await done(t, mic.dispose());
  });

  testWidgets("a microphone that stops by itself is reported", (t) async {
    phone.car = -30;
    final mic = VoiceRecorder();
    await done(t, mic.start(onEvent: events.add));
    phone.states!.add(RecordState.pause);
    await t.pump();
    check(events).deepEquals([MicEvent.lost]);
    await done(t, mic.cancel());
    await done(t, mic.dispose());
  });

  group("in a chat", () {
    Future<void> open(WidgetTester t) async {
      final session = MockLoom();
      final Contact person = session.book.contacts.firstWhere(
        (p) => p.id == "ines",
      );
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            ...previewOverrides(session),
            mergedConversationProvider(
              session,
              person.id,
            ).overrideWithValue(const AsyncData(IListConst([]))),
          ],
          child: MaterialApp(
            home: Conversation(
              person: person,
              initialRoom: person.routes.first.roomId,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    testWidgets("says the car mic was silent and keeps recording", (t) async {
      await open(t);
      await t.tap(find.byTooltip("Record voice"));
      await real(t);
      await wait(t);
      await t.pump(const Duration(milliseconds: 400));
      check(find.textContaining("Say that again").evaluate()).isNotEmpty();
      // The time is that of the take now being recorded.
      check(find.text("0:00").evaluate()).isNotEmpty();
      check(find.byTooltip("Stop recording").evaluate()).isNotEmpty();
      await t.pumpWidget(const SizedBox());
      await real(t);
    });

    testWidgets("says when a recording heard nothing", (t) async {
      phone
        ..inputs = const [_phoneMic]
        ..phone = -160;
      await open(t);
      await t.tap(find.byTooltip("Record voice"));
      await real(t);
      await t.pump(const Duration(seconds: 1));
      await t.tap(find.byTooltip("Stop recording"));
      await real(t);
      await t.pumpAndSettle();
      check(find.textContaining("Heard nothing").evaluate()).isNotEmpty();
      check(find.byTooltip("Send voice note").evaluate()).isEmpty();
    });
  });
}
