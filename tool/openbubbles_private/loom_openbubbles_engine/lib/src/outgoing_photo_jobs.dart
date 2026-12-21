import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'media_jobs.dart';
import 'outgoing_media.dart';
import 'upstream/api/api.dart' as u;

typedef OpenBubblesPhotoChunkReader = Future<Object?> Function(int offset);

/// One bounded upload lane inside the existing original-engine owner. Durable
/// source bytes stay in the core; only a generated private working copy lives
/// here. Native upload must finish before this owner or its APS handle closes.
class OpenBubblesOutgoingPhotoJobs {
  OpenBubblesOutgoingPhotoJobs({
    required this.directory,
    required this.upload,
    this.saveAttachment,
  });

  final Directory directory;
  final OpenBubblesPhotoUpload upload;
  final Future<String> Function(u.Attachment attachment)? saveAttachment;
  Future<OpenBubblesUploadedPhoto>? _active;
  bool _released = false;

  Future<OpenBubblesUploadedPhoto> run(
    OpenBubblesOutgoingPhoto photo, {
    required OpenBubblesPhotoChunkReader readChunk,
    required bool Function() isCurrent,
  }) {
    if (_released || _active != null) {
      throw const OpenBubblesOutgoingPhotoException('photo_upload_unavailable');
    }
    late final Future<OpenBubblesUploadedPhoto> result;
    result = _run(photo, readChunk, () => !_released && isCurrent())
        .whenComplete(() {
      if (identical(_active, result)) _active = null;
    });
    return _active = result;
  }

  Future<OpenBubblesUploadedPhoto> _run(
    OpenBubblesOutgoingPhoto photo,
    OpenBubblesPhotoChunkReader readChunk,
    bool Function() isCurrent,
  ) async {
    void checkCurrent() {
      if (!isCurrent()) {
        throw const OpenBubblesOutgoingPhotoException('photo_upload_cancelled');
      }
    }

    checkCurrent();
    await directory.create(recursive: true);
    if (await FileSystemEntity.type(directory.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const OpenBubblesOutgoingPhotoException('photo_file_unavailable');
    }
    // A previous process may have been terminated during transfer. This
    // directory contains disposable generated upload copies only, never the
    // durable outbox. Exactly one job is admitted at a time.
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is Directory &&
          entity.path.split('/').last.startsWith('photo-')) {
        await entity.delete(recursive: true);
      }
    }
    checkCurrent();
    final temporary = await directory.createTemp('photo-');
    try {
      final file = File('${temporary.path}/source.${photo.extension}');
      final handle = await file.open(mode: FileMode.write);
      try {
        var offset = 0;
        while (offset < photo.length) {
          checkCurrent();
          final response = await readChunk(offset);
          checkCurrent();
          if (response is! Map ||
              response.length != 2 ||
              response['offset'] is! int ||
              response['offset'] != offset ||
              response['data'] is! String) {
            throw const OpenBubblesOutgoingPhotoException(
                'photo_chunk_invalid');
          }
          final encoded = response['data'] as String;
          if (encoded.length > ((openBubblesMediaChunk + 2) ~/ 3) * 4) {
            throw const OpenBubblesOutgoingPhotoException(
                'photo_chunk_invalid');
          }
          late final List<int> bytes;
          try {
            bytes = base64Decode(encoded);
          } on FormatException {
            throw const OpenBubblesOutgoingPhotoException(
                'photo_chunk_invalid');
          }
          final expected =
              (photo.length - offset).clamp(0, openBubblesMediaChunk);
          if (bytes.length != expected) {
            throw const OpenBubblesOutgoingPhotoException(
                'photo_chunk_invalid');
          }
          await handle.writeFrom(bytes);
          offset += bytes.length;
        }
        await handle.flush();
      } finally {
        await handle.close();
      }
      checkCurrent();
      return await uploadOriginalOpenBubblesPhoto(photo, file,
          upload: upload, saveAttachment: saveAttachment, isCurrent: isCurrent);
    } finally {
      await temporary.delete(recursive: true);
    }
  }

  void release() => _released = true;

  Future<void> close() async {
    release();
    try {
      await _active;
    } catch (_) {
      // The caller owns the operation failure. Teardown only joins its borrow.
    }
  }
}
