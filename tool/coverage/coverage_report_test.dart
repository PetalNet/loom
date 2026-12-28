import "package:test/test.dart";

import "coverage_report.dart";

String tidied(String report, {required String folder}) =>
    tidy(report, root: Uri.parse("file:///work/loom/"), folder: folder);

void main() {
  test("paths start at the repository's root", () {
    const report = "SF:lib/a.dart\nDA:1,0\nend_of_record\n";
    expect(
      tidied(report, folder: "ui"),
      "SF:ui/lib/a.dart\nDA:1,0\nend_of_record\n",
    );
    expect(
      tidied("SF:../contacts/lib/a.dart\nDA:1,2\n", folder: "ui"),
      "SF:contacts/lib/a.dart\nDA:1,2\n",
    );
    expect(
      tidied("SF:/work/loom/contacts/lib/a.dart\nDA:1,2\n", folder: "ui"),
      "SF:contacts/lib/a.dart\nDA:1,2\n",
    );
    expect(
      () => tidied("SF:/work/else/a.dart\n", folder: "ui"),
      throwsStateError,
    );
  });
}
