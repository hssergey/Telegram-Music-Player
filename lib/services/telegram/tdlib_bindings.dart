import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

import 'telegram_client.dart';

typedef TdCreateNative = Pointer<Void> Function();
typedef TdCreateDart = Pointer<Void> Function();

typedef TdSendNative = Void Function(Pointer<Void>, Pointer<Utf8>);
typedef TdSendDart = void Function(Pointer<Void>, Pointer<Utf8>);

typedef TdReceiveNative = Pointer<Utf8> Function(Pointer<Void>, Double);
typedef TdReceiveDart = Pointer<Utf8> Function(Pointer<Void>, double);

typedef TdExecuteNative = Pointer<Utf8> Function(Pointer<Void>, Pointer<Utf8>);
typedef TdExecuteDart = Pointer<Utf8> Function(Pointer<Void>, Pointer<Utf8>);

typedef TdDestroyNative = Void Function(Pointer<Void>);
typedef TdDestroyDart = void Function(Pointer<Void>);

/// Thin wrapper around TDLib's JSON C interface (`libtdjson`).
///
/// Works on Linux and Android, because TDLib exposes the same C API on both
/// platforms. The library is loaded lazily so the app can show a helpful error
/// (and offer demo mode) when it has not been built yet.
class TdlibBindings {
  TdlibBindings._(this._library, this.libraryPath);

  final DynamicLibrary _library;
  final String libraryPath;

  late final TdCreateDart create = _library
      .lookupFunction<TdCreateNative, TdCreateDart>('td_json_client_create');

  late final TdSendDart send = _library
      .lookupFunction<TdSendNative, TdSendDart>('td_json_client_send');

  late final TdReceiveDart receive = _library
      .lookupFunction<TdReceiveNative, TdReceiveDart>('td_json_client_receive');

  late final TdExecuteDart execute = _library
      .lookupFunction<TdExecuteNative, TdExecuteDart>(
        'td_json_client_execute',
      );

  late final TdDestroyDart destroy = _library
      .lookupFunction<TdDestroyNative, TdDestroyDart>('td_json_client_destroy');

  static TdlibBindings? _cached;

  /// Loads (and caches) the TDLib shared library.
  static TdlibBindings open() {
    final cached = _cached;
    if (cached != null) return cached;

    final attempts = <String>[];
    for (final candidate in _candidates()) {
      attempts.add(candidate);
      try {
        final resolved = _resolve(candidate);
        final bindings = TdlibBindings._(
          DynamicLibrary.open(resolved),
          resolved,
        );
        _cached = bindings;
        return bindings;
      } catch (_) {
        // Try the next location.
      }
    }

    throw TdlibUnavailableException(
      'Не удалось загрузить libtdjson.so. Соберите TDLib и положите библиотеку '
      'рядом с приложением (или укажите путь через TDLIB_PATH).\n'
      'Попытки: ${attempts.join(', ')}',
    );
  }

  /// Opens the exact same library in another isolate (required by FFI).
  static TdlibBindings openPath(String path) => TdlibBindings._(
    DynamicLibrary.open(path),
    path,
  );

  static Iterable<String> _candidates() sync* {
    final env = Platform.environment['TDLIB_PATH'];
    if (env != null && env.trim().isNotEmpty) yield env.trim();

    if (Platform.isAndroid) {
      yield 'libtdjson.so';
      return;
    }

    final exeDir = p.dirname(Platform.resolvedExecutable);
    yield p.join(exeDir, 'lib', 'libtdjson.so');
    yield p.join(exeDir, 'libtdjson.so');

    // Development convenience: running from the project directory.
    yield p.join(Directory.current.path, 'linux', 'tdlib', 'libtdjson.so');

    yield 'libtdjson.so';
  }

  static String _resolve(String candidate) {
    if (p.isAbsolute(candidate)) {
      if (!File(candidate).existsSync()) {
        throw FileSystemException('TDLib library not found', candidate);
      }
      return candidate;
    }
    return candidate;
  }
}

/// Native caches are owned by the SDK; free only what we allocate ourselves.
void freeNativeString(Pointer<Utf8> pointer) => malloc.free(pointer);
