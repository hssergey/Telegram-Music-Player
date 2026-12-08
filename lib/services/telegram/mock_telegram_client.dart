import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../models/auth_state.dart';
import '../../models/chat.dart';
import '../../models/proxy_config.dart';
import '../../models/track.dart';
import 'telegram_client.dart';

/// Offline demo backend. Lets you explore the UI (and even hear sound) without
/// Telegram credentials or a built TDLib.
class MockTelegramClient implements TelegramClient {
  MockTelegramClient({required this.cacheDirectory});

  final String cacheDirectory;

  final StreamController<AuthState> _authController =
      StreamController<AuthState>.broadcast();
  final StreamController<TelegramConnection> _connectionController =
      StreamController<TelegramConnection>.broadcast();

  bool _initialized = false;
  final Map<int, List<Track>> _tracks = <int, List<Track>>{};

  static const List<TgChat> _chats = <TgChat>[
    TgChat(id: -1001001, title: 'Музыка в машину', kind: ChatKind.channel),
    TgChat(id: -1001002, title: 'Любимые треки', kind: ChatKind.private),
    TgChat(id: -1001003, title: 'Lo-Fi для работы', kind: ChatKind.group),
    TgChat(id: -1001004, title: 'Рок-классика', kind: ChatKind.channel),
  ];

  @override
  Stream<AuthState> get authStates => _authController.stream;

  @override
  Stream<TelegramConnection> get connectionStates =>
      _connectionController.stream;

  @override
  AuthState get authState => AuthState.ready;

  @override
  TelegramConnection get connectionState => TelegramConnection.ready;

  @override
  bool get isInitialized => _initialized;

  @override
  bool get isAuthorized => true;

  @override
  Future<void> initialize(TdlibConfig config) async {
    _initialized = true;
    _connectionController.add(TelegramConnection.ready);
  }

  @override
  Future<void> updateProxy(ProxyConfig proxy) async {}

  @override
  Future<void> submitPhoneNumber(String phoneNumber) async {
    throw const TelegramAuthException('Демо-режим не требует авторизации');
  }

  @override
  Future<void> submitCode(String code) async {
    throw const TelegramAuthException('Демо-режим не требует авторизации');
  }

  @override
  Future<void> submitPassword(String password) async {
    throw const TelegramAuthException('Демо-режим не требует авторизации');
  }

  @override
  Future<void> resendCode() async {
    throw const TelegramAuthException('Демо-режим не требует авторизации');
  }

  @override
  Future<List<TgChat>> loadChats() async => _chats;

  @override
  Future<List<Track>> scanChat(
    int chatId, {
    void Function(ScanProgress progress)? onProgress,
  }) async {
    final tracks = _tracksFor(chatId);
    const steps = 4;
    for (var step = 1; step <= steps; step++) {
      await Future<void>.delayed(const Duration(milliseconds: 140));
      onProgress?.call(
        ScanProgress(
          scannedMessages: step * 47,
          foundTracks: (tracks.length * step / steps).round(),
        ),
      );
    }
    _tracks[chatId] = tracks;
    return tracks;
  }

  @override
  Future<Track?> resolveTrack(Track track) async => track;

  @override
  Future<bool> isDownloaded(Track track) async {
    final file = File(_pathFor(track));
    return file.existsSync();
  }

  @override
  Future<String> downloadTrack(
    Track track, {
    DownloadProgress? onProgress,
    int priority = 32,
  }) async {
    final file = File(_pathFor(track));
    if (!file.existsSync()) {
      await file.parent.create(recursive: true);
      // Generate a tone of exactly the advertised length, so the playlist and
      // the player show the same duration.
      final seconds = track.duration.inSeconds.clamp(20, 300);
      await Isolate.run(
        () => _writeDemoWav(file.path, track.fileId % 12, seconds),
      );
    }
    const steps = 6;
    for (var step = 1; step <= steps; step++) {
      await Future<void>.delayed(const Duration(milliseconds: 70));
      onProgress?.call((track.size * step / steps).round(), track.size);
    }
    return file.path;
  }

  @override
  Future<void> cancelDownload(Track track) async {}

  @override
  bool get supportsAudioStreaming => false;

  @override
  Future<AudioStreamInfo> prepareAudioStream(Track track) async {
    throw UnsupportedError('Audio streaming is not supported');
  }

  @override
  Future<Uint8List> readAudioRange(Track track, int offset, int count) async {
    throw UnsupportedError('Audio streaming is not supported');
  }

  @override
  Future<void> deleteFile(int fileId) async {
    final file = File(p.join(cacheDirectory, 'demo_$fileId.wav'));
    if (await file.exists()) await file.delete();
  }

