import '../../models/chat.dart';

/// Converts a TDLib `chat` object into the app's [TgChat].
///
/// The "Saved Messages" chat is special: TDLib reports it as a private chat
/// with the current user and titles it with the user's own name. Telegram
/// clients display it as "Избранное"/"Saved Messages", so we detect it by
/// comparing its user id with [currentUserId].
TgChat? tgChatFromTdlib(
  Map<String, dynamic> chat, {
  int? currentUserId,
}) {
  final type = chat['type'];
  if (type is! Map<String, dynamic>) return null;
  if (type['@type'] == 'chatTypeSecret') return null;

  final isSavedMessages = currentUserId != null &&
      type['@type'] == 'chatTypePrivate' &&
      (type['user_id'] as num?)?.toInt() == currentUserId;

  var title = (chat['title'] as String? ?? '').trim();
  if (isSavedMessages) title = 'Избранное';
  if (title.isEmpty) title = 'Без названия';

  return TgChat(
    id: (chat['id'] as num).toInt(),
    title: title,
    kind: ChatKind.fromTdlibType(type),
    isSavedMessages: isSavedMessages,
  );
}
