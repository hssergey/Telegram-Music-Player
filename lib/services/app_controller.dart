import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/audio_cache_entry.dart';
import '../models/auth_state.dart';
import '../models/chat.dart';
import '../models/persisted_state.dart';
import '../models/playlist.dart';
import '../models/proxy_config.dart';
import '../models/track.dart';
import '../services/storage/app_store.dart';
import '../services/telegram/mock_telegram_client.dart';
import '../services/telegram/tdlib_client.dart';
import '../services/telegram/telegram_client.dart';
import 'audio/audio_engine.dart';
import 'audio/audio_stream_server.dart';
import 'audio/background_playback.dart';

enum AppPhase { booting, login, chatSelection, home }

class ScanStatus {
  const ScanStatus({
    required this.chatTitle,
    required this.index,
    required this.total,
    required this.scannedMessages,
    required this.foundTracks,
  });

  final String chatTitle;
  final int index;
  final int total;
  final int scannedMessages;
  final int foundTracks;
}

/// Central application state: authorization, chat scan results, playback and
/// persistence.
class AppController extends ChangeNotifier {
  AppController({
    required this.store,
    required TelegramClient Function() createTelegram,
    required AudioEngine audio,
  }) : _createTelegram = createTelegram,
       _audio = audio {
    _telegram = _createTelegram();
    _attachTelegram(_telegram);
    _attachAudio();
    _backgroundPlayback.initialize(
      onPlay: () async {
        if (!_playing) await togglePlayPause();
      },
      onPause: _pausePlayback,
      onToggle: togglePlayPause,
      onNext: () => next(),
      onPrevious: previous,
      onSeek: seek,
      onDuck: (ducked) {
        _duckFactor = ducked ? 0.2 : 1.0;
        unawaited(_audio.setVolume(_volume * _duckFactor));
      },
      onFocusPause: _handleFocusPause,
      onFocusResume: _handleFocusResume,
      onFocusLoss: _handleFocusLoss,
    );
  }

  final AppStore store;
  final TelegramClient Function() _createTelegram;
  final AudioEngine _audio;

  late TelegramClient _telegram;
  PersistedState _state = PersistedState();

  StreamSubscription<AuthState>? _authSubscription;
  StreamSubscription<TelegramConnection>? _connectionSubscription;
  StreamSubscription<Duration>? _positionSubscription;
  StreamSubscription<Duration>? _durationSubscription;
  StreamSubscription<bool>? _playingSubscription;
  StreamSubscription<void>? _completionSubscription;
  StreamSubscription<String>? _errorSubscription;

  AppPhase _phase = AppPhase.booting;
  AuthState _auth = AuthState.starting;
  TelegramConnection _connection = TelegramConnection.connecting;

  String? _error;
  bool _busy = false;
  bool _scanning = false;
  ScanStatus? _scanStatus;
  List<TgChat> _availableChats = const <TgChat>[];
  bool _tdlibAvailable = true;
  String? _tdlibError;
  bool _demoMode = false;

  String? _initializedApiId;
  String? _initializedApiHash;

  // Playback
  Track? _currentTrack;
  bool _playing = false;
  bool _loadingTrack = false;
  bool _audioLoaded = false;
  int? _loadedTrackMessageId;
  int? _loadedTrackChatId;
  double _volume = 0.85;
  int? _autoOpenPlaylistChatId;
  bool _advancing = false;
  final Set<int> _prefetching = <int>{};
  final BackgroundPlayback _backgroundPlayback = BackgroundPlayback();
  double _duckFactor = 1.0;
  bool _focusPaused = false;

  AudioStreamServer? _streamServer;
  Future<AudioStreamServer?>? _streamServerStarting;

  Timer? _positionSaver;
  Timer? _playbackSaveDebounce;
  bool _disposed = false;
  bool _handlingAuthorized = false;
  bool _debugRescanStarted = false;

  /// Downloaded audio that was not used for this long is removed from the
  /// cache automatically (TDLib will download it again when needed).
  static const Duration _audioCacheRetention = Duration(days: 7);

  Map<String, AudioCacheEntry> _audioCache = <String, AudioCacheEntry>{};
  Timer? _audioCacheCleanupTimer;
  Timer? _audioCacheSaveTimer;
  bool _audioCacheMaintenanceStarted = false;
  bool _audioCachePurgeRunning = false;

  final ValueNotifier<Duration> positionNotifier = ValueNotifier<Duration>(
    Duration.zero,
  );
  final ValueNotifier<Duration> durationNotifier = ValueNotifier<Duration>(
    Duration.zero,
  );
  final ValueNotifier<double> downloadProgressNotifier = ValueNotifier<double>(
    -1,
  );

  // ---------------------------------------------------------------------------
  // Getters
  // ---------------------------------------------------------------------------

  AppPhase get phase => _phase;
  AuthState get auth => _auth;
  TelegramConnection get connection => _connection;
  String? get error => _error;
  bool get busy => _busy;
  bool get scanning => _scanning;
  ScanStatus? get scanStatus => _scanStatus;
  List<TgChat> get availableChats => _availableChats;
  bool get tdlibAvailable => _tdlibAvailable;
  String? get tdlibError => _tdlibError;
  bool get isDemoMode => _demoMode;

  Set<int> get selectedChatIds => Set<int>.unmodifiable(_state.selectedChatIds);
  String get apiId => _state.apiId;
  String get apiHash => _state.apiHash;
  ProxyConfig get proxy => _state.proxy;

  Track? get currentTrack => _currentTrack;
  bool get isPlaying => _playing;
  bool get isLoadingTrack => _loadingTrack;
  bool get isPrefetchingNext => _prefetching.isNotEmpty;
  double get volume => _volume;
  bool get hasCurrentTrack => _currentTrack != null;
  String? get currentPlaylistTitle => _currentTrack == null
      ? null
      : _state.chatsById[_currentTrack!.chatId]?.title;

