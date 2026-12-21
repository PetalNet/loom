/// Original OpenBubbles cloud records -> inert, account-scoped history records.
///
/// This is not the live-message encoder. It creates no native events, receipts,
/// unread changes, sends, cloud writes, or opaque-handle serializations. The
/// caller owns paging and commits these values through Loom's history staging.
library;

import 'dart:convert';
import 'dart:collection';
import 'dart:typed_data';

import 'package:loom_openbubbles_frb/flutter_rust_bridge_for_generated.dart'
    show RustOpaqueInterface;

import 'upstream/api/api.dart' as u;

const cloudHistoryMaxRecordBytes = 256 * 1024;
const cloudHistoryMaxRejectedBytes = 64 * 1024;
const _maxIdentifierBytes = 512;
const _maxAttributedRuns = 4096;
const _appleEpochMillis = 978307200000;
const _fromMe = 1 << 2;
const _delivered = 1 << 12;
const _sent = 1 << 15;
const _system = (1 << 14) | (1 << 17);

/// A page with an invalid source identity must fail, rather than commit a made-up
/// identity and advance its checkpoint. Error strings never include source data.
class CloudHistoryWireException implements Exception {
  final String code;
  const CloudHistoryWireException(this.code);
  @override
  String toString() => 'CloudHistoryWireException($code)';
}

/// Injectable original codecs let tests exercise mapping without loading Apple
/// credentials or the native engine. The defaults call only the frozen ABI.
class OpenBubblesCloudHistoryCodecs {
  const OpenBubblesCloudHistoryCodecs();

  u.MessageProto message(u.GZipWrapperMessageProto value) =>
      u.decodeMessageproto(wrapped: value);
  u.MessageProto2 reply(u.GZipWrapperMessageProto2 value) =>
      u.decodeMessageproto2(wrapped: value);
  u.MessageProto4 extra(u.GZipWrapperMessageProto4 value) =>
      u.decodeMessageproto4(wrapped: value);
  u.AttachmentMeta attachment(u.GZipWrapperAttachmentMeta value) =>
      u.decodeAttachmentmeta(wrapped: value);
  int flags(u.MessageFlags value) => value.bits();
  u.MessageSummaryInfo summary(Uint8List value) =>
      u.decodeMessageInfo(data: value);

  /// Mirrors Message.decodeAttributedBody, retaining the known text/part fields.
  /// Counts are checked before iterating each native-decoded collection.
  List<CloudHistoryAttributedText> attributed(Uint8List value) {
    final values = u.nscoderDecode(data: value);
    final owned = HashSet<RustOpaqueInterface>.identity()..addAll(values);
    try {
      _count(values.length, 128);
      var totalRuns = 0;
      return values.map((value) {
        final decoded = u.NSAttributedString.decode(val: value);
        for (final range in decoded.ranges) {
          owned.addAll(range.$2.field0.values);
        }
        _string(decoded.text, cloudHistoryMaxRecordBytes);
        totalRuns += decoded.ranges.length;
        _count(totalRuns, _maxAttributedRuns);
        var offset = 0;
        return CloudHistoryAttributedText(
          decoded.text,
          decoded.ranges.map((range) {
            final length = range.$1;
            if (length < 0 || offset + length > decoded.text.length) {
              throw const CloudHistoryWireException('decode_failed');
            }
            final start = offset;
            offset += length;
            final attrs = range.$2.field0;
            int? number(String key) {
              final item = attrs[key];
              return item == null ? null : u.NSNumber.decode(val: item).field0;
            }

            String? string(String key) {
              final item = attrs[key];
              return item == null ? null : u.NSString.decode(val: item).field0;
            }

            return CloudHistoryAttributedRun(
              start: start,
              length: length,
              part: number('__kIMMessagePartAttributeName'),
              attachment: string('__kIMFileTransferGUIDAttributeName'),
              mention: string('__kIMMentionConfirmedMention'),
              audioTranscript: string('IMAudioTranscription'),
              textEffect: number('__kIMTextEffectAttributeName'),
              bold: number('__kIMTextBoldAttributeName') == 1,
              italic: number('__kIMTextItalicAttributeName') == 1,
              strikethrough: number('__kIMTextStrikethroughAttributeName') == 1,
              underline: number('__kIMTextUnderlineAttributeName') == 1,
            );
          }).toList(growable: false),
        );
      }).toList(growable: false);
    } finally {
      _disposeOriginalHandles(owned);
    }
  }
}

