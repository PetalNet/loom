import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:loom_openbubbles_frb/flutter_rust_bridge.dart'
    show AnyhowException, PanicException;

import 'session.dart';
import 'call_session.dart';
import 'media_jobs.dart';
import 'event_diagnostics.dart';
import 'outgoing_media.dart';
import 'outgoing_photo_jobs.dart';
import 'cloud_history.dart';
import 'upstream/api/api.dart' as u;
import 'upstream/lib.dart' as u;

/// Narrow test boundary for original receive/send calls. Tests inject this;
/// production uses [_OriginalRuntimeBackend] and the actual pinned bindings.
abstract interface class OpenBubblesRuntimeBackend {
  Future<u.PushMessage?> next();
  Future<List<String>> currentHandles();
  Future<void> reregister();
  Future<bool> send(u.MessageInst message);
  Future<bool?> sendControl(
      u.MessageInst message, Future<String> Function() authorize);
  Future<void> certify(u.CertifiedContext context, bool notify);
  void stopPolling();
  void dispose();
}

typedef OpenBubblesMessageFactory = Future<u.MessageInst> Function({
  required u.ConversationData conversation,
  required String sender,
  required u.Message message,
});

typedef OpenBubblesSendConfirmation = Future<void>
    Function(String id, bool success, {String? error});

/// Send failures retain their actual reason for the user-requested error detail
/// sheet. This is separate from setup exceptions and automatic diagnostics.
class OpenBubblesSendException extends OpenBubblesSessionException {
  OpenBubblesSendException(Object error, {String code = 'send_failed'})
      : detail = openBubblesSendErrorDetail(error),
        super(code);

  final String detail;
  @override
  String toString() => detail;
}

/// Shared bound with the core's optional send-confirm error field. Preserve
/// complete Unicode code points; never include a stack or another request here.
String openBubblesSendErrorDetail(Object error) {
  String text;
  try {
    text = switch (error) {
      OpenBubblesSendException(:final detail) => detail,
      AnyhowException(:final message) => message,
      String() => error,
      _ => error.toString(),
    };
  } catch (_) {
    text = 'The send failed, but its error details could not be read.';
  }
  const limit = 16 * 1024;
  // Four bytes per scalar is the UTF-8 maximum, so short text needs no copy.
  if (text.length <= limit ~/ 4) return text;
  if (text.length <= limit && utf8.encode(text).length <= limit) return text;
  const suffix = '\n[Error text truncated.]';
  final output = StringBuffer();
  var bytes = 0;
  for (final rune in text.runes) {
    final width = rune <= 0x7f
        ? 1
        : rune <= 0x7ff
            ? 2
            : rune <= 0xffff
                ? 3
                : 4;
    if (bytes + width > limit - suffix.length) {
      return '$output$suffix';
    }
    output.writeCharCode(rune);
    bytes += width;
  }
  return text;
}

/// Use the original constructor for user messages and tapbacks, then retain the committed
/// operation UUID, just as OpenBubbles reuses its stagingGuid. In particular the
/// native constructor owns delivery-request policy; the durable wire is not a
/// second implementation of those protocol defaults. Receipt envelopes bypass
/// this because their UUID and exact target belong to the incoming message.
Future<u.MessageInst> prepareOpenBubblesUserSend(
  u.MessageInst source, {
  OpenBubblesMessageFactory createMessage = u.newMsg,
}) async {
  var message = source.message;
  if (message is! u.Message_Message &&
      message is! u.Message_React &&
      message is! u.Message_Edit &&
      message is! u.Message_Unsend &&
      message is! u.Message_Typing &&
      message is! u.Message_Read) return source;
  final conversation = source.conversation;
  final sender = source.sender;
  if (conversation == null || sender == null || sender.isEmpty) {
    throw const OpenBubblesSessionException('invalid_send_envelope');
  }
  // Capture the plain transport fields before FRB moves any native owners held
  // by the message into newMsg. UUID casing matches original Apple wire IDs;
  // confirmation tracking below treats casing as the same durable operation.
  final id = source.id.toUpperCase();
  final targets = source.target;
  if (message is u.Message_Message) {
    final normal = message.field0;
    normal.replyGuid = normal.replyGuid?.toUpperCase();
  } else if (message is u.Message_React) {
    // ReactMessage is immutable. Preserve the original reaction/profile owners
    // once while normalizing the referenced Apple message UUID, as for replies.
    final reaction = message.field0;
    message = u.Message.react(u.ReactMessage(
      toUuid: reaction.toUuid.toUpperCase(),
      toPart: reaction.toPart,
      reaction: reaction.reaction,
      toText: reaction.toText,
      embeddedProfile: reaction.embeddedProfile,
    ));
  } else if (message is u.Message_Edit) {
    final edit = message.field0;
    message = u.Message.edit(u.EditMessage(
      tuuid: edit.tuuid.toUpperCase(),
      editPart: edit.editPart,
      newParts: edit.newParts,
    ));
  } else if (message is u.Message_Unsend) {
    final unsend = message.field0;
    message = u.Message.unsend(u.UnsendMessage(
      tuuid: unsend.tuuid.toUpperCase(),
      editPart: unsend.editPart,
    ));
  }
  conversation.afterGuid = conversation.afterGuid?.toUpperCase();
  final result = await createMessage(
      conversation: conversation, sender: sender, message: message);
  result.id = id;
  result.target = targets;
  return result;
}

