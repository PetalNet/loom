import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'cloud_history_wire.dart';
import 'session_models.dart';
import 'upstream/api/api.dart' as u;
import 'upstream/lib.dart' as u;

/// One native page, before the host commits its cursor. No native object or
/// Apple credential crosses the private history boundary.
class OpenBubblesCloudPage {
  const OpenBubblesCloudPage(this.cursor, this.complete, this.records);
  final String cursor;
  final bool complete;
  final List<Map<String, Object?>> records;
}

class OpenBubblesCloudDevice {
  const OpenBubblesCloudDevice(
      this.id, this.name, this.model, this.numericLength);
  final String id, name, model;
  final int numericLength;
  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'model': model,
        'numericLength': numericLength,
      };
}

/// Injectable boundary over the frozen original cloud APIs. It deliberately
/// exposes no upload, delete, reset-clique or other Apple-service operations.
abstract interface class OpenBubblesCloudBackend {
  Future<bool> inClique();
  Future<List<OpenBubblesCloudDevice>> devices();
  Future<void> join(String device, String password, String localPassword);
  Future<OpenBubblesCloudPage> fetch(String section, String? cursor);
  void dispose();
}

/// Optional borrower of the live account. Every native call is joined before
/// release. Cancel fences results; it cannot pretend to cancel a native future.
class OpenBubblesCloudHistory {
  OpenBubblesCloudHistory(this._backend);
  final OpenBubblesCloudBackend _backend;
  Future<void> _tail = Future.value();
  Future<void>? _closing;
  bool _closed = false, _uncertainTrust = false;

  Future<T> _run<T>(Future<T> Function() action) {
    if (_closed || _uncertainTrust) {
      return Future.error(
          const OpenBubblesSessionException('cloud_owner_unavailable'));
    }
    final next = _tail.then((_) async {
      if (_closed || _uncertainTrust)
        throw const OpenBubblesSessionException('cloud_owner_unavailable');
      final result = await action();
      if (_closed)
        throw const OpenBubblesSessionException('cloud_owner_unavailable');
      return result;
    });
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }

  Future<bool> inClique() => _run(_backend.inClique);
  Future<List<OpenBubblesCloudDevice>> devices() => _run(_backend.devices);
  Future<OpenBubblesCloudPage> fetch(String section, String? cursor) =>
      _run(() {
        if (!const {'chats', 'attachments', 'messages'}.contains(section) ||
            (cursor != null && cursor.length > 64 * 1024)) {
          throw const OpenBubblesSessionException('cloud_invalid_page');
        }
        return _backend.fetch(section, cursor);
      });

  /// The caller first seals localPassword and recovery state. Original join can
  /// mutate local keys even on failure; no further work uses this owner then.
  Future<void> join(String device, String password, String localPassword) =>
      _run(() async {
        if (device.isEmpty ||
            password.isEmpty ||
            password.length > 4096 ||
            localPassword.isEmpty ||
            localPassword.length > 4096) {
          throw const OpenBubblesSessionException('cloud_invalid_trust');
        }
        try {
          await _backend.join(device, password, localPassword);
        } catch (_) {
          _uncertainTrust = true;
          throw const OpenBubblesSessionException('cloud_trust_unconfirmed');
        }
      });

  Future<void> close() {
    if (_closing != null) return _closing!;
    _closed = true;
    return _closing = _tail.whenComplete(_backend.dispose);
  }
}

/// Called only after current host account admission, from the retained runtime
/// state returned by dupDaemonDesk (the pre-move lease handles are invalid).
Future<OpenBubblesCloudHistory> openOriginalCloudHistory({
  required String path,
  required u.ArcMutexAppleAccountDefaultAnisetteProvider account,
  required u.JoinedOsConfig config,
  required u.ArcAnisetteClientDefaultAnisetteProvider anisette,
}) async {
  final token = u.makeTokenProvider(account: account, config: config);
  u.ArcCloudKitClientDefaultAnisetteProvider? cloud;
  u.ArcKeychainClientDefaultAnisetteProvider? keychain;
  try {
    cloud = await u.makeCloudkit(
        path: path, anisette: anisette, config: config, tokenProvider: token);
    if (cloud == null)
      throw const OpenBubblesSessionException('cloud_account_unavailable');
    keychain = u.makeKeychain(
        path: path,
        cloudkit: cloud,
        anisette: anisette,
        config: config,
        tokenProvider: token);
    if (keychain == null)
      throw const OpenBubblesSessionException('cloud_keychain_unavailable');
    final messages =
        u.makeCloudMessagesClient(cloudkit: cloud, keychain: keychain);
    return OpenBubblesCloudHistory(
        _OriginalCloudBackend(token, cloud, keychain, messages));
  } catch (_) {
    keychain?.dispose();
    cloud?.dispose();
    token.dispose();
    rethrow;
  }
}

