import "dart:async";

import "package:checks/checks.dart";
import "package:fast_immutable_collections/fast_immutable_collections.dart";
import "package:flutter/gestures.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:loom_ui_shell/src/features/conversation/application/composer.dart";
import "package:loom_ui_shell/src/features/conversation/application/dictation.dart";
import "package:loom_ui_shell/src/features/conversation/application/timeline.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/conversation_page.dart";
import "package:loom_ui_shell/src/features/conversation/presentation/hold_option.dart";
import "package:loom_ui_shell/src/features/media/data/voice_recorder.dart";
import "package:loom_ui_shell/src/features/preview/application/preview.dart";
import "package:loom_ui_shell/src/features/preview/data/mock_session.dart";
import "package:loom_ui_shell/src/features/session/domain/session.dart"
    show Contact;
import "package:loom_ui_shell/src/features/transcripts/application/transcripts.dart";
import "package:material_ui/material_ui.dart";
import "package:record_platform_interface/record_platform_interface.dart";
import "package:riverpod_annotation/experimental/scope.dart";

import "chat_scope.dart";
import "transcripts_fake.dart";

/// A microphone that hears what the test says.
class _Mic extends VoiceRecorder {
  StreamController<Uint8List>? open;

  @override
  Future<Stream<Uint8List>?> listen(
    int rate, {
    void Function(MicEvent)? onEvent,
  }) async => (open = StreamController<Uint8List>()).stream;

  @override
  Future<void> stopListening() async {
    final StreamController<Uint8List>? was = open;
    open = null;
    unawaited(was?.close());
  }
}

/// The platform's recorder, for the chat's own [VoiceRecorder].
class _Platform extends RecordPlatform {
  StreamController<Uint8List>? open;

  @override
  Future<void> create(String recorderId) async {}
  @override
  Future<bool> hasPermission(String recorderId, {bool request = true}) async =>
      true;
  @override
  Future<Stream<Uint8List>> startStream(
    String recorderId,
    RecordConfig config,
  ) async => (open = StreamController<Uint8List>()).stream;
  @override
  Stream<RecordState> onStateChanged(String recorderId) => const Stream.empty();
  @override
  Future<String?> stop(String recorderId) async {
    open = null;
    return null;
  }

