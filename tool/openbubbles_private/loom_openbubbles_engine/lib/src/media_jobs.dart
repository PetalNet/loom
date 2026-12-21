import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'upstream/api/api.dart' as u;

const openBubblesMediaLimit = 16 * 1024 * 1024;
const openBubblesMediaChunk = 64 * 1024;
const openBubblesMediaMaxJobs = 2;
const openBubblesMediaLifetime = Duration(minutes: 5);

String openBubblesMediaMime(String value) {
  if (value.length > 255 ||
      !RegExp(r'^[a-zA-Z0-9!#$&^_.+-]+/[a-zA-Z0-9!#$&^_.+-]+$').hasMatch(value))
    return 'application/octet-stream';
  final mime = value.toLowerCase();
  return const {
    'image',
    'audio',
    'video',
    'application',
    'text',
    'font',
    'model'
  }.contains(mime.split('/').first)
      ? mime
      : 'application/octet-stream';
}

bool openBubblesMediaTicket(String value) =>
    RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
        .hasMatch(value) &&
    value != '00000000-0000-0000-0000-000000000000';

Map<String, Object?> openBubblesMediaReply(String ticket, String state,
        [Map<String, Object?> fields = const {}]) =>
    {'schema': 1, 'ticket': ticket, 'state': state, ...fields};

class OpenBubblesMediaException implements Exception {
  const OpenBubblesMediaException(this.code);
  final String code;
}

class OpenBubblesDownloadedMedia {
  const OpenBubblesDownloadedMedia(this.mime, this.length);
  final String mime;
  final int length;
}

typedef OpenBubblesMediaDownload = Future<OpenBubblesDownloadedMedia> Function(
    String xml, String path);
typedef OpenBubblesMediaDescriptor = Future<Object?> Function();

/// Original bindings are injected only for deterministic, network-free tests.
/// The production caller supplies downloadAttachment with its returned APS owner.
Future<OpenBubblesDownloadedMedia> downloadOriginalOpenBubblesAttachment(
  String xml,
  String path, {
  required Stream<u.TransferProgress> Function(u.Attachment, String) download,
  u.Attachment Function(String)? restore,
}) async {
  final attachment =
      (restore ?? ((xml) => u.restoreAttachment(data: xml)))(xml);
  final length = switch (attachment.aType) {
    u.AttachmentType_Inline(:final field0) => field0.length,
    u.AttachmentType_MMCS(:final field0) => field0.size,
  };
  if (length < 0 || length > openBubblesMediaLimit) {
    throw const OpenBubblesMediaException('media_too_large');
  }
  final mime = openBubblesMediaMime(attachment.mime);
  if (attachment.iris || mime == 'application/smil') {
    throw const OpenBubblesMediaException('media_invalid_descriptor');
  }
  // Native callbacks unwrap sink.add. Keep consuming even after logical release;
  // progress==total is not completion and cancelling the stream is not safe.
  await for (final _ in download(attachment, path)) {}
  return OpenBubblesDownloadedMedia(mime, length);
}

/// Ephemeral download owner. Native tasks are separate from worker commands and
/// remain joined after release/expiry. No outbox, plaintext cache or replay log.
class OpenBubblesMediaJobs {
  OpenBubblesMediaJobs({
    required Directory directory,
    required OpenBubblesMediaDownload download,
    DateTime Function()? now,
    Duration lifetime = openBubblesMediaLifetime,
  })  : _directory = directory,
        _download = download,
        _now = now ?? DateTime.now,
        _lifetime = lifetime {
    // Startup cleanup failure disables downloads, never message reception.
    unawaited(_prepare().catchError((Object _) {}));
  }

  final Directory _directory;
  final OpenBubblesMediaDownload _download;
  final DateTime Function() _now;
  final Duration _lifetime;
  final _jobs = <String, _MediaJob>{};
  final _digests = <String, _MediaJob>{};
  final _retired = <String, Map<String, Object?>>{};
  Future<void>? _prepared, _closing;
  bool _closed = false;

  Map<String, Object?> _failed(String ticket, String code) =>
      openBubblesMediaReply(ticket, 'failed', {'code': code});

