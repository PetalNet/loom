part of "adapter.dart";

// Only the worker retains native attachments. Neither native XML nor the
// download credentials are accepted from a client or written to snapshots.
// LiveMediaStore seals them separately, for use by this worker alone.
extension _MediaRows on DirectMessages {
  Json? _attach(
    native.Attachment attachment,
    String caption,
    bool voice,
  ) {
    final length = switch (attachment.aType) {
      native.AttachmentType_Inline(:final field0) => field0.length,
      native.AttachmentType_MMCS(:final field0) => field0.size,
    };
    final mime = openBubblesMediaMime(attachment.mime);
    if (length <= 0 ||
        length > openBubblesMediaLimit ||
        attachment.iris ||
        mime == "application/smil" ||
        attachment.name.length > 255)
      return null;
    final random = Random.secure();
    final token = base64Url.encode(
      List.generate(24, (_) => random.nextInt(256)),
    );
    final source = "loom-imessage:$token";
    _attachments[source] = attachment;
    onAttachment?.call(source, attachment);
    return {
      "source": source,
      "filename": attachment.name.replaceAll(RegExp(r"[/\\\x00-\x1f]"), "_"),
      "mimetype": mime,
      "size": length,
      "voice": voice,
      if (caption.isNotEmpty) "caption": caption,
    };
  }
}

class _Transfer {
  _Transfer(this.id, this.scope);
  final String id, scope;
  final bytes = BytesBuilder(copy: false);
}

extension _MediaLane on OpenBubblesAdapter {
  Future<Json> _blob(Json cmd) async {
    const invalid = OpenBubblesSessionException("invalid_media");
    final scope = _historyScope;
    final ticket = cmd["ticket"]! as String;
    if (!_connected || scope == null || !openBubblesMediaTicket(ticket))
      throw invalid;
    final op = cmd["op"]! as String;
    if (op == "stage") {
      if (cmd["scope"] != scope) throw invalid;
      final bytes = base64Decode(cmd["data"]! as String);
      if (cmd["offset"] == 0) _transfer = _Transfer(ticket, scope);
      final t = _transfer;
      if (t == null ||
          t.id != ticket ||
          t.scope != scope ||
          bytes.isEmpty ||
          t.bytes.length != cmd["offset"] ||
          t.bytes.length + bytes.length > openBubblesMediaLimit)
        throw invalid;
      t.bytes.add(bytes);
      return {"offset": t.bytes.length};
    }
    final source = cmd["source"]! as String;
    final row = _messages._messages.values
        .where((r) => _messages._hasSource(r.data, source))
        .firstOrNull;
    if (!LiveMediaStore.valid(source)) throw invalid;
    // A saved row can outlive its worker or the live window. Its source then
    // finds the sealed descriptor instead.
    final attachment = _messages._attachments[source];
    final generation = _media.generation;
    bool current() =>
        _connected &&
        _historyScope == scope &&
        _media.generation == generation &&
        (row == null || _messages._hasSource(row.data, source));
    if (!current()) throw invalid;
    return _runtime!.mediaRequest(
      op,
      ticket,
      isCurrent: current,
      offset: cmd["offset"] as int?,
      descriptor: () async {
        final xml = attachment == null
            ? await _media.load(source)
            : await native.saveAttachment(att: attachment);
        if (xml == null) throw invalid;
        return {
          "schema": 1,
          "ticket": ticket,
          "xml": xml,
          "sha256": sha256.convert(utf8.encode(xml)).toString(),
        };
      },
    );
  }

  Future<void> _sendMedia(Json cmd) async {
    const invalid = OpenBubblesSessionException("invalid_media");
    final transfer = _transfer;
    _transfer = null;
    final id = cmd["id"]! as String;
    final sender = cmd["sender"]! as String;
    final peer = cmd["recipient"]! as String;
    if (!_connected ||
        transfer == null ||
        transfer.scope != _historyScope ||
        transfer.id != id ||
        !_messages._pair(sender, peer) ||
        _messages._seen.contains(id) ||
        _messages._messages.containsKey(id) ||
        _messages._submitted.length >= 10000 ||
        !_messages._submitted.add(id))
      throw invalid;
    final bytes = transfer.bytes.takeBytes();
    final voice = cmd["voice"] == true;
    final caption = cmd["caption"] as String? ?? "";
    if (caption.length > 16384 || (voice && cmd["mime"] != "audio/mp4"))
      throw invalid;
    final metadata = OpenBubblesOutgoingPhoto.fromJson({
      "schema": 1,
      "operationId": id,
      "mime": cmd["mime"],
      "name": cmd["name"],
      "caption": caption,
      "length": bytes.length,
      "sha256": cmd["sha256"],
    }, allowFiles: true);
    bool current() =>
        _connected &&
        transfer.scope == _historyScope &&
        _messages._pair(sender, peer);
    late final MediaOperation operation;
    operation = MediaOperation(
      id: id,
      sender: sender,
      peer: peer,
      thread: _messages._threads.putIfAbsent((sender, peer), () => id),
      current: () => current() ? operation : null,
      handles: () => _messages.handles,
    );
    final upload = await _runtime!.uploadPhoto(
      metadata,
      isCurrent: current,
      readChunk: (offset) async => {
        "offset": offset,
        "data": base64Encode(
          Uint8List.sublistView(
            bytes,
            offset,
            min(bytes.length, offset + openBubblesMediaChunk),
          ),
        ),
      },
    );
    final attachment = native.restoreAttachment(data: upload.attachmentXml);
    final prepared = voice
        ? operation.voice(
            operationId: id,
            attachment: attachment,
            length: bytes.length,
            caption: caption,
          )
        : await operation.photo(upload, restore: (_) => attachment);
    final media = _messages._attach(attachment, caption, voice);
    if (media == null || !current()) throw invalid;
    _messages._put(id, {
      "id": id,
      "sender": sender,
      "recipient": peer,
      "time": _messages._now(),
      "text": caption.isEmpty
          ? (voice ? "Voice message" : metadata.name)
          : caption,
      "mine": true,
      "status": "sending",
      "actionable": false,
      "media": media,
    });
    try {
      await prepared.submit(_runtime!.send);
    } catch (_) {
      _messages.confirm(id, false);
      throw const OpenBubblesSessionException("send_uncertain");
    }
  }
}
