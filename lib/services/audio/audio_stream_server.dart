import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../models/track.dart';
import '../telegram/telegram_client.dart';

typedef AudioStreamPrepare = Future<AudioStreamInfo> Function(Track track);
typedef AudioStreamRead =
    Future<Uint8List> Function(Track track, int offset, int count);

class _Session {
  _Session(this.track, this.info);

  final Track track;
  final AudioStreamInfo info;
}

class _ByteRange {
  const _ByteRange(this.start, this.end);

  final int start;
  final int end;
}

/// Serves a TDLib file over a loopback HTTP server with Range support.
///
/// media_kit/libmpv can start playing as soon as the first chunk is available,
/// while TDLib keeps downloading the rest. Seeking produces new HTTP Range
/// requests, which are served by continuing the download from the requested
/// position.
class AudioStreamServer {
  AudioStreamServer({required this.prepare, required this.read});

  final AudioStreamPrepare prepare;
  final AudioStreamRead read;

  static const int _chunkSize = 256 * 1024;

  HttpServer? _server;
  bool _closed = false;
  final Map<String, _Session> _sessions = <String, _Session>{};
  final Random _random = Random.secure();

  bool get isRunning => _server != null;
  int? get port => _server?.port;

  Future<void> start() async {
    if (_server != null) return;
    final server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
      shared: false,
    );
    _server = server;
    server.listen(
      _handle,
      onError: (Object error) {
        if (Platform.environment['TG_MUSIC_DEBUG'] == '1') {
          stderr.writeln('[stream] server error: $error');
        }
      },
    );
  }

  Future<Uri> urlFor(Track track) async {
    final server = _server;
    if (_closed || server == null) {
      throw StateError('Audio stream server is not running');
    }
    final info = await prepare(track);
    final token = _newToken();
    _sessions[token] = _Session(track, info);
    while (_sessions.length > 64) {
      _sessions.remove(_sessions.keys.first);
    }
    return Uri.parse('http://127.0.0.1:${server.port}/audio/$token');
  }

  Future<void> dispose() async {
    _closed = true;
    _sessions.clear();
    final server = _server;
    _server = null;
    if (server != null) {
      await server.close(force: true);
    }
  }

  String _newToken() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    return bytes.map((value) => value.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      final segments = request.uri.pathSegments;
      if (segments.length != 2 || segments[0] != 'audio') {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }
      final session = _sessions[segments[1]];
      if (session == null) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }

      final total = session.info.totalSize;
      final requested = _parseRange(
        request.headers.value(HttpHeaders.rangeHeader),
        total,
      );
      var start = requested?.start ?? 0;
      int? end = requested?.end ?? (total > 0 ? total - 1 : null);

      if (total > 0) {
        if (start >= total) {
          response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes */$total',
          );
          await response.close();
          return;
        }
        if (end != null && end >= total) end = total - 1;
        if (end != null && end < start) {
          response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          await response.close();
          return;
        }
      }

      response.headers.contentType = ContentType.parse(
        _mimeType(session.track.fileName),
      );
      response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      if (end != null) {
        response.headers.contentLength = end - start + 1;
      }

      if (requested != null && total > 0 && end != null) {
        response.statusCode = HttpStatus.partialContent;
        response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/$total',
        );
      } else {
        response.statusCode = HttpStatus.ok;
      }

      if (request.method == 'HEAD') {
        await response.close();
        return;
      }

      var position = start;
      while (end == null || position <= end) {
        final maxCount = end == null
            ? _chunkSize
            : min(_chunkSize, end - position + 1);
        if (maxCount <= 0) break;

        final bytes = await read(session.track, position, maxCount);
        if (bytes.isEmpty) break;

        final take = end == null
            ? bytes.length
            : min(bytes.length, end - position + 1);
        if (take <= 0) break;
        response.add(take == bytes.length ? bytes : bytes.sublist(0, take));
        position += take;
        await response.flush();
        if (take < maxCount) break;
      }
      await response.close();
    } catch (error) {
      if (Platform.environment['TG_MUSIC_DEBUG'] == '1') {
        stderr.writeln('[stream] request failed: $error');
      }
      try {
        await response.close();
      } catch (_) {
        // The client has already disconnected.
      }
    }
  }

  _ByteRange? _parseRange(String? header, int total) {
    if (header == null || !header.startsWith('bytes=')) return null;
    final specification = header.substring('bytes='.length).split(',').first;
    final parts = specification.split('-');
    if (parts.length != 2) return null;

    final rawStart = parts[0].trim();
    final rawEnd = parts[1].trim();
    if (rawStart.isEmpty) {
      // Suffix range: bytes=-N
      final suffix = int.tryParse(rawEnd);
      if (suffix == null || suffix <= 0 || total <= 0) return null;
      return _ByteRange(max(0, total - suffix), total - 1);
    }

    final start = int.tryParse(rawStart);
    if (start == null || start < 0) return null;
    if (total <= 0) return null;
    final end = rawEnd.isEmpty ? total - 1 : int.tryParse(rawEnd);
    if (end == null) return null;
    return _ByteRange(start, min(end, total - 1));
  }

  String _mimeType(String fileName) {
    switch (p.extension(fileName).toLowerCase()) {
      case '.mp3':
        return 'audio/mpeg';
      case '.m4a':
        return 'audio/mp4';
      case '.aac':
        return 'audio/aac';
      case '.flac':
        return 'audio/flac';
      case '.ogg':
      case '.oga':
      case '.opus':
        return 'audio/ogg';
      case '.wav':
        return 'audio/wav';
      case '.wma':
        return 'audio/x-ms-wma';
      case '.aiff':
      case '.aif':
        return 'audio/aiff';
      default:
        return 'application/octet-stream';
    }
  }
}
