import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:loom_openbubbles_frb/flutter_rust_bridge.dart';

import '../loom_openbubbles_engine.dart';
import 'session_models.dart';
import 'session_upstream.dart';
import 'upstream/api/api.dart' as u;
import 'upstream/lib.dart' as u;

export 'session_models.dart';
export 'session_upstream.dart';

/// Optional history identity capture, owned by the current private worker.
/// Missing cloud files never turn a working messaging login into a failure.
/// The observer retains opaque host tickets, not native handles or credentials.
abstract interface class OpenBubblesCloudAuthenticationObserver {
  /// Original tryAuth with explicit credentials resets its saved service files
  /// before validation. Failure to preserve them must block that call.
  Future<void> preserveCredentialReplacement();
  Future<void> begin();
  Future<void> checkpointEmpty();
  Future<void> completed();
  Future<void> cancel();
}

/// One original-engine owner in the isolated Android worker process. Native
/// calls cannot be cancelled; cancellation fences results and waits before
/// releasing anything borrowed by an in-flight call. The service may terminate
/// its own worker process if a native call never settles.
class OpenBubblesSession {
  OpenBubblesSession.fromEngine(LoomOpenBubblesEngine engine)
      : this.withUpstream(
          instanceId: engine.instanceId,
          statePath: engine.statePath,
          upstream: OpenBubblesSessionUpstream(),
        );

  /// Dependency injection boundary; production obtains both paths from the
  /// verified [LoomOpenBubblesEngine] facade, never from account/QR input.
  OpenBubblesSession.withUpstream({
    required this.instanceId,
    required this.statePath,
    required OpenBubblesSessionUpstream upstream,
    String Function()? challengeIds,
  })  : _api = upstream,
        _challengeIds = challengeIds ?? _uuid;

  final String instanceId;
  final String statePath;
  final OpenBubblesSessionUpstream _api;
  final String Function() _challengeIds;
  OpenBubblesCloudAuthenticationObserver? _cloudObserver;
  bool _cloudCapture = false;

  void observeCloudAuthentication(
      OpenBubblesCloudAuthenticationObserver observer) {
    _require(
        !_disposed && !_busy && _account == null, 'session_already_started');
    _cloudObserver = observer;
  }

  Future<void> _beginCloudCapture() async {
    await _cancelCloudCapture();
    try {
      await _cloudObserver?.begin();
      _cloudCapture = _cloudObserver != null;
    } catch (_) {
      _cloudCapture = false;
    }
  }

  Future<void> _cancelCloudCapture() async {
    if (!_cloudCapture) return;
    _cloudCapture = false;
    try {
      await _cloudObserver?.cancel();
    } catch (_) {/* optional history */}
  }

  Future<void> _checkpointCloudCapture() async {
    if (!_cloudCapture) return;
    try {
      await _cloudObserver!.checkpointEmpty();
    } catch (_) {
      await _cancelCloudCapture();
    }
  }

  Future<void> _completeCloudCapture() async {
    if (!_cloudCapture || _appleUser == null) return;
    try {
      await _cloudObserver!.completed();
      _cloudCapture = false;
    } catch (_) {
      await _cancelCloudCapture();
    }
  }

  final _changes = StreamController<OpenBubblesAuthSnapshot>.broadcast();
  Future<void> _tail = Future.value();
  Future<void>? _closing;
  int _epoch = 0;
  bool _disposed = false;
  bool _transferred = false;
  bool _busy = false;
  bool _savedSignIn = false;
  bool _registrationFailed = false;
  String _stage = 'needs_login';
  String _lifecycle = 'unconfigured';
  String? _error;
  String? _challenge;
  String? _proximity;
  String? _extraStep;
  String? _terms;
  List<OpenBubblesTrustedPhone> _phones = [];
  List<String> _handles = [];
  OpenBubblesHardware? _hardware;
  u.JoinedOsConfig? _config;
  u.IdsngmIdentity? _identity;
  u.ApsState? _cachedPush;
  u.ApsConnection? _aps;
  u.ReceiverApsMessage? _receiver;
  u.ArcIdmsAuthListener? _idms;
  u.ArcAnisetteClientDefaultAnisetteProvider? _anisette;
  u.ArcMutexAppleAccountDefaultAnisetteProvider? _account;
  u.CircleClientSessionDefaultAnisetteProvider? _circle;
  u.VerifyBody? _smsBody;
  u.UpdateAccountFinish? _termsFinish;
  u.IdsUser? _appleUser;
  List<u.IdsUser> _restoredUsers = [];
  u.ArcImClient? _client;

