import "upstream/api/api.dart" as native;

import "call_link.dart";

enum CallError implements Exception {
  busy,
  unavailable,
  invalidId,
  duplicateId,
  unknownSession,
  invalidSender,
  invalidTargets,
  unreachableTargets,
  invalidLink,
  submissionUncertain,
}

final class CallInfo {
  final String id;
  final List<String> handles;
  final bool propped;
  // Native ringing state is advisory. Do not use it to authorize operations.
  final bool maybeRinging;

  CallInfo(
    this.id,
    Iterable<String> handles, {
    required this.propped,
    required this.maybeRinging,
  }) : handles = List.unmodifiable(handles);
}

abstract interface class CallBackend {
  Future<List<String>> handles();
  Future<List<CallInfo>> sessions();
  Future<String> createLink();
  Future<List<String>> validate(String sender, List<String> targets);
  Future<void> place(String id, String sender, List<String> targets);
  Future<void> decline(String id);
  Future<void> cancel(String id);
}

final _uuid = RegExp(r"^[a-fA-F0-9]{8}-(?:[a-fA-F0-9]{4}-){3}[a-fA-F0-9]{12}$");
final _address = RegExp(
  r"^(?:tel:\+[1-9][0-9]{5,14}|mailto:[^\s@,:;<>\x00-\x1f\x7f]+@[^\s@,:;<>\x00-\x1f\x7f]+)$",
);

bool _valid(String value) => value.length <= 512 && _address.hasMatch(value);

/// Bound to one worker's registered state. Discard before disposing the owner.
/// No callbacks, registration, automatic retries or media transport.
final class CallSession {
  CallSession(this._backend);
  CallSession.native(native.SharedPushState state) : this(_NativeCalls(state));

  final CallBackend _backend;
  bool _busy = false;

  Future<T> _run<T>(Future<T> Function() operation) async {
    if (_busy) throw CallError.busy;
    _busy = true;
    try {
      return await operation();
    } on CallError {
      rethrow;
    } catch (_) {
      // Native errors can contain participant addresses or invitation secrets.
      throw CallError.unavailable;
    } finally {
      _busy = false;
    }
  }

  Future<void> _submit(Future<void> Function() operation) async {
    try {
      await operation();
    } catch (_) {
      throw CallError.submissionUncertain;
    }
  }

  Future<List<String>> _owned() async {
    final handles = await _backend.handles();
    if (handles.isEmpty || !handles.every(_valid)) throw CallError.unavailable;
    return handles;
  }

  Future<List<CallInfo>> _sessions() async {
    final owned = await _owned();
    return (await _backend.sessions())
        .where(
          (session) =>
              _uuid.hasMatch(session.id) &&
              session.handles.isNotEmpty &&
              session.handles.every(owned.contains),
        )
        .toList(growable: false);
  }

  Future<List<CallInfo>> sessions() => _run(_sessions);

  Future<Uri> createLink() => _run(() async {
        // 1.15 chooses the first handle internally.
        final sender = (await _owned()).first;
        final raw = await _backend.createLink();
        if ((await _owned()).first != sender) throw CallError.invalidSender;
        final link = faceTimeLink(raw);
        if (link == null || link.toString() != raw) throw CallError.invalidLink;
        return link;
      });

  Future<void> place(
    String id, {
    required String sender,
    required List<String> targets,
  }) =>
      _run(() async {
        if (!_uuid.hasMatch(id)) throw CallError.invalidId;
        final peers = List<String>.unmodifiable(targets);
        final names = peers.map((p) => p.toLowerCase()).toSet();
        if (peers.isEmpty ||
            names.length != peers.length ||
            !peers.every(_valid)) {
          throw CallError.invalidTargets;
        }
        Future<void> checkOwner() async {
          final owned = await _owned();
          if (!owned.contains(sender)) throw CallError.invalidSender;
          if (owned.any((h) => names.contains(h.toLowerCase()))) {
            throw CallError.invalidTargets;
          }
        }

        await checkOwner();
        final valid = await _backend.validate(sender, peers);
        if (valid.length != peers.length || !peers.every(valid.contains)) {
          throw CallError.unreachableTargets;
        }
        await checkOwner();
        if ((await _backend.sessions()).any(
          (s) => s.id.toUpperCase() == id.toUpperCase(),
        )) {
          throw CallError.duplicateId;
        }
        await _submit(() => _backend.place(id.toUpperCase(), sender, peers));
      });

  Future<void> decline(String id) => _end(id, _backend.decline);
  Future<void> cancel(String id) => _end(id, _backend.cancel);

  Future<void> _end(String id, Future<void> Function(String) operation) =>
      _run(() async {
        if (!_uuid.hasMatch(id)) throw CallError.invalidId;
        // The native session map uses exact string keys and assumes a hit.
        final matches = (await _sessions()).where(
          (s) => s.id.toUpperCase() == id.toUpperCase(),
        );
        if (matches.length != 1) throw CallError.unknownSession;
        await _submit(() => operation(matches.single.id));
      });
}

final class _NativeCalls implements CallBackend {
  _NativeCalls(this.state);
  final native.SharedPushState state;

  @override
  Future<List<String>> handles() => native.getHandles(state: state.client);

  @override
  Future<List<CallInfo>> sessions() async => [
        for (final s in await native.ftSessions(facetime: state.ftClient))
          CallInfo(
            s.groupId,
            s.myHandles,
            propped: s.isPropped,
            maybeRinging: s.isRingingInaccurate,
          ),
      ];

  @override
  Future<String> createLink() async {
    final client = state.ftClient;
    final link = await native.getFtLink(facetime: client, usage: "next");
    await native.useLinkFor(
      facetime: client,
      oldUsage: "current",
      usage: "current-old",
    );
    await native.useLinkFor(
      facetime: client,
      oldUsage: "next",
      usage: "current",
    );
    return link;
  }

  @override
  Future<List<String>> validate(String sender, List<String> targets) =>
      native.validateTargetsFacetime(
        state: state.client,
        sender: sender,
        targets: targets,
      );

  @override
  Future<void> place(String id, String sender, List<String> targets) =>
      native.createFacetime(
        facetime: state.ftClient,
        uuid: id,
        handle: sender,
        participants: targets,
      );

  @override
  Future<void> decline(String id) =>
      native.declineFacetime(facetime: state.ftClient, guid: id);

  @override
  Future<void> cancel(String id) =>
      native.cancelFacetime(facetime: state.ftClient, guid: id);
}