/// The original constructor may await its FFI call. Recheck the core ticket
/// only after that await; privacy is allowed to become more restrictive then.
Future<u.MessageInst?> prepareOpenBubblesControlSend(u.MessageInst source,
    {required Future<String> Function() authorize,
    OpenBubblesMessageFactory createMessage = u.newMsg}) async {
  final outbound =
      await prepareOpenBubblesUserSend(source, createMessage: createMessage);
  final decision = await authorize();
  if (decision == 'skip') return null;
  if (decision == 'local' && outbound.message is u.Message_Read) {
    outbound.conversation!.participants = [outbound.sender!];
  } else if (decision != 'send') {
    throw const OpenBubblesSessionException('invalid_control_authorization');
  }
  return outbound;
}

/// Owns polling and native sends in the isolated worker. Like OpenBubbles'
/// NativePushState::start_loop, native reception does not wait for downstream
/// message processing. A bounded FIFO serializes durable message callbacks;
/// native send/control confirmations can proceed while a message is stored.
/// Conversion/storage failure stops reception and retains uncommitted objects
/// for inspection or retry while the worker lives. APS transport pre-ACK remains upstream
/// behavior; this adapter cannot turn its in-memory queue into a durable APS
/// transport journal.
class OpenBubblesRuntime {
  OpenBubblesRuntime._(
      this._backend,
      this._onMessage,
      this._onSendConfirm,
      this._onFailure,
      this._onRegistration,
      this._onConnectionState,
      this._onAuxiliaryEvent,
      this._confirmTimeout,
      this._sendDiagnostics,
      this._diagnosticLog,
      this._eventDiagnostics,
      this._outgoingPhotos,
      this._media);

  static Future<OpenBubblesRuntime> start(
    OpenBubblesRegisteredLease lease, {
    required Future<void> Function(u.MessageInst) onMessage,
    required OpenBubblesSendConfirmation onSendConfirm,
    required Future<void> Function(String) onFailure,
    Future<void> Function(u.RegisterState)? onRegistration,
    Future<void> Function(String state, List<String> handles)?
        onConnectionState,
    Future<void> Function(u.PushMessage)? onAuxiliaryEvent,
    bool sendDiagnostics = const bool.fromEnvironment('LOOM_SEND_DIAGNOSTICS'),
    void Function(String)? diagnosticLog,
    OpenBubblesEventDiagnostics? eventDiagnostics,
  }) async {
    final backend = await _OriginalRuntimeBackend.open(lease);
    return OpenBubblesRuntime.withBackend(
      backend: backend,
      onMessage: onMessage,
      onSendConfirm: onSendConfirm,
      onFailure: onFailure,
      onRegistration: onRegistration,
      onConnectionState: onConnectionState,
      onAuxiliaryEvent: onAuxiliaryEvent,
      sendDiagnostics: sendDiagnostics,
      diagnosticLog: diagnosticLog,
      eventDiagnostics: eventDiagnostics,
      outgoingPhotos: OpenBubblesOutgoingPhotoJobs(
        directory: Directory('${lease.statePath}/loom-photo-uploads'),
        upload: (path, mime, uti, name) => u.uploadAttachment(
            aps: backend.state.conn,
            path: path,
            mime: mime,
            uti: uti,
            name: name),
      ),
      media: OpenBubblesMediaJobs(
        directory: Directory('${lease.statePath}/loom-media-temporary'),
        download: (xml, path) => downloadOriginalOpenBubblesAttachment(
            xml, path,
            download: (attachment, destination) => u.downloadAttachment(
                aps: backend.state.conn,
                attachment: attachment,
                path: destination)),
      ),
    );
  }

  /// Offline state-machine test constructor; never initializes native code.
  factory OpenBubblesRuntime.withBackend({
    required OpenBubblesRuntimeBackend backend,
    required Future<void> Function(u.MessageInst) onMessage,
    required OpenBubblesSendConfirmation onSendConfirm,
    required Future<void> Function(String) onFailure,
    Future<void> Function(u.RegisterState)? onRegistration,
    Future<void> Function(String state, List<String> handles)?
        onConnectionState,
    Future<void> Function(u.PushMessage)? onAuxiliaryEvent,
    Duration confirmationTimeout = const Duration(seconds: 60),
    bool sendDiagnostics = const bool.fromEnvironment('LOOM_SEND_DIAGNOSTICS'),
    void Function(String)? diagnosticLog,
    OpenBubblesEventDiagnostics? eventDiagnostics,
    OpenBubblesMediaJobs? media,
    OpenBubblesOutgoingPhotoJobs? outgoingPhotos,
  }) {
    final runtime = OpenBubblesRuntime._(
        backend,
        onMessage,
        onSendConfirm,
        onFailure,
        onRegistration,
        onConnectionState,
        onAuxiliaryEvent,
        confirmationTimeout,
        sendDiagnostics,
        diagnosticLog ?? print,
        eventDiagnostics ?? OpenBubblesEventDiagnostics(),
        outgoingPhotos,
        media);
    runtime._poll = runtime._receive();
    return runtime;
  }

