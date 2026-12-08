import 'package:flutter_test/flutter_test.dart';
import 'package:telegram_music_player/models/track.dart';
import 'package:telegram_music_player/utils/search.dart';

Track _track({
  required int messageId,
  String performer = '',
  String title = '',
  String fileName = 'file.mp3',
}) {
  return Track(
    chatId: 1,
    messageId: messageId,
    date: messageId,
    fileId: messageId,
    fileName: fileName,
    title: title,
    performer: performer,
    duration: const Duration(seconds: 100),
    size: 1000,
    uniqueId: 'u$messageId',
  );
}

void main() {
  group('findTrackIndexByPrefix', () {
    final tracks = <Track>[
      _track(messageId: 1, performer: 'Daft Punk', title: 'One More Time'),
      _track(messageId: 2, performer: 'Radiohead', title: 'Karma Police'),
      _track(messageId: 3, performer: 'Nirvana', title: 'Come As You Are'),
      _track(messageId: 4, performer: 'The Weeknd', title: 'Blinding Lights'),
      _track(messageId: 5, performer: 'Massive Attack', title: 'Teardrop'),
    ];

    test('matches artist prefix case-insensitively', () {
      expect(findTrackIndexByPrefix(tracks, 'daf'), 0);
      expect(findTrackIndexByPrefix(tracks, '  RADIO'), 1);
      expect(findTrackIndexByPrefix(tracks, 'nir'), 2);
    });

    test('matches title prefix', () {
      expect(findTrackIndexByPrefix(tracks, 'karma'), 1);
      expect(findTrackIndexByPrefix(tracks, 'blinding'), 3);
      expect(findTrackIndexByPrefix(tracks, 'come as'), 2);
    });

    test('matches "artist - title"', () {
      expect(findTrackIndexByPrefix(tracks, 'the weeknd b'), 3);
    });

    test('falls back to substring match', () {
      expect(findTrackIndexByPrefix(tracks, 'police'), 1);
      expect(findTrackIndexByPrefix(tracks, 'attack'), 4);
    });

    test('returns null for empty or missing query', () {
      expect(findTrackIndexByPrefix(tracks, ''), isNull);
      expect(findTrackIndexByPrefix(tracks, '   '), isNull);
      expect(findTrackIndexByPrefix(tracks, 'zzz'), isNull);
    });

    test('prefers prefix match over earlier substring match', () {
      final list = <Track>[
        _track(messageId: 1, performer: 'Super', title: 'All Star'),
        _track(messageId: 2, performer: 'Star', title: 'Boy'),
      ];
      expect(findTrackIndexByPrefix(list, 'star'), 1);
    });
  });
}
