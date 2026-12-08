import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../models/audio_cache_entry.dart';
import '../../models/persisted_state.dart';

/// Reads and writes the app state.
///
/// * `state.json` — account settings, selected chats and scanned playlists.
/// * `playback.json` — current playlist/track/position, written every few
///   seconds while playing (kept separate to make frequent writes cheap).
class AppStore {
  AppStore(String directory) : _directory = directory;

  final String _directory;
  Future<void> _writeQueue = Future<void>.value();

  String get directory => _directory;
  String get statePath => p.join(_directory, 'state.json');
  String get playbackPath => p.join(_directory, 'playback.json');
  String get audioCachePath => p.join(_directory, 'audio_cache.json');

  Future<PersistedState> load() async {
    final state = await _readState();
    final playback = await _readJson(File(playbackPath));
    if (playback != null) state.applyPlaybackJson(playback);
    return state;
  }

  Future<PersistedState> _readState() async {
    final json = await _readJson(File(statePath));
    if (json == null) return PersistedState();
    try {
      return PersistedState.fromJson(json);
    } catch (_) {
      // A corrupted state file must never block the app from starting.
      return PersistedState();
    }
  }

  Future<Map<String, dynamic>?> _readJson(File file) async {
    try {
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> save(PersistedState state) =>
      _writeJson(statePath, state.toJson());

  Future<void> savePlayback(PersistedState state) =>
      _writeJson(playbackPath, state.toPlaybackJson());

  Future<Map<String, AudioCacheEntry>> loadAudioCache() async {
    final json = await _readJson(File(audioCachePath));
    final rawEntries = json?['entries'];
    if (rawEntries is! Map) return <String, AudioCacheEntry>{};

    final result = <String, AudioCacheEntry>{};
    for (final entry in rawEntries.entries) {
      final key = entry.key.toString();
      final value = entry.value;
      if (value is! Map<String, dynamic>) continue;
      final parsed = AudioCacheEntry.fromJson(key, value);
      if (parsed != null) result[key] = parsed;
    }
    return result;
  }

  Future<void> saveAudioCache(Map<String, AudioCacheEntry> entries) {
    return _writeJson(audioCachePath, <String, dynamic>{
      'entries': <String, dynamic>{
        for (final entry in entries.values) entry.key: entry.toJson(),
      },
    });
  }

  /// Serializes writes so concurrent position saves cannot race on the same
  /// temporary file.
  Future<void> _writeJson(String path, Map<String, dynamic> data) {
    final result = _writeQueue.then((_) => _performWrite(path, data));
    _writeQueue = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<void> _performWrite(String path, Map<String, dynamic> data) async {
    final dir = Directory(_directory);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final tmp = File('$path.tmp');
    await tmp.writeAsString(jsonEncode(data), flush: true);
    await tmp.rename(path);
  }
}
