import "dart:async";

import "package:flutter_hooks/flutter_hooks.dart";
import "package:hooks_riverpod/hooks_riverpod.dart";
import "package:material_ui/material_ui.dart";

import "../../../components/settings_rows.dart";
import "../application/transcripts.dart";
import "../domain/speech.dart";

String _mb(int bytes) => "${(bytes / 1000000).round()} MB";
String _clock(int ms) =>
    "${ms ~/ 60000}:${(ms ~/ 1000 % 60).toString().padLeft(2, "0")}";
String _seconds(int ms) => "${(ms / 1000).toStringAsFixed(1)} s";

/// How the last note went on this very phone.
String describeTiming(SpeechTiming t) => [
  "${_clock(t.audioMs)} of audio in ${_seconds(t.wallMs)}",
  if (t.wallMs > 0) "${(t.audioMs / t.wallMs).round()}× real time",
  if (t.firstWordsMs case final first?) "first words after ${_seconds(first)}",
  "model load ${_seconds(t.loadMs)}",
  "app memory up to ${t.peakMemoryMb} MB",
].join(" · ");

class VoiceNoteSettings extends HookConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext c, WidgetRef ref) {
    final Transcripts? t = ref.watch(transcriptsProvider);
    // Turned off, the model can still be here, for dictation.
    useEffect(() {
      if (t != null) unawaited(t.checkModel());
      return null;
    }, [t]);
    return Scaffold(
      appBar: AppBar(title: const Text("Read voice notes")),
      body: SafeArea(
        child: t == null
            ? const SizedBox.shrink()
            : ListenableBuilder(
                listenable: t,
                builder: (_, _) => ListView(
                  padding: const EdgeInsets.only(bottom: 32),
                  children: _rows(t),
                ),
              ),
      ),
    );
  }

  List<Widget> _rows(Transcripts t) {
    final String size = _mb(t.modelBytes);
    return [
      SettingsGroup(null, [
        SettingsRow(
          "Show voice notes as text",
          detail: t.model == ModelState.ready
              ? "English. Audio and text never leave this phone."
              : "English. Downloads a $size speech model once. Audio and text never leave this phone.",
          value: t.on,
          onChanged: (on) => t.turn(on: on),
        ),
        if (t.on && t.model == ModelState.ready)
          SettingsRow(
            "Do it automatically",
            detail: t.auto
                ? "As notes come on screen. Waits when the battery is low or the phone is warm."
                : "Tap a note to read it.",
            value: t.auto,
            onChanged: (auto) => t.setAuto(auto: auto),
          ),
      ]),
      SettingsGroup("Speech model", [
        switch (t.model) {
          ModelState.downloading => Padding(
            padding: const EdgeInsets.fromLTRB(16, 13, 8, 13),
            child: Row(
              spacing: 14,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 8,
                    children: [
                      Text("Downloading ${_mb(t.receivedBytes)} of $size"),
                      LinearProgressIndicator(
                        value: t.receivedBytes / t.modelBytes,
                        semanticsLabel: "Speech model download",
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: t.cancelDownload,
                  child: const Text("Cancel"),
                ),
              ],
            ),
          ),
          ModelState.ready => SettingsRow(
            "Remove speech model",
            detail: "Frees $size and deletes saved transcripts",
            onTap: t.remove,
          ),
          ModelState.absent => SettingsRow(
            "Download speech model",
            detail: size,
            onTap: t.startDownload,
          ),
          ModelState.failed => SettingsRow(
            "Download didn’t finish",
            detail: "Tap to carry on from where it stopped",
            onTap: t.startDownload,
          ),
        },
        if (t.timing case final timing?)
          SettingsRow("Last voice note", detail: describeTiming(timing)),
      ]),
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Text(
          "The same model types what you say: hold the microphone beside "
          "the message field and slide up to Dictate.",
        ),
      ),
    ];
  }
}
