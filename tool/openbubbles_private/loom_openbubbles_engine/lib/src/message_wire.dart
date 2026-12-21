/// Data-only OpenBubbles-owned v1 boundary. The current adapter consumes plain
/// values; it must not reconstruct the retired rustpush protocol implementation.
/// Never serialize a native handle or FRB SSE payload. The caller owns durable
/// ingress and must not release an engine event when this conversion fails.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'upstream/api/api.dart' as api;
import 'media_jobs.dart' show openBubblesMediaMime;

const bundledMessageVersion = 1;
const bundledMessageMaxBytes = 2 * 1024 * 1024;
const _maxText = 256 * 1024;
const _maxXml = 512 * 1024;

class MessageWireException implements Exception {
  final String reason;
  const MessageWireException(this.reason);
  @override
  String toString() => 'MessageWireException($reason)';
}

/// A richer source object cannot be discarded or replaced with an empty body.
/// The owner retains/retries this exact event until its codec is supported.
class UnsupportedMessageEncoding extends MessageWireException {
  final api.MessageInst source;
  final String kind;
  const UnsupportedMessageEncoding(this.source, this.kind)
      : super('unsupported_source_payload');
}

typedef SaveAttachment = FutureOr<String> Function(api.Attachment attachment);
typedef RestoreAttachment = FutureOr<api.Attachment> Function(String xml);
typedef SaveProfile = FutureOr<String> Function(
    api.ShareProfileMessage profile);
typedef RestoreProfile = FutureOr<api.ShareProfileMessage> Function(String xml);

class BundledMessageEncoder {
  final SaveAttachment _saveAttachment;
  final RestoreAttachment _restoreAttachment;
  final SaveProfile _saveProfile;
  final RestoreProfile _restoreProfile;

  BundledMessageEncoder({
    SaveAttachment? saveAttachment,
    RestoreAttachment? restoreAttachment,
    SaveProfile? saveProfile,
    RestoreProfile? restoreProfile,
  })  : _saveAttachment = saveAttachment ?? ((a) => api.saveAttachment(att: a)),
        _restoreAttachment =
            restoreAttachment ?? ((s) => api.restoreAttachment(data: s)),
        _saveProfile = saveProfile ?? ((p) => api.encodeProfileMessage(p: p)),
        _restoreProfile =
            restoreProfile ?? ((s) => api.decodeProfileMessage(s: s));

  Future<String> encode(api.MessageInst source) async {
    final c = source.conversation;
    _limit(source.target?.length ?? 0, 256);
    _limit(c?.participants.length ?? 0, 256);
    final certificate = source.certifiedContext;
    if (source.sender != null) {
      _string(source.sender!, 512);
    }
    for (final target in source.target ?? <api.MessageTarget>[]) {
      if (target case api.MessageTarget_Token(:final field0)) {
        _limit(field0.length, 32);
      }
    }
    if (certificate != null) {
      _u32(certificate.version);
      _limit(certificate.receipt.length, 64 * 1024);
      _limit(certificate.uuid.length, 16);
      _limit(certificate.token.length, 32);
    }
    final data = <String, Object?>{
      'version': bundledMessageVersion,
      'id': source.id,
      'sender': source.sender,
      'conversation': c == null
          ? null
          : {
              'participants': c.participants,
              'cvName': c.cvName,
              'senderGuid': c.senderGuid,
              'afterGuid': c.afterGuid,
            },
      'sentTimestamp': source.sentTimestamp,
      'target': source.target
          ?.map(
            (t) => switch (t) {
              api.MessageTarget_Token(:final field0) => {
                  'kind': 'token',
                  'value': field0.toList(),
                },
              api.MessageTarget_Uuid(:final field0) => {
                  'kind': 'uuid',
                  'value': field0,
                },
            },
          )
          .toList(),
      'sendDelivered': source.sendDelivered,
      'verificationFailed': source.verificationFailed,
      'certifiedContext': certificate == null
          ? null
          : {
              'version': certificate.version,
              'receipt': certificate.receipt.toList(),
              'sender': certificate.sender,
              'target': certificate.target,
              'uuid': certificate.uuid.toList(),
              'token': certificate.token.toList(),
            },
      'message': await _body(source),
    };
    _boundedData(data);
    final encoded = jsonEncode(data);
    _limit(utf8.encode(encoded).length, bundledMessageMaxBytes);
    return encoded;
  }