  final OpenBubblesRuntimeBackend _backend;
  // The registered worker owns the native call handles. Never return
  // SharedPushState or pass its objects through the platform channel.
  CallSession? _calls;
  CallSession get calls {
    final backend = _backend;
    if (_stopping || _failed || backend is! _OriginalRuntimeBackend) {
      throw CallError.unavailable;
    }
    return _calls ??= CallSession.native(backend.state);
  }

  OpenBubblesCloudHistory? _cloudHistory;
  Future<OpenBubblesCloudHistory>? _cloudOpening;

  /// Optional cloud work shares the retained original account but has its own
  /// serialized owner. The host must admit that account before each call.
  Future<OpenBubblesCloudHistory> openCloudHistory() {
    if (_stopping || _failed) {
      return Future.error(
          const OpenBubblesSessionException('cloud_owner_unavailable'));
    }
    if (_cloudHistory case final owner?) return Future.value(owner);
    if (_cloudOpening case final opening?) return opening;
    final backend = _backend;
    if (backend is! _OriginalRuntimeBackend || backend.lease.account == null) {
      return Future.error(
          const OpenBubblesSessionException('cloud_account_unavailable'));
    }
    return _cloudOpening = () async {
      try {
        final owner = await openOriginalCloudHistory(
          path: backend.lease.statePath,
          account: backend.lease.account!,
          config: backend.state.osConfig,
          anisette: backend.state.anisette,
        );
        if (_stopping || _failed) {
          await owner.close();
          throw const OpenBubblesSessionException('cloud_owner_unavailable');
        }
        return _cloudHistory = owner;
      } finally {
        _cloudOpening = null;
      }
    }();
  }

  Future<void> closeCloudHistory() async {
    try {
      await _cloudOpening;
    } catch (_) {/* optional cloud open failed */}
    final owner = _cloudHistory;
    _cloudHistory = null;
    await owner?.close();
  }

  final OpenBubblesMediaJobs? _media;
  final OpenBubblesOutgoingPhotoJobs? _outgoingPhotos;
  final Future<void> Function(u.MessageInst) _onMessage;
  final OpenBubblesSendConfirmation _onSendConfirm;
  final Future<void> Function(String) _onFailure;
  final Future<void> Function(u.RegisterState)? _onRegistration;
  final Future<void> Function(String state, List<String> handles)?
      _onConnectionState;
  // recvWait has already handled native protocol state before publishing these
  // notifications. Optional FaceTime/iCloud/account-prompt consumers can use
  // them inside the worker; their absence never shuts down iMessage. Without a
  // consumer these feature notifications are not stored, replayed or supported.
  // This is separate from message ingress, which still requires durable commit.
  final Future<void> Function(u.PushMessage)? _onAuxiliaryEvent;
  final Duration _confirmTimeout;
  final bool _sendDiagnostics;
  final void Function(String) _diagnosticLog;
  final OpenBubblesEventDiagnostics _eventDiagnostics;
  late final Future<void> _poll;
  // Keep at most 32 original message objects outside the native queue. This is
  // backpressure, never dropping an event or an acknowledgement on overload.
  static const _maxPendingIncoming = 32;
  final Queue<u.MessageInst> _incoming = Queue();
  Future<void>? _incomingTask;
  Completer<void>? _incomingSpace;
  Future<void> _sendTail = Future.value();
  Future<void>? _closing;
  bool _stopping = false;
  bool _failed = false;
  final Map<String, _PendingSend> _pending = {};
  final Map<String, Completer<void>> _controlPending = {};
  final Map<String, Future<void>> _receiptLanes = {};
  final Set<String> _uncertainControls = {};
  // No attempt identifier exists in native SendConfirm. Reusing an uncertain
  // UUID in this worker could let its late confirmation settle a newer attempt.
  final Set<String> _uncertainIds = {};

  /// Kept in memory on callback/encoding failure; never logged or serialized by
  /// the runtime. Main core may store a supported projection or quarantine it.
  u.MessageInst? get retainedIncoming => _retainedIncoming;
  u.MessageInst? _retainedIncoming;

  /// Includes the callback currently in progress and any native events already
  /// dequeued behind it. A failed callback must not silently lose those events.
  List<u.MessageInst> get retainedIncomingMessages =>
      List.unmodifiable(_incoming);
  u.PushMessage? get retainedControl => _retainedControl;
  u.PushMessage? _retainedControl;

  Future<Map<String, Object?>> mediaRequest(String action, String ticket,
      {OpenBubblesMediaDescriptor? descriptor,
      bool Function()? isCurrent,
      int? offset}) async {
    final media = _media;
    if (media == null ||
        ((_stopping || _failed) && action != 'media_release')) {
      return openBubblesMediaReply(
          ticket, 'failed', {'code': 'media_unavailable'});
    }
    return media.request(action, ticket,
        descriptor: descriptor, isCurrent: isCurrent, offset: offset);
  }

  /// Logical release never cancels a native stream or frees its borrowed APS.
  void releaseMedia() {
    _media?.releaseAll();
    _outgoingPhotos?.release();
  }