  OpenBubblesAuthSnapshot get snapshot => OpenBubblesAuthSnapshot(
        stage: _stage,
        challengeId: _challenge,
        trustedPhones: List.unmodifiable(_phones),
        proximitySessionId: _proximity,
        extraStep: _extraStep,
        termsHtml: _terms,
        handles: List.unmodifiable(_handles),
        phoneNumbers: List.unmodifiable(_handles
            .where((h) => h.startsWith('tel:'))
            .map((h) => h.substring(4))),
        appleAccount: _appleUser != null ||
            (_account != null && _restoredUsers.isNotEmpty),
        savedSignIn: _savedSignIn,
        lifecycle: _lifecycle,
        busy: _busy,
        errorCode: _error,
        registrationFailed: _registrationFailed,
        hardware: _hardware,
      );
  Stream<OpenBubblesAuthSnapshot> get changes => _changes.stream;

  /// The main core has already validated the complete HwInfo protobuf. This is
  /// deliberately not a second parser for QR framing or shared hardware codes.
  /// Import is offline; activation/authentication require explicit later calls.
  Future<void> configureValidatedHardware(List<int> normalizedProto) {
    if (normalizedProto.isEmpty ||
        normalizedProto.length > 16384 ||
        normalizedProto.any((b) => b < 0 || b > 255)) {
      return Future.error(
          const OpenBubblesSessionException('invalid_hardware'));
    }
    final bytes = Uint8List.fromList(normalizedProto);
    return _run('hardware_import_failed', (ticket) async {
      _require(_config == null, 'hardware_already_configured');
      final config = await _wait(ticket, _api.configFromEncoded(bytes),
          discard: (v) => v.dispose());
      u.IdsngmIdentity? identity;
      var retained = false;
      try {
        identity = _api.newIdentity();
        final info = await _wait(ticket, _api.deviceInfo(config),
            discard: _wipeDeviceInfo);
        final hardware = _hardwareInfo(info);
        await _wait(ticket, _api.setIdentity(statePath, config, identity));
        _config = config;
        _identity = identity;
        _hardware = hardware;
        _lifecycle = 'configured';
        retained = true;
      } finally {
        if (!retained) {
          config.dispose();
          identity?.dispose();
        }
      }
    }).whenComplete(() => bytes.fillRange(0, bytes.length, 0));
  }

  /// Restores only this worker's backup-excluded state. No network operations.
  /// Stored certificates are not represented as an active registration.
  Future<void> restoreHardware() =>
      _run('hardware_restore_failed', (ticket) async {
        _require(_config == null, 'hardware_already_configured');
        final saved = _api.readHardware(statePath);
        if (saved == null) return;
        try {
          _config = saved.osConfig;
          _cachedPush = saved.push;
          final encrypted = saved.identity;
          try {
            _identity = _api.decodeIdentity(encrypted);
          } finally {
            encrypted.fillRange(0, encrypted.length, 0);
          }
          final info = await _wait(ticket, _api.deviceInfo(_config!),
              discard: _wipeDeviceInfo);
          _hardware = _hardwareInfo(info);
          _savedSignIn = _api.hasSavedSignIn(statePath);
          _restoredUsers = _api.restoreUsers(statePath) ?? [];
          _stage = _restoredUsers.isEmpty ? 'needs_login' : 'ready_to_restore';
          _lifecycle = 'configured';
        } catch (_) {
          _releaseHardware();
          rethrow;
        } finally {
          saved.dispose();
        }
      });