  Future<String?> _profile(api.ShareProfileMessage? p) async {
    if (p == null) return null;
    _limit(p.cloudKitDecryptionRecordKey.length, 64 * 1024);
    _string(p.cloudKitRecordKey, 4096);
    if (p.poster case final poster?) {
      _limit(poster.lowResWallpaperTag.length, 64 * 1024);
      _limit(poster.wallpaperTag.length, 64 * 1024);
      _limit(poster.messageTag.length, 64 * 1024);
    }
    return _string(await _saveProfile(p), _maxXml);
  }

  Future<Map<String, Object?>> _body(api.MessageInst source) async {
    switch (source.message) {
      case api.Message_Message(:final field0):
        // Preserve the actual message even when its optional preview contains
        // opaque native arrays. The typed, inspectable preview fields below are
        // explicitly partial; this is not a lossless Apple payload archive.
        final app = field0.app == null ? null : _app(field0.app!);
        final body = <String, Object?>{
          'kind': app == null ? 'normal' : 'unsupported_app',
          'parts': await _parts(field0.parts, source),
          'effect': field0.effect,
          'replyGuid': field0.replyGuid,
          'replyPart': field0.replyPart,
          'subject': field0.subject,
          'voice': field0.voice,
          'scheduled': field0.scheduled == null
              ? null
              : {
                  'ms': field0.scheduled!.ms,
                  'schedule': field0.scheduled!.schedule,
                },
          'embeddedProfileXml': await _profile(field0.embeddedProfile),
          if (field0.linkMeta != null)
            'linkMetadata': _linkMetadata(field0.linkMeta!),
          if (app != null) 'app': app,
        };
        if (field0.service
            case api.MessageType_SMS(
              :final isPhone,
              :final usingNumber,
              :final fromHandle,
            )) {
          // Preserve the complete data but quarantine: never route SMS as iMessage.
          body['kind'] = 'unsupported_sms';
          body['service'] = {
            'isPhone': isPhone,
            'usingNumber': usingNumber,
            'fromHandle': fromHandle,
          };
        }
        return body;
      case api.Message_React(:final field0):
        if (field0.reaction
            case api.ReactMessageType_React(
              :final reaction,
              :final enable,
            )) {
          return {
            'kind': 'reaction',
            'toUuid': field0.toUuid,
            'toPart': field0.toPart,
            'reaction': _reaction(reaction, source),
            'enable': enable,
            'toText': field0.toText,
            'embeddedProfileXml': await _profile(field0.embeddedProfile),
          };
        }
        throw UnsupportedMessageEncoding(source, 'reaction_extension');
      case api.Message_Edit(:final field0):
        return {
          'kind': 'edit',
          'toUuid': field0.tuuid,
          'part': field0.editPart,
          'parts': await _parts(field0.newParts, source),
        };
      case api.Message_Unsend(:final field0):
        return {
          'kind': 'unsend',
          'toUuid': field0.tuuid,
          'part': field0.editPart,
        };
      case api.Message_Delivered():
        return {'kind': 'delivered'};
      case api.Message_Read():
        return {'kind': 'read'};
      case api.Message_Typing(:final field0, :final field1):
        return field1 == null
            ? {'kind': 'typing', 'active': field0}
            : {
                'kind': 'unsupported_typing_app',
                'active': field0,
                'app': {
                  'bundleId': field1.bundleId,
                  'icon': field1.icon.toList(),
                },
              };
      case api.Message_RenameMessage(:final field0):
        return {'kind': 'rename', 'name': field0.newName};
      case api.Message_ChangeParticipants(:final field0):
        return {
          'kind': 'participants',
          'participants': field0.newParticipants,
          'groupVersion': field0.groupVersion,
        };
      case api.Message_Error(:final field0):
        return {
          'kind': 'error',
          'forUuid': field0.forUuid,
          'status': field0.status.toString(),
          'statusStr': field0.statusStr,
        };
      case api.Message_EnableSmsActivation(:final field0):
        return {'kind': 'enable_sms_activation', 'active': field0};
      case api.Message_SmsConfirmSent(:final field0):
        return {'kind': 'sms_confirm_sent', 'success': field0};
      case api.Message_MessageReadOnDevice():
        return {'kind': 'message_read_on_device'};
      case api.Message_MarkUnread():
        return {'kind': 'mark_unread'};
      case api.Message_PeerCacheInvalidate():
        return {'kind': 'peer_cache_invalidate'};
      case api.Message_Unschedule():
        return {'kind': 'unschedule'};
      case api.Message_NotifyAnyways():
        return {'kind': 'notify_anyways'};
      case api.Message_ShareProfile(:final field0):
        return {'kind': 'share_profile', 'xml': await _profile(field0)};
      case api.Message_UpdateProfile(:final field0):
        return {
          'kind': 'update_profile',
          'profileXml': await _profile(field0.profile),
          'shareContacts': field0.shareContacts,
        };
      case api.Message_UpdateProfileSharing(:final field0):
        return {
          'kind': 'update_profile_sharing',
          'sharedDismissed': _profileHandles(field0.sharedDismissed),
          'sharedAll': _profileHandles(field0.sharedAll),
          'version': field0.version,
        };
      case api.Message_IconChange(:final field0):
        return {
          'kind': 'icon_change',
          'file': field0.file == null ? null : _mmcs(field0.file!),
          'groupVersion': field0.groupVersion,
        };
      case api.Message_SetTranscriptBackground(:final field0):
        return {
          'kind': 'transcript_background',
          'background': _background(field0),
        };
      default:
        throw UnsupportedMessageEncoding(
          source,
          source.message.runtimeType.toString(),
        );
    }
  }