  List<Track> get currentPlaylistTracks {
    final track = _currentTrack;
    if (track == null) return const <Track>[];
    return _state.tracksByChat[track.chatId] ?? const <Track>[];
  }

  List<Playlist> get playlists {
    final result = <Playlist>[];
    for (final chatId in _state.selectedChatIds) {
      final chat = _state.chatsById[chatId];
      final tracks = _state.tracksByChat[chatId];
      if (chat == null || tracks == null) continue;
      result.add(
        Playlist(chat: chat, tracks: tracks, scannedAt: DateTime.now()),
      );
    }
    return result;
  }

  Playlist? playlistFor(int chatId) {
    final chat = _state.chatsById[chatId];
    final tracks = _state.tracksByChat[chatId];
    if (chat == null || tracks == null) return null;
    return Playlist(chat: chat, tracks: tracks, scannedAt: DateTime.now());
  }

  List<Track> tracksFor(int chatId) =>
      _state.tracksByChat[chatId] ?? const <Track>[];

  bool isCurrentTrack(Track track) =>
      _currentTrack?.chatId == track.chatId &&
      _currentTrack?.messageId == track.messageId;

  bool get showDownloadProgress => _loadingTrack;

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  Future<void> bootstrap() async {
    _state = await store.load();
    _audioCache = await store.loadAudioCache();
    _volume = _state.volume;
    _restorePersistedPlayback();
    await _audio.setVolume(_volume * _duckFactor);

    if (_state.demoMode) {
      await _startDemo(clearLibrary: false);
      return;
    }

    if (_state.apiId.trim().isNotEmpty && _state.apiHash.trim().isNotEmpty) {
      try {
        await _initializeTelegram();
      } catch (error) {
        _tdlibAvailable = error is! TdlibUnavailableException;
        _tdlibError = _describeError(error);
        _error = _tdlibError;
        _phase = AppPhase.login;
        notifyListeners();
      }
    } else {
      _phase = AppPhase.login;
      notifyListeners();
    }
  }

  void _restorePersistedPlayback() {
    final track = _state.lastTrack;
    _currentTrack = track;
    if (track != null) {
      positionNotifier.value = Duration(milliseconds: _state.lastPositionMs);
      durationNotifier.value = track.duration;
    }
    _autoOpenPlaylistChatId = _savedPlaylistToOpen();
  }

  /// Playlist to reopen on launch: the last one the user looked at, or the
  /// playlist of the saved track.
  int? _savedPlaylistToOpen() {
    final opened = _state.lastOpenedChatId;
    if (opened != null &&
        _state.selectedChatIds.contains(opened) &&
        _state.tracksByChat.containsKey(opened)) {
      return opened;
    }
    final chatId = _state.lastChatId;
    if (chatId != null &&
        _state.selectedChatIds.contains(chatId) &&
        _state.tracksByChat.containsKey(chatId)) {
      return chatId;
    }
    return null;
  }

  TdlibConfig _buildConfig() {
    final root = p.join(store.directory, 'tdlib');
    return TdlibConfig(
      apiId: _state.apiId,
      apiHash: _state.apiHash,
      databaseDirectory: p.join(root, 'database'),
      filesDirectory: p.join(root, 'files'),
      proxy: _state.proxy,
      deviceModel: '${Platform.operatingSystem} desktop',
      systemVersion: Platform.operatingSystemVersion,
    );
  }

  Future<void> _initializeTelegram() async {
    await _telegram.initialize(_buildConfig());
    _initializedApiId = _state.apiId;
    _initializedApiHash = _state.apiHash;
  }

  void _attachTelegram(TelegramClient client) {
    _auth = client.authState;
    _connection = client.connectionState;
    _authSubscription = client.authStates.listen(_onAuthState);
    _connectionSubscription = client.connectionStates.listen((state) {
      _connection = state;
      _notify();
    });
  }

  Future<void> _replaceTelegramClient() async {
    await _authSubscription?.cancel();
    await _connectionSubscription?.cancel();
    _authSubscription = null;
    _connectionSubscription = null;
    try {
      await _telegram.dispose();
    } catch (_) {
      // The old client is unusable anyway.
    }
    _telegram = _createTelegram();
    _attachTelegram(_telegram);
  }

  void _attachAudio() {
    _positionSubscription = _audio.positions.listen(_onPosition);
    _durationSubscription = _audio.durations.listen(_onDuration);
    _playingSubscription = _audio.playingStates.listen(_onPlayingChanged);
    _completionSubscription = _audio.completions.listen(_onCompleted);
    _errorSubscription = _audio.errors.listen(_onAudioError);
  }

  void _onAuthState(AuthState state) {
    _auth = state;
    switch (state.step) {
      case AuthStep.ready:
        unawaited(_handleAuthorized());
      case AuthStep.waitPhoneNumber:
      case AuthStep.waitCode:
      case AuthStep.waitPassword:
        if (_phase != AppPhase.login) _phase = AppPhase.login;
      case AuthStep.closed:
        _phase = AppPhase.login;
        if (state.error != null && state.error!.isNotEmpty) {
          _error = state.error;
        }
      case AuthStep.starting:
        break;
    }
    _notify();
  }

