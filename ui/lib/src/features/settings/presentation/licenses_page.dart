import "dart:convert";

import "package:flutter/foundation.dart";
import "package:flutter/services.dart";

/// Adds what Flutter's own list leaves out to the licences screen (#113):
/// the Rust crates in the core (assets/licenses/rust.json, written by
/// tool/rust_licenses.dart) and the fonts and code bundled as assets.
void registerLicenses() {
  LicenseRegistry.addLicense(() async* {
    for (final (packages, files) in const [
      (["Schibsted Grotesk"], ["assets/SchibstedGrotesk-OFL.txt"]),
      (["IBM Plex Mono"], ["assets/IBMPlexMono-OFL.txt"]),
      (["Noto Color Emoji"], ["assets/NotoColorEmoji-OFL.txt"]),
      (["gemoji"], ["third_party/gemoji/LICENSE"]),
      (
        ["OpenBubbles"],
        ["third_party/openbubbles/LICENSE", "third_party/openbubbles/NOTICE"],
      ),
    ]) {
      for (final f in files) {
        yield LicenseEntryWithLineBreaks(
          packages,
          await rootBundle.loadString(f),
        );
      }
    }
    // Downloaded on request, so it brings no file of its own.
    yield const LicenseEntryWithLineBreaks(
      ["Kroko ASR speech model"],
      """
Voice note transcripts can use the English streaming model by Kroko ASR (Banafo), https://huggingface.co/Banafo/Kroko-ASR, converted to ONNX by the sherpa-onnx project. It is used unchanged.

Creative Commons Attribution-ShareAlike, https://creativecommons.org/licenses/by-sa/4.0/""",
    );
    // Marks whose terms, or lack of them, are worth stating in the app. The
    // rest are in assets/SOURCES.md.
    yield const LicenseEntryWithLineBreaks(
      ["mautrix logo"],
      """
The mautrix project's own avatar, https://avatars.githubusercontent.com/u/88519669?v=4, from https://github.com/mautrix. It belongs to the mautrix project.

No licence was found for the image. Loom uses it unchanged, and only to identify the project's bridges.""",
    );
    yield const LicenseEntryWithLineBreaks(
      ["Tox logo"],
      """
From the Tox Project's website, https://github.com/Tox/tox.chat. Cropped to the padlock and placed on a white square; the result is under the same licence. Loom uses it only to identify Tox, and the project does not endorse Loom.

Creative Commons Attribution-ShareAlike 4.0 International, https://creativecommons.org/licenses/by-sa/4.0/""",
    );
    final rust = jsonDecode(
      await rootBundle.loadString("assets/licenses/rust.json"),
    ) as Map<String, Object?>;
    final List<String> texts = (rust["texts"]! as List).cast<String>();
    for (final crate in rust["crates"]! as List) {
      final [name as String, version as String, spdx as String, uses as List] =
          crate as List;
      final package = ["$name $version (Rust)"];
      if (uses.isEmpty) {
        yield LicenseEntryWithLineBreaks(
          package,
          "Licensed under $spdx. See https://spdx.org/licenses/",
        );
      }
      for (final i in uses) {
        yield LicenseEntryWithLineBreaks(package, texts[i as int]);
      }
    }
  });
}