  Map<String, Object?> _linkMetadata(api.LinkMeta link) {
    final data = link.data;
    _limit(link.attachments.length, 128);
    final attachments = <String>[];
    for (final bytes in link.attachments) {
      _limit(bytes.length, _maxXml);
      attachments.add(base64Encode(bytes));
    }
    Map<String, Object?>? url(api.NSURL? value) => value == null
        ? null
        : {
            'base': _string(value.base, 4096),
            'relative': _string(value.relative, 4096),
          };
    Map<String, Object?>? substitute(
            api.RichLinkImageAttachmentSubstitute? value) =>
        value == null
            ? null
            : {
                'mimeType': _string(value.mimeType, 256),
                'index': _big(value.richLinkImageAttachmentSubstituteIndex),
              };
    return {
      // No exporter exists for LPLinkMetadata's images/icons NSArray owners or
      // arbitrary native keyed-archive fidelity. Never dereference/stringify
      // them or silently label the exposed fields as complete metadata.
      'metadataUnavailable': true,
      'version': data.version,
      'originalUrl': url(data.originalUrl),
      'url': url(data.url),
      'title': data.title == null ? null : _string(data.title!, _maxText),
      'summary': data.summary == null ? null : _string(data.summary!, _maxText),
      'image': substitute(data.image),
      'icon': substitute(data.icon),
      'imageMetadata': data.imageMetadata == null
          ? null
          : {
              'size': _string(data.imageMetadata!.size, 256),
              'url': url(data.imageMetadata!.url),
              'version': data.imageMetadata!.version,
            },
      'iconMetadata': data.iconMetadata == null
          ? null
          : {
              'url': url(data.iconMetadata!.url),
              'version': data.iconMetadata!.version,
            },
      'attachmentsBase64': attachments,
    };
  }

  // These complete value envelopes deliberately have unsupported kinds. Core
  // preserves them sealed for replay; encoding does not apply profile settings,
  // fetch media, run an extension, or acknowledge successful projection.
  List<String> _profileHandles(List<String> values) {
    _limit(values.length, 4096);
    return values.map((value) => _string(value, 512)).toList();
  }

  Map<String, Object?> _mmcs(api.MMCSFile file) => {
        'signature': _binary(file.signature, 64 * 1024),
        'object': _string(file.object, 4096),
        'url': _string(file.url, _maxText),
        'key': _binary(file.key, 64 * 1024),
        'size': file.size,
      };