/// The mapper borrows fetched records. The page owner must release EVERY value,
/// including rejected records and records left over after an oversized page.
/// Original proto decoders/flags.bits use Auto_Ref (move:false) in the frozen ABI.
void disposeOpenBubblesCloudChat(u.CloudChat? value) {
  if (value == null) return;
  _disposeOriginalHandles([
    if (value.proto001 != null) value.proto001!,
    if (value.groupPhoto != null) value.groupPhoto!,
    if (value.properties?.lastModificationDate != null)
      value.properties!.lastModificationDate!,
  ]);
}

void disposeOpenBubblesCloudMessage(u.CloudMessage? value) {
  if (value == null) return;
  _disposeOriginalHandles([
    value.flags,
    value.msgProto,
    if (value.msgProto2 != null) value.msgProto2!,
    if (value.msgProto3 != null) value.msgProto3!,
    if (value.msgProto4 != null) value.msgProto4!,
    if (value.utm != null) value.utm!,
  ]);
}

void disposeOpenBubblesCloudAttachment(u.CloudAttachment? value) {
  if (value == null) return;
  _disposeOriginalHandles([value.cm, value.lqa]);
}

void _disposeOriginalHandles(Iterable<RustOpaqueInterface> values) {
  final distinct = HashSet<RustOpaqueInterface>.identity()..addAll(values);
  for (final value in distinct) {
    try {
      value.dispose();
    } catch (_) {
      // A failed/already-disposed wrapper must not strand the rest of the page
      // or replace its original processing error with private native details.
    }
  }
}

class CloudHistoryAttributedText {
  final String text;
  final List<CloudHistoryAttributedRun> runs;
  const CloudHistoryAttributedText(this.text, this.runs);
}

class CloudHistoryAttributedRun {
  final int start;
  final int length;
  final int? part;
  final String? attachment;
  final String? mention;
  final String? audioTranscript;
  final int? textEffect;
  final bool bold;
  final bool italic;
  final bool strikethrough;
  final bool underline;
  const CloudHistoryAttributedRun({
    required this.start,
    required this.length,
    this.part,
    this.attachment,
    this.mention,
    this.audioTranscript,
    this.textEffect,
    this.bold = false,
    this.italic = false,
    this.strikethrough = false,
    this.underline = false,
  });
}

class OpenBubblesCloudHistoryWire {
  final OpenBubblesCloudHistoryCodecs codecs;
  const OpenBubblesCloudHistoryWire({
    this.codecs = const OpenBubblesCloudHistoryCodecs(),
  });

  Map<String, Object?> chat(String sourceRecordId, u.CloudChat? source,
          {Uint8List? sourceBytes}) =>
      _record(sourceRecordId, source, sourceBytes, () {
        final c = source!;
        if (c.serviceName != 'iMessage' ||
            c.properties?.shouldForceToSms == true) {
          throw const CloudHistoryWireException('unsupported_type');
        }
        _count(c.participants.length, 256);
        if (c.participants.isEmpty) _missing();
        final participants = c.participants.map((p) => _handle(p.uri)).toList();
        final group = c.style == 43 || c.guid.startsWith('iMessage;+;');
        final String guid;
        final refs = <String>{};
        if (group) {
          for (final candidate in [c.groupId, c.guid, c.originalGroupId]) {
            final native = _groupId(candidate);
            if (native != null) refs.add(native);
          }
          if (refs.isEmpty) _missing();
          guid = refs.first;
        } else {
          if (c.style != 45) {
            throw const CloudHistoryWireException('unsupported_type');
          }
          // This is the same DM identifier emitted by original Message.toCloud.
          guid = _directChatId(c.chatIdentifier);
        }
        final aliases = <String>{guid};
        for (final alias in [c.guid, c.groupId, c.originalGroupId]) {
          if (alias.isEmpty) continue;
          if (group && _isDirectChatId(alias)) {
            // Conflicting DM/group source identity must not alias a group onto
            // an unrelated direct conversation.
            throw const CloudHistoryWireException('missing_identity');
          }
          if (_groupId(alias) != null || _isDirectChatId(alias)) {
            aliases.add(alias);
          }
        }
        _count(aliases.length, 4);
        if (c.displayName != null) _string(c.displayName!, 4096);
        return {
          'guid': guid,
          'style': group ? 43 : 45,
          'isRpSms': false,
          'participants': participants,
          'sourceAliases': aliases.toList(growable: false),
          if (group) 'guidRefs': refs.toList(growable: false),
          if (c.displayName != null) 'displayName': c.displayName,
        };
      });