  /// Opens original APS and anisette providers only after explicit Start (or a
  /// persisted enabled connection's worker restart). No sign-in or SMS dispatch.
  Future<void> start() => _run('connection_failed', (ticket) async {
        _require(_config != null && _identity != null, 'hardware_required');
        if (_aps != null && _anisette != null) return;
        _lifecycle = 'connecting';
        _emit();
        try {
          final cachedPush = _cachedPush;
          _cachedPush =
              null; // setupPush's generated encoder consumes APSState.
          final result = await _wait(ticket,
              _api.setupPush(statePath, _config!, _identity!, cachedPush),
              discard: (v) {
            _closeAps(v.$1);
            v.$2?.dispose();
          });
          // The returned original ResourceManager owns reconnection, including
          // after its first generate fails. OpenBubbles keeps this same owner;
          // closing it here would cancel its retry loop. The optional error is
          // opaque in this ABI and does not establish terminal failure.
          _aps = result.$1;
          result.$2?.dispose();
          _receiver = _api.subscribe(_aps!);
          _idms = await _wait(ticket, _api.makeIdms(_aps!),
              discard: (v) => v?.dispose());
          _anisette = await _wait(
              ticket, _api.makeAnisette(statePath, _config!, _aps!),
              discard: (v) => v?.dispose());
          _lifecycle = 'authentication_required';
        } catch (_) {
          _releaseTransport();
          if (ticket == _epoch && !_disposed) _lifecycle = 'offline';
          rethrow;
        }
      });

  Future<void> signIn(String account, String password) {
    if (account.trim().isEmpty ||
        account.length > 512 ||
        password.isEmpty ||
        password.length > 4096) {
      return Future.error(
          const OpenBubblesSessionException('invalid_credentials'));
    }
    // Dart strings cannot be zeroized. Keep these only in this operation's
    // closure; native persistence encrypts its original GSA password state.
    // Matches OpenBubbles AppleIdLogin.connect; Apple account identifiers are
    // lowercased before original GSA authentication, never the password.
    return _signIn((account.trim().toLowerCase(), password));
  }

  Future<void> resumeSignIn() => _signIn(null);

  /// Ordinary reconnect follows SharedPushState::restore in the pinned app:
  /// construct IMClient from saved IDS users and let its identity manager renew
  /// only when necessary. Calling registerIds here would perform an additional
  /// initial registration on every worker restart. restoreAccount rehydrates
  /// the saved account for token refresh; it is not a credential sign-in.
  Future<void> restoreRegistration() =>
      _run('registration_restore_failed', (ticket) async {
        _requireTransport();
        _require(_stage == 'ready_to_restore' && _restoredUsers.isNotEmpty,
            'saved_registration_unavailable');
        _require(_client == null, 'registration_already_started');
        _registrationFailed = false;
        _lifecycle = 'connecting';
        _emit();
        try {
          // The generated vector encoder consumes these copies. Retain the
          // original saved users for cleanup/retry, as for fresh registration.
          final users = _duplicateUsers(_restoredUsers);
          _client = await _wait<u.ArcImClient>(
              ticket, _api.makeClient(statePath, _aps!, _identity!, users),
              discard: (value) => _closeClient(value));
          _account = await _wait(ticket,
              _api.restoreAccount(statePath, _config!, _aps!, _anisette!),
              discard: (value) => value?.dispose());
          _savedSignIn = _api.hasSavedSignIn(statePath);
          await _readRegistration(ticket);
        } catch (_) {
          // Native futures have settled (or _wait fenced their returned
          // owners), so nothing remains borrowed by these handles here.
          if (_client case final client?) {
            _client = null;
            _closeClient(client);
          }
          _account?.dispose();
          _account = null;
          if (ticket == _epoch && !_disposed) {
            _registrationFailed = true;
            _lifecycle = 'offline';
          }
          rethrow;
        }
      });

