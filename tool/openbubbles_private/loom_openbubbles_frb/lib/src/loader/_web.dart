import 'dart:async';

import 'package:loom_openbubbles_frb/src/loader/_common.dart';
import 'package:loom_openbubbles_frb/src/platform_types/_web.dart';
import 'package:loom_openbubbles_frb/src/wasm_module/_web.dart';

/// See `loadExternalLibrary` in the counterpart `_io.dart` for doc
FutureOr<ExternalLibrary> loadExternalLibrary(
    ExternalLibraryLoaderConfig config) async {
  return loadExternalLibraryRaw(
      moduleRoot: '${config.webPrefix}${config.stem}');
}

/// Please see `loadExternalLibrary` for details
Future<ExternalLibrary> loadExternalLibraryRaw(
    {required String moduleRoot}) async {
  await initializeWasmModule(root: moduleRoot);
  return ExternalLibrary(debugInfo: 'moduleRoot=$moduleRoot');
}