  Map<String, Object?> attachment(
          String sourceRecordId, u.CloudAttachment? source,
          {Uint8List? sourceBytes}) =>
      _record(sourceRecordId, source, sourceBytes, () {
        final a = codecs.attachment(source!.cm);
        if (a.totalBytes < 0) {
          throw const CloudHistoryWireException('decode_failed');
        }
        for (final text in [a.mimeType, a.uti, a.transferName]) {
          if (text != null) _string(text, 512);
        }
        return {
          'guid': _attachmentGuid(a.guid),
          'cloudGuid': a.guid,
          'totalBytes': a.totalBytes,
          'isOutgoing': a.isOutgoing,
          'isSticker': a.isSticker,
          'hideAttachment': a.hideAttachment,
          if (a.mimeType != null) 'mimeType': a.mimeType,
          if (a.uti != null) 'uti': a.uti,
          if (a.transferName != null) 'transferName': a.transferName,
          // No local path, MMCS keys, opaque Asset, or claimed downloaded bytes.
          'metadata': {'cloud': sourceRecordId},
        };
      });

  Map<String, Object?> message(String sourceRecordId, u.CloudMessage? source,
          {Uint8List? sourceBytes}) =>
      _record(sourceRecordId, source, sourceBytes, () {
        final c = source!;
        if (c.service != 'iMessage' || (c.type != 1 && c.type != 2)) {
          throw const CloudHistoryWireException('unsupported_type');
        }
        _uuid(c.guid);
        _identifier(c.chatId);
        if (c.chatId.contains(';') &&
            !_isDirectChatId(c.chatId) &&
            !c.chatId.startsWith('iMessage;+;')) {
          throw const CloudHistoryWireException('unsupported_type');
        }
        final flags = codecs.flags(c.flags);
        if ((flags & _system) != 0) {
          throw const CloudHistoryWireException('unsupported_type');
        }
        final own = (flags & _fromMe) != 0;
        final created = appleNanosecondsToEpochMillis(c.time);
        final main = codecs.message(c.msgProto);
        final extra = c.msgProto4 == null ? null : codecs.extra(c.msgProto4!);
        if ((extra?.service != null && extra!.service != 'iMessage') ||
            (extra?.scheduleType ?? 0) != 0 ||
            (extra?.scheduleState ?? 0) != 0) {
          throw const CloudHistoryWireException('unsupported_type');
        }
        if (main.messageSummaryInfo case final summary?) {
          _count(summary.length, cloudHistoryMaxRecordBytes);
          final info = codecs.summary(summary);
          // The existing history projector cannot apply edits/retractions yet.
          // Never resurrect the original text as though it were current.
          if (info.rp.isNotEmpty || info.ec.isNotEmpty || info.ep.isNotEmpty) {
            throw const CloudHistoryWireException('unsupported_type');
          }
        }
        for (final text in [main.text, main.subject]) {
          if (text != null) _string(text, cloudHistoryMaxRecordBytes);
        }
        if (main.attributedBody != null) {
          _count(main.attributedBody!.length, cloudHistoryMaxRecordBytes);
        }
        final attributed = main.attributedBody == null
            ? const <CloudHistoryAttributedText>[]
            : codecs.attributed(main.attributedBody!);
        final bodies = _bodies(attributed);
        final attachmentGuids = <String>{};
        for (final body in bodies) {
          for (final run in body['runs']! as List<Map<String, Object?>>) {
            final attrs = run['attributes']! as Map<String, Object?>;
            if (attrs['attachmentGuid'] case final String guid) {
              attachmentGuids.add(guid);
            }
          }
        }
        _count(attachmentGuids.length, 128);
        final fields = <String, Object?>{
          'guid': c.guid,
          'chat': c.chatId.startsWith('iMessage;-;')
              ? _directChatId(c.chatId.substring('iMessage;-;'.length))
              : c.chatId,
          'isFromMe': own,
          'dateCreated': created,
          'itemType': 0,
          '_error': c.error,
          'hasAttachments': attachmentGuids.isNotEmpty,
          if (main.text != null && main.text!.isNotEmpty) 'text': main.text,
          if (main.subject != null) 'subject': main.subject,
          if (bodies.isNotEmpty) 'attributedBody': bodies,
          if (attachmentGuids.isNotEmpty)
            'attachments': [
              for (final guid in attachmentGuids) {'guid': guid}
            ],
        };
        // Original cloud records omit the sender on own messages. In that case
        // the scoped importer's verified own address is authoritative. Apple's
        // destinationCallerId is routing metadata, not proof of a sender.
        if (c.sender.isNotEmpty) {
          fields['handle'] = _handle(c.sender);
        } else if (!own) {
          _missing();
        }
        if (own && c.error == 0) {
          if ((flags & _delivered) != 0) fields['isDelivered'] = true;
          for (final entry in {
            'dateDelivered': main.dateDelivered,
            'dateRead': main.dateRead,
          }.entries) {
            final ns = entry.value;
            if (ns != null && ns > 0) {
              final value = appleNanosecondsToEpochMillis(ns);
              if (value >= created) fields[entry.key] = value;
            }
          }
          if ((flags & _sent) == 0 &&
              fields['isDelivered'] != true &&
              !fields.containsKey('dateDelivered') &&
              !fields.containsKey('dateRead')) {
            // Keep an original draft/unknown send as read-only history. The
            // projector's fixed unrecognized-state error prevents a false Sent.
            fields['_error'] = 'unconfirmed_original_send';
          }
        }
        if (c.msgProto2 != null) {
          final reply = codecs.reply(c.msgProto2!).reply;
          if (reply != null && reply.isNotEmpty) {
            _string(reply, 1024);
            final match = RegExp(r'^r:([0-9]+(?::[0-9]+)*):([A-Fa-f0-9-]{36})$')
                .firstMatch(reply);
            if (match == null) {
              throw const CloudHistoryWireException('decode_failed');
            }
            _uuid(match.group(2)!);
            fields['threadOriginatorGuid'] = match.group(2)!;
            fields['threadOriginatorPart'] = match.group(1)!;
          }
        }
        final reaction = main.associatedMessageType;
        if (reaction != null && reaction != 0) {
          final kind = _reaction(reaction);
          final target = main.associatedMessageGuid;
          if (target == null) _missing();
          final parsed = _reactionTarget(target);
          fields['associatedMessageType'] = kind;
          fields['associatedMessageGuid'] = parsed.$1;
          var part = parsed.$2;
          for (final body in attributed) {
            for (final run in body.runs) {
              if (run.start == main.associatedMessageRangeLocation &&
                  run.length == main.associatedMessageRangeLength &&
                  run.part != null) {
                if (part != null && part != run.part) {
                  throw const CloudHistoryWireException('decode_failed');
                }
                part = run.part;
              }
            }
          }
          if (part != null) fields['associatedMessagePart'] = part;
          if (kind == 'emoji' || kind == '-emoji') {
            final emoji = extra?.associatedMessageEmoji;
            if (emoji == null || emoji.isEmpty) _missing();
            _string(emoji, 128);
            if (_hasControl(emoji)) {
              throw const CloudHistoryWireException('decode_failed');
            }
            fields['associatedMessageEmoji'] = emoji;
          }
        } else if (c.type == 2) {
          throw const CloudHistoryWireException('unsupported_type');
        }
        // Effects/apps remain inert metadata. Their payload is not interpreted
        // here or misrepresented as a native event supported by Loom.
        for (final entry in {
          'expressiveSendStyleId': main.effect,
          'balloonBundleId': main.balloonBundleId,
        }.entries) {
          if (entry.value != null) {
            _string(entry.value!, 512);
            fields[entry.key] = entry.value;
          }
        }
        if (main.payloadData != null) {
          _count(main.payloadData!.length, cloudHistoryMaxRejectedBytes);
          fields['cloudPayloadBase64'] = base64Encode(main.payloadData!);
        }
        return fields;
      });
}

