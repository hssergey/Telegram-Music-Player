import 'package:path/path.dart' as p;

import '../../models/track.dart';

const List<String> _audioExtensions = <String>[
  '.mp3',
  '.m4a',
  '.aac',
  '.flac',
  '.ogg',
  '.oga',
  '.opus',
  '.wav',
  '.wma',
  '.alac',
  '.aiff',
  '.aif',
  '.ape',
];

/// Converts a TDLib `message` object to a [Track] when it contains music.
///
/// Handles both audio messages (`messageAudio`) and audio files sent as
/// documents (`messageDocument`). In TDLib the file object is stored in a field
/// named after the media: `audio.audio` and `document.document`.
Track? trackFromTdlibMessage(int chatId, Map<String, dynamic> message) {
  final content = message['content'];
  if (content is! Map<String, dynamic>) return null;

  Map<String, dynamic>? media;
  String fileName;
  String title;
  String performer;
  Duration duration;

  switch (content['@type']) {
    case 'messageAudio':
      media = content['audio'] as Map<String, dynamic>?;
      if (media == null) return null;
      fileName = media['file_name'] as String? ?? '';
      title = media['title'] as String? ?? '';
      performer = media['performer'] as String? ?? '';
      duration = Duration(seconds: (media['duration'] as num?)?.toInt() ?? 0);
    case 'messageDocument':
      media = content['document'] as Map<String, dynamic>?;
      if (media == null) return null;
      final mime = (media['mime_type'] as String? ?? '').toLowerCase();
      fileName = media['file_name'] as String? ?? '';
      final extension = p.extension(fileName).toLowerCase();
      if (!mime.startsWith('audio/') && !_audioExtensions.contains(extension)) {
        return null;
      }
      title = '';
      performer = '';
      duration = Duration.zero;
    default:
      return null;
  }

  // TDLib names the file field after the media object: `audio.audio` and
  // `document.document` (not a common `file` field).
  final rawFile = media['audio'] ?? media['document'] ?? media['file'];
  if (rawFile is! Map<String, dynamic>) return null;
  final fileId = (rawFile['id'] as num?)?.toInt();
  if (fileId == null) return null;

  final remote = rawFile['remote'];
  final uniqueId = remote is Map<String, dynamic>
      ? (remote['unique_id'] as String? ?? '')
      : '';

  final messageId = (message['id'] as num?)?.toInt() ?? 0;
  final date = (message['date'] as num?)?.toInt() ?? 0;
  final size = (rawFile['size'] as num?)?.toInt() ?? 0;

  if (title.trim().isEmpty && performer.trim().isEmpty && fileName.isNotEmpty) {
    final parts = splitFileName(fileName);
    title = parts.$2;
    performer = parts.$1;
  }

  return Track(
    chatId: chatId,
    messageId: messageId,
    date: date,
    fileId: fileId,
    fileName: fileName,
    title: title,
    performer: performer,
    duration: duration,
    size: size,
    uniqueId: uniqueId,
  );
}

/// Splits a media file name like "Artist - Title.mp3" into artist and title.
(String, String) splitFileName(String fileName) {
  final base = p.basenameWithoutExtension(fileName).trim();
  for (final separator in <String>[' - ', ' – ', ' — ', '_-_', '_']) {
    final index = base.indexOf(separator);
    if (index > 0 && index < base.length - separator.length) {
      final performer = base.substring(0, index).trim();
      final title = base.substring(index + separator.length).trim();
      if (performer.isNotEmpty && title.isNotEmpty) {
        return (performer, title);
      }
    }
  }
  return ('', base);
}
