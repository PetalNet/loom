/// The analyzer looks for [plugin] here.
library;

import "package:analysis_server_plugin/plugin.dart";
import "package:analysis_server_plugin/registry.dart";

import "src/injected_clock.dart";
import "src/no_snackbars.dart";
import "src/shared_dialogs.dart";
import "src/shared_picker.dart";
import "src/test_files.dart";
import "src/waiting_screens.dart";

final plugin = LoomLints();

class LoomLints extends Plugin {
  @override
  String get name => "loom_lints";

  @override
  void register(PluginRegistry registry) => registry
    ..registerWarningRule(InjectedClock())
    ..registerWarningRule(NoSnackbars())
    ..registerWarningRule(SharedConfirm())
    ..registerWarningRule(SharedRemoval())
    ..registerWarningRule(SharedPicker())
    ..registerWarningRule(TestFiles())
    ..registerWarningRule(WaitingScreens());
}