  Future<void> _signIn((String, String)? credentials) =>
      _run('sign_in_failed', (ticket) async {
        _requireTransport();
        _require(_client == null, 'registration_already_started');
        if (credentials == null) {
          _require(_savedSignIn, 'saved_sign_in_unavailable');
        }
        if (credentials != null) {
          await _cloudObserver?.preserveCredentialReplacement();
          _guard(ticket);
        }
        await _beginCloudCapture();
        _guard(ticket);
        _releaseAuth();
        // New credentials must never reuse an old account's certificates.
        for (final user in _restoredUsers) {
          user.dispose();
        }
        _restoredUsers = [];
        await _authStep(ticket, () async {
          final result = await _wait(ticket,
              _api.tryAuth(statePath, _config!, _aps!, _anisette!, credentials),
              discard: (v) {
            v.$1.dispose();
            _disposeLoginState(v.$2);
          });
          _account = result.$1;
          await _checkpointCloudCapture();
          _guard(ticket);
          // Retain account before post-login: terms errors need this handle.
          _appleUser = await _wait(
              ticket, _api.tryIcloudLogin(statePath, _config!, _account!),
              discard: (v) => v?.dispose());
          await _completeCloudCapture();
          _guard(ticket);
          _savedSignIn = _api.hasSavedSignIn(statePath);
          await _advance(ticket, result.$2);
        });
      });

  Future<void> requestDeviceVerification() =>
      _run('verification_failed', (ticket) async {
        _requireAuth();
        await _authStep(ticket, () => _deviceChallenge(ticket));
      });

  Future<void> requestSmsOptions() =>
      _run('verification_failed', (ticket) async {
        _requireAuth();
        await _authStep(ticket, () => _smsOptions(ticket, 0));
      });

  Future<void> chooseSmsPhone(String challengeId, int phoneId) =>
      _run('verification_failed', (ticket) async {
        _requireChallenge(challengeId, 'trusted_phone_choice');
        _require(_phones.any((p) => p.id == phoneId), 'invalid_phone_choice');
        _requireAuth();
        await _authStep(ticket, () async {
          final circle = _circle;
          _circle =
              null; // Original send2FaSms consumes and cancels this handle.
          final state = await _wait(
              ticket, _api.sendSms(_account!, circle, phoneId),
              discard: _disposeLoginState);
          await _advance(ticket, state);
        });
      });

  Future<void> submitCode(String challengeId, String code) =>
      _run('verification_failed', (ticket) async {
        _requireChallenge(challengeId);
        _require(
            RegExp(r'^\d{6}$').hasMatch(code), 'invalid_verification_code');
        _requireAuth();
        _require(_stage == 'trusted_device_code' || _stage == 'sms_code',
            'wrong_challenge');
        await _authStep(ticket, () async {
          final Future<(u.LoginState, u.IdsUser?)> result;
          if (_stage == 'trusted_device_code') {
            _require(_circle != null && _receiver != null && _idms != null,
                'wrong_challenge');
            _stage = 'waiting_for_device';
            _emit();
            result = _api.verifyDevice(statePath, _circle!, _anisette!,
                _config!, _account!, _receiver!, _idms!, code);
          } else {
            _require(_smsBody != null, 'wrong_challenge');
            result = _api.verifySms(
                statePath, _account!, _anisette!, _config!, _smsBody!, code);
          }
          final verified = await _wait(ticket, result, discard: (v) {
            _disposeLoginState(v.$1);
            v.$2?.dispose();
          });
          _appleUser?.dispose();
          _appleUser = verified.$2;
          await _completeCloudCapture();
          _guard(ticket);
          _savedSignIn = _api.hasSavedSignIn(statePath);
          await _advance(ticket, verified.$1);
        });
      });

  Future<void> loadTerms() => _run('terms_unavailable', (ticket) async {
        _requireAuth();
        _require(_stage == 'terms', 'wrong_challenge');
        await _loadTerms(ticket);
      });