  Map<String, Object?> _background(api.SetTranscriptBackgroundMessage value) =>
      switch (value) {
        api.SetTranscriptBackgroundMessage_Remove() => {
            'kind': 'remove',
            'aid': value.aid,
            'bid': _u64Decimal(value.bid),
            'chatId': _optStr(value.chatId, 4096),
            'remove': value.remove,
          },
        api.SetTranscriptBackgroundMessage_Set() => {
            'kind': 'set',
            'aid': value.aid,
            'bid': _u64Decimal(value.bid),
            'chatId': _optStr(value.chatId, 4096),
            'objectId': _string(value.objectId, 4096),
            'payloadVersion': value.payloadVersion,
            'backgroundId': _string(value.backgroundId, 4096),
            'url': _string(value.url, _maxText),
            'signature': _string(value.signature, _maxText),
            'key': _string(value.key, _maxText),
            'fileSize': _u64Decimal(value.fileSize),
          },
      };

  Map<String, Object?> _app(api.ExtensionApp app) => {
        'name': _string(app.name, _maxText),
        'appId': app.appId,
        'bundleId': _string(app.bundleId, 4096),
        'balloon': app.balloon == null ? null : _balloon(app.balloon!),
      };

  Map<String, Object?> _balloon(api.Balloon balloon) => {
        'url': _string(balloon.url, _maxText),
        'session': _optStr(balloon.session, 4096),
        'layout': switch (balloon.layout) {
          null => null,
          api.BalloonLayout_TemplateLayout layout => {
              'kind': 'template',
              'imageSubtitle': _string(layout.imageSubtitle, _maxText),
              'imageTitle': _string(layout.imageTitle, _maxText),
              'caption': _string(layout.caption, _maxText),
              'secondarySubcaption':
                  _string(layout.secondarySubcaption, _maxText),
              'tertiarySubcaption':
                  _string(layout.tertiarySubcaption, _maxText),
              'subcaption': _string(layout.subcaption, _maxText),
              'class': switch (layout.class_) {
                api.NSDictionaryClass.nsDictionary => 'NSDictionary',
                api.NSDictionaryClass.nsMutableDictionary =>
                  'NSMutableDictionary',
              },
            },
        },
        'ldText': _optStr(balloon.ldText, _maxText),
        'isLive': balloon.isLive,
        // Base64 keeps a bounded icon from becoming millions of JSON integers.
        'iconBase64':
            balloon.icon == null ? null : _binary(balloon.icon!, _maxXml),
      };

  Map<String, Object?> _reaction(api.Reaction r, api.MessageInst source) =>
      switch (r) {
        api.Reaction_Heart() => {'kind': 'heart'},
        api.Reaction_Like() => {'kind': 'like'},
        api.Reaction_Dislike() => {'kind': 'dislike'},
        api.Reaction_Laugh() => {'kind': 'laugh'},
        api.Reaction_Emphasize() => {'kind': 'emphasize'},
        api.Reaction_Question() => {'kind': 'question'},
        api.Reaction_Emoji(:final field0) => {
            'kind': 'emoji',
            'value': _string(field0, 128),
          },
        _ => throw UnsupportedMessageEncoding(source, 'reaction_sticker'),
      };

  Future<Map<String, Object?>> _attachment(api.Attachment attachment) async {
    // Read plain metadata before saveAttachment's generated encoder can move
    // original owners. Source names are display-only, never paths.
    final mime = openBubblesMediaMime(attachment.mime);
    final name = attachment.name;
    final iris = attachment.iris;
    final safeName = name.isNotEmpty &&
        utf8.encode(name).length <= 512 &&
        name.trim() == name &&
        name != '.' &&
        name != '..' &&
        !name.contains(RegExp(r'[/\\\x00-\x1f\x7f]'));
    return {
      'kind': 'attachment',
      'mime': mime,
      if (safeName) 'name': name,
      'iris': iris,
      'xml': _string(await _saveAttachment(attachment), _maxXml),
    };
  }

