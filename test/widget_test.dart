import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telegram_music_player/app.dart';
import 'package:telegram_music_player/models/chat.dart';
import 'package:telegram_music_player/models/persisted_state.dart';
import 'package:telegram_music_player/models/track.dart';
import 'package:telegram_music_player/services/app_controller.dart';
import 'package:telegram_music_player/services/storage/app_store.dart';

import 'fakes.dart';

const String _apiHash = '0123456789abcdef0123456789abcdef';

Track _track(int chatId, int index) => Track(
  chatId: chatId,
  messageId: index,
  date: 1000 + index,
  fileId: index,
  fileName: 'song$index.mp3',
  title: 'Song $index',
  performer: 'Artist $index',
  duration: const Duration(minutes: 3),
  size: 1000,
  uniqueId: 'u-$index',
);

/// Waits for a controller phase while alternating real time (file I/O, fake
/// network) and fake-async frames (UI callbacks).
Future<void> settlePhase(
  WidgetTester tester,
  bool Function() predicate,
) async {
  for (var i = 0; i < 400; i++) {
    if (predicate()) {
      await tester.pump();
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
  throw StateError('Condition was not met');
}

void main() {
  testWidgets('chat selection shows the required title and builds playlists', (
    tester,
  ) async {
    late Directory dir;
    late AppStore store;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('tg_music_widget');
      store = AppStore(dir.path);
    });
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    const chat = TgChat(
      id: -1001,
      title: 'Мой канал',
      kind: ChatKind.channel,
    );
    final tracks = <Track>[
      for (var i = 1; i <= 30; i++) _track(-1001, i),
    ];
    final telegram = FakeTelegramClient(
      chats: const <TgChat>[chat],
      tracks: <int, List<Track>>{-1001: tracks},
    );
    final controller = AppController(
      store: store,
      createTelegram: () => telegram,
      audio: FakeAudioEngine(),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(TgMusicApp(controller: controller));
    await tester.runAsync(() async {
      await store.save(PersistedState(apiId: '123456', apiHash: _apiHash));
      await controller.bootstrap();
    });
    await settlePhase(tester, () => controller.phase == AppPhase.chatSelection);
    await tester.pumpAndSettle();

    expect(
      find.text('Выберите чаты/каналы для хранения музыки'),
      findsOneWidget,
    );
    expect(find.text('Мой канал'), findsOneWidget);

    await tester.tap(find.text('Мой канал'));
    await tester.pump();
    await tester.tap(find.text('Продолжить'));
    await settlePhase(tester, () => controller.phase == AppPhase.home);
    await tester.pumpAndSettle();

    expect(find.text('Моя музыка'), findsOneWidget);
    expect(controller.playlists.single.tracks.length, 30);
  });

  testWidgets('typing in playlist search jumps to the matching track', (
    tester,
  ) async {
    late Directory dir;
    late AppStore store;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('tg_music_widget2');
      store = AppStore(dir.path);
    });
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    const chat = TgChat(
      id: -1001,
      title: 'Мой канал',
      kind: ChatKind.channel,
    );
    final tracks = <Track>[
      for (var i = 1; i <= 40; i++) _track(-1001, i),
    ];
    final telegram = FakeTelegramClient(
      chats: const <TgChat>[chat],
      tracks: <int, List<Track>>{-1001: tracks},
    );
    final controller = AppController(
      store: store,
      createTelegram: () => telegram,
      audio: FakeAudioEngine(),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(TgMusicApp(controller: controller));
    await tester.runAsync(() async {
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
    });
    await settlePhase(tester, () => controller.phase == AppPhase.home);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Мой канал'));
    await tester.pumpAndSettle();

    // The last track is outside the viewport on the test screen.
    expect(find.text('Song 40'), findsNothing);

    await tester.enterText(find.byType(TextField), 'Artist 40');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('Song 40'), findsOneWidget);
  });
}
