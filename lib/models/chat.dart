/// A Telegram chat, group or channel that can be used as a music playlist.
enum ChatKind {
  private('Личный чат'),
  group('Группа'),
  channel('Канал');

  const ChatKind(this.label);

  final String label;

  static ChatKind fromTdlibType(Map<String, dynamic> type) {
    switch (type['@type']) {
      case 'chatTypePrivate':
      case 'chatTypeSecret':
        return ChatKind.private;
      case 'chatTypeBasicGroup':
        return ChatKind.group;
      case 'chatTypeSupergroup':
        return type['is_channel'] == true ? ChatKind.channel : ChatKind.group;
      default:
        return ChatKind.group;
    }
  }

  static ChatKind fromName(String? name) => ChatKind.values.firstWhere(
    (kind) => kind.name == name,
    orElse: () => ChatKind.group,
  );
}

class TgChat {
  const TgChat({
    required this.id,
    required this.title,
    required this.kind,
    this.username,
    this.isSavedMessages = false,
  });

  final int id;
  final String title;
  final ChatKind kind;
  final String? username;

  /// True for the special "Saved Messages" chat with yourself. TDLib calls it
  /// after the user's own name, so the app shows «Избранное» instead.
  final bool isSavedMessages;

  String get kindLabel => isSavedMessages ? 'Личные заметки' : kind.label;

  String get initials {
    final words = title.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return '#';
    if (words.length == 1) return _firstLetter(words.first);
    return _firstLetter(words.first) + _firstLetter(words[1]);
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'title': title,
    'kind': kind.name,
    if (username != null) 'username': username,
    'isSavedMessages': isSavedMessages,
  };

  factory TgChat.fromJson(Map<String, dynamic> json) => TgChat(
    id: (json['id'] as num).toInt(),
    title: json['title'] as String? ?? '',
    kind: ChatKind.fromName(json['kind'] as String?),
    username: json['username'] as String?,
    isSavedMessages: json['isSavedMessages'] as bool? ?? false,
  );

  static String _firstLetter(String value) =>
      value.isEmpty ? '' : value.substring(0, 1).toUpperCase();
}
