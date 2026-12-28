import "dart:io";

import "package:flutter_test/flutter_test.dart";

/// Recents shows one Loom. Another activity gets a task of its own (a bubble
/// does), and Android lists it once it is out of its bubble.
void main() {
  test("only the main activity can show in Recents", () {
    final List<String> activities =
        [
              "android/app/src/main/AndroidManifest.xml",
              "packages/loom_conversations/android/src/main/AndroidManifest.xml",
            ]
            .map((path) => File(path).readAsStringSync())
            .expand(RegExp(r"<activity\b[^>]*>").allMatches)
            .map((m) => m[0]!)
            .toList();
    expect(activities, hasLength(2));
    for (final activity in activities) {
      if (activity.contains('android:name=".MainActivity"')) continue;
      expect(activity, contains('android:excludeFromRecents="true"'));
    }
  });
}
