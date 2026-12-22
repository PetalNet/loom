import "dart:convert";

import "package:loom_openbubbles_engine/loom_openbubbles_bridge.dart";
import "package:loom_openbubbles_engine/loom_openbubbles_engine_generated.dart"
    as native;

typedef MediaDispatch = Future<void> Function(
  native.MessageInst message, {
  required Future<bool> Function() authorize,
});

final _address = RegExp(
  r"^(?:tel:\+[1-9][0-9]{5,14}|mailto:[^\s@,:;<>\x00-\x1f\x7f]+@[^\s@,:;<>\x00-\x1f\x7f]+)$",
);

Never _invalid() => throw const OpenBubblesSessionException("invalid_media");

/// One immutable route reservation per worker-owned upload. The caller's
/// outbox must reserve the operation across text and media before upload and
/// retire the reservation on logout, cancellation or an uncertain submission.
final class MediaOperation {
  MediaOperation({
    required this.id,
    required this.sender,
    required this.peer,
    required this.thread,
    required this.current,
    required this.handles,
  }) {
    if (!openBubblesMediaTicket(id) ||
        !openBubblesMediaTicket(thread) ||
        sender.length > 512 ||
        peer.length > 512 ||
        !_address.hasMatch(sender) ||
        !_address.hasMatch(peer) ||
        sender.toLowerCase() == peer.toLowerCase())
      _invalid();
  }

  final String id, sender, peer, thread;

  /// Must return this exact reservation from the live worker's outbox.
  final MediaOperation? Function() current;
  final Iterable<String> Function() handles;
  bool _claimed = false;

  bool _active() {
    if (!identical(current(), this)) return false;
    final mine = handles().toSet();
    return mine.contains(sender) &&
        !mine.any((alias) => alias.toLowerCase() == peer.toLowerCase());
  }

  void _claim(String operationId) {
    if (operationId != id || _claimed) _invalid();
    if (!_active()) throw const OpenBubblesSessionException("stale_media");
    _claimed = true;
  }

  /// Accept only the return value of the worker's uploadPhoto job. The native
  /// XML decoder assumes trusted data, so never deserialize a UI-provided XML
  /// string into an OpenBubblesUploadedPhoto.
  Future<PreparedMedia> photo(
    OpenBubblesUploadedPhoto upload, {
    RestoreAttachment? restore,
  }) async {
    final photo = upload.photo;
    _claim(photo.operationId);
    final xml = upload.attachmentXml;
    if (xml.trim().isEmpty ||
        utf8.encode(xml).length > openBubblesPhotoXmlLimit)
      _invalid();
    final native.Attachment attachment;
    try {
      attachment =
          await (restore ?? ((s) => native.restoreAttachment(data: s)))(xml);
    } catch (_) {
      _invalid();
    }
    if (attachment.mime != photo.mime ||
        attachment.utiType != photo.uti ||
        attachment.name != photo.name)
      _invalid();
    return _prepare(
      attachment,
      photo.length,
      caption: photo.caption,
      voice: false,
    );
  }

  /// Accept only a terminal, worker-verified audio upload. This does not make
  /// the photo uploader accept arbitrary bytes or turn pictures into audio.
  PreparedMedia voice({
    required String operationId,
    required native.Attachment attachment,
    required int length,
    String? caption,
  }) {
    _claim(operationId);
    final name = attachment.name;
    if (name.isEmpty ||
        utf8.encode(name).length > 255 ||
        name.contains(RegExp(r"[/\\\x00-\x1f\x7f-\x9f]")))
      _invalid();
    final valid = switch ((attachment.mime, attachment.utiType)) {
      ("audio/x-caf", "com.apple.coreaudio-format") =>
        name.toLowerCase().endsWith(".caf"),
      ("audio/mp4", "com.apple.m4a-audio") => name.toLowerCase().endsWith(
        ".m4a",
      ),
      _ => false,
    };
    if (!valid) _invalid();
    return _prepare(attachment, length, voice: true, caption: caption);
  }

  PreparedMedia _prepare(
    native.Attachment attachment,
    int length, {
    String? caption,
    required bool voice,
  }) {
    if (!_active()) throw const OpenBubblesSessionException("stale_media");
    final data = attachment.aType;
    if (attachment.iris ||
        attachment.part_ != 0 ||
        data is! native.AttachmentType_MMCS ||
        length <= 0 ||
        length > openBubblesMediaLimit ||
        data.field0.size != length)
      _invalid();
    final parts = [
      native.IndexedMessagePart(
        idx: 0,
        part_: native.MessagePart.attachment(attachment),
      ),
      if (caption != null && caption.isNotEmpty)
        native.IndexedMessagePart(
          idx: 1,
          part_: native.MessagePart.text(
            caption,
            const native.TextFormat.flags(
              native.TextFlags(
                bold: false,
                italic: false,
                underline: false,
                strikethrough: false,
              ),
            ),
          ),
        ),
    ];
    return PreparedMedia._(
      this,
      native.MessageInst(
        id: id,
        sender: sender,
        sentTimestamp: DateTime.now().millisecondsSinceEpoch,
        sendDelivered: false,
        verificationFailed: false,
        conversation: native.ConversationData(
          participants: [peer, sender],
          senderGuid: thread,
        ),
        message: native.Message.message(
          native.NormalMessage(
            service: const native.MessageType.iMessage(),
            parts: native.MessageParts(field0: parts),
            voice: voice,
          ),
        ),
      ),
    );
  }
}

final class PreparedMedia {
  PreparedMedia._(this._operation, this._message);

  final MediaOperation _operation;
  final native.MessageInst _message;
  bool _used = false;

  /// Pass OpenBubblesRuntime.send. Its newMsg factory controls receipts, then
  /// checks authorization immediately before submission. Only the runtime's
  /// confirmation callback can settle the operation, never this future.
  Future<void> submit(MediaDispatch dispatch) async {
    if (_used) _invalid();
    _used = true;
    if (!_operation._active())
      throw const OpenBubblesSessionException("stale_media");
    var checked = false;
    await dispatch(
      _message,
      authorize: () async {
        if (checked) return false;
        checked = true;
        return _operation._active();
      },
    );
  }
}