  Future<OpenBubblesUploadedPhoto> uploadPhoto(
    OpenBubblesOutgoingPhoto photo, {
    required OpenBubblesPhotoChunkReader readChunk,
    required bool Function() isCurrent,
  }) async {
    final photos = _outgoingPhotos;
    if (photos == null || _stopping || _failed) {
      throw const OpenBubblesOutgoingPhotoException('photo_upload_unavailable');
    }
    return photos.run(photo,
        readChunk: readChunk,
        isCurrent: () => !_stopping && !_failed && isCurrent());
  }

  Future<void> send(u.MessageInst message,
          {Future<bool> Function()? authorize}) =>
      _enqueue(() async {
        _checkRunning();
        final pending = _PendingSend.user();
        _reserve(message.id, pending);
        bool stillPending() =>
            identical(_pending[_confirmationKey(message.id)], pending);
        try {
          // Mutations must still be eligible after the original constructor's
          // asynchronous work. Reuse the same native preparation/dispatch
          // boundary as privacy controls, without changing receipt semantics.
          final hasHandle = await _backend.sendControl(message, () async {
            _checkRunning();
            if (!stillPending()) return 'skip';
            final allowed = await authorize?.call() ?? true;
            _checkRunning();
            return allowed && stillPending() ? 'send' : 'skip';
          });
          if (hasHandle == null) {
            // A disconnect may have prevented admission from reaching core.
            // Settle its claimed operation too; terminal repeats are ignored.
            if (stillPending() && _takePending(message.id) != null) {
              try {
                await _onSendConfirm(message.id, false,
                    error: 'This change was stopped before native dispatch. '
                        'It has not been retried.');
              } catch (_) {
                await _fail('send_confirmation_not_committed');
                throw const OpenBubblesSessionException(
                    'send_confirmation_not_committed');
              }
            }
            return;
          }
          if (!hasHandle) {
            // Original send_message returns no handle when a job finishes
            // successfully inside the call (or when it has no remaining
            // device targets). False means no deferred completion, not failure.
            // Caller preflight owns valid recipient/sender selection. Neither
            // completion branch establishes recipient delivery.
            if (_takePending(message.id) != null) {
              try {
                await _onSendConfirm(message.id, true);
              } catch (_) {
                await _fail('send_confirmation_not_committed');
                throw const OpenBubblesSessionException(
                    'send_confirmation_not_committed');
              }
            }
          }
        } catch (error, stack) {
          _reportSendFailure('dispatch', message.id, error, stack: stack);
          _takePending(message.id);
          throw OpenBubblesSendException(error,
              code: error is OpenBubblesSessionException
                  ? error.code
                  : 'send_failed');
        }
      });

  /// Certified delivery completes only after native certification. Legacy
  /// delivery completes synchronously or after its original SendConfirm,
  /// separately from user outbox confirmations. These indicate completion of
  /// our receipt operation, not a new peer-delivery observation.
  Future<void> sendDelivery(u.MessageInst message, bool notify) =>
      _withReceiptId(message.id, () => _sendDelivery(message, notify));

  // Native SendConfirm carries only its Apple UUID. Read and legacy delivered
  // controls reuse that UUID, so they must never overlap on the same target.
  // Waiting here does not occupy the user-send dispatch queue.
  Future<void> _withReceiptId(String id, Future<void> Function() action) {
    final key = _confirmationKey(id);
    final prior = _receiptLanes[key] ?? Future<void>.value();
    late final Future<void> next;
    next =
        prior.catchError((Object _) {}).then((_) => action()).whenComplete(() {
      if (identical(_receiptLanes[key], next)) _receiptLanes.remove(key);
    });
    _receiptLanes[key] = next;
    return next;
  }

  /// Ephemeral controls have no user-outbox entry. prepare runs at dispatch,
  /// after any same-GUID receipt, so the core can recheck owner, expiry and
  /// privacy and return null to discard a stale request.
  Future<void> sendControl(String id, Future<u.MessageInst?> Function() prepare,
          {required Future<String> Function() authorize}) =>
      _withReceiptId(id, () async {
        final key = _confirmationKey(id);
        Completer<void>? completion;
        try {
          await _enqueue(() async {
            if (_pending.containsKey(key) ||
                _controlPending.containsKey(key) ||
                _uncertainControls.contains(key) ||
                _uncertainIds.contains(key)) {
              throw const OpenBubblesSessionException('confirmation_id_in_use');
            }
            final message = await prepare();
            if (message == null) return;
            _checkRunning();
            if (_confirmationKey(message.id) != key ||
                (message.message is! u.Message_Read &&
                    message.message is! u.Message_Typing) ||
                message.certifiedContext != null ||
                message.target != null) {
              throw const OpenBubblesSessionException(
                  'invalid_control_message');
            }
            completion = Completer<void>();
            // Always observe stop/confirmation errors, including during dispatch.
            unawaited(completion!.future.catchError((Object _) {}));
            _controlPending[key] = completion!;
            final pending = await _backend.sendControl(message, () async {
              _checkRunning();
              final decision = await authorize();
              _checkRunning();
              return decision;
            });
            if (pending != true && !completion!.isCompleted)
              completion!.complete();
          });
          await completion?.future.timeout(_confirmTimeout, onTimeout: () {
            _uncertainControls.add(key);
            throw const OpenBubblesSessionException(
                'control_confirmation_timeout');
          });
        } catch (_) {
          if (completion != null) _uncertainControls.add(key);
          rethrow;
        } finally {
          _controlPending.remove(key);
        }
      });

