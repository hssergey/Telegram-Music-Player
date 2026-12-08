// Diagnostic helper: resolves one track from its Telegram message and tries to
// download it. Usage:
//   dart run tool/probe_download.dart <chatId> <messageId> <appDataDir>
// The app must be closed while this runs (TDLib locks its database).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:telegram_music_player/models/auth_state.dart';
import 'package:telegram_music_player/models/persisted_state.dart';
import 'package:telegram_music_player/models/track.dart';
import 'package:telegram_music_player/services/telegram/tdlib_client.dart';
import 'package:telegram_music_player/services/telegram/telegram_client.dart';

Future<void> main(List<String> args) async {
  if (args.length < 3) {
    stderr.writeln(
      'Usage: dart run tool/probe_download.dart <chatId> <messageId> <appDataDir>',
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

  stdout.writeln('track: ${track.displayPerformer} - ${track.displayTitle}');
  stdout.writeln(
    'stored fileId=${track.fileId} unique=${track.uniqueId} size=${track.size}',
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

  final fresh = await client.resolveTrack(track);
  stdout.writeln(
    'resolved: fileId=${fresh?.fileId} unique=${fresh?.uniqueId} '
    'title="${fresh?.displayTitle}"',
  );

  final effective = fresh ?? track;
  try {
    final path = await client.downloadTrack(
      effective,
      onProgress: (downloaded, total) {
        if (total > 0 && downloaded >= total) {
          stdout.writeln('progress: complete ($downloaded bytes)');
        }
      },
    );
    stdout.writeln('downloaded path: $path');
    stdout.writeln('local size: ${File(path).lengthSync()}');
  } catch (error) {
    stderr.writeln('DOWNLOAD ERROR: $error');
    await client.dispose();
    exit(2);
  }

  await client.dispose();
}
