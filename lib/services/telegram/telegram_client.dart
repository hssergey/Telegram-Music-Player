import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../models/auth_state.dart';
import '../../models/chat.dart';
import '../../models/proxy_config.dart';
import '../../models/track.dart';

/// Connection status reported by TDLib, useful on the login screen.
enum TelegramConnection {
  connecting,
  waitingForNetwork,
  connectingToProxy,
  updating,
  ready,
  offline,
}

class TdlibConfig {
  const TdlibConfig({
    required this.apiId,
    required this.apiHash,
    required this.databaseDirectory,
    required this.filesDirectory,
    this.proxy,
    this.deviceModel = 'Linux Desktop',
    this.systemVersion = 'Linux',
    this.appVersion = '1.0.0',
  });

  final String apiId;
  final String apiHash;
  final String databaseDirectory;
  final String filesDirectory;
  final ProxyConfig? proxy;
  final String deviceModel;
  final String systemVersion;
  final String appVersion;
}

/// Information about a file that is (or will be) downloaded for streaming.
class AudioStreamInfo {
  const AudioStreamInfo({
    required this.fileId,
    required this.path,
    required this.totalSize,
    required this.complete,
  });

  final int fileId;
  final String path;
  final int totalSize;

  /// True when the whole file is already in TDLib's cache.
  final bool complete;
}

class ScanProgress {
  const ScanProgress({
    required this.scannedMessages,
    required this.foundTracks,
  });

  final int scannedMessages;
  final int foundTracks;
}

typedef DownloadProgress = void Function(int downloadedBytes, int totalBytes);

class TelegramAuthException implements Exception {
  const TelegramAuthException(this.message, {this.code});

  final String message;
  final int? code;

  @override
  String toString() => message;
}

/// Platform independent interface to a Telegram account.
///
/// The production implementation is [TdlibClient] (TDLib over its JSON
/// interface); tests and the demo mode use light-weight fakes.
abstract class TelegramClient {
  Stream<AuthState> get authStates;
  Stream<TelegramConnection> get connectionStates;

  AuthState get authState;
  TelegramConnection get connectionState;
  bool get isInitialized;
  bool get isAuthorized;

  Future<void> initialize(TdlibConfig config);

  /// Applies new proxy settings before the first request.
  Future<void> updateProxy(ProxyConfig proxy);

  Future<void> submitPhoneNumber(String phoneNumber);
  Future<void> submitCode(String code);
  Future<void> submitPassword(String password);

  /// Requests a new login code (e.g. after PHONE_CODE_EXPIRED).
  Future<void> resendCode();

  Future<List<TgChat>> loadChats();

  /// Reads the whole history of [chatId] and returns all audio messages,
  /// oldest first (the newest track is at the end of the list).
  Future<List<Track>> scanChat(
    int chatId, {
    void Function(ScanProgress progress)? onProgress,
  });

  /// Re-reads the source message and returns the track with fresh file
  /// information. TDLib file ids/references can become stale over time, so the
  /// player resolves the message again before downloading.
  Future<Track?> resolveTrack(Track track);

  /// Returns true if the file is already present on disk.
  Future<bool> isDownloaded(Track track);

  /// Downloads the whole file (if needed) and returns a local path.
  Future<String> downloadTrack(
    Track track, {
    DownloadProgress? onProgress,
    int priority = 32,
  });

  /// Cancels a background prefetch if it is still running.
  Future<void> cancelDownload(Track track);

  /// Removes a downloaded file from TDLib's cache. It can be downloaded again
  /// later.
  Future<void> deleteFile(int fileId);

  /// Whether this backend can serve a file progressively through TDLib.
  bool get supportsAudioStreaming => false;

  /// Starts (or resumes) downloading [track] and returns a local handle that
  /// can be read while the download is in progress.
  Future<AudioStreamInfo> prepareAudioStream(Track track) async {
    throw UnsupportedError('Audio streaming is not supported');
  }

  /// Reads up to [count] bytes at [offset], waiting for the download to reach
  /// that position when necessary.
  Future<Uint8List> readAudioRange(Track track, int offset, int count) async {
    throw UnsupportedError('Audio streaming is not supported');
  }

  Future<void> logOut();

  Future<void> dispose();
}

/// Exposed for the demo-mode decision on the login screen.
bool get tdlibSupportedPlatform => Platform.isLinux || Platform.isAndroid;

/// Thrown when `libtdjson` cannot be found or loaded.
class TdlibUnavailableException implements Exception {
  const TdlibUnavailableException(this.message);

  final String message;

  @override
  String toString() => message;
}
