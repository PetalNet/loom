import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'media_jobs.dart';
import 'upstream/api/api.dart' as u;

const openBubblesPhotoCaptionLimit = 256 * 1024;
const openBubblesPhotoXmlLimit = 256 * 1024;
const _photoTypes = <String, (String, String)>{
  'image/jpeg': ('public.jpeg', 'jpg'),
  'image/png': ('public.png', 'png'),
  'image/gif': ('com.compuserve.gif', 'gif'),
  'image/webp': ('org.webmproject.webp', 'webp'),
  'image/heic': ('public.heic', 'heic'),
};

class OpenBubblesOutgoingPhotoException implements Exception {
  const OpenBubblesOutgoingPhotoException(this.code);
  final String code;
}

Never _invalid() =>
    throw const OpenBubblesOutgoingPhotoException('photo_invalid_metadata');

/// CANONICAL plain upload metadata, matching the core's durable photo record.
/// A filename is display metadata; paths and native owners never cross here.
class OpenBubblesOutgoingPhoto {
  static const _attachments = {
    ..._photoTypes,
    'audio/mp4': ('com.apple.m4a-audio', 'm4a'),
    'audio/mpeg': ('public.mp3', 'mp3'),
    'video/mp4': ('public.mpeg-4', 'mp4'),
    'video/quicktime': ('com.apple.quicktime-movie', 'mov'),
    'application/pdf': ('com.adobe.pdf', 'pdf'),
    'text/plain': ('public.plain-text', 'txt'),
    'application/octet-stream': ('public.data', 'bin'),
  };
  const OpenBubblesOutgoingPhoto._(this.operationId, this.mime, this.name,
      this.caption, this.length, this.sha256);

  factory OpenBubblesOutgoingPhoto.fromJson(Object? value,
      {bool allowFiles = false}) {
    if (value is! Map ||
        value.length != 7 ||
        value.keys.toSet().difference(const {
          'schema',
          'operationId',
          'mime',
          'name',
          'caption',
          'length',
          'sha256'
        }).isNotEmpty ||
        value['schema'] is! int ||
        value['schema'] != 1 ||
        value['operationId'] is! String ||
        value['mime'] is! String ||
        value['name'] is! String ||
        value['length'] is! int ||
        value['sha256'] is! String ||
        (value['caption'] != null && value['caption'] is! String)) {
      _invalid();
    }
    final id = value['operationId'] as String;
    final mime = value['mime'] as String;
    final name = value['name'] as String;
    final caption = value['caption'] as String?;
    final length = value['length'] as int;
    final digest = value['sha256'] as String;
    if (!openBubblesMediaTicket(id) ||
        !(allowFiles ? _attachments : _photoTypes).containsKey(mime) ||
        name.isEmpty ||
        name == '.' ||
        name == '..' ||
        name.contains(RegExp(r'[/\\\x00-\x1f\x7f-\x9f]')) ||
        utf8.encode(name).length > 255 ||
        (caption != null &&
            utf8.encode(caption).length > openBubblesPhotoCaptionLimit) ||
        length <= 0 ||
        length > openBubblesMediaLimit ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(digest)) {
      _invalid();
    }
    return OpenBubblesOutgoingPhoto._(id, mime, name, caption, length, digest);
  }

  final String operationId, mime, name, sha256;
  final String? caption;
  final int length;
  String get uti => _attachments[mime]!.$1;
  String get extension => _attachments[mime]!.$2;

  Map<String, Object?> toJson() => {
        'schema': 1,
        'operationId': operationId,
        'mime': mime,
        'name': name,
        'caption': caption,
        'length': length,
        'sha256': sha256,
      };
}

class OpenBubblesUploadedPhoto {
  const OpenBubblesUploadedPhoto(this.photo, this.attachmentXml);
  final OpenBubblesOutgoingPhoto photo;
  final String attachmentXml;
}

typedef OpenBubblesPhotoUpload = Stream<u.TransferProgress> Function(
    String path, String mime, String uti, String name);