Map<String, Object?> _record(String id, Object? source, Uint8List? sourceBytes,
    Map<String, Object?> Function() convert) {
  _identifier(id); // No checkpoint can advance without a real cloud record ID.
  if (source == null) {
    return {
      'sourceRecordId': id,
      'outcome': {'kind': 'tombstone'}
    };
  }
  try {
    final result = <String, Object?>{
      'sourceRecordId': id,
      'outcome': {'kind': 'record', 'fields': convert()},
    };
    _count(utf8.encode(jsonEncode(result)).length, cloudHistoryMaxRecordBytes);
    return result;
  } catch (error) {
    final code = error is CloudHistoryWireException &&
            const {'missing_identity', 'unsupported_type'}.contains(error.code)
        ? error.code
        : 'decode_failed';
    final outcome = <String, Object?>{
      'kind': 'rejected',
      'code': code,
      // Preserve only complete bytes supplied by the original public codec;
      // never truncate an opaque record or stringify an exception/handle.
      'sourceBytes': sourceBytes != null &&
              sourceBytes.length <= cloudHistoryMaxRejectedBytes
          ? sourceBytes.toList(growable: false)
          : null,
    };
    final result = <String, Object?>{
      'sourceRecordId': id,
      'outcome': outcome,
    };
    if (utf8.encode(jsonEncode(result)).length > cloudHistoryMaxRecordBytes) {
      outcome['sourceBytes'] = null;
    }
    return result;
  }
}

