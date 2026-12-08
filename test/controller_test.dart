import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:telegram_music_player/models/audio_cache_entry.dart';
import 'package:telegram_music_player/models/auth_state.dart';
import 'package:telegram_music_player/models/chat.dart';
import 'package:telegram_music_player/models/persisted_state.dart';
import 'package:telegram_music_player/models/proxy_config.dart';
import 'package:telegram_music_player/models/track.dart';
import 'package:telegram_music_player/services/app_controller.dart';
import 'package:telegram_music_player/services/storage/app_store.dart';

import 'fakes.dart';

TgChat _chat(int id, String title) =>
    TgChat(id: id, title: title, kind: ChatKind.channel);

Track _track(int chatId, int messageId, String title) => Track(
  chatId: chatId,
  messageId: messageId,
  date: messageId,
  fileId: messageId,
  fileName: '$title.mp3',
  title: title,
  performer: 'Artist',
  duration: const Duration(minutes: 3),
  size: 1000,
  uniqueId: 'u-$messageId',
);

const String _apiHash = '0123456789abcdef0123456789abcdef';

void main() {
  late Directory dir;
  late AppStore store;
  late FakeAudioEngine audio;
  late FakeTelegramClient telegram;
  late AppController controller;

  final chat = _chat(-1001, 'My channel');
  final secondChat = _chat(-1002, 'Other chat');
  final tracks = <Track>[
    _track(-1001, 1, 'First'),
    _track(-1001, 2, 'Second'),
    _track(-1001, 3, 'Third'),
  ];

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('tg_music_controller');
    store = AppStore(dir.path);
    audio = FakeAudioEngine();
    telegram = FakeTelegramClient(
      chats: <TgChat>[chat, secondChat],
      tracks: <int, List<Track>>{-1001: tracks, -1002: <Track>[]},
      requireAuthorization: true,
    );
    controller = AppController(
      store: store,
      createTelegram: () => telegram,
      audio: audio,
    );
  });

  tearDown(() async {
    controller.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    try {
      await dir.delete(recursive: true);
    } catch (_) {
      // Temp directory may still be written to; the OS will clean it up.
    }
  });

  Future<void> recreate({required FakeTelegramClient newTelegram}) async {
    controller.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    telegram = newTelegram;
    audio = FakeAudioEngine();
    controller = AppController(
      store: store,
      createTelegram: () => telegram,
      audio: audio,
    );
  }

  test('login flow: phone, code, chats', () async {
    await controller.bootstrap();
    expect(controller.phase, AppPhase.login);

    final connected = await controller.connect(
      phone: '+7 999 123-45-67',
      apiId: '123456',
      apiHash: _apiHash,
      proxy: const ProxyConfig(),
    );
    expect(connected, isTrue);
    expect(telegram.submittedPhones, <String>['+7 999 123-45-67']);
    expect(controller.auth.step, AuthStep.waitCode);

    final accepted = await controller.submitCode('12345');
    expect(accepted, isTrue);
    expect(telegram.submittedCodes, <String>['12345']);
    await waitUntil(() => controller.phase == AppPhase.chatSelection);

    expect(controller.availableChats.length, 2);
    expect(controller.selectedChatIds, isEmpty);
  });

  test('selecting chats scans them and builds playlists', () async {
    await controller.bootstrap();
    await controller.connect(
      phone: '+79991234567',
      apiId: '123456',
      apiHash: _apiHash,
      proxy: const ProxyConfig(),
    );
    await controller.submitCode('12345');
    await waitUntil(() => controller.phase == AppPhase.chatSelection);

    await controller.applyChatSelection(<int>{-1001});
    await waitUntil(() => controller.phase == AppPhase.home);

    expect(controller.selectedChatIds, <int>{-1001});
    expect(controller.playlists.length, 1);
    expect(controller.playlists.first.chat.title, 'My channel');
    expect(controller.playlists.first.tracks.length, 3);
    expect(telegram.scannedChats, <int>[-1001]);
  });

  test('plays a track, prefetches the next and saves position', () async {
    final state = PersistedState(
      apiId: '123456',
      apiHash: _apiHash,
      selectedChatIds: <int>{-1001},
      chatsById: <int, TgChat>{-1001: chat},
      tracksByChat: <int, List<Track>>{-1001: tracks},
    );
    await store.save(state);
    await recreate(
      newTelegram: FakeTelegramClient(
        chats: <TgChat>[chat],
        tracks: <int, List<Track>>{-1001: tracks},
      ),
    );

    await controller.bootstrap();
    await waitUntil(() => controller.phase == AppPhase.home);
    expect(controller.currentTrack, isNull);

    await controller.playTrack(tracks.first);
    expect(controller.currentTrack, tracks.first);
    expect(audio.openedPath, '/fake/-1001_1.mp3');
    expect(audio.openedAutoPlay, isTrue);
    expect(controller.isPlaying, isTrue);

    await waitUntil(() => telegram.downloadedMessageIds.contains(2));

    await controller.seek(const Duration(seconds: 37));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final saved = await AppStore(dir.path).load();
    expect(saved.lastChatId, -1001);
    expect(saved.lastMessageId, 1);
    expect(saved.lastPositionMs, 37000);

    controller.saveNow();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final cache = await store.loadAudioCache();
    expect(cache.containsKey(tracks.first.uniqueId), isTrue);
    expect(cache.containsKey(tracks[1].uniqueId), isTrue);

    audio.emitError('decoder failed');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.error, contains('Ошибка воспроизведения'));
    expect(controller.isPlaying, isFalse);
  });

  test(
    'restores the last playlist, track and position after restart',
    () async {
      await recreate(
        newTelegram: FakeTelegramClient(
          chats: <TgChat>[chat],
          tracks: <int, List<Track>>{-1001: tracks},
        ),
      );

      final state = PersistedState(
        apiId: '123456',
        apiHash: _apiHash,
        selectedChatIds: <int>{-1001},
        chatsById: <int, TgChat>{-1001: chat},
        tracksByChat: <int, List<Track>>{-1001: tracks},
      );
      state.rememberPlayback(chatId: -1001, messageId: 2, positionMs: 54000);
      await store.save(state);
      await store.savePlayback(state);

      await controller.bootstrap();
      await waitUntil(() => controller.phase == AppPhase.home);

      expect(controller.currentTrack?.messageId, 2);
      expect(controller.currentTrack?.title, 'Second');
      expect(controller.positionNotifier.value, const Duration(seconds: 54));
      expect(controller.isPlaying, isFalse);
      expect(controller.takeAutoOpenPlaylistChatId(), -1001);

      await controller.togglePlayPause();
      expect(audio.openedPath, '/fake/-1001_2.mp3');
      expect(audio.openedAt, const Duration(seconds: 54));
    },
  );

  test('remembers the opened playlist even when nothing is playing', () async {
    await store.save(
      PersistedState(
        apiId: '123456',
        apiHash: _apiHash,
        selectedChatIds: <int>{-1001},
        chatsById: <int, TgChat>{-1001: chat},
        tracksByChat: <int, List<Track>>{-1001: tracks},
      ),
    );
    await recreate(
      newTelegram: FakeTelegramClient(
        chats: <TgChat>[chat],
        tracks: <int, List<Track>>{-1001: tracks},
      ),
    );
    await controller.bootstrap();
    await waitUntil(() => controller.phase == AppPhase.home);
    expect(controller.takeAutoOpenPlaylistChatId(), isNull);

    controller.notePlaylistOpened(-1001);
    controller.saveNow();
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final saved = await AppStore(dir.path).load();
    expect(saved.lastOpenedChatId, -1001);
    expect(saved.lastChatId, isNull);

    await recreate(
      newTelegram: FakeTelegramClient(
        chats: <TgChat>[chat],
        tracks: <int, List<Track>>{-1001: tracks},
      ),
    );
    await controller.bootstrap();
    await waitUntil(() => controller.phase == AppPhase.home);
    expect(controller.takeAutoOpenPlaylistChatId(), -1001);
    expect(controller.currentTrack, isNull);
  });

  test('advances to the next track when playback completes', () async {
    await store.save(
      PersistedState(
        apiId: '123456',
        apiHash: _apiHash,
        selectedChatIds: <int>{-1001},
        chatsById: <int, TgChat>{-1001: chat},
        tracksByChat: <int, List<Track>>{-1001: tracks},
      ),
    );
    await recreate(
      newTelegram: FakeTelegramClient(
        chats: <TgChat>[chat],
        tracks: <int, List<Track>>{-1001: tracks},
      ),
    );
    await controller.bootstrap();
    await waitUntil(() => controller.phase == AppPhase.home);
    await controller.playTrack(tracks.first);
    audio.emitCompleted();
    await waitUntil(() => audio.openedPaths.length >= 2);
    expect(controller.currentTrack?.messageId, 2);
    expect(audio.openedPaths.last, '/fake/-1001_2.mp3');
  });

  test('refreshes a stale file id from the message before playback', () async {
    final freshTrack = Track(
      chatId: -1001,
      messageId: 1,
      date: 1,
      fileId: 9001,
      fileName: 'First.mp3',
      title: 'First (fresh)',
      performer: 'Artist',
      duration: const Duration(minutes: 3),
      size: 1000,
      uniqueId: 'fresh-unique',
    );
    final fake = FakeTelegramClient(
      chats: <TgChat>[chat],
      tracks: <int, List<Track>>{-1001: tracks},
    )..resolvedTracks[1] = freshTrack;
    await recreate(newTelegram: fake);
    await store.save(
      PersistedState(
        apiId: '123456',
        apiHash: _apiHash,
        selectedChatIds: <int>{-1001},
        chatsById: <int, TgChat>{-1001: chat},
        tracksByChat: <int, List<Track>>{-1001: tracks},
      ),
    );

    await controller.bootstrap();
    await waitUntil(() => controller.phase == AppPhase.home);
    await controller.playTrack(tracks.first);

    expect(fake.resolvedMessageIds, contains(1));
    final downloaded = fake.downloadedTracks.firstWhere(
      (track) => track.messageId == 1,
    );
    expect(downloaded.fileId, 9001);
    expect(controller.currentTrack?.fileId, 9001);
    expect(controller.currentTrack?.title, 'First (fresh)');

    await Future<void>.delayed(const Duration(milliseconds: 50));
    final saved = await AppStore(dir.path).load();
    expect(saved.tracksByChat[-1001]!.first.fileId, 9001);
  });

  test('purges cached audio unused for more than a week', () async {
    final now = DateTime.now();
    await recreate(
      newTelegram: FakeTelegramClient(
        chats: <TgChat>[chat],
        tracks: <int, List<Track>>{-1001: tracks},
      ),
    );

    final state = PersistedState(
      apiId: '123456',
      apiHash: _apiHash,
      selectedChatIds: <int>{-1001},
      chatsById: <int, TgChat>{-1001: chat},
      tracksByChat: <int, List<Track>>{-1001: tracks},
    );
    // The first track is the saved/current one and must never be deleted,
    // even if its cache entry is old.
    state.rememberPlayback(chatId: -1001, messageId: 1, positionMs: 0);
    await store.save(state);
    await store.savePlayback(state);
    await store.saveAudioCache(<String, AudioCacheEntry>{
      'u-1': AudioCacheEntry(
        key: 'u-1',
        fileId: 1,
        chatId: -1001,
        messageId: 1,
        uniqueId: 'u-1',
        lastUsedMs: now
            .subtract(const Duration(days: 8))
            .millisecondsSinceEpoch,
        size: 100,
      ),
      'u-2': AudioCacheEntry(
        key: 'u-2',
        fileId: 2,
        chatId: -1001,
        messageId: 2,
        uniqueId: 'u-2',
        lastUsedMs: now
            .subtract(const Duration(days: 9))
            .millisecondsSinceEpoch,
        size: 200,
      ),
      'u-3': AudioCacheEntry(
        key: 'u-3',
        fileId: 3,
        chatId: -1001,
        messageId: 3,
        uniqueId: 'u-3',
        lastUsedMs: now
            .subtract(const Duration(days: 1))
            .millisecondsSinceEpoch,
        size: 300,
      ),
    });

    await controller.bootstrap();
    await waitUntil(() => controller.phase == AppPhase.home);
    await waitUntil(() => telegram.deletedFileIds.contains(2));

    expect(telegram.deletedFileIds, <int>[2]);
    final cache = await store.loadAudioCache();
    expect(
      cache.containsKey('u-1'),
      isTrue,
      reason: 'current track is preserved',
    );
    expect(cache.containsKey('u-2'), isFalse);
    expect(cache.containsKey('u-3'), isTrue);
  });

  test('deletes stale cached ids after resolving the message', () async {
    final fresh = Track(
      chatId: -1001,
      messageId: 2,
      date: 2,
      fileId: 5002,
      fileName: 'Second.mp3',
      title: 'Second',
      performer: 'Artist',
      duration: const Duration(minutes: 3),
      size: 200,
      uniqueId: 'u-2',
    );
    final fake =
        FakeTelegramClient(
            chats: <TgChat>[chat],
            tracks: <int, List<Track>>{-1001: tracks},
          )
          ..resolvedTracks[2] = fresh
          ..failDeleteFileIds.add(5001);
    await recreate(newTelegram: fake);
    await store.save(
      PersistedState(
        apiId: '123456',
        apiHash: _apiHash,
        selectedChatIds: <int>{-1001},
        chatsById: <int, TgChat>{-1001: chat},
        tracksByChat: <int, List<Track>>{-1001: tracks},
      ),
    );
    await store.saveAudioCache(<String, AudioCacheEntry>{
      'u-2': AudioCacheEntry(
        key: 'u-2',
        fileId: 5001,
        chatId: -1001,
        messageId: 2,
        uniqueId: 'u-2',
        lastUsedMs: DateTime.now()
            .subtract(const Duration(days: 8))
            .millisecondsSinceEpoch,
        size: 200,
      ),
    });

    await controller.bootstrap();
    await waitUntil(() => controller.phase == AppPhase.home);
    await waitUntil(() => fake.deletedFileIds.contains(5002));

    expect(fake.deletedFileIds, containsAll(<int>[5001, 5002]));
    expect(fake.resolvedMessageIds, contains(2));
    expect(await store.loadAudioCache(), isEmpty);
  });

  test('logout clears the cache index', () async {
    await recreate(
      newTelegram: FakeTelegramClient(
        chats: <TgChat>[chat],
        tracks: <int, List<Track>>{-1001: tracks},
      ),
    );
    await store.save(
      PersistedState(
        apiId: '123456',
        apiHash: _apiHash,
        selectedChatIds: <int>{-1001},
        chatsById: <int, TgChat>{-1001: chat},
        tracksByChat: <int, List<Track>>{-1001: tracks},
      ),
    );
    await store.saveAudioCache(<String, AudioCacheEntry>{
      'u-1': AudioCacheEntry(
        key: 'u-1',
        fileId: 1,
        chatId: -1001,
        messageId: 1,
        uniqueId: 'u-1',
        lastUsedMs: DateTime.now().millisecondsSinceEpoch,
        size: 1,
      ),
    });

    await controller.bootstrap();
    await waitUntil(() => controller.phase == AppPhase.home);
    await controller.logOut();
    await waitUntil(() => controller.phase == AppPhase.login);

    expect(await store.loadAudioCache(), isEmpty);
  });

  test('logout clears the library and returns to login', () async {
    await store.save(
      PersistedState(
        apiId: '123456',
        apiHash: _apiHash,
        selectedChatIds: <int>{-1001},
        chatsById: <int, TgChat>{-1001: chat},
        tracksByChat: <int, List<Track>>{-1001: tracks},
      ),
    );
    await recreate(
      newTelegram: FakeTelegramClient(
        chats: <TgChat>[chat],
        tracks: <int, List<Track>>{-1001: tracks},
      ),
    );
    await controller.bootstrap();
    await waitUntil(() => controller.phase == AppPhase.home);

    await controller.logOut();
    await waitUntil(() => controller.phase == AppPhase.login);
    expect(controller.selectedChatIds, isEmpty);
    expect(controller.playlists, isEmpty);
    expect(controller.currentTrack, isNull);
    expect(telegram.loggedOut, isTrue);
  });
}