  Future<List<Map<String, Object?>>> _parts(
    api.MessageParts p,
    api.MessageInst source,
  ) async {
    _limit(p.field0.length, 128);
    final result = <Map<String, Object?>>[];
    for (final part in p.field0) {
      final content = switch (part.part_) {
        api.MessagePart_Text(:final field0, :final field1) => <String, Object?>{
            'kind': 'text',
            'text': _string(field0, _maxText),
            'format': _format(field1),
          },
        api.MessagePart_Attachment(:final field0) => await _attachment(field0),
        api.MessagePart_Mention(:final field0, :final field1) =>
          <String, Object?>{
            'kind': 'mention',
            'handle': field0,
            'text': _string(field1, _maxText),
          },
        api.MessagePart_Object(:final field0) => <String, Object?>{
            'kind': 'object',
            'value': _string(field0, _maxText),
          },
      };
      result.add({
        'index': part.idx,
        'extension': _extension(part.ext),
        'content': content,
      });
    }
    return result;
  }

  Map<String, Object?> _format(api.TextFormat f) => switch (f) {
        api.TextFormat_Flags(:final field0) => {
            'kind': 'flags',
            'bold': field0.bold,
            'italic': field0.italic,
            'underline': field0.underline,
            'strikethrough': field0.strikethrough,
          },
        api.TextFormat_Effect(:final field0) => {
            'kind': 'effect',
            'value': _effects[field0]!,
          },
      };
  Map<String, Object?>? _extension(api.PartExtension? e) => switch (e) {
        null => null,
        api.PartExtension_Sticker() => {
            'spw': e.msgWidth,
            'sro': e.rotation,
            'sai': _big(e.sai),
            'ssa': e.scale,
            'sir': e.update,
            'sli': _big(e.sli),
            'sxs': e.normalizedX,
            'sys': e.normalizedY,
            'spv': _big(e.version),
            'shash': e.hash,
            'safi': _big(e.safi),
            'stickerEffectType': e.effectType.toInt(),
            'sid': e.stickerId,
          },
      };

  /// Reconstructs the committed data. Production dispatch applies the original
  /// newMsg defaults for user messages and restores this durable UUID; receipt
  /// envelopes keep their original UUID/target. Descriptors use original helpers.
  Future<api.MessageInst> decodeOutgoing(String json) async {
    _limit(utf8.encode(json).length, bundledMessageMaxBytes);
    final root = _map(jsonDecode(json));
    _boundedData(root);
    _keys(root, const {
      'version',
      'id',
      'sender',
      'conversation',
      'sentTimestamp',
      'target',
      'sendDelivered',
      'verificationFailed',
      'certifiedContext',
      'message',
    });
    _check(root['version'] == bundledMessageVersion, 'unsupported_version');
    final c = root['conversation'] == null ? null : _map(root['conversation']);
    if (c != null) {
      _keys(c, const {'participants', 'cvName', 'senderGuid', 'afterGuid'});
    }
    final certificate = root['certifiedContext'] == null
        ? null
        : _map(root['certifiedContext']);
    if (certificate != null) {
      _keys(certificate, const {
        'version',
        'receipt',
        'sender',
        'target',
        'uuid',
        'token',
      });
    }
    final target = root['target'] == null
        ? null
        : _list(root['target'], 256).map((v) {
            final t = _map(v);
            _keys(t, const {'kind', 'value'});
            return switch (t['kind']) {
              'token' => api.MessageTarget.token(
                  _bytes(t['value'], 32, exact: true),
                ),
              'uuid' => api.MessageTarget.uuid(_uuid(t['value'])),
              _ => throw const MessageWireException('invalid_target'),
            };
          }).toList();
    final id = _uuid(root['id']);
    final cert = certificate == null
        ? null
        : api.CertifiedContext(
            // Original CertifiedContext uses u32, independently of our v1
            // envelope schema. Pass it unchanged to native certifyDelivery.
            version: _u32(certificate['version']),
            receipt: _bytes(certificate['receipt'], 64 * 1024),
            sender: _str(certificate['sender'], 512),
            target: _str(certificate['target'], 512),
            uuid: _bytes(certificate['uuid'], 16, exact: true),
            token: _bytes(certificate['token'], 32, exact: true),
          );
    if (cert != null) {
      _check(
        cert.sender == root['sender'],
        'invalid_certificate',
      );
      _check(
        cert.uuid.map((b) => b.toRadixString(16).padLeft(2, '0')).join() ==
            id.replaceAll('-', '').toLowerCase(),
        'certificate_uuid_mismatch',
      );
    }
    return api.MessageInst(
      id: id,
      sender: _optStr(root['sender'], 512),
      conversation: c == null
          ? null
          : api.ConversationData(
              participants: _list(
                c['participants'],
                256,
              ).map((v) => _str(v, 512)).toList(),
              cvName: _optStr(c['cvName'], 4096),
              senderGuid: _optStr(c['senderGuid'], 512),
              afterGuid: _optStr(c['afterGuid'], 512),
            ),
      message: await _decodeBody(_map(root['message'])),
      sentTimestamp: _int(root['sentTimestamp']),
      target: target,
      sendDelivered: _bool(root['sendDelivered']),
      verificationFailed: _bool(root['verificationFailed']),
      certifiedContext: cert,
    );
  }

