import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import '../../models/auth_state.dart';
import '../../models/chat.dart';
import '../../models/proxy_config.dart';
import '../../models/track.dart';
import 'tdlib_bindings.dart';
import 'tdlib_chat_mapper.dart';
import 'tdlib_track_mapper.dart';
import 'telegram_client.dart';

/// Error returned by TDLib.
class TdlibException implements Exception {
  const TdlibException(this.message, {this.code, this.retryAfterSeconds});

  final String message;
  final int? code;
  final int? retryAfterSeconds;

  bool get isFloodWait => code == 420;

  @override
  String toString() => message;
}

class _DownloadTask {
  _DownloadTask(this.completer, this.onProgress);

  final Completer<String> completer;
  final DownloadProgress? onProgress;
}

class _ReceiveArgs {
  const _ReceiveArgs(this.port, this.libraryPath, this.clientAddress);

  final SendPort port;
  final String libraryPath;
  final int clientAddress;
}

/// TDLib client using the official JSON interface over FFI.
///
/// TDLib is the same library Telegram Desktop and the official apps use. It
/// keeps the session in its own database, so after the first login the app
/// starts directly on the main screen.
class TdlibClient implements TelegramClient {
  final StreamController<AuthState> _authController =
      StreamController<AuthState>.broadcast();
  final StreamController<TelegramConnection> _connectionController =
      StreamController<TelegramConnection>.broadcast();
  final Map<String, Completer<Map<String, dynamic>>> _pending =
      <String, Completer<Map<String, dynamic>>>{};
  final Map<int, _DownloadTask> _downloads = <int, _DownloadTask>{};

  /// Streaming state, keyed by TDLib file id.
  final Map<int, AudioStreamInfo> _streamInfos = <int, AudioStreamInfo>{};
  final Map<int, int> _streamBaseOffsets = <int, int>{};

  static const int _streamLeadBytes = 4 * 1024 * 1024;

  TdlibBindings? _bindings;
  Pointer<Void>? _client;
  Isolate? _receiveIsolate;
  ReceivePort? _receivePort;
  StreamSubscription<dynamic>? _receiveSubscription;
  TdlibConfig? _config;

  int _extraCounter = 0;
  bool _initialized = false;
  bool _authorized = false;
  bool _disposed = false;

  AuthState _authState = AuthState.starting;
  TelegramConnection _connectionState = TelegramConnection.connecting;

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
  bool get isAuthorized => _authorized;

  @override
  Future<void> initialize(TdlibConfig config) async {
    if (_initialized) {
      throw StateError('TDLib client is already initialized');
    }
    _disposed = false;
    _config = config;

    await Directory(config.databaseDirectory).create(recursive: true);
    await Directory(config.filesDirectory).create(recursive: true);

    final bindings = TdlibBindings.open();
    final clientPointer = bindings.create();
    if (clientPointer == nullptr) {
      throw const TdlibUnavailableException('TDLib вернул пустой клиент');
    }

    _bindings = bindings;
    _client = clientPointer;

    final ready = Completer<void>();
    final port = ReceivePort();
    _receivePort = port;
    _receiveSubscription = port.listen((dynamic message) {
      if (message is Map) {
        final error = message['error'];
        if (error != null) {
          if (!ready.isCompleted) {
            ready.completeError(TdlibUnavailableException(error.toString()));
          }
          return;
        }
        if (!ready.isCompleted) ready.complete();
        return;
      }
      if (message is String) _handleRawMessage(message);
    });

    try {
      _receiveIsolate = await Isolate.spawn<_ReceiveArgs>(
        _receiveLoop,
        _ReceiveArgs(
          port.sendPort,
          bindings.libraryPath,
          clientPointer.address,
        ),
        debugName: 'tdlib-receive',
        errorsAreFatal: false,
      );
      await ready.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () => throw const TdlibUnavailableException(
          'Поток получения данных TDLib не запустился',
        ),
      );
    } catch (error) {
      await _cleanupFailedInitialize();
      rethrow;
    }

