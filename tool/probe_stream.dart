// Diagnostics: verifies progressive HTTP streaming of a Telegram audio file
// using the real TDLib database. The application must be closed.
//
// Usage:
//   dart run tool/probe_stream.dart <chatId> <messageId> <appDataDir>
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:telegram_music_player/models/auth_state.dart';
import 'package:telegram_music_player/models/persisted_state.dart';
import 'package:telegram_music_player/models/track.dart';
import 'package:telegram_music_player/services/audio/audio_stream_server.dart';
import 'package:telegram_music_player/services/telegram/tdlib_client.dart';
import 'package:telegram_music_player/services/telegram/telegram_client.dart';

Future<void> main(List<String> args) async {
  if (args.length < 3) {
    stderr.writeln(
      'Usage: dart run tool/probe_stream.dart <chatId> <messageId> <appDataDir>',
    );
    exit(64);
  }

  final chatId = int.parse(args[0]);
  final messageId = int.parse(args[1]);
  final dataDir = args[2];
  final state = PersistedState.fromJson(
    jsonDecode(File(p.join(dataDir, 'state.json')).readAsStringSync())
        as Map<String, dynamic>,
  );
  final tracks = state.tracksByChat[chatId] ?? const <Track>[];
  final track = tracks.firstWhere((item) => item.messageId == messageId);

  stdout.writeln(
    'track: ${track.displayPerformer} - ${track.displayTitle} '
    '(${track.size} bytes)',
  );

  final client = TdlibClient();
  await client.initialize(
    TdlibConfig(
      apiId: state.apiId,
      apiHash: state.apiHash,
      databaseDirectory: p.join(dataDir, 'tdlib', 'database'),
      filesDirectory: p.join(dataDir, 'tdlib', 'files'),
      proxy: state.proxy,
      deviceModel: 'tg-music-probe',
    ),
  );

  var ready = client.authState.isReady;
  if (!ready) {
    ready = await client.authStates
        .any((state) => state.step == AuthStep.ready)
        .timeout(const Duration(seconds: 60), onTimeout: () => false);
  }
  if (!ready) {
    stderr.writeln('TDLib did not become ready: ${client.authState.step}');
    await client.dispose();
    exit(1);
  }

  final fresh = await client.resolveTrack(track) ?? track;
  stdout.writeln('resolved: fileId=${fresh.fileId} unique=${fresh.uniqueId}');

  final server = AudioStreamServer(
    prepare: client.prepareAudioStream,
    read: client.readAudioRange,
  );
  await server.start();
  final url = await server.urlFor(fresh);
  stdout.writeln('url: $url');

  final probe = await Process.run('timeout', <String>[
    '60',
    'ffprobe',
    '-v',
    'error',
    '-show_entries',
    'format=duration,bit_rate',
    '-of',
    'default=noprint_wrappers=1',
    url.toString(),
  ]);
  stdout.writeln('ffprobe exit=${probe.exitCode}');
  stdout.writeln(probe.stdout.toString().trim());
  final probeError = probe.stderr.toString().trim();
  if (probeError.isNotEmpty) stderr.writeln(probeError);

  final seek = await Process.run('timeout', <String>[
    '60',
    'ffmpeg',
    '-v',
    'error',
    '-ss',
    '30',
    '-i',
    url.toString(),
    '-t',
    '1',
    '-f',
    'null',
    '-',
  ]);
  stdout.writeln('ffmpeg seek exit=${seek.exitCode}');
  final seekError = seek.stderr.toString().trim();
  if (seekError.isNotEmpty) stderr.writeln(seekError);

  await server.dispose();
  await client.dispose();
}