/// Bind [upload] to original uploadAttachment using the runtime's returned live
/// APS owner. The caller owns an immutable private generated file, keeps it and
/// that owner alive until this future settles, and removes it in its finally.
/// Metadata never supplies a file path. No send or durable queue transition is
/// performed here: the core commits the returned XML before its normal outbox.
Future<OpenBubblesUploadedPhoto> uploadOriginalOpenBubblesPhoto(
  OpenBubblesOutgoingPhoto photo,
  File workerOwnedFile, {
  required OpenBubblesPhotoUpload upload,
  Future<String> Function(u.Attachment)? saveAttachment,
  bool Function()? isCurrent,
  void Function(int completed, int total)? onProgress,
}) async {
  bool current() => isCurrent?.call() ?? true;
  void requireCurrent() {
    if (!current()) {
      throw const OpenBubblesOutgoingPhotoException('photo_upload_cancelled');
    }
  }

  requireCurrent();
  await _verifyFile(photo, workerOwnedFile);
  requireCurrent();
  u.Attachment? terminal;
  Object? failure;
  final drained = Completer<void>();
  // Never use await-for here: an error or thrown progress callback would cancel
  // its subscription. The original native sink unwraps add/add_error, so logical
  // cancellation and validation failures must drain every event through close.
  upload(workerOwnedFile.path, photo.mime, photo.uti, photo.name).listen(
    (event) {
      try {
        requireCurrent();
        if (event.attachment case final attachment?) {
          if (terminal != null) {
            throw const OpenBubblesOutgoingPhotoException(
                'photo_upload_invalid');
          }
          terminal = attachment;
        } else {
          if (terminal != null || event.prog < 0 || event.total < event.prog) {
            throw const OpenBubblesOutgoingPhotoException(
                'photo_upload_invalid');
          }
          if (failure == null) onProgress?.call(event.prog, event.total);
        }
      } catch (error) {
        failure ??= error;
      }
    },
    onError: (Object error, StackTrace stack) {
      failure ??=
          const OpenBubblesOutgoingPhotoException('photo_upload_failed');
    },
    onDone: drained.complete,
    cancelOnError: false,
  );
  await drained.future;
  requireCurrent();
  if (failure != null) {
    if (failure is OpenBubblesOutgoingPhotoException) throw failure!;
    throw const OpenBubblesOutgoingPhotoException('photo_upload_failed');
  }
  final attachment = terminal;
  if (attachment == null ||
      attachment.iris ||
      attachment.mime != photo.mime ||
      attachment.name != photo.name ||
      attachment.utiType != photo.uti ||
      switch (attachment.aType) {
        u.AttachmentType_Inline() => true,
        u.AttachmentType_MMCS(:final field0) => field0.size != photo.length,
      }) {
    throw const OpenBubblesOutgoingPhotoException('photo_upload_invalid');
  }
  // Detect accidental staging mutation before committing an uploaded descriptor.
  await _verifyFile(photo, workerOwnedFile);
  requireCurrent();
  final xml = await (saveAttachment ??
      ((att) => u.saveAttachment(att: att)))(attachment);
  if (xml.isEmpty || utf8.encode(xml).length > openBubblesPhotoXmlLimit) {
    throw const OpenBubblesOutgoingPhotoException('photo_upload_invalid');
  }
  requireCurrent();
  return OpenBubblesUploadedPhoto(photo, xml);
}

Future<void> _verifyFile(OpenBubblesOutgoingPhoto photo, File file) async {
  if (await FileSystemEntity.type(file.path, followLinks: false) !=
      FileSystemEntityType.file) {
    throw const OpenBubblesOutgoingPhotoException('photo_file_unavailable');
  }
  final handle = await file.open();
  final digest = _DigestSink();
  final hashing = sha256.startChunkedConversion(digest);
  var length = 0;
  try {
    if (await handle.length() != photo.length) {
      throw const OpenBubblesOutgoingPhotoException('photo_file_changed');
    }
    while (true) {
      final chunk = await handle.read(openBubblesMediaChunk);
      if (chunk.isEmpty) break;
      length += chunk.length;
      if (length > photo.length || length > openBubblesMediaLimit) {
        throw const OpenBubblesOutgoingPhotoException('photo_file_changed');
      }
      hashing.add(chunk);
    }
    hashing.close();
    if (length != photo.length || digest.value?.toString() != photo.sha256) {
      throw const OpenBubblesOutgoingPhotoException('photo_file_changed');
    }
  } finally {
    await handle.close();
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