    _initialized = true;
    _configureLogging(bindings);
    _emitAuth(const AuthState(step: AuthStep.starting));
  }

  /// TDLib's own log is very chatty (it prints every network packet at the
  /// default verbosity). `td_json_client_execute` handles this request without
  /// the client request queue, so it cannot delay authorization.
  void _configureLogging(TdlibBindings bindings) {
    final level = Platform.environment['TDLIB_VERBOSE'] == '1' ? 3 : 1;
    final pointer = jsonEncode(<String, dynamic>{
      '@type': 'setLogVerbosityLevel',
      'new_verbosity_level': level,
    }).toNativeUtf8();
    try {
      bindings.execute(nullptr, pointer);
    } catch (_) {
      // Logging is not essential.
    } finally {
      malloc.free(pointer);
    }
  }

  @override
  Future<void> updateProxy(ProxyConfig proxy) async {
    if (!proxy.enabled) {
      try {
        await _request(<String, dynamic>{
          '@type': 'disableProxy',
        }, timeout: const Duration(seconds: 20));
      } on TdlibException {
        // Proxy might not exist yet; nothing to disable.
      }
      return;
    }
    if (!proxy.isValid) {
      throw const TdlibException('Проверьте адрес и порт SOCKS5 прокси');
    }

    final proxyObject = <String, dynamic>{
      '@type': 'proxy',
      'server': proxy.host.trim(),
      'port': proxy.port,
      'type': <String, dynamic>{
        '@type': 'proxyTypeSocks5',
        'username': proxy.username,
        'password': proxy.password,
      },
    };

    await _request(<String, dynamic>{
      '@type': 'addProxy',
      'proxy': proxyObject,
      'enable': true,
      'comment': 'TG Music',
    }, timeout: const Duration(seconds: 20));
  }

  @override
  Future<void> submitPhoneNumber(String phoneNumber) async {
    final normalized = phoneNumber.replaceAll(RegExp(r'[\s()\-]'), '');
    if (normalized.isEmpty) {
      throw const TdlibException('Введите номер телефона');
    }
    await _request(<String, dynamic>{
      '@type': 'setAuthenticationPhoneNumber',
      'phone_number': normalized,
      'settings': <String, dynamic>{
        '@type': 'phoneNumberAuthenticationSettings',
        'allow_flash_call': false,
        'allow_missed_call': false,
        'is_current_phone_number': false,
        'has_unknown_phone_number': false,
        'allow_sms_retriever_api': false,
        'authentication_tokens': <dynamic>[],
      },
    });
  }

  @override
  Future<void> submitCode(String code) async {
    await _request(<String, dynamic>{
      '@type': 'checkAuthenticationCode',
      'code': code.trim(),
    });
  }

  @override
  Future<void> submitPassword(String password) async {
    await _request(<String, dynamic>{
      '@type': 'checkAuthenticationPassword',
      'password': password,
    });
  }

  @override
  Future<void> resendCode() async {
    await _request(<String, dynamic>{
      '@type': 'resendAuthenticationCode',
      'reason': <String, dynamic>{'@type': 'resendCodeReasonUserRequest'},
    });
  }

  @override
  Future<List<TgChat>> loadChats() async {
    final mainIds = await _loadChatIds(<String, dynamic>{
      '@type': 'chatListMain',
    });
    final archiveIds = await _loadChatIds(<String, dynamic>{
      '@type': 'chatListArchive',
    });

    final ids = <int>[];
    final seen = <int>{};
    for (final value in <int>[...mainIds, ...archiveIds]) {
      if (seen.add(value)) ids.add(value);
    }

    int? currentUserId;
    try {
      final me = await _request(<String, dynamic>{'@type': 'getMe'});
      currentUserId = (me['id'] as num?)?.toInt();
    } on TdlibException {
      // Without the current user id we cannot detect "Saved Messages".
    }

    final chats = <TgChat>[];
    for (var offset = 0; offset < ids.length; offset += 20) {
      final chunk = ids.sublist(
        offset,
        offset + 20 > ids.length ? ids.length : offset + 20,
      );
      final results = await Future.wait(
        chunk.map(
          (id) =>
              _request(<String, dynamic>{'@type': 'getChat', 'chat_id': id}),
        ),
      );
      for (final chat in results) {
        final mapped = tgChatFromTdlib(chat, currentUserId: currentUserId);
        if (mapped != null) chats.add(mapped);
      }
    }
    return chats;
  }

  Future<List<int>> _loadChatIds(Map<String, dynamic> chatList) async {
    // loadChats returns 404 when there is nothing left to load.
    for (var page = 0; page < 100; page++) {
      try {
        await _requestWithFloodWait(<String, dynamic>{
          '@type': 'loadChats',
          'chat_list': chatList,
          'limit': 100,
        });
      } on TdlibException catch (error) {
        if (error.code == 404) break;
        // An empty archive chat list can also report an error.
        if (chatList['@type'] == 'chatListArchive') break;
        rethrow;
      }
    }

    try {
      final response = await _request(<String, dynamic>{
        '@type': 'getChats',
        'chat_list': chatList,
        'limit': 10000,
      });
      return (response['chat_ids'] as List<dynamic>? ?? <dynamic>[])
          .whereType<num>()
          .map((value) => value.toInt())
          .toList(growable: false);
    } on TdlibException {
      // An empty/absent archive chat list is not an error for us.
      if (chatList['@type'] == 'chatListArchive') return const <int>[];
      rethrow;
    }
  }

  @override
  Future<List<Track>> scanChat(
    int chatId, {
    void Function(ScanProgress progress)? onProgress,
  }) async {
    final tracks = <Track>[];
    final seenMessages = <int>{};
    var fromMessageId = 0;
    var scanned = 0;
    var emptyPages = 0;
    final debug = Platform.environment['TG_MUSIC_DEBUG'] == '1';

    for (var page = 0; page < 100000; page++) {
      final response = await _requestWithFloodWait(<String, dynamic>{
        '@type': 'getChatHistory',
        'chat_id': chatId,
        'from_message_id': fromMessageId,
        'offset': 0,
        'limit': 100,
        'only_local': false,
      });

      final messages = (response['messages'] as List<dynamic>? ?? <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .toList();
      if (messages.isEmpty) break;

      if (debug) {
        final types = <String, int>{};
        for (final message in messages) {
          final content = message['content'];
          final type = content is Map<String, dynamic>
              ? '${content['@type']}'
              : 'no-content';
          types[type] = (types[type] ?? 0) + 1;
        }
        stderr.writeln(
          '[scan] chat=$chatId page=$page messages=${messages.length} '
          'types=$types tracks=${tracks.length}',
        );
        if (page == 0) {
          for (final message in messages.take(12)) {
            final content = message['content'];
            if (content is! Map<String, dynamic>) continue;
            final type = content['@type'];
            if (type == 'messageAudio') {
              final audio = content['audio'] as Map<String, dynamic>?;
              stderr.writeln(
                '[scan]   audio id=${message['id']} title="${audio?['title']}" '
                'performer="${audio?['performer']}" '
                'file=${audio?['audio'] != null}',
              );
            } else if (type == 'messageDocument') {
              final document = content['document'] as Map<String, dynamic>?;
              stderr.writeln(
                '[scan]   document id=${message['id']} '
                'name="${document?['file_name']}" '
                'mime="${document?['mime_type']}" '
                'file=${document?['document'] != null}',
              );
            } else {
              stderr.writeln('[scan]   $type id=${message['id']}');
            }
          }
        }
      }

      var fresh = 0;
      for (final message in messages) {
        final messageId = (message['id'] as num?)?.toInt();
        if (messageId == null || !seenMessages.add(messageId)) continue;
        fresh++;
        scanned++;
        final track = trackFromTdlibMessage(chatId, message);
        if (track != null) tracks.add(track);
      }

      onProgress?.call(
        ScanProgress(scannedMessages: scanned, foundTracks: tracks.length),
      );

      // TDLib may return fewer messages than requested ("the number of
      // returned messages is chosen by TDLib"), so keep paging until the
      // history is really exhausted. A page without new messages can happen
      // while TDLib is still fetching older history from the server, so retry
      // a few times before giving up.
      if (fresh == 0) {
        emptyPages++;
        if (emptyPages >= 5) break;
        await Future<void>.delayed(const Duration(milliseconds: 700));
        continue;
      }
      emptyPages = 0;
      final next = (messages.last['id'] as num?)?.toInt();
      if (next == null || next == fromMessageId) break;
      fromMessageId = next;
    }

    // TDLib returns history newest first; the user wants the newest at the
    // bottom, so sort by message id (chronological order of posting).
    tracks.sort((a, b) => a.messageId.compareTo(b.messageId));
    if (debug) {
      stderr.writeln(
        '[scan] chat=$chatId done: messages=$scanned tracks=${tracks.length}',
      );
    }
    return tracks;
  }

  @override
  Future<Track?> resolveTrack(Track track) async {
    try {
      final message = await _request(<String, dynamic>{
        '@type': 'getMessage',
        'chat_id': track.chatId,
        'message_id': track.messageId,
      });
      final fresh = trackFromTdlibMessage(track.chatId, message);
      if (fresh == null || fresh.messageId != track.messageId) return null;
      return fresh;
    } on TdlibException {
      return null;
    }
  }

  @override
  Future<bool> isDownloaded(Track track) async {
    try {
      final file = await _request(<String, dynamic>{
        '@type': 'getFile',
        'file_id': track.fileId,
      });
      return _isFileComplete(file);
    } on TdlibException {
      return false;
    }
  }

  bool _isFileComplete(Map<String, dynamic> file) {
    final local = file['local'];
    if (local is! Map<String, dynamic>) return false;
    if (local['is_downloading_completed'] != true) return false;
    final path = local['path'] as String? ?? '';
    return path.isNotEmpty && File(path).existsSync();
  }

  @override
  Future<String> downloadTrack(
    Track track, {
    DownloadProgress? onProgress,
    int priority = 32,
  }) async {
    final file = await _request(<String, dynamic>{
      '@type': 'getFile',
      'file_id': track.fileId,
    });

    if (_isFileComplete(file)) {
      onProgress?.call(track.size, track.size);
      final local = file['local'] as Map<String, dynamic>;
      return local['path'] as String;
    }

    final existing = _downloads[track.fileId];
    if (existing != null) return existing.completer.future;

    final completer = Completer<String>();
    final task = _DownloadTask(completer, onProgress);
    _downloads[track.fileId] = task;

    try {
      final started = await _request(<String, dynamic>{
        '@type': 'downloadFile',
        'file_id': track.fileId,
        'priority': priority,
        'offset': 0,
        'limit': 0,
        'synchronous': false,
      });
      if (_isFileComplete(started)) {
        _downloads.remove(track.fileId);
        if (!completer.isCompleted) {
          final local = started['local'] as Map<String, dynamic>;
          completer.complete(local['path'] as String);
        }
      }
    } catch (error) {
      _downloads.remove(track.fileId);
      if (!completer.isCompleted) completer.completeError(error);
    }

    return completer.future.timeout(
      const Duration(minutes: 30),
      onTimeout: () {
        _downloads.remove(track.fileId);
        throw TdlibException(
          'Не удалось скачать «${track.displayTitle}» за 30 минут',
        );
      },
    );
  }

  @override
  Future<void> cancelDownload(Track track) async {
    try {
      await _request(<String, dynamic>{
        '@type': 'cancelDownloadFile',
        'file_id': track.fileId,
        'only_if_pending': true,
      });
    } on TdlibException {
      // Already completed or cancelled — nothing to do.
    }
    final task = _downloads.remove(track.fileId);
    if (task != null && !task.completer.isCompleted) {
      task.completer.completeError(const TdlibException('Загрузка отменена'));
    }
  }

  @override
  Future<void> deleteFile(int fileId) async {
    await _request(<String, dynamic>{'@type': 'deleteFile', 'file_id': fileId});
    _streamInfos.remove(fileId);
    _streamBaseOffsets.remove(fileId);
  }

  @override
  bool get supportsAudioStreaming => true;

  @override
  Future<AudioStreamInfo> prepareAudioStream(Track track) async {
    final file = await _request(<String, dynamic>{
      '@type': 'getFile',
      'file_id': track.fileId,
    });
    final local = file['local'];
    var path = local is Map<String, dynamic>
        ? (local['path'] as String? ?? '')
        : '';
    final totalSize =
        (file['size'] as num?)?.toInt() ??
        (file['expected_size'] as num?)?.toInt() ??
        track.size;
    var complete =
        local is Map<String, dynamic> &&
        local['is_downloading_completed'] == true &&
        path.isNotEmpty &&
        File(path).existsSync();

    if (!complete) {
      final started = await _request(<String, dynamic>{
        '@type': 'downloadFile',
        'file_id': track.fileId,
        'priority': 32,
        'offset': 0,
        'limit': 0,
        'synchronous': false,
      });
      final startedLocal = started['local'];
      if (startedLocal is Map<String, dynamic>) {
        final startedPath = startedLocal['path'] as String? ?? '';
        if (startedPath.isNotEmpty) path = startedPath;
        if (startedLocal['is_downloading_completed'] == true) {
          complete = true;
        }
      }
      _streamBaseOffsets[track.fileId] = 0;
    } else {
      _streamBaseOffsets.remove(track.fileId);
    }

    if (path.isEmpty) {
      // TDLib can assign the local path slightly after the request response.
      for (var attempt = 0; attempt < 10 && path.isEmpty; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final refreshed = await _request(<String, dynamic>{
          '@type': 'getFile',
          'file_id': track.fileId,
        });
        final refreshedLocal = refreshed['local'];
        if (refreshedLocal is Map<String, dynamic>) {
          path = refreshedLocal['path'] as String? ?? path;
        }
      }
    }

    final info = AudioStreamInfo(
      fileId: track.fileId,
      path: path,
      totalSize: totalSize,
      complete: complete,
    );
    _streamInfos[track.fileId] = info;
    return info;
  }

  @override
  Future<Uint8List> readAudioRange(Track track, int offset, int count) async {
    if (count <= 0) return Uint8List(0);
    final info = _streamInfos[track.fileId] ?? await prepareAudioStream(track);

    if (info.complete) {
      return _readAudioPath(info, offset, count);
    }

    final prefixFromZero = await _downloadedPrefix(track.fileId, 0);
    if (offset >= 0 && offset + count <= prefixFromZero) {
      return _readAudioPath(info, offset, count);
    }

    final base = _streamBaseOffsets[track.fileId] ?? 0;
    final basePrefix = base == 0
        ? prefixFromZero
        : await _downloadedPrefix(track.fileId, base);
    if (offset >= base && offset + count <= base + basePrefix) {
      return _readAudioPath(info, offset, count);
    }

    // Sequential reads normally sit exactly at the end of the downloaded
    // prefix. Wait for them instead of restarting the download every chunk.
    if (offset >= base && offset <= base + basePrefix + _streamLeadBytes) {
      await _waitForDownloadedPrefix(track.fileId, base, offset + count - base);
    } else {
      // A seek (or an HTTP range request from the end of the file for metadata)
      // needs bytes far from the current download position.
      await _startStreamDownload(track.fileId, offset);
      _streamBaseOffsets[track.fileId] = offset;
      await _waitForDownloadedPrefix(track.fileId, offset, count);
    }

    return _readAudioPath(info, offset, count);
  }

  Future<Uint8List> _readAudioPath(
    AudioStreamInfo info,
    int offset,
    int count,
  ) async {
    final path = info.path;
    if (path.isNotEmpty) {
      final file = File(path);
      if (await file.exists()) {
        final raf = await file.open();
        try {
          await raf.setPosition(offset);
          final builder = BytesBuilder(copy: false);
          var remaining = count;
          while (remaining > 0) {
            final bytes = await raf.read(remaining);
            if (bytes.isEmpty) break;
            builder.add(bytes);
            remaining -= bytes.length;
          }
          final result = builder.takeBytes();
          if (result.isNotEmpty || count == 0) return result;
        } finally {
          await raf.close();
        }
      }
    }
    return _readFilePart(info.fileId, offset, count);
  }

  Future<Uint8List> _readFilePart(int fileId, int offset, int count) async {
    final response = await _request(<String, dynamic>{
      '@type': 'readFilePart',
      'file_id': fileId,
      'offset': offset,
      'count': count,
    });
    final encoded = response['data'] as String? ?? '';
    if (encoded.isEmpty) return Uint8List(0);
    return base64Decode(encoded);
  }

  Future<int> _downloadedPrefix(int fileId, int offset) async {
    try {
      final response = await _request(<String, dynamic>{
        '@type': 'getFileDownloadedPrefixSize',
        'file_id': fileId,
        'offset': offset,
      });
      return (response['size'] as num?)?.toInt() ?? 0;
    } on TdlibException {
      return 0;
    }
  }

  Future<void> _waitForDownloadedPrefix(
    int fileId,
    int baseOffset,
    int needed,
  ) async {
    final deadline = DateTime.now().add(const Duration(minutes: 2));
    var lastPrefix = -1;
    var lastProgressAt = DateTime.now();
    while (DateTime.now().isBefore(deadline)) {
      final prefix = await _downloadedPrefix(fileId, baseOffset);
      if (prefix >= needed) return;
      if (prefix > lastPrefix) {
        lastPrefix = prefix;
        lastProgressAt = DateTime.now();
      } else if (DateTime.now().difference(lastProgressAt) >
          const Duration(seconds: 30)) {
        throw const TdlibException(
          'Не удалось получить данные файла из Telegram',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw const TdlibException('Таймаут загрузки файла из Telegram');
  }

  Future<void> _startStreamDownload(int fileId, int offset) async {
    try {
      await _request(<String, dynamic>{
        '@type': 'cancelDownloadFile',
        'file_id': fileId,
        'only_if_pending': false,
      });
    } on TdlibException {
      // Nothing to cancel.
    }
    await _request(<String, dynamic>{
      '@type': 'downloadFile',
      'file_id': fileId,
      'priority': 32,
      'offset': offset,
      'limit': 0,
      'synchronous': false,
    });
  }

  @override
  Future<void> logOut() async {
    await _request(<String, dynamic>{'@type': 'logOut'});
    _authorized = false;
  }

  /// Releases native resources if [initialize] failed half-way, so the client
  /// can be initialized again (for example after fixing API credentials).
  Future<void> _cleanupFailedInitialize() async {
    await _receiveSubscription?.cancel();
    _receiveSubscription = null;
    _receivePort?.close();
    _receivePort = null;
    _receiveIsolate?.kill(priority: Isolate.immediate);
    _receiveIsolate = null;
    await Future<void>.delayed(const Duration(milliseconds: 350));
    final client = _client;
    if (client != null) {
      try {
        _bindings?.destroy(client);
      } catch (_) {
        // Best effort.
      }
    }
    _client = null;
    _initialized = false;
    for (final pending in _pending.values) {
      if (!pending.isCompleted) {
        pending.completeError(const TdlibException('Инициализация отменена'));
      }
    }
    _pending.clear();
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;

    for (final task in _downloads.values) {
      if (!task.completer.isCompleted) {
        task.completer.completeError(
          const TdlibException('Приложение закрыто'),
        );
      }
    }
    _downloads.clear();

    final closed = Completer<void>();
    _closedCompleter = closed;
    try {
      await _request(<String, dynamic>{
        '@type': 'close',
      }, timeout: const Duration(seconds: 3));
      await closed.future.timeout(const Duration(seconds: 3), onTimeout: () {});
    } catch (_) {
      // Ignore — we are shutting down anyway.
    }
    _closedCompleter = null;

    await _receiveSubscription?.cancel();
    _receiveSubscription = null;
    _receivePort?.close();
    _receivePort = null;

    _receiveIsolate?.kill(priority: Isolate.immediate);
    _receiveIsolate = null;
    // The receive isolate may be inside a native call (up to 250 ms). Give it
    // a moment before freeing the client.
    await Future<void>.delayed(const Duration(milliseconds: 350));

    final client = _client;
    if (client != null) {
      try {
        _bindings?.destroy(client);
      } catch (_) {
        // Nothing else we can do during shutdown.
      }
    }
    _client = null;
    _initialized = false;
    _authorized = false;

    for (final pending in _pending.values) {
      if (!pending.isCompleted) {
        pending.completeError(const TdlibException('Приложение закрыто'));
      }
    }
    _pending.clear();

    await _authController.close();
    await _connectionController.close();
  }

  Completer<void>? _closedCompleter;

  // ---------------------------------------------------------------------------
  // JSON protocol
  // ---------------------------------------------------------------------------

  void _handleRawMessage(String raw) {
    Map<String, dynamic> update;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      update = decoded;
    } catch (_) {
      return;
    }

    final extra = update['@extra'];
    if (extra != null) {
      final completer = _pending.remove(extra.toString());
      if (completer != null) {
        if (update['@type'] == 'error') {
          completer.completeError(_exceptionFromError(update));
        } else {
          completer.complete(update);
        }
      }
      return;
    }

    switch (update['@type']) {
      case 'updateAuthorizationState':
        final state = update['authorization_state'];
        if (state is Map<String, dynamic>) _handleAuthorizationState(state);
      case 'updateConnectionState':
        final state = update['state'];
        if (state is Map<String, dynamic>) _handleConnectionState(state);
      case 'updateFile':
        final file = update['file'];
        if (file is Map<String, dynamic>) _handleFileUpdate(file);
      default:
        // Other updates are not needed by the player.
        break;
    }
  }

  void _handleAuthorizationState(Map<String, dynamic> state) {
    switch (state['@type']) {
      case 'authorizationStateWaitTdlibParameters':
        _emitAuth(const AuthState(step: AuthStep.starting));
        unawaited(_setTdlibParameters());
      case 'authorizationStateWaitPhoneNumber':
        _authorized = false;
        _emitAuth(const AuthState(step: AuthStep.waitPhoneNumber));
      case 'authorizationStateWaitCode':
        final info = state['code_info'];
        _emitAuth(
          AuthState(
            step: AuthStep.waitCode,
            phoneNumber: info is Map<String, dynamic>
                ? info['phone_number'] as String?
                : null,
            codeLength: info is Map<String, dynamic>
                ? (info['code_length'] as num?)?.toInt()
                : null,
          ),
        );
      case 'authorizationStateWaitPassword':
        _emitAuth(
          AuthState(
            step: AuthStep.waitPassword,
            passwordHint: state['password_hint'] as String?,
          ),
        );
      case 'authorizationStateWaitRegistration':
        _emitAuth(
          const AuthState(
            step: AuthStep.closed,
            error:
                'Этот номер ещё не зарегистрирован в Telegram. '
                'Зарегистрируйте его в официальном клиенте и попробуйте снова.',
          ),
        );
      case 'authorizationStateWaitEmailAddress':
      case 'authorizationStateWaitEmailCode':
      case 'authorizationStateWaitOtherDeviceConfirmation':
        _emitAuth(
          const AuthState(
            step: AuthStep.closed,
            error:
                'Telegram запросил дополнительный способ входа '
                '(email или подтверждение на другом устройстве). '
                'Войдите в аккаунт в официальном клиенте и повторите попытку.',
          ),
        );
      case 'authorizationStateReady':
        _authorized = true;
        _emitAuth(AuthState.ready);
      case 'authorizationStateClosing':
        _authorized = false;
      case 'authorizationStateLoggingOut':
        _authorized = false;
      case 'authorizationStateClosed':
        _authorized = false;
        _emitAuth(
          const AuthState(step: AuthStep.closed, error: 'Сессия закрыта'),
        );
        _closedCompleter?.complete();
      default:
        break;
    }
  }

  void _handleConnectionState(Map<String, dynamic> state) {
    final connection = switch (state['@type']) {
      'connectionStateWaitingForNetwork' =>
        TelegramConnection.waitingForNetwork,
      'connectionStateConnectingToProxy' =>
        TelegramConnection.connectingToProxy,
      'connectionStateUpdating' => TelegramConnection.updating,
      'connectionStateReady' => TelegramConnection.ready,
      _ => TelegramConnection.connecting,
    };
    _connectionState = connection;
    if (!_connectionController.isClosed) {
      _connectionController.add(connection);
    }
  }

  void _handleFileUpdate(Map<String, dynamic> file) {
    final fileId = (file['id'] as num?)?.toInt();
    if (fileId == null) return;
    final task = _downloads[fileId];
    if (task == null) return;

    final local = file['local'];
    if (local is! Map<String, dynamic>) return;
    final downloaded = (local['downloaded_size'] as num?)?.toInt() ?? 0;
    final total =
        (file['size'] as num?)?.toInt() ??
        (file['expected_size'] as num?)?.toInt() ??
        0;
    task.onProgress?.call(downloaded, total);

    if (local['is_downloading_completed'] == true) {
      _downloads.remove(fileId);
      final path = local['path'] as String? ?? '';
      if (!task.completer.isCompleted) {
        if (path.isEmpty) {
          task.completer.completeError(
            const TdlibException('TDLib не вернул путь к файлу'),
          );
        } else {
          task.completer.complete(path);
        }
      }
    }
  }

  Future<void> _setTdlibParameters() async {
    final config = _config;
    if (config == null) return;

    final apiId = int.tryParse(config.apiId.trim());
    if (apiId == null || apiId <= 0) {
      _emitAuth(
        AuthState(
          step: AuthStep.closed,
          error:
              'Неверный API ID «${config.apiId}». '
              'Укажите api_id и api_hash с my.telegram.org.',
        ),
      );
      return;
    }
    try {
      await _request(<String, dynamic>{
        '@type': 'setTdlibParameters',
        'use_test_dc': false,
        'database_directory': config.databaseDirectory,
        'files_directory': config.filesDirectory,
        'database_encryption_key': '',
        'use_file_database': true,
        'use_chat_info_database': true,
        'use_message_database': true,
        'use_secret_chats': false,
        'api_id': apiId,
        'api_hash': config.apiHash.trim(),
        'system_language_code': 'ru',
        'device_model': config.deviceModel,
        'system_version': config.systemVersion,
        'application_version': config.appVersion,
        'enable_storage_optimizer': false,
        'ignore_file_names': false,
      }, timeout: const Duration(seconds: 30));
    } catch (error) {
      _emitAuth(
        AuthState(
          step: AuthStep.closed,
          error: 'Не удалось инициализировать TDLib: $error',
        ),
      );
      return;
    }

    // The proxy must be added *after* setTdlibParameters: before the client is
    // initialized TDLib queues addProxy and never answers it, which used to
    // leave the app hanging on "Подключаемся…".
    final proxy = config.proxy;
    if (proxy != null && proxy.enabled) {
      try {
        await updateProxy(proxy);
      } catch (error) {
        _emitAuth(
          AuthState(
            step: AuthStep.closed,
            error: 'Не удалось применить SOCKS5 прокси: $error',
          ),
        );
      }
    }
  }

  void _emitAuth(AuthState state) {
    _authState = state;
    if (!_authController.isClosed) _authController.add(state);
  }

  TdlibException _exceptionFromError(Map<String, dynamic> error) {
    final message = error['message'] as String? ?? 'Неизвестная ошибка';
    final retry = RegExp(r'FLOOD_WAIT_(\d+)').firstMatch(message);
    return TdlibException(
      message,
      code: (error['code'] as num?)?.toInt(),
      retryAfterSeconds: retry == null ? null : int.tryParse(retry.group(1)!),
    );
  }

  Future<Map<String, dynamic>> _request(
    Map<String, dynamic> request, {
    Duration timeout = const Duration(seconds: 120),
  }) async {
    if (_client == null) {
      throw const TdlibException('TDLib не инициализирован');
    }
    final extra = 'req_${_extraCounter++}';
    final completer = Completer<Map<String, dynamic>>();
    _pending[extra] = completer;
    try {
      _send(<String, dynamic>{...request, '@extra': extra});
    } catch (error) {
      _pending.remove(extra);
      rethrow;
    }
    try {
      return await completer.future.timeout(timeout);
    } on TimeoutException {
      _pending.remove(extra);
      throw TdlibException(
        'Telegram не ответил на запрос «${request['@type']}»',
      );
    }
  }

  void _send(Map<String, dynamic> request) {
    final client = _client;
    final bindings = _bindings;
    if (client == null || bindings == null) {
      throw const TdlibException('TDLib не инициализирован');
    }
    final pointer = jsonEncode(request).toNativeUtf8();
    try {
      bindings.send(client, pointer);
    } finally {
      malloc.free(pointer);
    }
  }

  Future<Map<String, dynamic>> _requestWithFloodWait(
    Map<String, dynamic> request,
  ) async {
    for (var attempt = 0; attempt < 6; attempt++) {
      try {
        return await _request(request);
      } on TdlibException catch (error) {
        if (!error.isFloodWait || attempt == 5) rethrow;
        final seconds = (error.retryAfterSeconds ?? 3).clamp(1, 60);
        await Future<void>.delayed(Duration(seconds: seconds + 1));
      }
    }
    throw const TdlibException('Слишком много запросов к Telegram');
  }
}

/// Blocking receive loop. It lives in its own isolate, because
/// `td_json_client_receive` blocks the thread. Commands are sent from the main
/// isolate and are thread-safe in TDLib.
@pragma('vm:entry-point')
void _receiveLoop(_ReceiveArgs args) {
  try {
    final bindings = TdlibBindings.openPath(args.libraryPath);
    final client = Pointer<Void>.fromAddress(args.clientAddress);
    args.port.send(<String, dynamic>{'ready': true});
    while (true) {
      final pointer = bindings.receive(client, 0.25);
      if (pointer == nullptr) continue;
      final raw = pointer.toDartString();
      args.port.send(raw);
    }
  } catch (error) {
    args.port.send(<String, dynamic>{'error': error.toString()});
  }
}