  Future<Map<String, Object?>> request(String action, String ticket,
      {OpenBubblesMediaDescriptor? descriptor,
      bool Function()? isCurrent,
      int? offset}) async {
    if (!openBubblesMediaTicket(ticket)) {
      return _failed(ticket, 'media_invalid_request');
    }
    _expire();
    if (action == 'media_release') {
      final job = _jobs[ticket];
      if (job != null) _discard(job, released: true);
      _remember(ticket, openBubblesMediaReply(ticket, 'released'));
      return openBubblesMediaReply(ticket, 'released');
    }
    if (_closed || (isCurrent != null && !isCurrent())) {
      return _failed(ticket, 'media_unavailable');
    }
    if (action == 'media_start') {
      if (_retired.containsKey(ticket)) return _failed(ticket, 'media_expired');
      if (!_jobs.containsKey(ticket)) {
        if (_jobs.length >= openBubblesMediaMaxJobs) {
          return _failed(ticket, 'media_busy');
        }
        if (descriptor == null) return _failed(ticket, 'media_invalid_request');
        final job = _MediaJob(ticket, _now(), isCurrent ?? () => true);
        _jobs[ticket] = job;
        job.timer = Timer(_lifetime, () => _discard(job));
        // Reserve before yielding; return pending before descriptor or native IO.
        job.work = Future<void>(() => _run(job, descriptor));
      }
    }
    final job = _jobs[ticket];
    if (job == null)
      return _retired[ticket] ?? _failed(ticket, 'media_expired');
    if (!_current(job)) _discard(job);
    if (job.discarded) {
      return job.released
          ? openBubblesMediaReply(ticket, 'released')
          : _failed(ticket, job.error ?? 'media_expired');
    }
    if (action == 'media_chunk') {
      if (job.length == null) return _status(job);
      if (offset == null ||
          offset < 0 ||
          offset > job.length! ||
          (offset != job.length && offset % openBubblesMediaChunk != 0)) {
        return _failed(ticket, 'media_invalid_request');
      }
      return _chunk(job, offset);
    }
    if (action != 'media_start' && action != 'media_status') {
      return _failed(ticket, 'media_invalid_request');
    }
    return _status(job);
  }

  Map<String, Object?> _status(_MediaJob job) => job.length == null
      ? openBubblesMediaReply(job.ticket, 'pending')
      : openBubblesMediaReply(job.ticket, 'complete', {
          'length': job.length,
          'mime': job.mime,
          'sha256': job.fileDigest,
        });

  bool _current(_MediaJob job) {
    final age = _now().difference(job.started);
    return !_closed &&
        !job.discarded &&
        job.isCurrent() &&
        !age.isNegative &&
        age < _lifetime;
  }

  void _expire() {
    for (final job in _jobs.values.toList()) {
      if (!_current(job)) _discard(job);
    }
  }

  void _remember(String ticket, Map<String, Object?> reply) {
    _retired[ticket] = reply;
    while (_retired.length > 256) {
      _retired.remove(_retired.keys.first);
    }
  }

  void _discard(_MediaJob job, {bool released = false, String? error}) {
    job.discarded = true;
    job.released |= released;
    job.error ??= const {
      'media_unavailable',
      'media_invalid_descriptor',
      'media_too_large',
      'media_download_failed',
      'media_expired',
      'media_busy',
      'media_invalid_request'
    }.contains(error)
        ? error
        : error == null
            ? 'media_expired'
            : 'media_download_failed';
    job.timer?.cancel();
    _remember(
        job.ticket,
        job.released
            ? openBubblesMediaReply(job.ticket, 'released')
            : _failed(job.ticket, job.error!));
    unawaited(_clean(job));
  }

  Future<void> _prepare() => _prepared ??= () async {
        final type =
            await FileSystemEntity.type(_directory.path, followLinks: false);
        if (type != FileSystemEntityType.notFound &&
            type != FileSystemEntityType.directory) {
          throw const OpenBubblesMediaException('media_unavailable');
        }
        await _directory.create(recursive: true);
        // This dedicated subtree belongs only to this worker; startup removes crash
        // leftovers. Never follow a link out to account state or another job.
        await for (final entry in _directory.list(followLinks: false)) {
          await entry.delete(recursive: true);
        }
      }();