  Future<void> _handleAuthorized() async {
    if (_handlingAuthorized) return;
    _handlingAuthorized = true;
    _phase = AppPhase.booting;
    _error = null;
    _notify();
    try {
      final chats = await _telegram.loadChats();
      _availableChats = chats;
      for (final chat in chats) {
        _state.chatsById[chat.id] = chat;
      }

      final availableIds = chats.map((chat) => chat.id).toSet();
      _state.chatsById.removeWhere((id, _) => !availableIds.contains(id));
      final selected = _state.selectedChatIds
          .where(availableIds.contains)
          .toSet();
      _state.selectedChatIds
        ..clear()
        ..addAll(selected);
      _state.tracksByChat.removeWhere((id, _) => !selected.contains(id));

      if (selected.isEmpty) {
        _phase = AppPhase.chatSelection;
      } else {
        final allScanned = selected.every(
          (id) => _state.tracksByChat.containsKey(id),
        );
        if (allScanned) {
          _phase = AppPhase.home;
          _autoOpenPlaylistChatId = _savedPlaylistToOpen();
        } else {
          _phase = AppPhase.chatSelection;
        }
      }
      await _saveState();
    } catch (error) {
      _error = 'Не удалось загрузить чаты: ${_describeError(error)}';
      _phase = AppPhase.login;
    } finally {
      _handlingAuthorized = false;
      _notify();
      _startAudioCacheMaintenance();
      if (!_debugRescanStarted &&
          Platform.environment['TG_MUSIC_RESCAN'] == '1' &&
          _phase == AppPhase.home &&
          _state.selectedChatIds.isNotEmpty) {
        _debugRescanStarted = true;
        unawaited(refreshAllPlaylists());
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Authorization
  // ---------------------------------------------------------------------------

  Future<bool> connect({
    required String phone,
    required String apiId,
    required String apiHash,
    required ProxyConfig proxy,
  }) async {
    if (_busy) return false;
    _busy = true;
    _error = null;
    _notify();
    try {
      _state.apiId = apiId.trim();
      _state.apiHash = apiHash.trim();
      _state.proxy = proxy;
      await _saveState();

      final credentialsChanged =
          _initializedApiId != _state.apiId ||
          _initializedApiHash != _state.apiHash;
      final needsRecreate =
          _telegram.isInitialized &&
          (credentialsChanged || _auth.step == AuthStep.closed);

      if (needsRecreate) {
        await _replaceTelegramClient();
      }
      if (!_telegram.isInitialized) {
        await _initializeTelegram();
      } else {
        await _telegram.updateProxy(proxy);
      }

      await _waitUntilPhoneStage();
      if (_auth.step == AuthStep.ready) return true;

      await _telegram.submitPhoneNumber(phone);
      _error = null;
      return true;
    } catch (error) {
      _error = _describeError(error);
      if (error is TdlibUnavailableException) {
        _tdlibAvailable = false;
        _tdlibError = _error;
      }
      return false;
    } finally {
      _busy = false;
      _notify();
    }
  }

  Future<bool> submitCode(String code) async {
    if (_busy) return false;
    _busy = true;
    _error = null;
    _notify();
    try {
      await _telegram.submitCode(code);
      return true;
    } catch (error) {
      _error = _describeError(error);
      return false;
    } finally {
      _busy = false;
      _notify();
    }
  }

  Future<bool> resendCode() async {
    if (_busy) return false;
    _busy = true;
    _error = null;
    _notify();
    try {
      await _telegram.resendCode();
      return true;
    } catch (error) {
      _error = _describeError(error);
      return false;
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// Restarts the login flow (for example to change the phone number).
  Future<void> restartAuthorization() async {
    if (_busy) return;
    _busy = true;
    _notify();
    try {
      await _replaceTelegramClient();
      _initializedApiId = null;
      _initializedApiHash = null;
      _auth = AuthState.starting;
      _phase = AppPhase.login;
      _error = null;
    } catch (error) {
      _error = _describeError(error);
    } finally {
      _busy = false;
      _notify();
    }
  }

  Future<bool> submitPassword(String password) async {
    if (_busy) return false;
    _busy = true;
    _error = null;
    _notify();
    try {
      await _telegram.submitPassword(password);
      return true;
    } catch (error) {
      _error = _describeError(error);
      return false;
    } finally {
      _busy = false;
      _notify();
    }
  }

  Future<void> _waitUntilPhoneStage() async {
    final step = _auth.step;
    if (step == AuthStep.waitPhoneNumber || step == AuthStep.ready) return;
    if (step == AuthStep.closed) {
      throw TelegramAuthException(
        _auth.error ?? 'Не удалось подключиться к Telegram',
      );
    }

    final completer = Completer<void>();
    late final StreamSubscription<AuthState> subscription;
    subscription = _telegram.authStates.listen((state) {
      if (completer.isCompleted) return;
      if (state.step == AuthStep.waitPhoneNumber ||
          state.step == AuthStep.ready) {
        completer.complete();
      } else if (state.step == AuthStep.closed) {
        completer.completeError(
          TelegramAuthException(
            state.error ?? 'Не удалось подключиться к Telegram',
          ),
        );
      }
    });
    try {
      await completer.future.timeout(
        const Duration(seconds: 120),
        onTimeout: () => throw const TelegramAuthException(
          'Telegram не отвечает. Проверьте интернет и SOCKS5 прокси.',
        ),
      );
    } finally {
      await subscription.cancel();
    }
  }

  Future<void> logOut() async {
    if (_busy) return;
    _busy = true;
    _notify();
    try {
      await _stopPlayback();
      _currentTrack = null;
      _audioLoaded = false;
      _loadedTrackMessageId = null;
      _loadedTrackChatId = null;
      positionNotifier.value = Duration.zero;
      durationNotifier.value = Duration.zero;
      _focusPaused = false;
      unawaited(_backgroundPlayback.stop());

      if (_demoMode) {
        _demoMode = false;
        _state.demoMode = false;
        await _replaceTelegramClient();
      } else {
        await _telegram.logOut();
      }

      _state.forgetLibrary();
      await _saveState();
      await store.savePlayback(_state);
      // File ids are valid only for the current TDLib session.
      _audioCache.clear();
      await store.saveAudioCache(_audioCache);
      _availableChats = const <TgChat>[];
      _phase = AppPhase.login;
      _error = null;
    } catch (error) {
      _error = _describeError(error);
    } finally {
      _busy = false;
      _notify();
    }
  }

  Future<void> startDemo() async {
    _state.demoMode = true;
    await _saveState();
    await _startDemo(clearLibrary: false);
  }

  Future<void> _startDemo({required bool clearLibrary}) async {
    _demoMode = true;
    if (clearLibrary) {
      _state.forgetLibrary();
      _availableChats = const <TgChat>[];
    }

    await _authSubscription?.cancel();
    await _connectionSubscription?.cancel();
    try {
      await _telegram.dispose();
    } catch (_) {
      // Nothing to dispose.
    }
    _telegram = MockTelegramClient(
      cacheDirectory: p.join(store.directory, 'demo_audio'),
    );
    _attachTelegram(_telegram);
    await _telegram.initialize(_buildConfig());
    _availableChats = await _telegram.loadChats();
    for (final chat in _availableChats) {
      _state.chatsById[chat.id] = chat;
    }

    final selected = _state.selectedChatIds
        .where((id) => _state.chatsById.containsKey(id))
        .toSet();
    if (selected.isEmpty) {
      _phase = AppPhase.chatSelection;
    } else {
      _phase = AppPhase.home;
      _autoOpenPlaylistChatId = _savedPlaylistToOpen();
    }
    await _saveState();
    _notify();
  }

  Future<void> exitDemo() async {
    _demoMode = false;
    _state.demoMode = false;
    _state.forgetLibrary();
    await _saveState();
    _availableChats = const <TgChat>[];
    _currentTrack = null;
    await _replaceTelegramClient();
    _phase = AppPhase.login;
    _notify();
  }

  // ---------------------------------------------------------------------------
  // Chat selection and scanning
  // ---------------------------------------------------------------------------

  void cancelChatSelection() {
    if (_state.selectedChatIds.isEmpty) return;
    _phase = AppPhase.home;
    _notify();
  }

  Future<void> openChatSelection() async {
    _error = null;
    if (_availableChats.isEmpty) {
      try {
        _availableChats = await _telegram.loadChats();
        for (final chat in _availableChats) {
          _state.chatsById[chat.id] = chat;
        }
      } catch (error) {
        _error = _describeError(error);
      }
    }
    _phase = AppPhase.chatSelection;
    _notify();
  }

  Future<void> applyChatSelection(Set<int> chatIds) async {
    if (chatIds.isEmpty || _scanning) return;

    _error = null;
    _state.selectedChatIds = <int>{...chatIds};
    _state.tracksByChat.removeWhere((id, _) => !chatIds.contains(id));

    final playingChatId = _currentTrack?.chatId;
    if (playingChatId != null && !chatIds.contains(playingChatId)) {
      await _stopPlayback();
      _currentTrack = null;
      _audioLoaded = false;
      _loadedTrackMessageId = null;
      _loadedTrackChatId = null;
      positionNotifier.value = Duration.zero;
      durationNotifier.value = Duration.zero;
      _state.forgetPlayback();
    }
    for (final chat in _availableChats) {
      if (chatIds.contains(chat.id)) _state.chatsById[chat.id] = chat;
    }
    await _saveState();

    final toScan = chatIds
        .where((id) => !_state.tracksByChat.containsKey(id))
        .toList(growable: false);

    if (toScan.isNotEmpty) {
      _scanning = true;
      _notify();
      try {
        for (var index = 0; index < toScan.length; index++) {
          final chatId = toScan[index];
          final chat = _state.chatsById[chatId];
          _scanStatus = ScanStatus(
            chatTitle: chat?.title ?? 'Чат',
            index: index,
            total: toScan.length,
            scannedMessages: 0,
            foundTracks: 0,
          );
          _notify();

          final tracks = await _telegram.scanChat(
            chatId,
            onProgress: (progress) {
              _scanStatus = ScanStatus(
                chatTitle: chat?.title ?? 'Чат',
                index: index,
                total: toScan.length,
                scannedMessages: progress.scannedMessages,
                foundTracks: progress.foundTracks,
              );
              if (!_disposed) _notify();
            },
          );
          _state.tracksByChat[chatId] = tracks;
          await _saveState();
        }
      } catch (error) {
        _error = 'Сканирование не завершено: ${_describeError(error)}';
        _scanning = false;
        _scanStatus = null;
        _notify();
        return;
      } finally {
        _scanning = false;
        _scanStatus = null;
      }
    }

    _phase = AppPhase.home;
    _autoOpenPlaylistChatId = _savedPlaylistToOpen();
    _notify();
    unawaited(_saveState());
  }

  Future<void> refreshPlaylist(int chatId) async {
    if (_scanning) return;
    _scanning = true;
    final chat = _state.chatsById[chatId];
    _scanStatus = ScanStatus(
      chatTitle: chat?.title ?? 'Чат',
      index: 0,
      total: 1,
      scannedMessages: 0,
      foundTracks: 0,
    );
    _notify();
    try {
      final tracks = await _telegram.scanChat(
        chatId,
        onProgress: (progress) {
          _scanStatus = ScanStatus(
            chatTitle: chat?.title ?? 'Чат',
            index: 0,
            total: 1,
            scannedMessages: progress.scannedMessages,
            foundTracks: progress.foundTracks,
          );
          if (!_disposed) _notify();
        },
      );
      _state.tracksByChat[chatId] = tracks;
      await _saveState();

      final current = _currentTrack;
      if (current != null && current.chatId == chatId) {
        final match = tracks.where(
          (track) => track.messageId == current.messageId,
        );
        if (match.isNotEmpty) {
          _currentTrack = match.first;
        } else {
          await _stopPlayback();
          _currentTrack = null;
          _audioLoaded = false;
          _loadedTrackMessageId = null;
          _loadedTrackChatId = null;
          positionNotifier.value = Duration.zero;
          durationNotifier.value = Duration.zero;
          _state.forgetPlayback();
        }
      }
      _error = null;
    } catch (error) {
      _error = 'Не удалось обновить плейлист: ${_describeError(error)}';
    } finally {
      _scanning = false;
      _scanStatus = null;
      _notify();
    }
  }

  Future<void> refreshAllPlaylists() async {
    if (_scanning) return;
    for (final chatId in _state.selectedChatIds.toList(growable: false)) {
      await refreshPlaylist(chatId);
    }
  }

  /// Flushes playback state to disk (called when the window is closed or the
  /// app goes to the background).
  void saveNow() {
    _savePlaybackNow();
    unawaited(_saveState());
    unawaited(store.saveAudioCache(_audioCache));
  }

  int? takeAutoOpenPlaylistChatId() {
    final value = _autoOpenPlaylistChatId;
    _autoOpenPlaylistChatId = null;
    return value;
  }

  /// Remembers the playlist the user is currently viewing, so it can be
  /// reopened after a restart even if nothing is playing.
  void notePlaylistOpened(int chatId) {
    if (_state.lastOpenedChatId == chatId) return;
    _state.rememberOpenedPlaylist(chatId);
    _schedulePlaybackSave();
  }

  // ---------------------------------------------------------------------------
  // Playback
  // ---------------------------------------------------------------------------

  int get currentIndex {
    final track = _currentTrack;
    if (track == null) return -1;
    final tracks = _state.tracksByChat[track.chatId] ?? const <Track>[];
    return tracks.indexWhere((item) => item.messageId == track.messageId);
  }

  /// Re-reads the track's message to refresh file ids/references, and updates
  /// the cached playlist entry when the source has changed.
  Future<Track> _resolveTrackMetadata(Track track) async {
    try {
      final fresh = await _telegram.resolveTrack(track);
      if (fresh == null ||
          fresh.chatId != track.chatId ||
          fresh.messageId != track.messageId) {
        return track;
      }
      if (fresh.fileId != track.fileId ||
          fresh.uniqueId != track.uniqueId ||
          fresh.title != track.title ||
          fresh.performer != track.performer ||
          fresh.fileName != track.fileName ||
          fresh.size != track.size) {
        _replaceTrackMetadata(track, fresh);
      }
      return fresh;
    } catch (error) {
      if (Platform.environment['TG_MUSIC_DEBUG'] == '1') {
        stderr.writeln('[resolve] ${track.messageId}: $error');
      }
      return track;
    }
  }

  void _replaceTrackMetadata(Track oldTrack, Track fresh) {
    final tracks = _state.tracksByChat[oldTrack.chatId];
    if (tracks != null) {
      final index = tracks.indexWhere(
        (item) => item.messageId == oldTrack.messageId,
      );
      if (index >= 0) tracks[index] = fresh;
    }
    if (_currentTrack?.chatId == oldTrack.chatId &&
        _currentTrack?.messageId == oldTrack.messageId) {
      _currentTrack = fresh;
      if (fresh.duration > Duration.zero) {
        durationNotifier.value = fresh.duration;
      }
    }
    unawaited(_saveState());
    _notify();
  }

  Future<AudioStreamServer?> _ensureAudioStreamServer() async {
    if (!_telegram.supportsAudioStreaming) return null;
    final existing = _streamServer;
    if (existing != null) return existing;

    final starting = _streamServerStarting;
    if (starting != null) {
      try {
        return await starting;
      } catch (_) {
        return null;
      }
    }

    final future = () async {
      final server = AudioStreamServer(
        prepare: (track) => _telegram.prepareAudioStream(track),
        read: (track, offset, count) =>
            _telegram.readAudioRange(track, offset, count),
      );
      await server.start();
      return server;
    }();
    _streamServerStarting = future;
    try {
      final server = await future;
      _streamServer = server;
      return server;
    } catch (error) {
      if (Platform.environment['TG_MUSIC_DEBUG'] == '1') {
        stderr.writeln('[stream] failed to start server: $error');
      }
      return null;
    } finally {
      _streamServerStarting = null;
    }
  }

  Future<void> _openResolvedAudio(
    Track track, {
    Duration startAt = Duration.zero,
  }) async {
    final server = await _ensureAudioStreamServer();
    if (server != null) {
      try {
        final url = await server.urlFor(track);
        if (!_isSameTrack(track)) return;
        downloadProgressNotifier.value = -1;
        await _audio.open(url.toString(), startAt: startAt, autoPlay: true);
        _recordAudioCacheUse(track);
        return;
      } catch (error) {
        if (Platform.environment['TG_MUSIC_DEBUG'] == '1') {
          stderr.writeln('[stream] falling back to download: $error');
        }
      }
    }

    downloadProgressNotifier.value = track.size > 0 ? 0 : -1;
    final path = await _telegram.downloadTrack(
      track,
      onProgress: (downloaded, total) {
        if (!_isSameTrack(track)) return;
        downloadProgressNotifier.value = total > 0
            ? (downloaded / total).clamp(0.0, 1.0)
            : -1;
      },
    );
    if (!_isSameTrack(track)) return;
    _recordAudioCacheUse(track, path: path);
    downloadProgressNotifier.value = -1;
    await _audio.open(path, startAt: startAt, autoPlay: true);
  }

  Future<void> playTrack(Track track) async {
    final previous = _currentTrack;
    _focusPaused = false;
    _currentTrack = track;
    _audioLoaded = false;
    _loadedTrackMessageId = null;
    _loadedTrackChatId = null;
    _playing = false;
    _loadingTrack = true;
    positionNotifier.value = Duration.zero;
    durationNotifier.value = track.duration;
    downloadProgressNotifier.value = track.size > 0 ? 0 : -1;
    _state.rememberPlayback(chatId: track.chatId, messageId: track.messageId);
    _error = null;
    _notify();
    _syncBackgroundPlayback();
    unawaited(store.savePlayback(_state));

    if (previous != null && previous.messageId != track.messageId) {
      unawaited(_telegram.cancelDownload(previous));
    }

    try {
      final effectiveTrack = await _resolveTrackMetadata(track);
      if (!_isSameTrack(track)) return;
      _currentTrack = effectiveTrack;
      if (_prefetching.contains(effectiveTrack.messageId)) {
        // Streaming will take over this download; do not leave a second
        // completer waiting for it.
        await _telegram.cancelDownload(effectiveTrack);
      }
      await _openResolvedAudio(effectiveTrack);
      if (!_isSameTrack(track)) return;

      _audioLoaded = true;
      _loadedTrackMessageId = effectiveTrack.messageId;
      _loadedTrackChatId = effectiveTrack.chatId;
      _playing = true;
      _loadingTrack = false;
      _startPositionSaver();
      _syncBackgroundPlayback();
      _notify();
      unawaited(store.savePlayback(_state));
      _prefetchNext(effectiveTrack);
    } catch (error) {
      if (!_isSameTrack(track)) return;
      if (Platform.environment['TG_MUSIC_DEBUG'] == '1') {
        stderr.writeln('[play] ${track.messageId}: $error');
      }
      _loadingTrack = false;
      _playing = false;
      downloadProgressNotifier.value = -1;
      _error =
          'Не удалось воспроизвести «${track.displayTitle}»: '
          '${_describeError(error)}';
      _notify();
    }
  }

  Future<void> togglePlayPause() async {
    final track = _currentTrack;
    if (track == null || _loadingTrack) return;

    if (_playing) {
      await _pausePlayback();
      return;
    }

    _focusPaused = false;
    if (_audioLoaded &&
        _loadedTrackMessageId == track.messageId &&
        _loadedTrackChatId == track.chatId) {
      await _audio.play();
      _playing = true;
      _startPositionSaver();
      _syncBackgroundPlayback();
      _notify();
      return;
    }

    await _resumeCurrentTrack(track);
  }

  Future<void> _pausePlayback() async {
    if (!_playing) return;
    _focusPaused = false;
    _stopPositionSaver();
    await _audio.pause();
    _playing = false;
    _savePlaybackNow();
    _syncBackgroundPlayback();
    _notify();
  }

  Future<void> _handleFocusPause() async {
    if (!_playing) return;
    _focusPaused = true;
    _stopPositionSaver();
    await _audio.pause();
    _playing = false;
    _syncBackgroundPlayback();
    _notify();
  }

  Future<void> _handleFocusResume() async {
    if (!_focusPaused || _playing || _currentTrack == null) return;
    _focusPaused = false;
    if (!_audioLoaded) {
      await togglePlayPause();
      return;
    }
    await _audio.play();
    _playing = true;
    _startPositionSaver();
    _syncBackgroundPlayback();
    _notify();
  }

  Future<void> _handleFocusLoss() async {
    _focusPaused = false;
    if (!_playing) return;
    _stopPositionSaver();
    await _audio.pause();
    _playing = false;
    _syncBackgroundPlayback();
    _notify();
  }

  void _syncBackgroundPlayback() {
    if (!_backgroundPlayback.isSupported) return;
    final track = _currentTrack;
    if (track == null) {
      unawaited(_backgroundPlayback.stop());
      return;
    }
    final tracks = _state.tracksByChat[track.chatId] ?? const <Track>[];
    final index = tracks.indexWhere(
      (item) => item.messageId == track.messageId,
    );
    final duration = durationNotifier.value > Duration.zero
        ? durationNotifier.value
        : track.duration;
    unawaited(
      _backgroundPlayback.update(
        title: track.displayTitle,
        artist: track.displayPerformer,
        playing: _playing,
        position: positionNotifier.value,
        duration: duration,
        hasPrevious: index > 0,
        hasNext: index >= 0 && index + 1 < tracks.length,
      ),
    );
  }

  /// Starts a track that is already selected (restored after a restart or
  /// paused after an error) from the saved position.
  Future<void> _resumeCurrentTrack(Track track) async {
    final startAt = positionNotifier.value;
    _loadingTrack = true;
    downloadProgressNotifier.value = track.size > 0 ? 0 : -1;
    _notify();
    try {
      final effectiveTrack = await _resolveTrackMetadata(track);
      if (!_isSameTrack(track)) return;
      _currentTrack = effectiveTrack;
      await _openResolvedAudio(effectiveTrack, startAt: startAt);
      if (!_isSameTrack(track)) return;

      _audioLoaded = true;
      _loadedTrackMessageId = effectiveTrack.messageId;
      _loadedTrackChatId = effectiveTrack.chatId;
      _playing = true;
      _loadingTrack = false;
      _startPositionSaver();
      _syncBackgroundPlayback();
      _notify();
      _prefetchNext(effectiveTrack);
    } catch (error) {
      if (!_isSameTrack(track)) return;
      if (Platform.environment['TG_MUSIC_DEBUG'] == '1') {
        stderr.writeln('[resume] ${track.messageId}: $error');
      }
      _loadingTrack = false;
      _playing = false;
      downloadProgressNotifier.value = -1;
      _error =
          'Не удалось продолжить воспроизведение: ${_describeError(error)}';
      _notify();
    }
  }

  Future<void> next({bool auto = false}) async {
    final track = _currentTrack;
    if (track == null || _loadingTrack) return;
    final tracks = _state.tracksByChat[track.chatId] ?? const <Track>[];
    final index = tracks.indexWhere(
      (item) => item.messageId == track.messageId,
    );
    if (index < 0) return;

    if (index + 1 < tracks.length) {
      await playTrack(tracks[index + 1]);
    } else if (auto) {
      await _audio.pause();
      _playing = false;
      _stopPositionSaver();
      positionNotifier.value = durationNotifier.value;
      _savePlaybackNow();
      _syncBackgroundPlayback();
      _notify();
    }
  }

  Future<void> previous() async {
    final track = _currentTrack;
    if (track == null || _loadingTrack) return;
    if (positionNotifier.value > const Duration(seconds: 4)) {
      await seek(Duration.zero);
      return;
    }
    final tracks = _state.tracksByChat[track.chatId] ?? const <Track>[];
    final index = tracks.indexWhere(
      (item) => item.messageId == track.messageId,
    );
    if (index > 0) {
      await playTrack(tracks[index - 1]);
    } else {
      await seek(Duration.zero);
    }
  }

  Future<void> seek(Duration position) async {
    final duration = durationNotifier.value;
    var target = position;
    if (target < Duration.zero) target = Duration.zero;
    if (duration > Duration.zero && target > duration) target = duration;
    positionNotifier.value = target;
    _state.updatePosition(target.inMilliseconds);
    _savePlaybackNow();
    if (_audioLoaded) {
      await _audio.seek(target);
    }
    _syncBackgroundPlayback();
    _notify();
  }

  Future<void> setVolume(double value) async {
    _volume = value.clamp(0.0, 1.0);
    _state.volume = _volume;
    await _audio.setVolume(_volume * _duckFactor);
    _notify();
    _schedulePlaybackSave();
  }

  void _prefetchNext(Track current) {
    final tracks = _state.tracksByChat[current.chatId] ?? const <Track>[];
    final index = tracks.indexWhere(
      (item) => item.messageId == current.messageId,
    );
    if (index < 0 || index + 1 >= tracks.length) return;
    final nextTrack = tracks[index + 1];
    if (_prefetching.contains(nextTrack.messageId)) return;
    _prefetching.add(nextTrack.messageId);
    _notify();
    unawaited(() async {
      var effective = nextTrack;
      try {
        effective = await _resolveTrackMetadata(nextTrack);
        final path = await _telegram.downloadTrack(effective, priority: 16);
        _recordAudioCacheUse(effective, path: path);
      } catch (_) {
        // Prefetch is best-effort; playback will retry on demand.
      } finally {
        _prefetching.remove(nextTrack.messageId);
        if (!_disposed) _notify();
      }
    }());
  }

  void _onPosition(Duration position) {
    if (_disposed) return;
    var value = position;
    if (value < Duration.zero) value = Duration.zero;
    positionNotifier.value = value;
    _state.updatePosition(value.inMilliseconds);
  }

  void _onDuration(Duration duration) {
    if (_disposed) return;
    if (duration > Duration.zero && duration != durationNotifier.value) {
      durationNotifier.value = duration;
      _syncBackgroundPlayback();
    }
  }

  void _onPlayingChanged(bool playing) {
    if (_disposed || !_audioLoaded) return;
    _playing = playing;
    if (playing) {
      _startPositionSaver();
    } else {
      _stopPositionSaver();
      _savePlaybackNow();
    }
    _syncBackgroundPlayback();
    _notify();
  }

  void _onCompleted(void _) {
    if (_disposed || _advancing) return;
    _advancing = true;
    unawaited(
      next(auto: true).whenComplete(() {
        _advancing = false;
      }),
    );
  }

  void _onAudioError(String message) {
    if (_disposed) return;
    _playing = false;
    _loadingTrack = false;
    _error = 'Ошибка воспроизведения: $message';
    _stopPositionSaver();
    _syncBackgroundPlayback();
    _notify();
  }

  bool _isSameTrack(Track track) =>
      _currentTrack?.chatId == track.chatId &&
      _currentTrack?.messageId == track.messageId;

  void _startPositionSaver() {
    _positionSaver ??= Timer.periodic(const Duration(seconds: 5), (_) {
      _state.updatePosition(positionNotifier.value.inMilliseconds);
      unawaited(store.savePlayback(_state));
    });
  }

  void _stopPositionSaver() {
    _positionSaver?.cancel();
    _positionSaver = null;
  }

  void _savePlaybackNow() {
    _state.updatePosition(positionNotifier.value.inMilliseconds);
    unawaited(store.savePlayback(_state));
  }

  void _schedulePlaybackSave() {
    _playbackSaveDebounce?.cancel();
    _playbackSaveDebounce = Timer(const Duration(milliseconds: 600), () {
      _savePlaybackNow();
    });
  }

  Future<void> _stopPlayback() async {
    _stopPositionSaver();
    try {
      await _audio.stop();
    } catch (_) {
      // Ignore stop errors.
    }
    _playing = false;
  }

  // ---------------------------------------------------------------------------
  // Misc
  // ---------------------------------------------------------------------------

  String? consumeError() {
    final value = _error;
    return value;
  }

  void clearError() {
    if (_error == null) return;
    _error = null;
    _notify();
  }

  Future<void> reloadChats() async {
    if (_busy) return;
    _busy = true;
    _notify();
    try {
      _availableChats = await _telegram.loadChats();
      for (final chat in _availableChats) {
        _state.chatsById[chat.id] = chat;
      }
      await _saveState();
      _error = null;
    } catch (error) {
      _error = _describeError(error);
    } finally {
      _busy = false;
      _notify();
    }
  }

  // ---------------------------------------------------------------------------
  // Audio cache retention
  // ---------------------------------------------------------------------------

  void _startAudioCacheMaintenance() {
    if (_audioCacheMaintenanceStarted || _demoMode) return;
    _audioCacheMaintenanceStarted = true;
    unawaited(purgeExpiredAudioCache());
    _audioCacheCleanupTimer = Timer.periodic(
      const Duration(hours: 6),
      (_) => unawaited(purgeExpiredAudioCache()),
    );
  }

  String _audioCacheKey(Track track) =>
      track.uniqueId.isNotEmpty ? track.uniqueId : 'file:${track.fileId}';

  void _recordAudioCacheUse(Track track, {String? path}) {
    if (_disposed || _demoMode) return;
    final key = _audioCacheKey(track);
    final existing = _audioCache[key];
    var size = track.size > 0 ? track.size : existing?.size ?? 0;
    if (size <= 0 && path != null) {
      try {
        size = File(path).lengthSync();
      } catch (_) {
        // Size is only used for reporting; not critical.
      }
    }
    _audioCache[key] = AudioCacheEntry(
      key: key,
      fileId: track.fileId,
      chatId: track.chatId,
      messageId: track.messageId,
      uniqueId: track.uniqueId,
      lastUsedMs: DateTime.now().millisecondsSinceEpoch,
      size: size,
    );
    _audioCacheSaveTimer?.cancel();
    _audioCacheSaveTimer = Timer(const Duration(seconds: 1), () {
      if (!_disposed) unawaited(store.saveAudioCache(_audioCache));
    });
  }

  /// Removes downloaded audio files that have not been used for more than
  /// seven days. Returns the number of freed bytes (best effort).
  Future<int> purgeExpiredAudioCache({DateTime? now}) async {
    if (_disposed ||
        _demoMode ||
        _audioCache.isEmpty ||
        !_telegram.isInitialized ||
        _audioCachePurgeRunning) {
      return 0;
    }
    _audioCachePurgeRunning = true;
    var freedBytes = 0;
    try {
      final clock = now ?? DateTime.now();
      final activeMessageIds = <int>{
        if (_currentTrack != null) _currentTrack!.messageId,
        ..._prefetching,
      };
      final expired = _audioCache.values
          .where(
            (entry) =>
                (entry.messageId == null ||
                    !activeMessageIds.contains(entry.messageId)) &&
                entry.isExpired(clock, _audioCacheRetention),
          )
          .toList(growable: false);
      if (expired.isEmpty) return 0;

      var changed = false;
      for (final entry in expired) {
        final deleted = await _deleteCacheEntry(entry);
        if (deleted) {
          _audioCache.remove(entry.key);
          freedBytes += entry.size;
          changed = true;
        }
      }
      if (changed) {
        await store.saveAudioCache(_audioCache);
      }
      if (freedBytes > 0 && Platform.environment['TG_MUSIC_DEBUG'] == '1') {
        stderr.writeln('[cache] freed ${freedBytes ~/ 1024} KiB');
      }
    } finally {
      _audioCachePurgeRunning = false;
    }
    return freedBytes;
  }

  /// Deletes one cached file. TDLib file ids can change between restarts, so
  /// if the stored id is not accepted, the source message is re-read to obtain
  /// a fresh id.
  Future<bool> _deleteCacheEntry(AudioCacheEntry entry) async {
    try {
      await _telegram.deleteFile(entry.fileId);
      return true;
    } catch (_) {
      final chatId = entry.chatId;
      final messageId = entry.messageId;
      if (chatId == null || messageId == null) return false;

      try {
        final fresh = await _telegram.resolveTrack(
          Track(
            chatId: chatId,
            messageId: messageId,
            date: 0,
            fileId: entry.fileId,
            fileName: '',
            title: '',
            performer: '',
            duration: Duration.zero,
            size: entry.size,
            uniqueId: entry.uniqueId,
          ),
        );
        if (fresh == null) return false;
        await _telegram.deleteFile(fresh.fileId);
        return true;
      } catch (_) {
        // Keep the entry and retry on the next cleanup run.
        return false;
      }
    }
  }

  Future<void> _saveState() async {
    try {
      await store.save(_state);
    } catch (_) {
      // Disk errors are not fatal for playback.
    }
  }

  String _describeError(Object error) {
    if (error is TelegramAuthException) return error.message;
    if (error is TdlibUnavailableException) return error.message;
    if (error is TdlibException) {
      final message = error.message;
      if (message.contains('PHONE_NUMBER_INVALID')) {
        return 'Неверный номер телефона';
      }
      if (message.contains('PHONE_CODE_INVALID')) {
        return 'Неверный код подтверждения';
      }
      if (message.contains('PHONE_CODE_EXPIRED')) {
        return 'Код истёк. Запросите новый.';
      }
      if (message.contains('PASSWORD_HASH_INVALID')) {
        return 'Неверный пароль';
      }
      if (message.contains('API_ID_INVALID') ||
          message.contains('API_ID_PUBLISHED_FLOOD')) {
        return 'Неверные api_id / api_hash. Получите свои на my.telegram.org.';
      }
      if (error.code == 404 || message.toLowerCase().contains('not found')) {
        return 'Файл не найден в Telegram. Возможно, сообщение удалено '
            'или файл больше недоступен. Попробуйте обновить плейлист.';
      }
      if (error.isFloodWait) {
        final seconds = error.retryAfterSeconds ?? 0;
        return 'Слишком много попыток. Повторите через $seconds с.';
      }
      return message;
    }
    return error.toString();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _stopPositionSaver();
    _playbackSaveDebounce?.cancel();
    _audioCacheCleanupTimer?.cancel();
    _audioCacheSaveTimer?.cancel();
    _savePlaybackNow();
    unawaited(store.saveAudioCache(_audioCache));
    positionNotifier.dispose();
    durationNotifier.dispose();
    downloadProgressNotifier.dispose();
    unawaited(_authSubscription?.cancel());
    unawaited(_connectionSubscription?.cancel());
    unawaited(_positionSubscription?.cancel());
    unawaited(_durationSubscription?.cancel());
    unawaited(_playingSubscription?.cancel());
    unawaited(_completionSubscription?.cancel());
    unawaited(_errorSubscription?.cancel());
    unawaited(_streamServer?.dispose());
    unawaited(_backgroundPlayback.stop());
    unawaited(_telegram.dispose().catchError((_) {}));
    unawaited(_audio.dispose());
    super.dispose();
  }
}