  Future<void> _sendDelivery(u.MessageInst message, bool notify) async {
    if (message.certifiedContext case final context?) {
      // OpenBubbles calls certifyDelivery independently of user sends. Its APS
      // request/ack ID is internal; it does not consume a SendConfirm UUID.
      // Keep same-message ordering in _receiptLanes and join it on teardown,
      // but never hold user dispatch while Apple's acknowledgement is pending.
      _checkRunning();
      await _backend.certify(context, notify);
      _checkRunning();
      return;
    }
    if (message.message is! u.Message_Delivered) {
      throw const OpenBubblesSessionException('invalid_delivery_message');
    }
    final pending = _PendingSend.delivery();
    final confirmation = pending.delivery!.future;
    // Observe stop errors even while native dispatch itself remains in flight.
    unawaited(confirmation.catchError((Object _) {}));
    var reserved = false;
    try {
      await _enqueue(() async {
        _reserve(message.id, pending);
        reserved = true;
        final hasHandle = await _backend.send(message);
        if (!hasHandle && !pending.delivery!.isCompleted) {
          pending.delivery!.complete();
        }
      });
      // Native dispatch owns the serial queue; waiting for its network result
      // does not. A slow protocol receipt cannot block a subsequent user send.
      await confirmation.timeout(_confirmTimeout, onTimeout: () async {
        await _fail('delivery_confirmation_timeout');
        throw const OpenBubblesSessionException(
            'delivery_confirmation_timeout');
      });
      _checkRunning();
    } finally {
      if (reserved) _takePending(message.id);
    }
  }

  Future<void> _receive() async {
    var lagged = 0;
    try {
      while (!_stopping) {
        if (_incoming.length >= _maxPendingIncoming) {
          _incomingSpace ??= Completer<void>();
          await _incomingSpace!.future;
          if (_stopping) break;
        }
        final u.PushMessage? event;
        try {
          event = await _backend.next();
          lagged = 0;
        } on PanicException catch (error) {
          // The pinned recv_wait unwraps broadcast::Receiver.recv(). A
          // lagged receiver has already advanced to the oldest available
          // event. Keep reading that watcher like OpenBubbles doPoll. Don't
          // mistake a closed queue or an unrelated panic for this condition.
          if (++lagged > 3 ||
              !RegExp(r'\bLagged\([0-9]+\)').hasMatch(error.message)) {
            rethrow;
          }
          continue;
        }
        if (event != null) _eventDiagnostics.nativeOutput(event);
        if (event == null) {
          if (!_stopping) await _fail('receiver_stopped');
          return;
        }
        // An already dequeued message is still committed during orderly stop.
        if (event is u.PushMessage_IMessage) {
          _incoming.addLast(event.field0);
          if (!_failed) _incomingTask ??= _commitIncoming();
        } else if (event is u.PushMessage_SendConfirm) {
          _retainedControl = event;
          final control = _controlPending[_confirmationKey(event.uuid)];
          if (control != null) {
            if (!control.isCompleted) {
              if (event.error == null) {
                control.complete();
              } else {
                control.completeError(
                    const OpenBubblesSessionException('control_send_failed'));
              }
            }
            _retainedControl = null;
            continue;
          }
          final pending = _pending[_confirmationKey(event.uuid)];
          if (event.error != null &&
              (pending != null ||
                  _uncertainIds.contains(_confirmationKey(event.uuid)))) {
            _reportSendFailure('native_confirmation', event.uuid, event.error!);
          }
          if (pending?.delivery case final delivery?) {
            if (!delivery.isCompleted) {
              if (event.error == null) {
                delivery.complete();
              } else {
                delivery.completeError(
                    const OpenBubblesSessionException('delivery_failed'));
              }
            }
          } else if (pending != null) {
            _takePending(event.uuid);
            await _onSendConfirm(event.uuid, event.error == null,
                error: event.error == null
                    ? null
                    : openBubblesSendErrorDetail(event.error!));
          }
          // Unknown confirmations cannot settle arbitrary persisted outbox IDs.
          _retainedControl = null;
        } else if (event is u.PushMessage_RegistrationState) {
          _retainedControl = event;
          await _onRegistration?.call(event.field0);
          if (event.field0 is u.RegisterState_Failed) {
            final state = event.field0 as u.RegisterState_Failed;
            if (state.retryWait == null) {
              await _fail('registration_failed');
              return;
            }
            // Retryable IDS failure is not a dead native owner. Pause outbound
            // dispatch while the original manager recovers, but keep reading
            // incoming messages, confirmations and later registration events.
            if (!_stopping)
              await _onConnectionState?.call('connecting', const []);
          } else if (event.field0 is u.RegisterState_Registering) {
            // Do not reuse the setup session's historical handles as evidence
            // of a renewed registration. The owner retains display data.
            if (!_stopping)
              await _onConnectionState?.call('connecting', const []);
          } else if (event.field0 is u.RegisterState_Registered) {
            List<String> handles;
            try {
              handles =
                  validatedRegisteredHandles(await _backend.currentHandles());
            } catch (_) {
              await _fail('registration_refresh_failed');
              return;
            }
            // Stop may arrive while the native read waits. Never promote that
            // late result into a freshly stopped/replaced worker generation.
            // This legacy operational state means the registered client may
            // attempt work. The matched API does not expose APS socket health.
            if (!_stopping)
              await _onConnectionState?.call('connected', handles);
          }
          _retainedControl = null;
        } else if (event is u.PushMessage_Idms ||
            event is u.PushMessage_FaceTime ||
            event is u.PushMessage_StatusUpdate ||
            event is u.PushMessage_TwoFaAuthEvent ||
            event is u.PushMessage_CircleFinishEvent ||
            event is u.PushMessage_NewPhotostream ||
            event is u.PushMessage_BeaconShared) {
          // Matches the original app's separate feature handlers. In particular
          // IDMS TeardownSignIn dismisses its own prompt, not this account.
          // A FaceTime ring or unimplemented account prompt must not terminate
          // unrelated message reception. No implicit approval/answer occurs.
          _retainedControl = event;
          await _onAuxiliaryEvent?.call(event);
          _retainedControl = null;
        } else {
          // An unrecognized future engine variant has no reviewed policy.
          _retainedControl = event;
          await _fail('unsupported_engine_event');
          return;
        }
      }
    } catch (_) {
      await _fail('runtime_failed');
    }
  }

