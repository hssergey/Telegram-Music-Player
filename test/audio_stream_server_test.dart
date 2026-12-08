import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:telegram_music_player/models/track.dart';
import 'package:telegram_music_player/services/audio/audio_stream_server.dart';
import 'package:telegram_music_player/services/telegram/telegram_client.dart';

void main() {
  late Directory dir;
  late File file;
  late List<int> content;
  late AudioStreamServer server;
  late HttpClient client;
  late Uri url;

  const track = Track(
    chatId: -1001,
    messageId: 1,
    date: 1,
    fileId: 1,
    fileName: 'song.mp3',
    title: 'Song',
    performer: 'Artist',
    duration: Duration(minutes: 3),
    size: 300000,
    uniqueId: 'u-1',
  );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('tg_stream_test');
    content = List<int>.generate(300000, (index) => index % 251);
    file = File('${dir.path}/audio.mp3');
    await file.writeAsBytes(content);

    server = AudioStreamServer(
      prepare: (_) async => AudioStreamInfo(
        fileId: 1,
        path: file.path,
        totalSize: content.length,
        complete: true,
      ),
      read: (_, offset, count) async {
        final handle = await file.open();
        try {
          await handle.setPosition(offset);
          return await handle.read(count);
        } finally {
          await handle.close();
        }
      },
    );
    await server.start();
    url = await server.urlFor(track);
    client = HttpClient();
  });

  tearDown(() async {
    client.close(force: true);
    await server.dispose();
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  test('serves a byte range', () async {
    final request = await client.getUrl(url);
    request.headers.set(HttpHeaders.rangeHeader, 'bytes=100-199');
    final response = await request.close();

    expect(response.statusCode, HttpStatus.partialContent);
    expect(response.headers.contentLength, 100);
    expect(
      response.headers.value(HttpHeaders.contentRangeHeader),
      'bytes 100-199/300000',
    );
    expect(response.headers.contentType?.mimeType, 'audio/mpeg');

    final bytes = await response.fold<List<int>>(
      <int>[],
      (previous, chunk) => previous..addAll(chunk),
    );
    expect(bytes, content.sublist(100, 200));
  });

  test('serves a suffix range', () async {
    final request = await client.getUrl(url);
    request.headers.set(HttpHeaders.rangeHeader, 'bytes=-50');
    final response = await request.close();

    expect(response.statusCode, HttpStatus.partialContent);
    expect(response.headers.contentLength, 50);
    final bytes = await response.fold<List<int>>(
      <int>[],
      (previous, chunk) => previous..addAll(chunk),
    );
    expect(bytes, content.sublist(content.length - 50));
  });

  test('serves the whole file without a range header', () async {
    final request = await client.getUrl(url);
    final response = await request.close();

    expect(response.statusCode, HttpStatus.ok);
    expect(response.headers.contentLength, content.length);
    final bytes = await response.fold<List<int>>(
      <int>[],
      (previous, chunk) => previous..addAll(chunk),
    );
    expect(bytes.length, content.length);
    expect(bytes.sublist(0, 1024), content.sublist(0, 1024));
    expect(
      bytes.sublist(content.length - 1024),
      content.sublist(content.length - 1024),
    );
  });

  test('answers HEAD with headers and no body', () async {
    final request = await client.headUrl(url);
    final response = await request.close();

    expect(response.statusCode, HttpStatus.ok);
    expect(response.headers.contentLength, content.length);
    final bytes = await response.fold<Uint8List>(
      Uint8List(0),
      (previous, chunk) => previous,
    );
    expect(bytes, isEmpty);
  });

  test('returns 404 for an unknown token', () async {
    final bad = url.replace(path: '/audio/deadbeef');
    final request = await client.getUrl(bad);
    final response = await request.close();
    expect(response.statusCode, HttpStatus.notFound);
    await response.drain<void>();
  });

  test('returns 416 for a range beyond the file', () async {
    final request = await client.getUrl(url);
    request.headers.set(HttpHeaders.rangeHeader, 'bytes=400000-');
    final response = await request.close();
    expect(response.statusCode, HttpStatus.requestedRangeNotSatisfiable);
    await response.drain<void>();
  });
}