  Future<void> acceptTerms(String challengeId) =>
      _run('terms_failed', (ticket) async {
        _requireChallenge(challengeId, 'terms');
        _requireAuth();
        _require(_termsFinish != null, 'terms_unavailable');
        final finish = _termsFinish!;
        _termsFinish =
            null; // Keep the original finish marker private to this operation.
        await _authStep(ticket, () async {
          final user = await _wait(
              ticket, _api.acceptTerms(statePath, _account!, _config!, finish),
              discard: (v) => v.dispose());
          _appleUser?.dispose();
          _appleUser = user;
          await _completeCloudCapture();
          _guard(ticket);
          _savedSignIn = _api.hasSavedSignIn(statePath);
          await _advance(ticket, const u.LoginState.loggedIn());
        });
      });

  Future<void> register() => _run('registration_failed', (ticket) async {
        _requireTransport();
        _require(_stage == 'ready_to_register', 'authentication_required');
        _require(_client == null, 'registration_already_started');
        final users = [if (_appleUser != null) _appleUser!, ..._restoredUsers];
        _require(users.isNotEmpty, 'authentication_required');
        _registrationFailed = false;
        _lifecycle = 'registering';
        _emit();
        try {
          final duplicates = _duplicateUsers(users);
          // registerIds and makeImclient each consume their user vectors.
          final result = await _wait(ticket,
              _api.register(statePath, _config!, _aps!, _identity!, duplicates),
              discard: (v) {
            for (final user in v.$1 ?? <u.IdsUser>[]) {
              user.dispose();
            }
          });
          if (result.$2 != null || result.$1 == null || result.$1!.isEmpty) {
            for (final user in result.$1 ?? <u.IdsUser>[]) {
              user.dispose();
            }
            throw const OpenBubblesSessionException('registration_rejected');
          }
          _client = await _wait(
              ticket, _api.makeClient(statePath, _aps!, _identity!, result.$1!),
              discard: (v) {
            if (v != null) _closeClient(v);
          });
          await _readRegistration(ticket);
        } catch (_) {
          _registrationFailed = true;
          _lifecycle = 'authentication_required';
          rethrow;
        }
      });

  List<u.IdsUser> _duplicateUsers(List<u.IdsUser> users) {
    final copies = <u.IdsUser>[];
    try {
      for (final user in users) {
        copies.add(_api.duplicateUser(user));
      }
      return copies;
    } catch (_) {
      for (final user in copies) {
        user.dispose();
      }
      rethrow;
    }
  }

  Future<void> refreshRegistration() =>
      _run('registration_failed', (ticket) async {
        _require(_client != null, 'registration_not_started');
        await _readRegistration(ticket);
      });

  Future<void> _readRegistration(int ticket) async {
    final state = await _wait(ticket, _api.registrationState(_client!));
    if (state is u.RegisterState_Registered) {
      final handles = await _wait(ticket, _api.handles(_client!));
      _handles = validatedRegisteredHandles(handles);
      _stage = 'registered';
      // Compatibility lifecycle for an operational IDS registration, not an
      // APS socket observation (the matched original ABI exposes no such API).
      _lifecycle = 'connected';
      _registrationFailed = false;
      _clearChallenge();
    } else if (state is u.RegisterState_Registering) {
      _registrationFailed = false;
      _lifecycle = 'registering';
    } else if (state is u.RegisterState_Failed && state.retryWait != null) {
      // A retry delay means the original identity manager is still recovering.
      // Keep its client and credentials so that a later registration can be
      // observed without a second sign-in or initial IDS registration.
      _registrationFailed = false;
      _lifecycle = 'recovering';
    } else {
      _registrationFailed = true;
      _lifecycle = 'offline';
      throw const OpenBubblesSessionException('registration_failed');
    }
  }

