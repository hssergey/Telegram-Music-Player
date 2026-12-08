import 'package:path/path.dart' as p;

/// One audio file found in a Telegram message.
class Track {
  const Track({
    required this.chatId,
    required this.messageId,
    required this.date,
    required this.fileId,
    required this.fileName,
    required this.title,
    required this.performer,
    required this.duration,
    required this.size,
    required this.uniqueId,
  });

  /// Chat (playlist) this track belongs to.
  final int chatId;

  /// TDLib message identifier. Used to restore the last played track.
  final int messageId;

  /// Unix timestamp of the message.
  final int date;

  /// TDLib file identifier (the audio file itself).
  final int fileId;

  final String fileName;
  final String title;
  final String performer;

  /// Track duration. Zero when unknown (e.g. audio sent as a document).
  final Duration duration;

  /// File size in bytes. Zero when unknown.
  final int size;

  /// Stable remote identifier of the file, if reported by TDLib.
  final String uniqueId;

  String get displayTitle {
    if (title.trim().isNotEmpty) return title.trim();
    if (fileName.trim().isNotEmpty) {
      return p.basenameWithoutExtension(fileName).trim();
    }
    return 'Без названия';
  }

  String get displayPerformer =>
      performer.trim().isNotEmpty ? performer.trim() : 'Неизвестный исполнитель';

  String get searchTitle => displayTitle.toLowerCase();
  String get searchPerformer => displayPerformer.toLowerCase();

  /// Text used for case-insensitive prefix search.
  List<String> get searchKeys => <String>[
    searchPerformer,
    searchTitle,
    '$searchPerformer $searchTitle',
    '$searchPerformer - $searchTitle',
    '$searchPerformer – $searchTitle',
    fileName.toLowerCase(),
  ];

  Map<String, dynamic> toJson() => <String, dynamic>{
    'chatId': chatId,
    'messageId': messageId,
    'date': date,
    'fileId': fileId,
    'fileName': fileName,
    'title': title,
    'performer': performer,
    'durationMs': duration.inMilliseconds,
    'size': size,
    'uniqueId': uniqueId,
  };

  factory Track.fromJson(Map<String, dynamic> json) => Track(
    chatId: (json['chatId'] as num).toInt(),
    messageId: (json['messageId'] as num).toInt(),
    date: (json['date'] as num?)?.toInt() ?? 0,
    fileId: (json['fileId'] as num).toInt(),
    fileName: json['fileName'] as String? ?? '',
    title: json['title'] as String? ?? '',
    performer: json['performer'] as String? ?? '',
    duration: Duration(milliseconds: (json['durationMs'] as num?)?.toInt() ?? 0),
    size: (json['size'] as num?)?.toInt() ?? 0,
    uniqueId: json['uniqueId'] as String? ?? '',
  );

  @override
  bool operator ==(Object other) =>
      other is Track && other.chatId == chatId && other.messageId == messageId;

  @override
  int get hashCode => Object.hash(chatId, messageId);
}