  Future<api.ShareProfileMessage?> _decodeProfile(Object? value) async =>
      value == null ? null : _restoreProfile(_str(value, _maxXml));

  Future<api.Message> _decodeBody(Map<String, dynamic> b) async {
    switch (b['kind']) {
      case 'normal':
        _keys(b, const {
          'kind',
          'parts',
          'effect',
          'replyGuid',
          'replyPart',
          'subject',
          'voice',
          'scheduled',
          'embeddedProfileXml',
        });
        final s = b['scheduled'] == null ? null : _map(b['scheduled']);
        if (s != null) _keys(s, const {'ms', 'schedule'});
        return api.Message.message(
          api.NormalMessage(
            parts: await _decodeParts(b['parts']),
            service: const api.MessageType.iMessage(),
            effect: _optStr(b['effect'], 4096),
            replyGuid: b['replyGuid'] == null ? null : _uuid(b['replyGuid']),
            replyPart: _optStr(b['replyPart'], 128),
            subject: _optStr(b['subject'], _maxText),
            voice: _bool(b['voice']),
            scheduled: s == null
                ? null
                : api.ScheduleMode(
                    ms: _int(s['ms']),
                    schedule: _bool(s['schedule']),
                  ),
            embeddedProfile: await _decodeProfile(b['embeddedProfileXml']),
          ),
        );
      case 'reaction':
        _keys(b, const {
          'kind',
          'toUuid',
          'toPart',
          'reaction',
          'enable',
          'toText',
          'embeddedProfileXml',
        });
        final r = _map(b['reaction']);
        _keys(
          r,
          r['kind'] == 'emoji' ? const {'kind', 'value'} : const {'kind'},
        );
        final reaction = switch (r['kind']) {
          'heart' => const api.Reaction.heart(),
          'like' => const api.Reaction.like(),
          'dislike' => const api.Reaction.dislike(),
          'laugh' => const api.Reaction.laugh(),
          'emphasize' => const api.Reaction.emphasize(),
          'question' => const api.Reaction.question(),
          'emoji' => api.Reaction.emoji(_str(r['value'], 128)),
          _ => throw const MessageWireException('unsupported_reaction'),
        };
        return api.Message.react(
          api.ReactMessage(
            toUuid: _uuid(b['toUuid']),
            toPart: _part(b['toPart']),
            reaction: api.ReactMessageType.react(
              reaction: reaction,
              enable: _bool(b['enable']),
            ),
            toText: _str(b['toText'], _maxText),
            embeddedProfile: await _decodeProfile(b['embeddedProfileXml']),
          ),
        );
      case 'edit':
        _keys(b, const {'kind', 'toUuid', 'part', 'parts'});
        return api.Message.edit(
          api.EditMessage(
            tuuid: _uuid(b['toUuid']),
            editPart: _part(b['part'])!,
            newParts: await _decodeParts(b['parts']),
          ),
        );
      case 'unsend':
        _keys(b, const {'kind', 'toUuid', 'part'});
        return api.Message.unsend(
          api.UnsendMessage(
            tuuid: _uuid(b['toUuid']),
            editPart: _part(b['part'])!,
          ),
        );
      case 'delivered':
        _keys(b, const {'kind'});
        return const api.Message.delivered();
      case 'read':
        _keys(b, const {'kind'});
        return const api.Message.read();
      case 'typing':
        _keys(b, const {'kind', 'active'});
        return api.Message.typing(_bool(b['active']));
      case 'rename':
        _keys(b, const {'kind', 'name'});
        return api.Message.renameMessage(
          api.RenameMessage(newName: _str(b['name'], 4096)),
        );
      case 'participants':
        _keys(b, const {'kind', 'participants', 'groupVersion'});
        return api.Message.changeParticipants(
          api.ChangeParticipantMessage(
            newParticipants: _list(
              b['participants'],
              256,
            ).map((v) => _str(v, 512)).toList(),
            groupVersion: _int(b['groupVersion']),
          ),
        );
      default:
        throw const MessageWireException('unsupported_message');
    }
  }

