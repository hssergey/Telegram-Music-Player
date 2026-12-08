import 'chat.dart';
import 'proxy_config.dart';
import 'track.dart';

/// Everything that survives an app restart.
///
/// Library data (chats, playlists, credentials) is saved rarely, while the
/// current playback position is saved into a tiny separate file.
class PersistedState {
  PersistedState({
    this.apiId = '',
    this.apiHash = '',
    this.demoMode = false,
    this.proxy = const ProxyConfig(),
    Set<int>? selectedChatIds,
    Map<int, List<Track>>? tracksByChat,
    Map<int, TgChat>? chatsById,
    int? lastChatId,
    int? lastMessageId,
    int? lastOpenedChatId,
    int lastPositionMs = 0,
    double volume = 0.85,
  }) : selectedChatIds = selectedChatIds ?? <int>{},
       tracksByChat = tracksByChat ?? <int, List<Track>>{},
       chatsById = chatsById ?? <int, TgChat>{},
       _lastChatId = lastChatId,
       _lastMessageId = lastMessageId,
       _lastOpenedChatId = lastOpenedChatId,
       _lastPositionMs = lastPositionMs,
       _volume = volume;

  String apiId;
  String apiHash;
  bool demoMode;
  ProxyConfig proxy;
  Set<int> selectedChatIds;
  Map<int, List<Track>> tracksByChat;
  Map<int, TgChat> chatsById;

  int? _lastChatId;
  int? _lastMessageId;
  int? _lastOpenedChatId;
  int _lastPositionMs;
  double _volume;

  int? get lastChatId => _lastChatId;
  int? get lastMessageId => _lastMessageId;

  /// Playlist the user was looking at, even if nothing was playing.
  int? get lastOpenedChatId => _lastOpenedChatId;
  int get lastPositionMs => _lastPositionMs;
  double get volume => _volume;

  set volume(double value) => _volume = value.clamp(0.0, 1.0);

  bool get hasSavedPlayback => lastChatId != null && lastTrack != null;

  Track? get lastTrack {
    final chatId = _lastChatId;
    final messageId = _lastMessageId;
    if (chatId == null || messageId == null) return null;
    final tracks = tracksByChat[chatId];
    if (tracks == null) return null;
    for (final track in tracks) {
      if (track.messageId == messageId) return track;
    }
    return null;
  }

  List<Track> get lastPlaylist => tracksByChat[_lastChatId] ?? const <Track>[];

  void rememberPlayback({
    required int chatId,
    required int messageId,
    int positionMs = 0,
  }) {
    _lastChatId = chatId;
    _lastMessageId = messageId;
    _lastOpenedChatId = chatId;
    _lastPositionMs = positionMs;
  }

  void rememberOpenedPlaylist(int chatId) => _lastOpenedChatId = chatId;

  void updatePosition(int positionMs) => _lastPositionMs = positionMs;

  void forgetPlayback() {
    _lastChatId = null;
    _lastMessageId = null;
    _lastOpenedChatId = null;
    _lastPositionMs = 0;
  }

  void forgetLibrary() {
    selectedChatIds.clear();
    tracksByChat.clear();
    chatsById.clear();
    forgetPlayback();
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'apiId': apiId,
    'apiHash': apiHash,
    'demoMode': demoMode,
    'proxy': proxy.toJson(),
    'selectedChatIds': selectedChatIds.toList(),
    'chatsById': chatsById.map(
      (key, value) => MapEntry(key.toString(), value.toJson()),
    ),
    'tracksByChat': tracksByChat.map(
      (key, value) => MapEntry(
        key.toString(),
        value.map((track) => track.toJson()).toList(),
      ),
    ),
    'volume': _volume,
  };

  Map<String, dynamic> toPlaybackJson() => <String, dynamic>{
    'chatId': _lastChatId,
    'messageId': _lastMessageId,
    'openedChatId': _lastOpenedChatId,
    'positionMs': _lastPositionMs,
    'volume': _volume,
  };

  void applyPlaybackJson(Map<String, dynamic> json) {
    _lastChatId = (json['chatId'] as num?)?.toInt();
    _lastMessageId = (json['messageId'] as num?)?.toInt();
    _lastOpenedChatId = (json['openedChatId'] as num?)?.toInt() ?? _lastChatId;
    _lastPositionMs = (json['positionMs'] as num?)?.toInt() ?? 0;
    _volume = (json['volume'] as num?)?.toDouble() ?? _volume;
  }

  factory PersistedState.fromJson(Map<String, dynamic> json) {
    final chats = <int, TgChat>{};
    final rawChats = json['chatsById'];
    if (rawChats is Map) {
      for (final entry in rawChats.entries) {
        final key = int.tryParse(entry.key.toString());
        if (key != null && entry.value is Map<String, dynamic>) {
          chats[key] = TgChat.fromJson(entry.value as Map<String, dynamic>);
        }
      }
    }

    final tracks = <int, List<Track>>{};
    final rawTracks = json['tracksByChat'];
    if (rawTracks is Map) {
      for (final entry in rawTracks.entries) {
        final key = int.tryParse(entry.key.toString());
        final list = entry.value;
        if (key != null && list is List) {
          tracks[key] = list
              .whereType<Map<String, dynamic>>()
              .map(Track.fromJson)
              .toList();
        }
      }
    }

    return PersistedState(
      apiId: json['apiId'] as String? ?? '',
      apiHash: json['apiHash'] as String? ?? '',
      demoMode: json['demoMode'] as bool? ?? false,
      proxy: json['proxy'] is Map<String, dynamic>
          ? ProxyConfig.fromJson(json['proxy'] as Map<String, dynamic>)
          : const ProxyConfig(),
      selectedChatIds: (json['selectedChatIds'] as List<dynamic>? ?? <dynamic>[])
          .whereType<num>()
          .map((value) => value.toInt())
          .toSet(),
      tracksByChat: tracks,
      chatsById: chats,
      volume: (json['volume'] as num?)?.toDouble() ?? 0.85,
    );
  }
}
