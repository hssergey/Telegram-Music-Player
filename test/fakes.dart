import 'dart:async';
import 'dart:typed_data';

import 'package:telegram_music_player/models/auth_state.dart';
import 'package:telegram_music_player/models/chat.dart';
import 'package:telegram_music_player/models/proxy_config.dart';
import 'package:telegram_music_player/models/track.dart';
import 'package:telegram_music_player/services/audio/audio_engine.dart';
import 'package:telegram_music_player/services/telegram/telegram_client.dart';

class FakeAudioEngine implements AudioEngine {
  final StreamController<Duration> _positions =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _durations =
      StreamController<Duration>.broadcast();
  final StreamController<bool> _playing = StreamController<bool>.broadcast();
  final StreamController<void> _completions =
      StreamController<void>.broadcast();
  final StreamController<String> _errors = StreamController<String>.broadcast();

  String? openedPath;
  Duration? openedAt;
  bool? openedAutoPlay;
  final List<String> openedPaths = <String>[];
  double? volume;
  Duration? seekedTo;
  Duration lastPosition = Duration.zero;

  @override
  Stream<Duration> get positions => _positions.stream;

  @override
  Stream<Duration> get durations => _durations.stream;

  @override
  Stream<bool> get playingStates => _playing.stream;

  @override
  Stream<void> get completions => _completions.stream;

  @override
  Stream<String> get errors => _errors.stream;

  @override
  Future<void> open(
    String path, {
    Duration startAt = Duration.zero,
    bool autoPlay = true,
  }) async {
    openedPath = path;
    openedAt = startAt;
    openedAutoPlay = autoPlay;
    openedPaths.add(path);
    if (autoPlay) _playing.add(true);
  }

  @override
  Future<void> play() async => _playing.add(true);

  @override
  Future<void> pause() async => _playing.add(false);

  @override
  Future<void> stop() async => _playing.add(false);

  @override
  Future<void> seek(Duration position) async {
    seekedTo = position;
    _positions.add(position);
  }

  @override
  Future<void> setVolume(double value) async => volume = value;

  @override
  Future<void> dispose() async {
    await _positions.close();
    await _durations.close();
    await _playing.close();
    await _completions.close();
    await _errors.close();
  }

  void emitPosition(Duration position) {
    lastPosition = position;
    _positions.add(position);
  }

  void emitDuration(Duration duration) => _durations.add(duration);

  void emitCompleted() => _completions.add(null);

  void emitError(String message) => _errors.add(message);
}

class FakeTelegramClient implements TelegramClient {
  FakeTelegramClient({
    required this.chats,
    Map<int, List<Track>>? tracks,
    this.requireAuthorization = false,
  }) : tracks = tracks ?? <int, List<Track>>{};

  final List<TgChat> chats;
  final Map<int, List<Track>> tracks;
  final bool requireAuthorization;

  final StreamController<AuthState> _authController =
      StreamController<AuthState>.broadcast();
  final StreamController<TelegramConnection> _connectionController =
      StreamController<TelegramConnection>.broadcast();

  AuthState _authState = AuthState.starting;
  final TelegramConnection _connectionState = TelegramConnection.ready;
  bool _initialized = false;
  bool authorized = false;

  TdlibConfig? lastConfig;
  final List<ProxyConfig> appliedProxies = <ProxyConfig>[];
  final List<String> submittedPhones = <String>[];
  final List<String> submittedCodes = <String>[];
  final List<String> submittedPasswords = <String>[];
  final List<int> scannedChats = <int>[];
  final List<int> downloadedMessageIds = <int>[];
  final List<Track> downloadedTracks = <Track>[];
  final List<int> deletedFileIds = <int>[];
  final Set<int> failDeleteFileIds = <int>{};
  final Map<int, Track> resolvedTracks = <int, Track>{};
  final List<int> resolvedMessageIds = <int>[];
  bool loggedOut = false;
  bool disposed = false;

  @override
  Stream<AuthState> get authStates => _authController.stream;

  @override
  Stream<TelegramConnection> get connectionStates =>
      _connectionController.stream;

  @override
  AuthState get authState => _authState;

  @override
  TelegramConnection get connectionState => _connectionState;

  @override
  bool get isInitialized => _initialized;

  @override
  bool get isAuthorized => authorized;

  @override
  Future<void> initialize(TdlibConfig config) async {
    lastConfig = config;
    _initialized = true;
    if (requireAuthorization) {
      _emit(const AuthState(step: AuthStep.waitPhoneNumber));
    } else {
      authorized = true;
      _emit(AuthState.ready);
    }
  }

  @override
  Future<void> updateProxy(ProxyConfig proxy) async {
    appliedProxies.add(proxy);
  }

  @override
  Future<void> submitPhoneNumber(String phoneNumber) async {
    submittedPhones.add(phoneNumber);
    _emit(const AuthState(step: AuthStep.waitCode, codeLength: 5));
  }

  @override
  Future<void> submitCode(String code) async {
    submittedCodes.add(code);
    authorized = true;
    _emit(AuthState.ready);
  }

  @override
  Future<void> submitPassword(String password) async {
    submittedPasswords.add(password);
    authorized = true;
    _emit(AuthState.ready);
  }

  @override
  Future<void> resendCode() async {}

  @override
  Future<List<TgChat>> loadChats() async => chats;

  @override
  Future<List<Track>> scanChat(
    int chatId, {
    void Function(ScanProgress progress)? onProgress,
  }) async {
    scannedChats.add(chatId);
    final tracks = this.tracks[chatId] ?? <Track>[];
    onProgress?.call(
      ScanProgress(
        scannedMessages: tracks.length * 2,
        foundTracks: tracks.length,
      ),
    );
    return tracks;
  }

  @override
  Future<Track?> resolveTrack(Track track) async {
    resolvedMessageIds.add(track.messageId);
    return resolvedTracks[track.messageId] ?? track;
  }

  @override
  Future<bool> isDownloaded(Track track) async => true;

  @override
  Future<String> downloadTrack(
    Track track, {
    DownloadProgress? onProgress,
    int priority = 32,
  }) async {
    downloadedMessageIds.add(track.messageId);
    downloadedTracks.add(track);
    onProgress?.call(track.size, track.size);
    return '/fake/${track.chatId}_${track.messageId}.mp3';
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
    deletedFileIds.add(fileId);
    if (failDeleteFileIds.contains(fileId)) {
      throw const TelegramAuthException('Not Found');
    }
  }

  @override
  Future<void> logOut() async {
    loggedOut = true;
    authorized = false;
    _emit(const AuthState(step: AuthStep.waitPhoneNumber));
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await _authController.close();
    await _connectionController.close();
  }

  void emitAuth(AuthState state) => _emit(state);

  void _emit(AuthState state) {
    _authState = state;
    if (!_authController.isClosed) _authController.add(state);
  }
}

Future<void> waitUntil(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 3),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('Condition was not met within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}