  Future<api.MessageParts> _decodeParts(Object? value) async {
    final result = <api.IndexedMessagePart>[];
    for (final item in _list(value, 128)) {
      final p = _map(item);
      _keys(p, const {'index', 'extension', 'content'});
      final idx = _part(p['index']);
      final c = _map(p['content']);
      api.MessagePart content;
      switch (c['kind']) {
        case 'text':
          _keys(c, const {'kind', 'text', 'format'});
          final f = _map(c['format']);
          api.TextFormat format;
          if (f['kind'] == 'flags') {
            _keys(f, const {
              'kind',
              'bold',
              'italic',
              'underline',
              'strikethrough',
            });
            format = api.TextFormat.flags(
              api.TextFlags(
                bold: _bool(f['bold']),
                italic: _bool(f['italic']),
                underline: _bool(f['underline']),
                strikethrough: _bool(f['strikethrough']),
              ),
            );
          } else {
            _keys(f, const {'kind', 'value'});
            _check(
              f['kind'] == 'effect' && _effects.containsValue(f['value']),
              'invalid_text_effect',
            );
            format = api.TextFormat.effect(
              _effects.entries.firstWhere((e) => e.value == f['value']).key,
            );
          }
          content = api.MessagePart.text(_str(c['text'], _maxText), format);
        case 'attachment':
          _keys(c, const {'kind', 'xml', 'mime', 'name', 'iris'});
          if (c.containsKey('mime')) {
            final mime = _str(c['mime'], 255);
            _check(
                openBubblesMediaMime(mime) == mime, 'invalid_media_metadata');
          }
          if (c.containsKey('name')) _str(c['name'], 512);
          if (c.containsKey('iris')) _bool(c['iris']);
          // Optional display metadata never overrides original download data.
          content = api.MessagePart.attachment(
            await _restoreAttachment(_str(c['xml'], _maxXml)),
          );
        case 'mention':
          _keys(c, const {'kind', 'handle', 'text'});
          content = api.MessagePart.mention(
            _str(c['handle'], 512),
            _str(c['text'], _maxText),
          );
        case 'object':
          _keys(c, const {'kind', 'value'});
          content = api.MessagePart.object(_str(c['value'], _maxText));
        default:
          throw const MessageWireException('unsupported_part');
      }
      result.add(
        api.IndexedMessagePart(
          part_: content,
          idx: idx,
          ext: _decodeExtension(p['extension']),
        ),
      );
    }
    return api.MessageParts(field0: result);
  }

  api.PartExtension? _decodeExtension(Object? value) {
    if (value == null) return null;
    final e = _map(value);
    _keys(e, const {
      'spw',
      'sro',
      'sai',
      'ssa',
      'sir',
      'sli',
      'sxs',
      'sys',
      'spv',
      'shash',
      'safi',
      'stickerEffectType',
      'sid',
    });
    return api.PartExtension.sticker(
      msgWidth: _double(e['spw']),
      rotation: _double(e['sro']),
      sai: BigInt.from(_int(e['sai'])),
      scale: _double(e['ssa']),
      update: e['sir'] == null ? null : _bool(e['sir']),
      sli: BigInt.from(_int(e['sli'])),
      normalizedX: _double(e['sxs']),
      normalizedY: _double(e['sys']),
      version: BigInt.from(_int(e['spv'])),
      hash: _str(e['shash'], 4096),
      safi: BigInt.from(_int(e['safi'])),
      effectType: _signed(e['stickerEffectType']),
      stickerId: _str(e['sid'], 4096),
    );
  }
}