/// Integer-only conversion avoids floating-point rounding and overflow during
/// multiplication. Zero is a valid creation epoch but means absent for receipts
/// (the receipt caller filters it). Negative/invalid native timestamps fail.
int appleNanosecondsToEpochMillis(int value) {
  if (value < 0) throw const CloudHistoryWireException('decode_failed');
  return value ~/ 1000000 + _appleEpochMillis;
}

List<Map<String, Object?>> _bodies(List<CloudHistoryAttributedText> values) {
  _count(values.length, 128);
  var runs = 0;
  return values.map((body) {
    _string(body.text, cloudHistoryMaxRecordBytes);
    runs += body.runs.length;
    _count(runs, _maxAttributedRuns);
    return <String, Object?>{
      'string': body.text,
      'runs': body.runs.map((run) {
        if (run.start < 0 ||
            run.length < 0 ||
            run.start > body.text.length ||
            run.length > body.text.length - run.start ||
            (run.part != null && (run.part! < 0 || run.part! > 65535))) {
          throw const CloudHistoryWireException('decode_failed');
        }
        for (final text in [run.mention, run.audioTranscript]) {
          if (text != null) _string(text, cloudHistoryMaxRecordBytes);
        }
        return <String, Object?>{
          'range': [run.start, run.length],
          'attributes': <String, Object?>{
            if (run.part != null) 'messagePart': run.part,
            if (run.attachment != null)
              'attachmentGuid': _attachmentGuid(run.attachment!),
            if (run.mention != null) 'mention': run.mention,
            if (run.audioTranscript != null)
              'audioTranscript': run.audioTranscript,
            if (run.textEffect != null) 'textEffect': run.textEffect,
            if (run.bold) 'bold': true,
            if (run.italic) 'italic': true,
            if (run.strikethrough) 'strikethrough': true,
            if (run.underline) 'underline': true,
          },
        };
      }).toList(growable: false),
    };
  }).toList(growable: false);
}

