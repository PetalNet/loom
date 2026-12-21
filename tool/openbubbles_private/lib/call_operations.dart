import "package:loom_openbubbles_engine/loom_openbubbles_bridge.dart";

/// Worker-only signaling. The caller must bind this object to one login and
/// serialize it with disconnect. There is no audio/video backend in Loom.
class CallOperations {
  CallOperations(this._session, this._scope);
  final CallSession _session;
  final String _scope;
  final _attempts = <String>{};

  Future<Map<String, Object?>> dispatch(Map<String, Object?> command) async {
    if (_scope.isEmpty || command["scope"] != _scope)
      throw CallError.unavailable;
    final action = command["type"];
    if (action == "facetime.sessions") {
      return {
        "sessions": [
          for (final s in await _session.sessions())
            {"id": s.id, "handles": s.handles, "maybeRinging": s.maybeRinging},
        ],
      };
    }
    final request = command["requestId"];
    if (command["confirmed"] != true ||
        request is! String ||
        !RegExp(r"^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$")
            .hasMatch(request)) {
      throw CallError.invalidId;
    }
    if (_attempts.length >= 1000 || !_attempts.add(request)) {
      throw CallError.duplicateId;
    }
    switch (action) {
      case "facetime.link":
        return {"url": (await _session.createLink()).toString()};
      case "facetime.place":
        final targets = command["targets"];
        final sender = command["sender"];
        if (sender is! String ||
            targets is! List ||
            targets.length > 32 ||
            !targets.every((v) => v is String))
          throw CallError.invalidTargets;
        await _session.place(
          request,
          sender: sender,
          targets: targets.cast<String>(),
        );
      case "facetime.decline":
      case "facetime.cancel":
        final session = command["session"];
        if (session is! String) throw CallError.invalidId;
        if (action == "facetime.cancel") {
          await _session.cancel(session);
        } else {
          await _session.decline(session);
        }
      default:
        throw CallError.unavailable;
    }
    return {"submitted": true};
  }
}
