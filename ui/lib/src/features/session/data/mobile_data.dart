import "dart:async";

import "package:flutter/foundation.dart";
import "package:flutter/services.dart";

import "../domain/session.dart";

const _network = MethodChannel("dev.petalnet.loom/network");

/// Omit the argument to read this phone's choice without changing it.
Future<bool?> mobileFallback([bool? enabled]) async {
  try {
    return await _network.invokeMethod<bool>("mobileFallback", enabled);
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
}

Future<void> _report(String event) async {
  try {
    await _network.invokeMethod<void>(event);
  } on PlatformException {
    // A missing network monitor must never interrupt sync.
  } on MissingPluginException {
    // An engine may already be detaching.
  }
}

Future<void> stopMobileFallback() async {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    await _report("syncStopped");
  }
}

/// The platform only needs the outcome, never the text of a sync error.
Stream<String> watchMobileData(Stream<String> statuses) {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
    return statuses;
  }
  return statuses.map((status) {
    if (syncEnded(status)) {
      unawaited(_report("syncStopped"));
    } else if (status == "synced") {
      unawaited(_report("syncRecovered"));
    } else if (status.startsWith("error:") && status != reconnecting) {
      unawaited(_report("syncFailed"));
    }
    return status;
  });
}
