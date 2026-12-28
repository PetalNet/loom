import "dart:async";
import "dart:typed_data";

import "package:flutter/widgets.dart"
    show TextEditingController, TextEditingValue, TextSelection;

import "../../media/data/voice_recorder.dart";
import "../../transcripts/application/transcripts.dart";
import "../../transcripts/domain/speech.dart";

/// Speech typing itself into the message field, at the caret or over the
/// selection, until [stop] or [cancel]. What is around it is left alone.
class Dictation {
  new _(this._mic, this._draft, this._onEnd) : _wrote = _draft.text {
    final TextSelection at = _draft.selection;
    final String text = _draft.text;
    _before = text.substring(0, at.isValid ? at.start : text.length);
    _after = text.substring(at.isValid ? at.end : text.length);
  }

  /// Null without the microphone permission. [onEnd] runs once, when it is
  /// over for any reason, and says whether that was an error.
  static Future<Dictation?> start({
    required VoiceRecorder mic,
    required Transcripts speech,
    required TextEditingController draft,
    required void Function(bool failed) onEnd,
    void Function(MicEvent)? onMic,
  }) async {
    final Stream<Uint8List>? audio = await mic.listen(
      dictationRate,
      onEvent: onMic,
    );
    if (audio == null) return null;
    final dictation = Dictation._(mic, draft, onEnd);
    dictation._words = speech
        .dictate(audio)
        .listen(
          dictation._heard,
          onError: (Object _) => unawaited(dictation.cancel(failed: true)),
          onDone: () => unawaited(dictation.cancel()),
        );
    return dictation;
  }

  final VoiceRecorder _mic;
  final TextEditingController _draft;
  final void Function(bool failed) _onEnd;
  late final String _before;
  late final String _after;
  String _wrote;
  StreamSubscription<String>? _words;
  final _done = Completer<void>();

  bool get over => _done.isCompleted;

  static final _space = RegExp(r"\s");
  static final _mark = RegExp(r"^[\s.,!?;:)\]}]");

  void _heard(String said) {
    if (over) return;
    // Something else wrote in the field, such as a send that failed and came
    // back: writing on would undo it.
    if (_draft.text != _wrote) return unawaited(cancel());
    if (said.isEmpty) return;
    final lead = _before.isEmpty || _before[_before.length - 1].contains(_space)
        ? ""
        : " ";
    final tail = _after.isEmpty || _after.startsWith(_mark) ? "" : " ";
    final head = "$_before$lead$said";
    _wrote = "$head$tail$_after";
    _draft.value = TextEditingValue(
      text: _wrote,
      selection: TextSelection.collapsed(offset: head.length),
    );
  }

  /// Turns the microphone off; the last words still arrive.
  Future<void> stop() async {
    if (over) return;
    try {
      await _mic.stopListening();
    } on Object {
      await cancel(failed: true);
    }
    await _done.future;
  }

  /// Ends at once, keeping what is in the field.
  Future<void> cancel({bool failed = false}) async {
    if (over) return;
    _done.complete();
    unawaited(_words?.cancel());
    _onEnd(failed);
    try {
      await _mic.stopListening();
    } on Object {
      // Already off, or gone with the chat.
    }
  }
}