  @override
  Future<void> logOut() async {
    _authController.add(const AuthState(step: AuthStep.waitPhoneNumber));
  }

  @override
  Future<void> dispose() async {
    await _authController.close();
    await _connectionController.close();
  }

  String _pathFor(Track track) =>
      p.join(cacheDirectory, 'demo_${track.fileId}.wav');

  List<Track> _tracksFor(int chatId) {
    final index = _chats.indexWhere((chat) => chat.id == chatId);
    if (index < 0) return const <Track>[];
    final counts = <int>[18, 12, 24, 15];
    final count = counts[index];
    final known = _tracks[chatId];
    if (known != null) return known;

    return List<Track>.generate(count, (i) {
      final artist = _artists[(i + index * 5) % _artists.length];
      final title = _titles[(i * 3 + index * 7) % _titles.length];
      final messageId = 100000 + index * 1000 + i;
      final seconds = 150 + ((i * 17 + index * 29) % 130);
      return Track(
        chatId: chatId,
        messageId: messageId,
        date: 1690000000 + i * 86400,
        fileId: messageId,
        fileName: '$artist - $title.mp3',
        title: title,
        performer: artist,
        duration: Duration(seconds: seconds),
        size: 3 * 1024 * 1024 + i * 133400,
        uniqueId: 'demo-$messageId',
      );
    }, growable: false);
  }

  static const List<String> _artists = <String>[
    'Daft Punk',
    'Massive Attack',
    'Radiohead',
    'Nirvana',
    'The Weeknd',
    'Muse',
    'Portishead',
    'Air',
    'Bonobo',
    'Tame Impala',
    'Kendrick Lamar',
    'Billie Eilish',
    'Hans Zimmer',
    'Ludovico Einaudi',
    'Aphex Twin',
    'Moderat',
    'Khruangbin',
    'M83',
    'The xx',
    'Björk',
    'Nils Frahm',
    'Ólafur Arnalds',
    'Bicep',
    'Four Tet',
  ];

  static const List<String> _titles = <String>[
    'Midnight City',
    'Teardrop',
    'Karma Police',
    'Come as You Are',
    'Blinding Lights',
    'Starlight',
    'Roads',
    'La Femme d’Argent',
    'Kong',
    'The Less I Know the Better',
    'Alright',
    'Bad Guy',
    'Time',
    'Nuvole Bianche',
    'Xtal',
    'A New Error',
    'Friday Morning',
    'Outro',
    'Intro',
    'Jóga',
    'Says',
    'Near Light',
    'Glue',
    'Two Thousand and Seventeen',
  ];
}

void _writeDemoWav(String path, int seed, int seconds) {
  const sampleRate = 8000;
  final sampleCount = sampleRate * seconds;
  final dataSize = sampleCount * 2;
  final bytes = ByteData(44 + dataSize);

  void writeString(int offset, String value) {
    for (var i = 0; i < value.length; i++) {
      bytes.setUint8(offset + i, value.codeUnitAt(i));
    }
  }

  writeString(0, 'RIFF');
  bytes.setUint32(4, 36 + dataSize, Endian.little);
  writeString(8, 'WAVE');
  writeString(12, 'fmt ');
  bytes.setUint32(16, 16, Endian.little);
  bytes.setUint16(20, 1, Endian.little); // PCM
  bytes.setUint16(22, 1, Endian.little); // mono
  bytes.setUint32(24, sampleRate, Endian.little);
  bytes.setUint32(28, sampleRate * 2, Endian.little);
  bytes.setUint16(32, 2, Endian.little);
  bytes.setUint16(34, 16, Endian.little);
  writeString(36, 'data');
  bytes.setUint32(40, dataSize, Endian.little);

  const scale = <int>[0, 2, 4, 7, 9, 12];
  final root = 196.0 * math.pow(2, (seed % 12) / 12);

  for (var i = 0; i < sampleCount; i++) {
    final t = i / sampleRate;
    final note = scale[((t * 0.7).floor()) % scale.length];
    final frequency = root * math.pow(2, note / 12);
    var value =
        0.22 * math.sin(2 * math.pi * frequency * t) +
        0.10 * math.sin(2 * math.pi * frequency * 1.5 * t) +
        0.06 * math.sin(2 * math.pi * frequency * 2 * t);
    value *= 0.85 + 0.15 * math.sin(2 * math.pi * 0.2 * t);
    final fade = math
        .min(1.0, math.min(t / 1.5, (seconds - t) / 2.5))
        .clamp(0.0, 1.0);
    final sample = (value * fade * 32767).clamp(-32768.0, 32767.0).toInt();
    bytes.setInt16(44 + i * 2, sample, Endian.little);
  }

  File(path).writeAsBytesSync(bytes.buffer.asUint8List(), flush: true);
}