  Future<void> _commitIncoming() async {
    // Start on a microtask so _incomingTask is installed before even a
    // synchronously throwing injected callback can finish this operation.
    await Future<void>.value();
    try {
      while (_incoming.isNotEmpty && !_failed) {
        _retainedIncoming = _incoming.first;
        await _onMessage(_retainedIncoming!);
        _incoming.removeFirst();
        _retainedIncoming = null;
        _releaseIncomingSpace();
      }
    } catch (_) {
      await _fail('incoming_not_committed');
    } finally {
      _incomingTask = null;
    }
  }

  void _releaseIncomingSpace() {
    final space = _incomingSpace;
    _incomingSpace = null;
    if (space != null && !space.isCompleted) space.complete();
  }

  /// Ask the existing IDS manager to refresh. The receive loop owns the
  /// actual registration state and fresh handles. Disposal joins this lane.
  Future<void> reregister() => _enqueue(() async {
        try {
          await _backend.reregister();
        } catch (_) {
          throw const OpenBubblesSessionException('reregister_failed');
        }
        _checkRunning();
      });

  Future<void> _enqueue(Future<void> Function() action) {
    final result = _sendTail.then((_) async {
      _checkRunning();
      try {
        await action();
      } catch (error) {
        throw error is OpenBubblesSessionException
            ? error
            : const OpenBubblesSessionException('send_failed');
      }
    });
    _sendTail = result.catchError((Object _) {});
    return result;
  }

  void _reserve(String id, _PendingSend pending) {
    final key = _confirmationKey(id);
    if (_pending.containsKey(key) ||
        _uncertainIds.contains(key) ||
        _controlPending.containsKey(key) ||
        _uncertainControls.contains(key)) {
      throw const OpenBubblesSessionException('confirmation_id_in_use');
    }
    _pending[key] = pending;
    if (pending.delivery == null) {
      pending.timer = Timer(_confirmTimeout, () => unawaited(_expireUser(id)));
    }
  }

  _PendingSend? _takePending(String id) {
    final pending = _pending.remove(_confirmationKey(id));
    pending?.timer?.cancel();
    return pending;
  }

  Future<void> _expireUser(String id) async {
    if (_takePending(id) == null) return;
    _uncertainIds.add(_confirmationKey(id));
    _reportSendFailure('confirmation_timeout', id,
        const OpenBubblesSessionException('send_confirmation_timeout'));
    try {
      // False means transport outcome unknown/failed, never peer delivery.
      // The main outbox retains the operation and must not retry automatically.
      await _onSendConfirm(id, false,
          error: 'The iMessage engine did not confirm this send before the '
              'timeout. Its outcome is unknown. It has not been retried.');
    } catch (_) {
      await _fail('send_confirmation_not_committed');
    }
  }

