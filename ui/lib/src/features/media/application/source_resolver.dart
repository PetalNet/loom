import "dart:async";

import "../../session/domain/session.dart";

typedef LocalMediaLoader = Future<List<int>> Function(
  String source, {
  Completer<void>? cancellation,
});

/// Local source schemes belong to the application, never to a session.
/// A missing loader (e.g. in a background isolate) fails closed.
final _loaders = <String, LocalMediaLoader>{};

void registerLocalMedia(String scheme, LocalMediaLoader load) {
  if (!RegExp(r"^loom-[a-z0-9-]+$").hasMatch(scheme)) {
    throw ArgumentError.value(scheme, "scheme");
  }
  _loaders[scheme] = load;
}

extension MediaResolution on LoomSession {
  Future<List<int>> resolveMediaBytes({
    required String source,
    int? width,
    int? height,
    Completer<void>? cancellation,
  }) async {
    if (source.startsWith("loom-") && source.contains(":")) {
      final LocalMediaLoader? load =
          _loaders[source.substring(0, source.indexOf(":"))];
      if (load == null) throw StateError("Local media source unavailable");
      return await load(source, cancellation: cancellation);
    }
    return await mediaBytes(
      source: source,
      width: width,
      height: height,
      cancellation: cancellation,
    );
  }
}
