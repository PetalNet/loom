// The test loader takes names that begin with test_.
// ignore_for_file: non_constant_identifier_names

import "package:analyzer/analysis_rule/analysis_rule.dart";
import "package:analyzer_testing/analysis_rule/analysis_rule.dart";
import "package:loom_lints/src/injected_clock.dart";
import "package:loom_lints/src/no_snackbars.dart";
import "package:loom_lints/src/shared_dialogs.dart";
import "package:loom_lints/src/shared_picker.dart";
import "package:loom_lints/src/test_files.dart";
import "package:loom_lints/src/waiting_screens.dart";
import "package:test_reflective_loader/test_reflective_loader.dart";

void main() => defineReflectiveSuite(() {
  defineReflectiveTests(InjectedClockTest);
  defineReflectiveTests(NoSnackbarsTest);
  defineReflectiveTests(SharedConfirmTest);
  defineReflectiveTests(SharedRemovalTest);
  defineReflectiveTests(SharedPickerTest);
  defineReflectiveTests(TestFilesTest);
  defineReflectiveTests(WaitingScreensTest);
});

abstract class _RuleTest extends AnalysisRuleTest {
  AbstractAnalysisRule get tested;

  @override
  void setUp() {
    rule = tested;
    super.setUp();
  }

  /// Expects a report on each part of [marked] between « and », and no other.
  Future<void> reports(String marked) {
    final code = StringBuffer();
    final List<(int, int)> expected = [];
    for (final (int i, String part) in marked.split(RegExp("[«»]")).indexed) {
      if (i.isOdd) expected.add((code.length, part.length));
      code.write(part);
    }
    return assertDiagnostics("$code", [
      for (final (int at, int length) in expected) lint(at, length),
    ]);
  }
}

@reflectiveTest
class InjectedClockTest extends _RuleTest {
  @override
  AbstractAnalysisRule get tested => InjectedClock();

  Future<void> test_every_way_to_read_the_time() => reports("""
final a = «DateTime.now»();
final DateTime b = «.now()»;
final c = «DateTime.now»;
""");

  Future<void> test_a_given_time_and_another_now() => reports("""
class Clock {
  Clock.now();
}
final a = DateTime(2026);
final b = Clock.now();
""");
}

@reflectiveTest
class NoSnackbarsTest extends _RuleTest {
  @override
  AbstractAnalysisRule get tested => NoSnackbars();

  Future<void> test_each_use() => reports("""
class SnackBar {}
void showToast() {}
void f() {
  «SnackBar»();
  «showToast»();
}
""");

  Future<void> test_words_about_them() => reports("""
// No SnackBar here.
const a = "showToast";
""");
}

@reflectiveTest
class SharedConfirmTest extends _RuleTest {
  @override
  AbstractAnalysisRule get tested => SharedConfirm();

  Future<void> test_only_the_alert_dialog() => reports("""
class Plain {}
class AlertDialog {}
final a = [Plain(), «AlertDialog»()];
""");
}

@reflectiveTest
class SharedRemovalTest extends _RuleTest {
  @override
  AbstractAnalysisRule get tested => SharedRemoval();

  Future<void> test_the_question_elsewhere() =>
      reports('const a = ["Remove", «"Remove from Loom?"»];');
}

@reflectiveTest
class TestFilesTest extends _RuleTest {
  @override
  AbstractAnalysisRule get tested => TestFiles();

  @override
  String get testPackageLibPath => "$testPackageRootPath/test";

  Future<void> test_files_of_the_repository() => reports("""
import "dart:io";
final a = File(«"assets/SOURCES.md"»);
final b = File(«"../docs/drafts.md"»);
final c = Directory(«"lib"»);
""");

  Future<void> test_shared_tables_and_its_own_folder() => reports(r"""
import "dart:io";
final folder = "/made/for/this/test";
final a = File("../core/testdata/names.json");
final b = File("$folder/picked");
""");
}

@reflectiveTest
class WaitingScreensTest extends _RuleTest {
  @override
  AbstractAnalysisRule get tested =>
      WaitingScreens(waiting: const {"package:test/later.dart"});

  @override
  void setUp() {
    super.setUp();
    newFile("$testPackageLibPath/later.dart", "class Later {}");
    newFile("$testPackageLibPath/soon.dart", "class Soon {}");
  }

  Future<void> _directive(String marked) =>
      reports("// ignore_for_file: unused_import\n$marked");

  Future<void> test_ordinary_import() => _directive('import «"later.dart"»;');

  Future<void> test_package_import() =>
      _directive('import «"package:test/later.dart"» show Later;');

  Future<void> test_export() => _directive('export «"later.dart"»;');

  Future<void> test_first_side_of_a_conditional_import() =>
      _directive('import «"later.dart"» if (dart.library.io) "soon.dart";');

  Future<void> test_other_side_of_a_conditional_import() =>
      _directive('import "soon.dart" if (dart.library.io) «"later.dart"»;');

  Future<void> test_deferred() =>
      _directive('import "later.dart" deferred as later;');

  Future<void> test_deferred_but_not_listed() =>
      _directive('import «"soon.dart"» deferred as soon;');
}

@reflectiveTest
class SharedPickerTest extends _RuleTest {
  @override
  AbstractAnalysisRule get tested => SharedPicker();
  Future<void> test_choice_fields_and_action_menus() => reports("""
class PopupMenuButton<T> {
  PopupMenuButton({Object? child, Object? icon, T? initialValue});
}
class DropdownButton {}
final a = «PopupMenuButton»<String>(child: "All");
final b = «PopupMenuButton»<int>(initialValue: 1);
final c = «DropdownButton»();
final d = PopupMenuButton<int>(icon: "More");
""");
}