  void _reportSendFailure(String phase, String id, Object error,
      {StackTrace? stack}) {
    if (!_sendDiagnostics || !_diagnosticUuid.hasMatch(id)) return;
    try {
      _diagnosticLog('LoomSendFailure ${jsonEncode({
            'phase': phase,
            'id': id.toLowerCase(),
            ...classifyOpenBubblesSendFailure(error),
          })}');
      // User explicitly authorized reading the actual send exception. Keep
      // this temporary path behind the same diagnostic-build flag, and split
      // it below Flutter's observed Android release logger limit.
      final details = jsonEncode({
        'phase': phase,
        'id': id.toLowerCase(),
        'error': error.toString(),
        if (stack != null) 'stack': stack.toString(),
      });
      final total = (details.length + 699) ~/ 700;
      for (var part = 0; part < total; part++) {
        final start = part * 700;
        final end = start + 700 < details.length ? start + 700 : details.length;
        _diagnosticLog('LoomSendExceptionPart ${id.toLowerCase()} '
            '${part + 1}/$total ${details.substring(start, end)}');
      }
    } catch (_) {
      // Diagnostics, including a failed log sink, never alter send outcomes.
    }
  }

  Future<void> _settleUncertainUsers() async {
    for (final entry in _pending.entries.toList()) {
      if (entry.value.delivery != null) continue;
      if (_takePending(entry.key) == null) continue;
      _uncertainIds.add(entry.key);
      try {
        await _onSendConfirm(entry.key, false,
            error: 'The iMessage connection stopped before this send was '
                'confirmed. Its outcome is unknown. It has not been retried.');
      } catch (_) {
        // Do not repeat an ambiguous core write; the worker failure is visible.
      }
    }
  }

  Future<void> _fail(String code) async {
    if (_failed) return;
    _failed = true;
    _stop();
    await _settleUncertainUsers();
    try {
      await _onFailure(code);
    } catch (_) {/* keep original input retained */}
  }

  void _checkRunning() {
    if (_stopping) throw const OpenBubblesSessionException('runtime_stopped');
  }

  void _stop() {
    if (_stopping) return;
    _stopping = true;
    _releaseIncomingSpace();
    _backend.stopPolling();
    for (final control in _controlPending.values) {
      if (!control.isCompleted)
        control.completeError(
            const OpenBubblesSessionException('runtime_stopped'));
    }
    for (final pending in _pending.values) {
      final delivery = pending.delivery;
      if (delivery != null && !delivery.isCompleted) {
        delivery.completeError(
            const OpenBubblesSessionException('runtime_stopped'));
      }
    }
  }

  Future<void> dispose() {
    if (_closing != null) return _closing!;
    final mediaClosing = _media?.close();
    final photosClosing = _outgoingPhotos?.close();
    _stop();
    return _closing = () async {
      // No timeout may free objects still borrowed by native code. The Android
      // owner can terminate this isolated process when an operation is stuck.
      await _poll;
      await _incomingTask;
      await _sendTail;
      await Future.wait(_receiptLanes.values
          .toList()
          .map((work) => work.catchError((Object _) {})));
      await _settleUncertainUsers();
      await mediaClosing;
      await photosClosing;
      await closeCloudHistory();
      _backend.dispose();
      _pending.clear();
    }();
  }
}

class _PendingSend {
  _PendingSend.user() : delivery = null;
  _PendingSend.delivery() : delivery = Completer<void>();
  final Completer<void>? delivery;
  Timer? timer;
}

String _confirmationKey(String id) => id.toLowerCase();

final _diagnosticUuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');

/// Redacts original PushError Display values, not arbitrary object strings.
/// Only fixed categories and exact bounded numeric status codes leave here.
Map<String, Object> classifyOpenBubblesSendFailure(Object error) {
  const sessionCodes = {
    'send_failed',
    'send_confirmation_not_committed',
    'send_confirmation_timeout',
    'runtime_stopped',
    'runtime_not_ready',
    'confirmation_id_in_use',
    'invalid_send_envelope',
    'native_owner_restart_required',
    'delivery_failed',
    'delivery_confirmation_timeout',
  };
  if (error is OpenBubblesSessionException) {
    return {
      'code': sessionCodes.contains(error.code) ? error.code : 'native_error'
    };
  }
  var text = switch (error) {
    AnyhowException(:final message) => message,
    String() => error,
    _ => '',
  };
  if (text.length > 4096) return {'code': 'native_error'};
  for (var i = 0; i < 3 && text.startsWith('Do not retry '); i++) {
    text = text.substring('Do not retry '.length);
  }
  if (text.startsWith('Could not deliver message. The recipient does not have '
      'iMessage or you are being rate-limited.')) {
    return {'code': 'no_valid_targets'};
  }
  if (text.startsWith('Lookup Error ')) return {'code': 'lookup_failed'};
  if (text == 'Not Connected' ||
      text == 'ConnectionClosed' ||
      text.startsWith('APS not ready! ')) return {'code': 'not_connected'};
  if (text.startsWith('IDS key missing for ')) return {'code': 'key_missing'};
  if (text == 'Send timeout; try again' ||
      text == 'Resource Timeout' ||
      text == 'Resource generate timeout') return {'code': 'send_timeout'};
  if (text.startsWith('Send error ')) {
    final match = RegExp(r'^Send error (-?[0-9]{1,10})$').firstMatch(text);
    final value = match == null ? null : int.tryParse(match[1]!);
    return {
      'code': 'send_error',
      if (value != null && value >= -2147483648 && value <= 2147483647)
        'statusCode': value
    };
  }
  if (text.startsWith('APS Ack error ')) {
    final match = RegExp(r'^APS Ack error ([0-9]{1,3})!$').firstMatch(text);
    final value = match == null ? null : int.tryParse(match[1]!);
    return {
      'code': 'aps_ack_error',
      if (value != null && value >= 0 && value <= 255) 'statusCode': value
    };
  }
  if (text.startsWith('Cryptography error: ') ||
      text.startsWith('AES key error: ') ||
      text == 'AES GCM error' ||
      text == 'Bad compact EC key!') return {'code': 'cryptography_error'};
  if (text.startsWith('The handle ') &&
      text.contains(' no longer exists on your account.')) {
    return {'code': 'sender_unavailable'};
  }
  if (text.startsWith('Aps connection failed.'))
    return {'code': 'aps_connection_failed'};
  if (text.startsWith('HTTP error: ')) return {'code': 'http_error'};
  if (text.startsWith('TLS error ')) return {'code': 'tls_error'};
  if (text == 'Bad message') return {'code': 'bad_message'};
  return {'code': 'native_error'};
}

