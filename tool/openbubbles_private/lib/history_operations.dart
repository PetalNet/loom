part of "adapter.dart";

/// A command borrows the connected account for at most one cloud page.
/// The host owns confirmation and persists imported rows before advancing
/// offset. Staging is immutable once complete, until explicit discard.
class HistoryOperations {
  HistoryOperations({
    required this.scope,
    required this.isCurrent,
    required this.handles,
    required this.journal,
    required this.open,
    required this.release,
  });
  final String scope;
  final bool Function(String) isCurrent;
  final List<String> Function() handles;
  final EncryptedHistoryJournal journal;
  final Future<OpenBubblesCloudHistory> Function() open;
  final Future<void> Function() release;

  void _check() {
    if (!isCurrent(scope)) throw HistoryFailure.inactive;
  }

  Future<Json> dispatch(Json command) async {
    _check();
    final type = command["type"];
    if (command["historyScope"] != scope ||
        (type != "cloud.preview" && command["confirmed"] != true)) {
      throw HistoryFailure.inactive;
    }
    final response = <String, Object?>{"scope": scope};
    try {
      switch (type) {
        case "cloud.preview":
          break;
        case "cloud.discard":
          await journal.clear();
        case "cloud.trust":
          try {
            final account = await open();
            _check();
            response["trusted"] = await account.inClique();
          } finally {
            await release();
          }
        case "cloud.next":
          final section = await _next();
          if (section != null) {
            final reader = HistoryReader(
              scope: scope,
              isCurrent: isCurrent,
              journal: journal,
              open: open,
              release: release,
            );
            try {
              await reader.readNext(section);
            } finally {
              await reader.close();
            }
          }
        case "cloud.apply":
          if (await _next() != null) throw HistoryFailure.inactive;
          _check();
          await _apply(command, response);
        default:
          throw HistoryFailure.inactive;
      }
      final section = await _next();
      response["complete"] = section == null;
      if (section != null) response["section"] = section.name;
      var skipped = 0;
      for (final key in HistorySection.values) {
        final excluded = await journal.skipped(key);
        response[key.name] = await journal.count(key) - excluded;
        skipped += excluded;
      }
      response["skipped"] = skipped;
      _check();
      return response;
    } on HistoryFailure {
      rethrow;
    } on Object {
      throw HistoryFailure.unavailable;
    }
  }

  Future<HistorySection?> _next() async {
    for (final section in HistorySection.values) {
      _check();
      if ((await journal.load(scope, section))?.complete != true)
        return section;
    }
    return null;
  }

  Future<void> _apply(Json command, Json result) async {
    const messages = HistorySection.messages;
    final total = await journal.count(messages);
    final offset = command["offset"];
    final own = handles().toSet();
    final sender = command["sender"] ?? (own.length == 1 ? own.single : null);
    if (offset is! int ||
        offset < 0 ||
        offset > total ||
        sender is! String ||
        !own.contains(sender) ||
        !_valid(sender)) {
      throw HistoryFailure.inactive;
    }
    var next = offset;
    var rejected = 0;
    final rows = <Json>[];
    var budget = 256 * 1024;
    await for (final record in journal.records(messages, offset: offset)) {
      _check();
      if (record["outcome"] == "record") {
        final row = _project(record["fields"] as Json, sender, own);
        if (row != null) {
          budget -= utf8.encode(jsonEncode(row)).length;
          if (budget < 0) break;
          rows.add(row);
        } else {
          rejected++;
        }
      }
      next++;
      if (next - offset >= 512) break;
    }
    if (next > total || (offset < total && next == offset)) {
      throw HistoryFailure.invalidPage;
    }
    if (own.length != handles().length || !own.containsAll(handles())) {
      throw HistoryFailure.inactive;
    }
    result["rows"] = rows;
    result["unresolved"] = rejected;
    if (next < total) result["nextOffset"] = next;
  }

  // Only project direct chats whose routing and message identities agree.
  // Unknown groups, reactions and unsupported records remain in staging.
  Json? _project(Json fields, String fallback, Set<String> own) {
    const prefix = "iMessage;-;";
    final chat = fields["chat"];
    final id = fields["guid"];
    final mine = fields["isFromMe"];
    final time = fields["dateCreated"];
    if (chat is! String ||
        !chat.startsWith(prefix) ||
        id is! String ||
        !_id.hasMatch(id.toLowerCase()) ||
        mine is! bool ||
        time is! int ||
        time <= 0 ||
        fields["associatedMessageType"] != null)
      return null;
    final address = chat.substring(prefix.length);
    final peer = address.startsWith("+") ? "tel:$address" : "mailto:$address";
    if (!_valid(peer) || own.any((h) => h.toLowerCase() == peer.toLowerCase()))
      return null;
    final actor = fields["sender"];
    final from = mine ? actor ?? fallback : actor;
    if (from is! String || (mine ? !own.contains(from) : from != peer))
      return null;
    final text = [
      for (final key in ["subject", "text"])
        if (fields[key] case final String value when value.trim().isNotEmpty)
          value,
      if (fields["hasAttachments"] == true) "[Attachment unavailable]",
    ].join("\n");
    if (text.isEmpty || text.length > 16384) return null;
    final reply = fields["threadOriginatorGuid"];
    return {
      "id": id.toLowerCase(),
      "sender": from,
      "recipient": mine ? peer : fallback,
      "mine": mine,
      "time": time,
      "text": text,
      "status": "historical",
      "actionable": false,
      "restored": true,
      if (reply is String && _id.hasMatch(reply.toLowerCase()))
        "replyTo": reply.toLowerCase(),
    };
  }
}
