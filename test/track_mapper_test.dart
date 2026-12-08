import 'package:flutter_test/flutter_test.dart';
import 'package:telegram_music_player/services/telegram/tdlib_track_mapper.dart';

Map<String, dynamic> _audioMessage({
  String title = '',
  String performer = '',
  String fileName = 'Artist - Song.mp3',
  int duration = 215,
}) {
  return <String, dynamic>{
    'id': 1001,
    'date': 1700000000,
    'content': <String, dynamic>{
      '@type': 'messageAudio',
      'audio': <String, dynamic>{
        'duration': duration,
        'title': title,
        'performer': performer,
        'file_name': fileName,
        'mime_type': 'audio/mpeg',
        // TDLib stores the file object under the `audio` key.
        'audio': <String, dynamic>{
          'id': 7001,
          'size': 123456,
          'remote': <String, dynamic>{'unique_id': 'unique-1'},
        },
      },
    },
  };
}

void main() {
  test('audio message maps with the file from audio.audio', () {
    final track = trackFromTdlibMessage(-1001, _audioMessage());

    expect(track, isNotNull);
    expect(track!.chatId, -1001);
    expect(track.messageId, 1001);
    expect(track.fileId, 7001);
    expect(track.size, 123456);
    expect(track.uniqueId, 'unique-1');
    expect(track.duration, const Duration(seconds: 215));
    // Metadata is empty in this message, so the file name is used.
    expect(track.performer, 'Artist');
    expect(track.displayTitle, 'Song');
  });

  test('audio metadata wins over the file name', () {
    final track = trackFromTdlibMessage(
      -1001,
      _audioMessage(
        title: 'One More Time',
        performer: 'Daft Punk',
        fileName: 'something.mp3',
      ),
    );
    expect(track!.displayTitle, 'One More Time');
    expect(track.displayPerformer, 'Daft Punk');
  });

  test('audio sent as a document maps with document.document file', () {
    final message = <String, dynamic>{
      'id': 2002,
      'date': 1700000100,
      'content': <String, dynamic>{
        '@type': 'messageDocument',
        'document': <String, dynamic>{
          'file_name': 'Nirvana - Come As You Are.flac',
          'mime_type': 'audio/flac',
          'document': <String, dynamic>{
            'id': 8002,
            'size': 999,
            'remote': <String, dynamic>{'unique_id': 'unique-2'},
          },
        },
      },
    };

    final track = trackFromTdlibMessage(-1001, message);
    expect(track, isNotNull);
    expect(track!.fileId, 8002);
    expect(track.performer, 'Nirvana');
    expect(track.displayTitle, 'Come As You Are');
  });

  test('non-audio documents and text messages are ignored', () {
    final pdf = <String, dynamic>{
      'id': 3,
      'date': 1700000200,
      'content': <String, dynamic>{
        '@type': 'messageDocument',
        'document': <String, dynamic>{
          'file_name': 'book.pdf',
          'mime_type': 'application/pdf',
          'document': <String, dynamic>{'id': 9, 'size': 1},
        },
      },
    };
    expect(trackFromTdlibMessage(-1001, pdf), isNull);

    final text = <String, dynamic>{
      'id': 4,
      'date': 1700000300,
      'content': <String, dynamic>{
        '@type': 'messageText',
        'text': <String, dynamic>{'text': 'hello'},
      },
    };
    expect(trackFromTdlibMessage(-1001, text), isNull);
  });

  test('audio without a file object is ignored', () {
    final message = _audioMessage();
    (message['content'] as Map<String, dynamic>)['audio'] = <String, dynamic>{
      'title': 'No file',
    };
    expect(trackFromTdlibMessage(-1001, message), isNull);
  });
}
