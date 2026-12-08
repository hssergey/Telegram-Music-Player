/// "3:07", "1:02:11"
String formatDuration(Duration duration) {
  final total = duration.isNegative ? 0 : duration.inSeconds;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}';
  }
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}

/// Russian plural for track counts.
String tracksCount(int count) {
  final mod10 = count % 10;
  final mod100 = count % 100;
  if (mod10 == 1 && mod100 != 11) return '$count трек';
  if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) {
    return '$count трека';
  }
  return '$count треков';
}

String formatBytes(int bytes) {
  if (bytes <= 0) return '0 Б';
  const units = <String>['Б', 'КБ', 'МБ', 'ГБ'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(value >= 100 || unit == 0 ? 0 : 1)} ${units[unit]}';
}

/// Short label for a chat kind.
String chatKindLabel(String kindName) {
  switch (kindName) {
    case 'channel':
      return 'Канал';
    case 'group':
      return 'Группа';
    case 'private':
      return 'Личный чат';
    default:
      return 'Чат';
  }
}

/// Russian plural for chat counts.
String chatsCount(int count) {
  final mod10 = count % 10;
  final mod100 = count % 100;
  if (mod10 == 1 && mod100 != 11) return '$count чат';
  if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) {
    return '$count чата';
  }
  return '$count чатов';
}