  /// Transfers ownership exactly once, entirely inside the worker isolate.
  /// The lease's native objects must never cross IPC or enter Loom's Rust FFI.
  Future<OpenBubblesRegisteredLease> takeRegisteredLease() async {
    await _tail;
    _guard(_epoch);
    _require(
        !_busy &&
            _stage == 'registered' &&
            _lifecycle == 'connected' &&
            _client != null,
        'not_registered');
    final lease = OpenBubblesRegisteredLease._(this);
    _transferred = true;
    _lifecycle = 'transferred';
    _emit();
    return lease;
  }

  Future<void> cancelChallenge() {
    if (_disposed || _transferred) return Future.value();
    ++_epoch; // Immediate fence, even while the original native future waits.
    _stage = 'cancelled';
    _clearChallenge();
    _emit();
    final cleanup = _tail.then((_) {
      if (!_transferred) _releaseAuth();
    });
    _tail = cleanup.catchError((Object _) {});
    return cleanup;
  }

  Future<void> dispose() {
    if (_closing != null) return _closing!;
    _disposed = true;
    ++_epoch;
    _clearChallenge();
    _lifecycle = 'disposed';
    _emit();
    return _closing = _tail.then((_) async {
      await _cancelCloudCapture();
      if (!_transferred) {
        _releaseAuth();
        for (final user in _restoredUsers) {
          user.dispose();
        }
        _restoredUsers = [];
        _releaseTransport();
        _releaseHardware();
      }
      await _changes.close();
    });
  }

  Future<void> _deviceChallenge(int ticket, {int depth = 0}) async {
    _require(_receiver != null && _idms != null, 'connection_not_ready');
    final result = await _wait(ticket, _api.sendDeviceCode(_account!, _aps!),
        discard: (v) {
      v.$1.dispose();
      _disposeLoginState(v.$2);
    });
    _circle?.dispose();
    _circle = result.$1;
    _proximity = _bounded(result.$3, 256);
    await _advance(ticket, result.$2, depth: depth + 1);
  }

  Future<void> _smsOptions(int ticket, int depth) async {
    _proximity = null;
    final options =
        await _wait(ticket, _api.smsOptions(_account!), discard: (v) {
      if (v.$2 != null) _disposeLoginState(v.$2!);
    });
    if (options.$2 != null) {
      await _advance(ticket, options.$2!, depth: depth + 1);
      return;
    }
    _require(
        options.$1.isNotEmpty && options.$1.length <= 32, 'no_trusted_phones');
    _require(
        options.$1.map((p) => p.id).toSet().length == options.$1.length &&
            options.$1.every((p) => p.id >= 0 && p.id <= 0xffffffff),
        'invalid_trusted_phones');
    _clearChallenge();
    _phones = options.$1
        .map((p) =>
            OpenBubblesTrustedPhone(p.id, _bounded(p.numberWithDialCode, 80)!))
        .toList();
    _stage = 'trusted_phone_choice';
    _challenge = _challengeIds();
  }

  Future<void> _advance(int ticket, u.LoginState state, {int depth = 0}) async {
    _guard(ticket);
    _require(depth < 4, 'unexpected_auth_state');
    if (state is u.LoginState_NeedsDevice2FA) {
      await _deviceChallenge(ticket, depth: depth);
    } else if (state is u.LoginState_NeedsSMS2FA) {
      await _smsOptions(ticket, depth);
    } else if (state is u.LoginState_Needs2FAVerification) {
      _require(_circle != null, 'unexpected_auth_state');
      _stage = 'trusted_device_code';
      _challenge = _challengeIds();
      _phones = [];
    } else if (state is u.LoginState_NeedsSMS2FAVerification) {
      _clearChallenge();
      if (!identical(_smsBody, state.field0)) _smsBody?.dispose();
      _smsBody = state.field0;
      _stage = 'sms_code';
      _challenge = _challengeIds();
    } else if (state is u.LoginState_LoggedIn) {
      _clearChallenge();
      _require(_appleUser != null || _restoredUsers.isNotEmpty,
          'missing_account_identity');
      _stage = 'ready_to_register';
    } else if (state is u.LoginState_NeedsExtraStep) {
      _clearChallenge();
      _stage = 'extra_step';
      // This is an upstream action identifier, not executable HTML/a URL.
      _extraStep = _bounded(state.field0, 160);
      _challenge = _challengeIds();
    } else if (state is u.LoginState_NeedsLogin) {
      _clearChallenge();
      _stage = 'needs_login';
    } else {
      _disposeLoginState(state);
      throw const OpenBubblesSessionException('unexpected_auth_state');
    }
  }

