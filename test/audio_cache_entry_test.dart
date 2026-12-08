import 'package:flutter_test/flutter_test.dart';
import 'package:telegram_music_player/models/audio_cache_entry.dart';

void main() {
  test('entries older than the retention period are expired', () {
    final now = DateTime.utc(2026, 1, 15, 12);
    const retention = Duration(days: 7);

    AudioCacheEntry entry(int daysAgo) => AudioCacheEntry(
      key: 'u-1',
      fileId: 1,
      lastUsedMs: now.subtract(Duration(days: daysAgo)).millisecondsSinceEpoch,
      size: 10,
    );

    expect(entry(7).isExpired(now, retention), isFalse);
    expect(entry(8).isExpired(now, retention), isTrue);
    expect(entry(1).isExpired(now, retention), isFalse);
  });

  test('touch updates the last usage time and keeps the size', () {
    final old = AudioCacheEntry(
      key: 'u-5',
      fileId: 5,
      chatId: -1001,
      messageId: 7,
      uniqueId: 'u-5',
      lastUsedMs: DateTime.utc(2020).millisecondsSinceEpoch,
      size: 123,
    );
    final now = DateTime.utc(2026, 5, 1);
    final touched = old.touch(now);

    expect(touched.lastUsedMs, now.millisecondsSinceEpoch);
    expect(touched.size, 123);
    expect(touched.isExpired(now, const Duration(days: 7)), isFalse);
  });

  test('JSON round trip', () {
    const entry = AudioCacheEntry(
      key: 'u-7',
      fileId: 7,
      chatId: -1001,
      messageId: 42,
      uniqueId: 'u-7',
      lastUsedMs: 1000,
      size: 2000,
    );
    final restored = AudioCacheEntry.fromJson('u-7', entry.toJson());
    expect(restored, isNotNull);
    expect(restored!.key, 'u-7');
    expect(restored.fileId, 7);
    expect(restored.chatId, -1001);
    expect(restored.messageId, 42);
    expect(restored.uniqueId, 'u-7');
    expect(restored.lastUsedMs, 1000);
    expect(restored.size, 2000);
  });
}