class _OriginalRuntimeBackend implements OpenBubblesRuntimeBackend {
  _OriginalRuntimeBackend(this.lease, this.state, this.shared, this.watcher);
  final OpenBubblesRegisteredLease lease;
  final u.SharedPushState state;
  final u.ArcSharedPushState shared;
  final u.ApsWatcher watcher;

  static Future<_OriginalRuntimeBackend> open(
      OpenBubblesRegisteredLease lease) async {
    // These three are required fields of the original receiver; iCloud consumer
    // clients remain absent. This follows setup_view.dart's native state layout.
    final cleanup = <void Function()>[];
    u.ApsWatcher? watcher;
    var sharedMoved = false;
    try {
      final ft = await u.makeFacetime(
          path: lease.statePath, conn: lease.aps, client: lease.client);
      cleanup.add(ft.dispose);
      final watch =
          u.importWatcher(queue: lease.takeReceiver(), client: lease.client);
      watcher = watch.$3;
      cleanup.add(watch.$1.dispose);
      cleanup.add(watch.$2.dispose);
      final circles = u.makeCircleSessions();
      cleanup.add(circles.dispose);
      final clientSession = u.makeClientSession(circle: lease.takeCircle());
      cleanup.add(clientSession.dispose);
      final original = u.SharedPushState(
        osConfig: lease.config,
        cancelPoll: watch.$1,
        confDir: lease.statePath,
        localBroadcast: watch.$2,
        anisette: lease.anisette,
        conn: lease.aps,
        icloudServices: null,
        client: lease.client,
        ftClient: ft,
        idmsClient: lease.idms,
        activeCircleSessions: circles,
        clientSession: clientSession,
      );
      lease.moveSharedStateOwners();
      sharedMoved = true;
      final result = u.dupDaemonDesk(state: original);
      return _OriginalRuntimeBackend(lease, result.$2, result.$1, watch.$3);
    } catch (_) {
      // Shared-state encoding may have consumed only part of its input if the
      // ABI fails. Never retry/dispose those potentially moved handles. The
      // Android owner must terminate this worker and restore from saved state.
      for (final release in [
        if (!sharedMoved) ...cleanup.reversed,
        if (watcher != null) watcher.dispose,
        lease.dispose,
      ]) {
        try {
          release();
        } catch (_) {/* continue releasing independent owners */}
      }
      throw const OpenBubblesSessionException('native_owner_restart_required');
    }
  }

  @override
  Future<u.PushMessage?> next() async {
    while (true) {
      final result = await u.recvWait(watcher: watcher, state: shared);
      if (result is u.PollResult_Stop) return null;
      if (result is u.PollResult_Cont && result.field0 != null)
        return result.field0;
      // Original recvWait consumes protocol-only events as Cont(None).
    }
  }

  @override
  Future<bool> send(u.MessageInst message) async {
    final outbound = await prepareOpenBubblesUserSend(message);
    return u.send(
        state: state.client, local: state.localBroadcast, msg: outbound);
  }

  @override
  Future<bool?> sendControl(
      u.MessageInst message, Future<String> Function() authorize) async {
    final outbound =
        await prepareOpenBubblesControlSend(message, authorize: authorize);
    if (outbound == null) return null;
    return u.send(
        state: state.client, local: state.localBroadcast, msg: outbound);
  }

  @override
  Future<void> reregister() => u.doReregister(state: state.client);

  @override
  Future<List<String>> currentHandles() => u.getHandles(state: state.client);
  @override
  Future<void> certify(u.CertifiedContext context, bool notify) =>
      u.certifyDelivery(state: state.client, context: context, notify: notify);
  @override
  void stopPolling() => u.cancelPoll(cancel: state.cancelPoll);
  @override
  void dispose() {
    var failed = false;
    for (final release in <void Function()>[
      () => u.closeClient(client: state.client),
      () => u.closeAps(aps: state.conn),
      watcher.dispose,
      shared.dispose,
      state.osConfig.dispose,
      state.cancelPoll.dispose,
      state.localBroadcast.dispose,
      state.anisette.dispose,
      state.conn.dispose,
      state.client.dispose,
      state.ftClient.dispose,
      state.idmsClient.dispose,
      state.activeCircleSessions.dispose,
      state.clientSession.dispose,
      lease.dispose,
    ]) {
      try {
        release();
      } catch (_) {
        failed = true;
      }
    }
    if (failed)
      throw const OpenBubblesSessionException('native_owner_restart_required');
  }
}