  Future<void> _authStep(int ticket, Future<void> Function() action) async {
    try {
      await action();
    } on AnyhowException catch (error) {
      _guard(ticket);
      if (!error.message.contains('MOBILEME_TERMS_OF_SERVICE_UPDATE')) rethrow;
      _require(_account != null, 'terms_unavailable');
      _stage = 'terms';
      await _loadTerms(ticket);
    }
  }

  Future<void> _loadTerms(int ticket) async {
    final result = await _wait(ticket, _api.terms(_account!, _config!));
    if (result.$1.length > 1024 * 1024) {
      throw const OpenBubblesSessionException('terms_too_large');
    }
    _clearChallenge();
    _terms = result.$1;
    _termsFinish = result.$2;
    _stage = 'terms';
    _challenge = _challengeIds();
  }

  Future<void> _run(String fallbackCode, Future<void> Function(int) action) {
    final ticket = _epoch;
    final result = _tail.then((_) async {
      _guard(ticket);
      _busy = true;
      _error = null;
      _emit();
      try {
        await action(ticket);
        _guard(ticket);
      } catch (error) {
        final code = ticket != _epoch || _disposed
            ? 'cancelled'
            : error is OpenBubblesSessionException
                ? error.code
                : fallbackCode;
        if (ticket == _epoch && !_disposed) {
          _error = code;
          if (_stage == 'waiting_for_device') _stage = 'trusted_device_code';
        }
        throw OpenBubblesSessionException(code);
      } finally {
        _busy = false;
        _emit();
      }
    });
    _tail = result.catchError((Object _) {});
    return result;
  }

  Future<T> _wait<T>(int ticket, Future<T> future,
      {void Function(T)? discard}) async {
    final value = await future;
    try {
      _guard(ticket);
    } catch (_) {
      discard?.call(value);
      rethrow;
    }
    return value;
  }

  void _guard(int ticket) {
    _require(!_disposed && ticket == _epoch, 'cancelled');
    _require(!_transferred, 'session_transferred');
  }

  void _requireTransport() => _require(
      _aps != null && _anisette != null && _config != null && _identity != null,
      'connection_not_ready');
  void _requireAuth() {
    _requireTransport();
    _require(_account != null && _client == null, 'authentication_required');
  }

  void _requireChallenge(String id, [String? stage]) => _require(
      _challenge != null &&
          id == _challenge &&
          (stage == null || _stage == stage),
      'stale_challenge');
  static void _require(bool condition, String code) {
    if (!condition) throw OpenBubblesSessionException(code);
  }

  void _emit() {
    if (!_changes.isClosed) _changes.add(snapshot);
  }

  void _clearChallenge() {
    _challenge = null;
    _proximity = null;
    _extraStep = null;
    _terms = null;
    _phones = [];
    // Called only once all borrowers have settled, except immediate cancel/
    // dispose which defer releasing native values until _tail completes.
  }

  void _releaseAuth() {
    _circle?.dispose();
    _circle = null;
    _smsBody?.dispose();
    _smsBody = null;
    _termsFinish = null;
    _account?.dispose();
    _account = null;
    _appleUser?.dispose();
    _appleUser = null;
    _clearChallenge();
  }

