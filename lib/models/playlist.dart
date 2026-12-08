import 'chat.dart';
import 'track.dart';

/// A playlist is simply a Telegram chat plus all audio messages found in it.
///
/// [tracks] are ordered chronologically: the oldest message comes first,
/// the newest one comes last.
class Playlist {
  const Playlist({
    required this.chat,
    required this.tracks,
    required this.scannedAt,
  });

  final TgChat chat;
  final List<Track> tracks;
  final DateTime scannedAt;

  int get totalDurationSeconds =>
      tracks.fold(0, (sum, track) => sum + track.duration.inSeconds);

  Playlist copyWith({List<Track>? tracks, DateTime? scannedAt}) => Playlist(
    chat: chat,
    tracks: tracks ?? this.tracks,
    scannedAt: scannedAt ?? this.scannedAt,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'chat': chat.toJson(),
    'tracks': tracks.map((track) => track.toJson()).toList(),
    'scannedAt': scannedAt.toIso8601String(),
  };

  factory Playlist.fromJson(Map<String, dynamic> json) => Playlist(
    chat: TgChat.fromJson(json['chat'] as Map<String, dynamic>),
    tracks: (json['tracks'] as List<dynamic>? ?? <dynamic>[])
        .map((item) => Track.fromJson(item as Map<String, dynamic>))
        .toList(growable: false),
    scannedAt:
        DateTime.tryParse(json['scannedAt'] as String? ?? '') ?? DateTime.now(),
  );
}
