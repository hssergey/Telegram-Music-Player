import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:telegram_music_player/models/chat.dart';
import 'package:telegram_music_player/models/persisted_state.dart';
import 'package:telegram_music_player/models/playlist.dart';
import 'package:telegram_music_player/models/proxy_config.dart';
import 'package:telegram_music_player/models/track.dart';
import 'package:telegram_music_player/services/storage/app_store.dart';

Track _track(int messageId, {String title = 'Track'}) => Track(
  chatId: -1001,
  messageId: messageId,
  date: 1000 + messageId,
  fileId: messageId,
  fileName: '$title.mp3',
  title: title,
  performer: 'Artist',
  duration: const Duration(seconds: 200),
  size: 3000,
  uniqueId: 'unique-$messageId',
);

void main() {
  test('Track survives a JSON round trip', () {
    final track = _track(42, title: 'Song');
    final copy = Track.fromJson(track.toJson());
    expect(copy.chatId, track.chatId);
    expect(copy.messageId, track.messageId);
    expect(copy.fileId, track.fileId);
    expect(copy.title, 'Song');
    expect(copy.duration, track.duration);
    expect(copy.uniqueId, track.uniqueId);
  });

  test('Playlist survives a JSON round trip and keeps order', () {
    final playlist = Playlist(
      chat: const TgChat(id: -1001, title: 'My channel', kind: ChatKind.channel),
      tracks: <Track>[_track(1), _track(2), _track(3)],
      scannedAt: DateTime.utc(2026, 1, 2, 3, 4, 5),
    );
    final copy = Playlist.fromJson(playlist.toJson());
    expect(copy.chat.title, 'My channel');
    expect(copy.chat.kind, ChatKind.channel);
    expect(copy.tracks.map((track) => track.messageId), <int>[1, 2, 3]);
    expect(copy.scannedAt, playlist.scannedAt);
  });

  test('PersistedState library and playback files are separate', () {
    final state = PersistedState(
      apiId: '12345',
      apiHash: 'secret-hash',
      proxy: const ProxyConfig(
        enabled: true,
        host: '127.0.0.1',
        port: 1080,
        username: 'user',
        password: 'pass',
      ),
      selectedChatIds: <int>{-1001},
      chatsById: <int, TgChat>{
        -1001: const TgChat(
          id: -1001,
          title: 'Channel',
          kind: ChatKind.channel,
        ),
      },
      tracksByChat: <int, List<Track>>{
        -1001: <Track>[_track(1), _track(2)],
      },
      volume: 0.42,
    );
    state.rememberPlayback(chatId: -1001, messageId: 2, positionMs: 45000);

    final libraryJson = state.toJson();
    expect(libraryJson.containsKey('lastChatId'), isFalse);
    expect(libraryJson.containsKey('lastPositionMs'), isFalse);
    expect(libraryJson['selectedChatIds'], <int>[-1001]);
    expect(libraryJson['volume'], 0.42);

    final playbackJson = state.toPlaybackJson();
    expect(playbackJson['chatId'], -1001);
    expect(playbackJson['messageId'], 2);
    expect(playbackJson['openedChatId'], -1001);
    expect(playbackJson['positionMs'], 45000);

    final restored = PersistedState.fromJson(libraryJson)
      ..applyPlaybackJson(playbackJson);
    expect(restored.apiId, '12345');
    expect(restored.proxy.host, '127.0.0.1');
    expect(restored.selectedChatIds, <int>{-1001});
    expect(restored.tracksByChat[-1001]!.length, 2);
    expect(restored.lastTrack?.messageId, 2);
    expect(restored.lastPositionMs, 45000);
    expect(restored.volume, 0.42);
  });

  test('volume is clamped', () {
    final state = PersistedState();
    state.volume = 2;
    expect(state.volume, 1.0);
    state.volume = -1;
    expect(state.volume, 0.0);
  });

  test('AppStore persists library and playback and tolerates corruption', () async {
    final dir = await Directory.systemTemp.createTemp('tg_music_store_test');
    addTearDown(() => dir.delete(recursive: true));
    final store = AppStore(dir.path);

    final state = PersistedState(
      apiId: '7',
      apiHash: 'hash',
      selectedChatIds: <int>{5},
    );
    state.rememberPlayback(chatId: 5, messageId: 9, positionMs: 1234);
    await store.save(state);
    await store.savePlayback(state);

    final loaded = await AppStore(dir.path).load();
    expect(loaded.selectedChatIds, <int>{5});
    expect(loaded.apiId, '7');
    expect(loaded.lastMessageId, 9);
    expect(loaded.lastPositionMs, 1234);

    // Corrupt the library file: the app must still start with defaults.
    await File(store.statePath).writeAsString('{not json');
    final fallback = await AppStore(dir.path).load();
    expect(fallback.selectedChatIds, isEmpty);
    expect(fallback.lastMessageId, 9);
  });

  test('AppStore serializes concurrent writes without corruption', () async {
    final dir = await Directory.systemTemp.createTemp('tg_music_store_race');
    addTearDown(() => dir.delete(recursive: true));
    final store = AppStore(dir.path);
    final state = PersistedState();

    await Future.wait<void>(<Future<void>>[
      for (var i = 0; i < 40; i++)
        store.savePlayback(
          state..rememberPlayback(chatId: 1, messageId: i, positionMs: i),
        ),
    ]);

    final loaded = await AppStore(dir.path).load();
    expect(loaded.lastMessageId, isNotNull);
    expect(
      File(store.playbackPath).existsSync(),
      isTrue,
    );
  });
}
