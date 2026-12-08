import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'services/app_controller.dart';
import 'services/audio/audio_engine.dart';
import 'services/storage/app_store.dart';
import 'services/telegram/tdlib_client.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  final supportDirectory = await getApplicationSupportDirectory();
  final store = AppStore(supportDirectory.path);
  final controller = AppController(
    store: store,
    createTelegram: TdlibClient.new,
    audio: MediaKitAudioEngine(),
  );

  runApp(TgMusicApp(controller: controller));
  unawaited(controller.bootstrap());
}
