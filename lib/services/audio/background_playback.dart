import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// Android foreground playback service and MediaSession bridge.
///
/// Playback itself runs in Flutter/media_kit; the native service keeps the
/// process alive, shows the media notification and reports audio-focus events
/// (ducking for navigation prompts, pausing for calls).
class BackgroundPlayback {
  static const MethodChannel _channel = MethodChannel('tg_music/playback');

  bool get isSupported => Platform.isAndroid;

  bool _initialized = false;

  void initialize({
    required Future<void> Function() onPlay,
    required Future<void> Function() onPause,
    required Future<void> Function() onToggle,
    required Future<void> Function() onNext,
    required Future<void> Function() onPrevious,
    required Future<void> Function(Duration position) onSeek,
    required void Function(bool ducked) onDuck,
    required Future<void> Function() onFocusPause,
    required Future<void> Function() onFocusResume,
    required Future<void> Function() onFocusLoss,
  }) {
    if (!isSupported || _initialized) return;
    _initialized = true;

    _channel.setMethodCallHandler((call) async {
      try {
        switch (call.method) {
          case 'play':
            await onPlay();
          case 'pause':
            await onPause();
          case 'toggle':
            await onToggle();
          case 'next':
            await onNext();
          case 'previous':
            await onPrevious();
          case 'seek':
            final milliseconds = (call.arguments as num?)?.toInt() ?? 0;
            await onSeek(Duration(milliseconds: milliseconds));
          case 'focusDuck':
            onDuck(true);
          case 'focusUnduck':
            onDuck(false);
          case 'focusPause':
            await onFocusPause();
          case 'focusResume':
            await onFocusResume();
          case 'focusLoss':
            await onFocusLoss();
          default:
            break;
        }
      } catch (_) {
        // Playback commands from the notification must never crash the app.
      }
      return null;
    });
  }

  Future<void> update({
    required String title,
    required String artist,
    required bool playing,
    required Duration position,
    required Duration duration,
    required bool hasPrevious,
    required bool hasNext,
  }) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('update', <String, dynamic>{
        'title': title,
        'artist': artist,
        'playing': playing,
        'position': position.inMilliseconds,
        'duration': duration.inMilliseconds,
        'hasPrevious': hasPrevious,
        'hasNext': hasNext,
      });
    } on PlatformException {
      // The native side may be unavailable during shutdown.
    } on MissingPluginException {
      // Running in tests or on a platform without the service.
    }
  }

  Future<void> stop() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } on PlatformException {
      // Ignore.
    } on MissingPluginException {
      // Ignore.
    }
  }
}
