import 'dart:async';

import 'package:media_kit/media_kit.dart';

/// Minimal audio player abstraction.
///
/// Keeping this interface free of media_kit types makes the playback logic
/// testable and allows swapping the engine later (for example for a native
/// Android background service).
abstract class AudioEngine {
  Stream<Duration> get positions;
  Stream<Duration> get durations;
  Stream<bool> get playingStates;
  Stream<void> get completions;
  Stream<String> get errors;

  Future<void> open(
    String path, {
    Duration startAt = Duration.zero,
    bool autoPlay = true,
  });
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> seek(Duration position);
  Future<void> setVolume(double volume);
  Future<void> dispose();
}

/// media_kit implementation (libmpv on Linux, Media3 on Android via the
/// media_kit Android backend).
class MediaKitAudioEngine implements AudioEngine {
  final Player _player = Player();

  @override
  late final Stream<Duration> positions = _player.stream.position;

  @override
  late final Stream<Duration> durations = _player.stream.duration;

  @override
  late final Stream<bool> playingStates = _player.stream.playing;

  @override
  late final Stream<void> completions = _player.stream.completed
      .where((completed) => completed)
      .map((_) {});

  @override
  late final Stream<String> errors = _player.stream.error;

  @override
  Future<void> open(
    String path, {
    Duration startAt = Duration.zero,
    bool autoPlay = true,
  }) async {
    await _player.open(Media(path), play: false);

    if (startAt > Duration.zero) {
      var knownDuration = _player.state.duration;
      if (knownDuration <= Duration.zero) {
        final ready = Completer<void>();
        late final StreamSubscription<Duration> subscription;
        subscription = _player.stream.duration.listen((duration) {
          if (duration > Duration.zero && !ready.isCompleted) {
            ready.complete();
          }
        });
        try {
          await ready.future.timeout(const Duration(seconds: 8));
        } on TimeoutException {
          // Seek anyway; the player will clamp or ignore it.
        } finally {
          await subscription.cancel();
        }
        knownDuration = _player.state.duration;
      }
      final target = knownDuration > Duration.zero && startAt > knownDuration
          ? knownDuration
          : startAt;
      if (target > Duration.zero) {
        await _player.seek(target);
      }
    }

    if (autoPlay) await _player.play();
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() => _player.stop();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setVolume(double volume) =>
      _player.setVolume((volume.clamp(0.0, 1.0)) * 100);

  @override
  Future<void> dispose() => _player.dispose();
}
