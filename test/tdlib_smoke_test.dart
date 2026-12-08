import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:telegram_music_player/services/telegram/tdlib_bindings.dart';

/// Verifies that the bundled TDLib shared library is loadable and its JSON
/// interface is callable. Skipped when TDLib has not been built yet.
void main() {
  final libraryFile = File('linux/tdlib/libtdjson.so');
  test(
    'TDLib JSON interface loads and executes a request',
    () {
      final bindings = TdlibBindings.open();
      final request = jsonEncode(<String, dynamic>{
        '@type': 'getTextEntities',
        'text': '@tgmusic #music',
      }).toNativeUtf8();
      late final String response;
      try {
        final pointer = bindings.execute(nullptr, request);
        expect(pointer, isNot(nullptr));
        response = pointer.toDartString();
      } finally {
        malloc.free(request);
      }
      final decoded = jsonDecode(response) as Map<String, dynamic>;
      expect(decoded['@type'], 'textEntities');
      final entities = decoded['entities'] as List<dynamic>;
      expect(entities, isNotEmpty);
    },
    skip: libraryFile.existsSync()
        ? false
        : 'linux/tdlib/libtdjson.so not built (run scripts/build_tdlib_linux.sh)',
  );
}
