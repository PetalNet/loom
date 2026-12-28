import "dart:async";
import "dart:typed_data";

import "package:loom_ui_shell/src/features/transcripts/application/transcripts.dart";
import "package:loom_ui_shell/src/features/transcripts/domain/speech.dart";
import "package:loom_ui_shell/src/features/transcripts/domain/transcript.dart";
import "package:shared_preferences/shared_preferences.dart";

/// Two words a second from [at].
List<Word> said(String text, {int at = 0}) => [
  for (final (i, w) in text.split(" ").indexed)
    (text: w, start: at + i * 500, end: at + i * 500 + 400),
];

String joinedText(List<Word> words) => words.map((w) => w.text).join(" ");

class FakeRun {
  new(this.from);
  final int from;
  bool stopped = false;
  late final out = StreamController<SpeechPart>(onCancel: () => stopped = true);

  void say(String text, {Levels? levels}) =>
      out.add((words: said(text, at: from), levels: levels, timing: null));

  void finish([String? text, Levels? levels]) {
    if (text != null) say(text);
    out.add((
      words: const [],
      levels: levels,
      timing: (
        audioMs: 120000,
        wallMs: 6000,
        loadMs: 900,
        firstWordsMs: 1100,
        peakMemoryMb: 400,
      ),
    ));
    unawaited(out.close());
  }

  void fail() {
    out.addError(const FormatException("bad"));
    unawaited(out.close());
  }
}

/// The whole platform without a model, a phone or the network.
class FakeSpeech implements SpeechEngine, ModelFiles, TranscriptStore {
  new _(this.saved, {required this.here});

  static Future<FakeSpeech> create({
    bool on = true,
    bool present = true,
    Map<String, String>? saved,
    Map<String, Object> prefs = const {},
  }) async {
    SharedPreferences.setMockInitialValues({"transcripts.on": on, ...prefs});
    final f = FakeSpeech._(saved ?? {}, here: present);
    f.transcripts = Transcripts((
      engine: f,
      model: f,
      store: f,
      device: () async => f.state,
    ), await SharedPreferences.getInstance());
    return f;
  }

  late final Transcripts transcripts;
  final Map<String, String> saved;
  bool here;
  final calls = <String>[];
  final runs = <FakeRun>[];
  late StreamController<int> fetch;
  DeviceState state = (heat: 0, battery: 80, charging: false, saver: false);

  @override
  Stream<SpeechPart> run(Uint8List audio, {int fromMs = 0}) {
    calls.add("run");
    final run = FakeRun(fromMs);
    runs.add(run);
    return run.out.stream;
  }

  /// What the current dictation says; the test closes it.
  StreamController<String>? live;

  @override
  Stream<String> listen(Stream<Uint8List> audio) {
    calls.add("listen");
    final StreamController<String> out = live = StreamController<String>();
    // The last words are out once the microphone is off.
    audio.listen((_) {}, onDone: () => unawaited(out.close()));
    return out.stream;
  }

  @override
  Future<void> unload() async => calls.add("unload");

  @override
  int get totalBytes => 71000000;
  @override
  Future<bool> present() async {
    calls.add("present");
    return here;
  }

  @override
  Stream<int> download() => (fetch = StreamController<int>()).stream;

  @override
  Future<void> remove() async => here = false;

  @override
  Future<String?> load(String key) async => saved[key];
  @override
  Future<void> save(String key, String json) async => saved[key] = json;
  @override
  Future<bool> any() async => saved.isNotEmpty;
  @override
  Future<void> clear() async {
    if (stuck) throw StateError("stuck");
    saved.clear();
  }

  /// While set, nothing saved can be deleted.
  bool stuck = false;
}