  void _releaseTransport() {
    if (_client != null) {
      _closeClient(_client!);
      _client = null;
    }
    if (_aps != null) {
      _closeAps(_aps!);
      _aps = null;
    }
    _receiver?.dispose();
    _receiver = null;
    _idms?.dispose();
    _idms = null;
    _anisette?.dispose();
    _anisette = null;
  }

  void _releaseHardware() {
    _config?.dispose();
    _config = null;
    _identity?.dispose();
    _identity = null;
    _cachedPush?.dispose();
    _cachedPush = null;
    _hardware = null;
  }

  void _closeClient(u.ArcImClient client) {
    try {
      _api.closeClient(client);
    } finally {
      client.dispose();
    }
  }

  void _closeAps(u.ApsConnection conn) {
    try {
      _api.closeAps(conn);
    } finally {
      conn.dispose();
    }
  }

  static void _disposeLoginState(u.LoginState state) {
    if (state is u.LoginState_NeedsSMS2FAVerification) state.field0.dispose();
  }

  static void _wipeDeviceInfo(u.DeviceInfo info) {
    final data = info.encodedData;
    data?.fillRange(0, data.length, 0);
  }

  static OpenBubblesHardware _hardwareInfo(u.DeviceInfo info) {
    try {
      return OpenBubblesHardware(
          _bounded(info.name, 160)!, _bounded(info.osVersion, 80)!);
    } finally {
      _wipeDeviceInfo(info);
    }
  }

  static String? _bounded(String? value, int max) =>
      value == null ? null : value.substring(0, min(value.length, max));
  static String _uuid() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}

/// Original engine objects retained in the owning worker. Consumers must stop
/// and join poll/send work before disposing this lease. No object is serialized.
class OpenBubblesRegisteredLease {
  OpenBubblesRegisteredLease._(OpenBubblesSession owner)
      : _owner = owner,
        instanceId = owner.instanceId,
        statePath = owner.statePath,
        config = owner._config!,
        identity = owner._identity!,
        aps = owner._aps!,
        client = owner._client!,
        anisette = owner._anisette!,
        receiver = owner._receiver!,
        idms = owner._idms!;
  final OpenBubblesSession _owner;
  final String instanceId;
  final String statePath;
  final u.JoinedOsConfig config;
  final u.IdsngmIdentity identity;
  final u.ApsConnection aps;
  final u.ArcImClient client;
  final u.ArcAnisetteClientDefaultAnisetteProvider anisette;
  final u.ReceiverApsMessage receiver;
  final u.ArcIdmsAuthListener idms;
  u.ArcMutexAppleAccountDefaultAnisetteProvider? get account => _owner._account;
  u.CircleClientSessionDefaultAnisetteProvider? get circle => _owner._circle;
  bool _disposed = false;

  /// Original importWatcher consumes this receiver, preserving everything
  /// queued since before device verification. It must not be resubscribed.
  u.ReceiverApsMessage takeReceiver() {
    final value = _owner._receiver;
    OpenBubblesSession._require(value != null && !_disposed, 'lease_consumed');
    _owner._receiver = null;
    return value!;
  }

  u.CircleClientSessionDefaultAnisetteProvider? takeCircle() {
    OpenBubblesSession._require(!_disposed, 'lease_consumed');
    final value = _owner._circle;
    _owner._circle = null;
    return value;
  }

  /// SharedPushState's generated encoder consumes these handles, then returns
  /// fresh handles from dupDaemonDesk. The runtime owns the returned state.
  /// Mark them moved before dispatch; a broken native encoder requires worker
  /// restart, never a retry with partially consumed objects.
  void moveSharedStateOwners() {
    OpenBubblesSession._require(
        !_disposed && _owner._aps != null, 'lease_consumed');
    _owner._config = null;
    _owner._aps = null;
    _owner._anisette = null;
    _owner._client = null;
    _owner._idms = null;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _owner._releaseAuth();
    for (final user in _owner._restoredUsers) {
      user.dispose();
    }
    _owner._restoredUsers = [];
    _owner._releaseTransport();
    _owner._releaseHardware();
  }
}