String _attachmentGuid(String value) {
  _identifier(value);
  if (!value.startsWith('at_')) return value;
  final match = RegExp(r'^at_([0-9]+)_([A-Fa-f0-9-]{36})$').firstMatch(value);
  if (match == null) _missing();
  _uuid(match.group(2)!);
  return '${match.group(2)}_${match.group(1)}';
}

(String, int?) _reactionTarget(String value) {
  _identifier(value);
  final match = RegExp(r'^p:([0-9]+)/([A-Fa-f0-9-]{36})$').firstMatch(value);
  if (match != null) {
    final part = int.tryParse(match.group(1)!);
    if (part == null || part > 65535) {
      throw const CloudHistoryWireException('decode_failed');
    }
    _uuid(match.group(2)!);
    return (match.group(2)!, part);
  }
  _uuid(value);
  return (value, null);
}

String _reaction(int type) {
  const kinds = [
    'love',
    'like',
    'dislike',
    'laugh',
    'emphasize',
    'question',
    'emoji'
  ];
  if (type >= 2000 && type < 2000 + kinds.length) return kinds[type - 2000];
  if (type >= 3000 && type < 3000 + kinds.length)
    return '-${kinds[type - 3000]}';
  // Sticker reactions cannot be turned into text tapbacks or regular messages.
  throw const CloudHistoryWireException('unsupported_type');
}

String? _groupId(String value) {
  final raw = value.startsWith('iMessage;+;')
      ? value.substring('iMessage;+;'.length)
      : value;
  if (_uuidPattern.hasMatch(raw) && raw != _nilUuid) return raw.toLowerCase();
  if (RegExp(r'^chat[A-Za-z0-9_-]{1,124}$').hasMatch(raw)) return raw;
  return null;
}

bool _isDirectChatId(String value) {
  if (!value.startsWith('iMessage;-;')) return false;
  try {
    _handle(value.substring('iMessage;-;'.length));
    _identifier(value);
    return true;
  } catch (_) {
    return false;
  }
}

String _directChatId(String address) {
  final normalized = _handle(address);
  final bare = normalized.startsWith('tel:')
      ? normalized.substring('tel:'.length)
      : normalized.substring('mailto:'.length);
  final guid = 'iMessage;-;$bare';
  _identifier(guid);
  return guid;
}

String _handle(String value) {
  _identifier(value);
  final raw = value.startsWith('tel:')
      ? value.substring(4)
      : value.startsWith('mailto:')
          ? value.substring(7)
          : value;
  if (!value.startsWith('mailto:') &&
      RegExp(r'^\+[0-9]{2,23}$').hasMatch(raw)) {
    final normalized = 'tel:$raw';
    _identifier(normalized);
    return normalized;
  }
  if (!value.startsWith('tel:') &&
      RegExp(r'^[^\s@;:]+@[^\s@;:]+$').hasMatch(raw)) {
    final normalized = 'mailto:${raw.toLowerCase()}';
    _identifier(normalized);
    return normalized;
  }
  _missing();
}

final _uuidPattern = RegExp(
    r'^[A-Fa-f0-9]{8}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{12}$');
const _nilUuid = '00000000-0000-0000-0000-000000000000';
void _uuid(String value) {
  if (!_uuidPattern.hasMatch(value) || value == _nilUuid) _missing();
}

Never _missing() => throw const CloudHistoryWireException('missing_identity');
bool _hasControl(String value) =>
    value.runes.any((r) => r < 32 || (r >= 127 && r <= 159));
void _identifier(String value) {
  _string(value, _maxIdentifierBytes);
  if (value.isEmpty || value.trim() != value || _hasControl(value)) _missing();
}

void _string(String value, int bytes) {
  _count(value.length, bytes);
  _count(utf8.encode(value).length, bytes);
}

void _count(int count, int max) {
  if (count > max) throw const CloudHistoryWireException('decode_failed');
}