const _effects = <api.TextEffect, int>{
  api.TextEffect.big: 5,
  api.TextEffect.small: 11,
  api.TextEffect.shake: 9,
  api.TextEffect.nod: 8,
  api.TextEffect.explode: 12,
  api.TextEffect.ripple: 4,
  api.TextEffect.bloom: 6,
  api.TextEffect.jitter: 10,
};
void _check(bool ok, String reason) {
  if (!ok) throw MessageWireException(reason);
}

void _limit(int length, int max) => _check(length <= max, 'field_too_large');
String _string(String s, int max) {
  _limit(s.length, max);
  _limit(utf8.encode(s).length, max);
  return s;
}

String _str(Object? v, int max) {
  _check(v is String, 'invalid_string');
  return _string(v as String, max);
}

String? _optStr(Object? v, int max) => v == null ? null : _str(v, max);
bool _bool(Object? v) {
  _check(v is bool, 'invalid_boolean');
  return v as bool;
}

int _signed(Object? v) {
  _check(v is int, 'invalid_integer');
  return v as int;
}

int _int(Object? v) {
  final i = _signed(v);
  _check(i >= 0, 'invalid_integer');
  return i;
}

int _u32(Object? v) {
  final i = _int(v);
  _check(i <= 0xffffffff, 'invalid_integer');
  return i;
}

int _big(BigInt v) {
  _check(
    v >= BigInt.zero && v <= BigInt.from(0x7fffffffffffffff),
    'invalid_integer',
  );
  return v.toInt();
}

String _u64Decimal(BigInt value) {
  _check(value >= BigInt.zero && value <= (BigInt.one << 64) - BigInt.one,
      'invalid_integer');
  return value.toString();
}

String _binary(Uint8List value, int max) {
  _limit(value.length, max);
  return base64Encode(value);
}

int? _part(Object? v) {
  if (v == null) return null;
  final i = _int(v);
  _check(i <= 0xffffffff, 'invalid_part_index');
  return i;
}

double _double(Object? v) {
  _check(v is num && v.isFinite, 'invalid_number');
  return (v as num).toDouble();
}

List<dynamic> _list(Object? v, int max) {
  _check(v is List, 'invalid_list');
  _limit((v as List).length, max);
  return v;
}

Map<String, dynamic> _map(Object? v) {
  _check(v is Map<String, dynamic>, 'invalid_object');
  return v as Map<String, dynamic>;
}

void _keys(Map<String, dynamic> v, Set<String> allowed) =>
    _check(v.keys.every(allowed.contains), 'unknown_field');
Uint8List _bytes(Object? v, int max, {bool exact = false}) {
  final l = _list(v, max);
  _check(!exact || l.length == max, 'invalid_byte_count');
  return Uint8List.fromList(
    l.map((v) {
      final b = _int(v);
      _check(b <= 255, 'invalid_byte');
      return b;
    }).toList(),
  );
}

String _uuid(Object? v) {
  final s = _str(v, 36);
  _check(
    RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
        ).hasMatch(s) &&
        s != '00000000-0000-0000-0000-000000000000',
    'invalid_uuid',
  );
  return s;
}

void _boundedData(Object? root) {
  var budget = bundledMessageMaxBytes;
  void visit(Object? v, int depth) {
    _check(depth <= 32, 'too_deep');
    budget -= 8;
    _check(budget >= 0, 'envelope_too_large');
    if (v is String) {
      budget -= utf8.encode(v).length;
    } else if (v is List) {
      _limit(v.length, 64 * 1024);
      for (final item in v) {
        visit(item, depth + 1);
      }
    } else if (v is Map) {
      for (final e in v.entries) {
        visit(e.key, depth + 1);
        visit(e.value, depth + 1);
      }
    } else {
      _check(
        v == null || v is bool || v is int || (v is double && v.isFinite),
        'invalid_data',
      );
    }
    _check(budget >= 0, 'envelope_too_large');
  }

  visit(root, 0);
}