  @override
  Future<void> dispose(String recorderId) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Lets streams deliver.
Future<void> _turn() => Future<void>.delayed(Duration.zero);

@Dependencies([Composer])
void main() {
  group("typing what is said", () {
    Future<(FakeSpeech, _Mic, TextEditingController, List<bool>, Dictation)>
    start(String text, {int? caret}) async {
      final FakeSpeech speech = await FakeSpeech.create();
      addTearDown(speech.transcripts.dispose);
      final mic = _Mic();
      final draft = TextEditingController.fromValue(
        TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: caret ?? text.length),
        ),
      );
      final ended = <bool>[];
      final Dictation dictation = (await Dictation.start(
        mic: mic,
        speech: speech.transcripts,
        draft: draft,
        onEnd: ended.add,
      ))!;
      return (speech, mic, draft, ended, dictation);
    }

    test("grows in place, at the caret", () async {
      final (FakeSpeech speech, _, TextEditingController draft, _, _) =
          await start("Hi Odile. Bye.", caret: 9);
      speech.live!.add("see");
      await _turn();
      check(draft.text).equals("Hi Odile. see Bye.");
      speech.live!.add("see you at noon.");
      await _turn();
      check(draft.text).equals("Hi Odile. see you at noon. Bye.");
      check(draft.selection.start).equals("Hi Odile. see you at noon.".length);
    });

    test("stopping waits for the last words", () async {
      final (
        FakeSpeech speech,
        _Mic mic,
        TextEditingController draft,
        List<bool> ended,
        Dictation dictation,
      ) = await start(
        "",
      );
      speech.live!.add("one");
      await dictation.stop();
      check(draft.text).equals("one");
      check(ended).deepEquals([false]);
      check(mic.open).isNull();
    });

    test("an error keeps the words and turns the microphone off", () async {
      final (
        FakeSpeech speech,
        _Mic mic,
        TextEditingController draft,
        List<bool> ended,
        _,
      ) = await start(
        "",
      );
      speech.live!.add("one");
      await _turn();
      speech.live!.addError(StateError("quit"));
      await _turn();
      check(draft.text).equals("one");
      check(ended).deepEquals([true]);
      check(mic.open).isNull();
    });

    test("it never writes over what something else put there", () async {
      final (
        FakeSpeech speech,
        _Mic mic,
        TextEditingController draft,
        List<bool> ended,
        _,
      ) = await start(
        "",
      );
      speech.live!.add("one");
      await _turn();
      draft.text = "a message that came back";
      speech.live!.add("one two");
      await _turn();
      check(draft.text).equals("a message that came back");
      check(ended).deepEquals([false]);
      check(mic.open).isNull();
    });
  });

  test("dictating goes ahead of a voice note being read", () async {
    final FakeSpeech speech = await FakeSpeech.create();
    addTearDown(speech.transcripts.dispose);
    await _turn();
    final NoteTranscript note = speech.transcripts.view(
      "note",
      load: () async => Uint8List(1),
    );
    await _turn();
    await _turn();
    check(speech.runs).length.equals(1);
    final audio = StreamController<Uint8List>();
    // ignore: cancel_subscriptions, it ends on its own
    final StreamSubscription<String> words = speech.transcripts
        .dictate(audio.stream)
        .listen((_) {});
    await _turn();
    await _turn();
    check(speech.runs.single.stopped).isTrue();
    check(speech.runs).length.equals(1);
    check(note.phase).equals(NotePhase.queued);
    await audio.close();
    await words.asFuture<void>();
    await _turn();
    await _turn();
    check(speech.runs).length.equals(2);
  });

  group("in the chat", () {
    late _Platform mic;
    late List<bool> screen;

    Future<FakeSpeech?> chat(WidgetTester t, {bool speech = true}) async {
      final RecordPlatform real = RecordPlatform.instance;
      RecordPlatform.instance = mic = _Platform();
      addTearDown(() => RecordPlatform.instance = real);
      screen = [];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel("dev.petalnet.loom/screen"),
        (call) async {
          screen.add(call.arguments as bool);
          return null;
        },
      );
      final FakeSpeech? fake = speech
          ? await FakeSpeech.create(on: false)
          : null;
      final session = MockLoom();
      final Contact person = session.book.contacts.firstWhere(
        (p) => p.id == "ines",
      );
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            ...previewOverrides(session),
            transcriptsProvider.overrideWithValue(fake?.transcripts),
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
      return fake;
    }

    /// Holds the button and slides [to] from it, then lets go.
    Future<void> hold(WidgetTester t, Finder button, Offset to) async {
      final TestGesture finger = await t.startGesture(t.getCenter(button));
      await t.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await t.pump(const Duration(milliseconds: 300));
      await finger.moveBy(to);
      await t.pump(const Duration(milliseconds: 300));
      await finger.up();
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      await t.pump();
    }

    /// The recorder plugin's own stop finishes on the real event loop.
    Future<void> real(WidgetTester t) async {
      for (var i = 0; i < 3; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await t.pump();
      }
    }

    @Dependencies([Composer])
    String field(WidgetTester t) =>
        chatContainer(t).read(composerProvider.notifier).debugText;

    testWidgets("hold, slide up, speak, stop: typed and not sent", (t) async {
      final FakeSpeech speech = (await chat(t))!;
      await hold(t, find.byTooltip("Record voice"), const Offset(-30, -64));
      check(speech.calls).contains("listen");
      check(find.text("Listening…").evaluate()).isNotEmpty();
      check(screen).deepEquals([true]);
      speech.live!.add("meet me");
      await t.pump();
      await t.pump();
      check(field(t)).equals("meet me");
      // Nothing is sent from a field still being written.
      await chatContainer(t).read(composerProvider.notifier).send();
      check(field(t)).equals("meet me");
      await t.tap(find.byTooltip("Stop dictating"));
      await real(t);
      await t.pumpAndSettle();
      check(field(t)).equals("meet me");
      check(find.byTooltip("Send message").evaluate()).isNotEmpty();
      check(screen).deepEquals([true, false]);
      check(mic.open).isNull();

      // With words there, holding Send goes on dictating.
      await hold(t, find.byTooltip("Send message"), const Offset(-30, -64));
      speech.live!.add("at noon");
      await t.pump();
      await t.pump();
      check(field(t)).equals("meet me at noon");
      // Leaving the chat turns the microphone and the screen lock off.
      await t.pumpWidget(const SizedBox());
      await real(t);
      await t.pumpAndSettle();
      check(mic.open).isNull();
      check(screen).deepEquals([true, false, true, false]);
      speech.transcripts.dispose();
    });

    testWidgets("letting go anywhere else does nothing", (t) async {
      final FakeSpeech speech = (await chat(t))!;
      await hold(t, find.byTooltip("Record voice"), Offset.zero);
      await hold(t, find.byTooltip("Record voice"), const Offset(-200, -64));
      check(speech.calls).not((c) => c.contains("listen"));
      check(mic.open).isNull();
      check(screen).isEmpty();
      check(find.text("Dictate").evaluate()).isEmpty();
    });

    testWidgets("with no speech engine there is no option", (t) async {
      await chat(t, speech: false);
      final TestGesture finger = await t.startGesture(
        t.getCenter(find.byTooltip("Record voice")),
      );
      await t.pump(const Duration(seconds: 1));
      check(find.text("Dictate").evaluate()).isEmpty();
      await finger.up();
      await t.pumpAndSettle();
    });

    testWidgets("a voice note being recorded keeps the screen on", (t) async {
      await chat(t);
      final Composer composer = chatContainer(t).read(composerProvider.notifier)
        ..show(const ComposerState(recording: true));
      await t.pump(const Duration(milliseconds: 300));
      check(screen).deepEquals([true]);
      composer.show(const ComposerState());
      await t.pumpAndSettle();
      check(screen).deepEquals([true, false]);
    });
  });

  testWidgets("the option moves and fades on one value, frame by frame", (
    t,
  ) async {
    Widget app({required bool still}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: still),
        child: Align(
          alignment: Alignment.bottomRight,
          child: HoldOption(
            label: "Dictate",
            icon: Icons.mic,
            onPick: () {},
            child: const ColoredBox(
              color: Color(0xFF000000),
              child: SizedBox.square(dimension: 48),
            ),
          ),
        ),
      ),
    );
    await t.pumpWidget(app(still: false));
    final TestGesture finger = await t.startGesture(
      t.getCenter(find.byType(HoldOption)),
    );
    await t.pump(kLongPressTimeout);
    (double, double) seen() => (
      t.getTopLeft(find.text("Dictate")).dy,
      t
          .widget<Opacity>(
            find.ancestor(
              of: find.text("Dictate"),
              matching: find.byType(Opacity),
            ),
          )
          .opacity,
    );
    final frames = <(double, double)>[];
    await t.pump();
    for (var i = 0; i < 30; i++) {
      frames.add(seen());
      await t.pump(const Duration(milliseconds: 8));
    }
    final (double start, _) = frames.first;
    final (double end, _) = frames.last;
    for (var i = 1; i < frames.length; i++) {
      final (double y, double o) = frames[i];
      final (double wasY, double wasO) = frames[i - 1];
      check(o - wasO).isLessThan(.2);
      check(wasY - y).isLessThan((start - end) * .2);
      // One driver: how far it has risen is how far it has faded in.
      check((start - y) / (start - end)).isCloseTo(o, .02);
    }
    check(frames.last.$2).equals(1);
    await finger.up();
    await t.pumpAndSettle();
    check(find.text("Dictate").evaluate()).isEmpty();

    await t.pumpWidget(app(still: true));
    final TestGesture again = await t.startGesture(
      t.getCenter(find.byType(HoldOption)),
    );
    await t.pump(kLongPressTimeout);
    await t.pump();
    check(seen().$2).equals(1);
    check(t.binding.hasScheduledFrame).isFalse();
    await again.up();
    await t.pump();
    check(find.text("Dictate").evaluate()).isEmpty();
  });
}