  Future<void> _run(
      _MediaJob job, OpenBubblesMediaDescriptor descriptor) async {
    try {
      final value = await descriptor();
      if (!_current(job)) return;
      if (value is! Map ||
          value.keys.any(
              (key) => !{'schema', 'ticket', 'xml', 'sha256'}.contains(key)) ||
          value['schema'] != 1 ||
          value['ticket'] != job.ticket ||
          value['xml'] is! String ||
          value['sha256'] is! String) {
        throw const OpenBubblesMediaException('media_invalid_descriptor');
      }
      final xml = value['xml'] as String;
      final encoded = utf8.encode(xml);
      final digest = sha256.convert(encoded).toString();
      if (encoded.isEmpty ||
          encoded.length > 512 * 1024 ||
          value['sha256'] != digest) {
        throw const OpenBubblesMediaException('media_invalid_descriptor');
      }
      if (_digests.containsKey(digest)) {
        throw const OpenBubblesMediaException('media_busy');
      }
      job.sourceDigest = digest;
      _digests[digest] = job;
      await _prepare();
      if (!_current(job)) return;
      job.directory = await _directory.createTemp('transfer-');
      final file = File('${job.directory!.path}/attachment');
      final result = await _download(xml, file.path);
      if (!_current(job)) return;
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file) {
        throw const OpenBubblesMediaException('media_download_failed');
      }
      final length = await file.length();
      if (length > openBubblesMediaLimit) {
        throw const OpenBubblesMediaException('media_too_large');
      }
      if (length != result.length) {
        throw const OpenBubblesMediaException('media_download_failed');
      }
      final fileDigest = await sha256.bind(file.openRead()).first;
      if (!_current(job)) return;
      job.fileDigest = fileDigest.toString();
      job.mime = openBubblesMediaMime(result.mime);
      job.length = length;
    } catch (error) {
      _discard(job,
          error: error is OpenBubblesMediaException
              ? error.code
              : 'media_download_failed');
    } finally {
      job.settled = true;
      if (!_current(job)) _discard(job);
      await _clean(job);
    }
  }

  Future<Map<String, Object?>> _chunk(_MediaJob job, int offset) async {
    job.readers++;
    RandomAccessFile? reader;
    try {
      final file = File('${job.directory!.path}/attachment');
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
              FileSystemEntityType.file ||
          await file.length() != job.length) throw const FormatException();
      reader = await file.open();
      await reader.setPosition(offset);
      final count = min(openBubblesMediaChunk, job.length! - offset);
      final bytes = await reader.read(count);
      if (bytes.length != count || !_current(job))
        throw const FormatException();
      return openBubblesMediaReply(
          job.ticket, 'chunk', {'offset': offset, 'data': base64Encode(bytes)});
    } catch (_) {
      _discard(job, error: 'media_download_failed');
      return _failed(job.ticket, job.error ?? 'media_download_failed');
    } finally {
      await reader?.close();
      job.readers--;
      await _clean(job);
    }
  }

  Future<void> _clean(_MediaJob job) async {
    if (!job.discarded || !job.settled || job.readers > 0) return;
    if (job.cleaning != null) return job.cleaning!;
    job.cleaning = () async {
      try {
        await job.directory?.delete(recursive: true);
      } catch (_) {
        // Retain the slot when cleanup fails: do not grow an unbounded private
        // plaintext directory. Startup retries cleanup before new downloads.
        return;
      }
      if (_digests[job.sourceDigest] == job) _digests.remove(job.sourceDigest);
      _jobs.remove(job.ticket);
    }();
    await job.cleaning;
  }

  void releaseAll() {
    _closed = true;
    for (final job in _jobs.values.toList()) {
      _discard(job, released: true);
    }
  }

  Future<void> close() => _closing ??= () async {
        releaseAll();
        try {
          await _prepared;
        } catch (_) {/* media already disabled */}
        await Future.wait(_jobs.values.map((j) => j.work).toList());
        await Future.wait(_jobs.values.map(_clean).toList());
      }();
}

class _MediaJob {
  _MediaJob(this.ticket, this.started, this.isCurrent);
  final String ticket;
  final DateTime started;
  final bool Function() isCurrent;
  late Future<void> work;
  Timer? timer;
  Directory? directory;
  String? sourceDigest, fileDigest, mime, error;
  int? length;
  int readers = 0;
  bool settled = false, discarded = false, released = false;
  Future<void>? cleaning;
}
