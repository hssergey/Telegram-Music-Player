import 'package:flutter_test/flutter_test.dart';
import 'package:telegram_music_player/models/chat.dart';
import 'package:telegram_music_player/services/telegram/tdlib_chat_mapper.dart';

void main() {
  test('Saved Messages is detected and titled «Избранное»', () {
    final chat = tgChatFromTdlib(
      <String, dynamic>{
        'id': 42,
        'title': 'Sergey',
        'type': <String, dynamic>{
          '@type': 'chatTypePrivate',
          'user_id': 777,
        },
      },
      currentUserId: 777,
    );

    expect(chat, isNotNull);
    expect(chat!.title, 'Избранное');
    expect(chat.isSavedMessages, isTrue);
    expect(chat.kind, ChatKind.private);
    expect(chat.kindLabel, 'Личные заметки');
    expect(chat.title.toLowerCase(), contains('избранное'));
  });

  test('a regular private chat keeps its own title', () {
    final chat = tgChatFromTdlib(
      <String, dynamic>{
        'id': 43,
        'title': 'Alice',
        'type': <String, dynamic>{
          '@type': 'chatTypePrivate',
          'user_id': 555,
        },
      },
      currentUserId: 777,
    );

    expect(chat!.title, 'Alice');
    expect(chat.isSavedMessages, isFalse);
    expect(chat.kindLabel, 'Личный чат');
  });

  test('channels and groups map to their kinds', () {
    final channel = tgChatFromTdlib(
      <String, dynamic>{
        'id': -1001,
        'title': 'Music channel',
        'type': <String, dynamic>{
          '@type': 'chatTypeSupergroup',
          'is_channel': true,
        },
      },
      currentUserId: 777,
    );
    expect(channel!.kind, ChatKind.channel);
    expect(channel.title, 'Music channel');

    final group = tgChatFromTdlib(
      <String, dynamic>{
        'id': -1002,
        'title': 'Music group',
        'type': <String, dynamic>{
          '@type': 'chatTypeSupergroup',
          'is_channel': false,
        },
      },
      currentUserId: 777,
    );
    expect(group!.kind, ChatKind.group);
  });

  test('secret chats are skipped and empty titles have a fallback', () {
    expect(
      tgChatFromTdlib(
        <String, dynamic>{
          'id': 1,
          'title': 'Secret',
          'type': <String, dynamic>{'@type': 'chatTypeSecret'},
        },
        currentUserId: 777,
      ),
      isNull,
    );

    final empty = tgChatFromTdlib(
      <String, dynamic>{
        'id': 2,
        'title': '  ',
        'type': <String, dynamic>{
          '@type': 'chatTypePrivate',
          'user_id': 5,
        },
      },
      currentUserId: 777,
    );
    expect(empty!.title, 'Без названия');
  });

  test('without the current user id Saved Messages cannot be detected', () {
    final chat = tgChatFromTdlib(
      <String, dynamic>{
        'id': 42,
        'title': 'Sergey',
        'type': <String, dynamic>{
          '@type': 'chatTypePrivate',
          'user_id': 777,
        },
      },
    );
    expect(chat!.title, 'Sergey');
    expect(chat.isSavedMessages, isFalse);
  });
}