class _OriginalCloudBackend implements OpenBubblesCloudBackend {
  _OriginalCloudBackend(this.token, this.cloud, this.keychain, this.messages);
  final u.ArcTokenProviderDefaultAnisetteProvider token;
  final u.ArcCloudKitClientDefaultAnisetteProvider cloud;
  final u.ArcKeychainClientDefaultAnisetteProvider keychain;
  final u.ArcCloudMessagesClientDefaultAnisetteProvider messages;
  final _wire = OpenBubblesCloudHistoryWire();
  final Map<String, u.ViableBottle> _bottles = {};

  @override
  Future<bool> inClique() => u.isInClique(keychain: keychain);

  @override
  Future<List<OpenBubblesCloudDevice>> devices() async {
    _clearBottles();
    final bottles = await u.getBottles(keychain: keychain);
    if (bottles.length > 64) {
      for (final bottle in bottles) {
        bottle.dispose();
      }
      throw const OpenBubblesSessionException('cloud_too_many_devices');
    }
    try {
      final result = <OpenBubblesCloudDevice>[];
      for (final bottle in bottles) {
        final id = List.generate(16, (_) => Random.secure().nextInt(256))
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join();
        _bottles[id] = bottle;
        String safe(String value) =>
            value.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '').substring(
                0,
                min(value.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '').length,
                    120));
        final name = safe(bottle.deviceName), model = safe(bottle.modelClass);
        result.add(OpenBubblesCloudDevice(
            id,
            name.isEmpty ? 'Apple device' : name,
            model.isEmpty ? 'Device' : model,
            bottle.numericLength.clamp(0, 64)));
      }
      return result;
    } catch (_) {
      // Dispose every returned owner even if a generated getter failed halfway.
      _bottles.clear();
      for (final bottle in bottles) {
        bottle.dispose();
      }
      rethrow;
    }
  }

  @override
  Future<void> join(
      String device, String password, String localPassword) async {
    final bottle = _bottles[device];
    if (bottle == null)
      throw const OpenBubblesSessionException('cloud_stale_challenge');
    final escrow = bottle.escrow;
    try {
      await u.joinCliqueWithBottle(
          keychain: keychain,
          bottle: escrow,
          password: password,
          devicePassword: localPassword);
    } finally {
      escrow.dispose();
      _clearBottles();
    }
  }

  @override
  Future<OpenBubblesCloudPage> fetch(String section, String? cursor) async {
    final token = cursor == null ? null : base64Decode(cursor);
    Future<OpenBubblesCloudPage> page<T>(
        Future<(Uint8List, Map<String, T?>, int)> operation,
        Map<String, Object?> Function(String, T?) normalize,
        void Function(T?) release) async {
      final result = await operation;
      try {
        // The pinned ABI has no page-size input: this bound is checked after its
        // native page returns, before allocating or forwarding normalized rows.
        if (result.$2.length > 512 ||
            result.$1.length > 48 * 1024 ||
            result.$3 < 0 ||
            result.$3 > 3) {
          throw const OpenBubblesSessionException('history_capacity_exceeded');
        }
        final records = <Map<String, Object?>>[];
        var bytes = 0;
        final keys = result.$2.keys.toList()..sort();
        for (final key in keys) {
          final record = normalize(key, result.$2[key]);
          final size = utf8.encode(jsonEncode(record)).length;
          bytes += size;
          if (size > 256 * 1024 || bytes > 8 * 1024 * 1024) {
            throw const OpenBubblesSessionException(
                'history_capacity_exceeded');
          }
          records.add(record);
        }
        return OpenBubblesCloudPage(
            base64Encode(result.$1), result.$3 == 3, records);
      } finally {
        for (final value in result.$2.values) {
          release(value);
        }
      }
    }

    return switch (section) {
      'chats' => page(
          u.syncChats(cloudMessagesClient: messages, continuationToken: token),
          _wire.chat,
          disposeOpenBubblesCloudChat),
      'attachments' => page(
          u.syncAttachments(
              cloudMessagesClient: messages, continuationToken: token),
          _wire.attachment,
          disposeOpenBubblesCloudAttachment),
      'messages' => page(
          u.syncMessages(
              cloudMessagesClient: messages, continuationToken: token),
          _wire.message,
          disposeOpenBubblesCloudMessage),
      _ => throw const OpenBubblesSessionException('cloud_invalid_page'),
    };
  }

  void _clearBottles() {
    for (final bottle in _bottles.values) {
      bottle.dispose();
    }
    _bottles.clear();
  }

  @override
  void dispose() {
    _clearBottles();
    messages.dispose();
    keychain.dispose();
    cloud.dispose();
    token.dispose();
  }
}
