import 'dart:convert';

import 'upstream/api/api.dart' as u;

enum OpenBubblesEventPhase {
  nativeOutput('native_output'),
  encodeStarted('encode_started'),
  encodeCompleted('encode_completed'),
  encodeFailed('encode_failed'),
  coreStarted('core_started'),
  coreCompleted('core_completed'),
  coreFailed('core_failed');

  const OpenBubblesEventPhase(this.wireName);
  final String wireName;
}

/// Opt-in metadata at the original engine's OUTPUT boundary, not raw APNs
/// ingress. Native parsing can consume an event without returning a message.
///
/// Each instance emits at most [maxRecords] records, hard-capped at 1024.
/// Only fixed labels, booleans and a validated UUID reach the sink. Deliberately
/// accepts no exception, arbitrary context map, handle or payload string.
class OpenBubblesEventDiagnostics {
  OpenBubblesEventDiagnostics({
    this.enabled = false,
    void Function(String)? sink,
    int maxRecords = 256,
  })  : _sink = sink ?? print,
        maxRecords = maxRecords.clamp(0, 1024);

  static const prefix = 'LoomReceiptTrace ';
  static final _uuid = RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');

  final bool enabled;
  final int maxRecords;
  final void Function(String) _sink;
  int _sequence = 0;

  bool get _accepting => enabled && _sequence < maxRecords;

  void nativeOutput(u.PushMessage event) {
    if (!_accepting) return;
    if (event is u.PushMessage_IMessage) {
      message(event.field0, OpenBubblesEventPhase.nativeOutput);
      return;
    }
    _emit(
      OpenBubblesEventPhase.nativeOutput,
      switch (event) {
        u.PushMessage_SendConfirm() => 'send_confirm',
        u.PushMessage_RegistrationState() => 'registration',
        u.PushMessage_FaceTime() => 'facetime',
        u.PushMessage_StatusUpdate() => 'status_update',
        u.PushMessage_Idms() => 'idms',
        u.PushMessage_TwoFaAuthEvent() => 'authentication',
        u.PushMessage_CircleFinishEvent() => 'circle_finished',
        u.PushMessage_NewPhotostream() => 'photostream',
        u.PushMessage_BeaconShared() => 'beacon',
        _ => 'other',
      },
      id: event is u.PushMessage_SendConfirm ? event.uuid : null,
    );
  }

  void message(u.MessageInst source, OpenBubblesEventPhase phase) {
    if (!_accepting) return;
    _emit(
      phase,
      switch (source.message) {
        u.Message_Delivered() => 'delivered',
        u.Message_Read() => 'read',
        u.Message_Message() => 'normal',
        u.Message_MessageReadOnDevice() => 'read_on_device',
        u.Message_MarkUnread() => 'mark_unread',
        u.Message_Error() => 'message_error',
        u.Message_React() => 'reaction',
        u.Message_Edit() => 'edit',
        u.Message_Unsend() => 'unsend',
        u.Message_Typing() => 'typing',
        u.Message_PeerCacheInvalidate() => 'peer_cache_invalidate',
        _ => 'other',
      },
      id: source.id,
      verificationFailed: source.verificationFailed,
    );
  }

  void _emit(OpenBubblesEventPhase phase, String kind,
      {String? id, bool? verificationFailed}) {
    // Increment before invoking the sink: throwing/reentrant sinks cannot
    // bypass the budget, and logging must never interrupt message processing.
    final sequence = ++_sequence;
    final record = <String, Object>{
      'v': 1,
      'sequence': sequence,
      'phase': phase.wireName,
      'eventKind': kind,
      if (id != null && id.length == 36 && _uuid.hasMatch(id))
        'uuid': id.toLowerCase(),
      if (verificationFailed != null) 'verificationFailed': verificationFailed,
    };
    try {
      _sink('$prefix${jsonEncode(record)}');
    } catch (_) {
      // The diagnostic sink is never a durability or receiver dependency.
    }
  }
}
