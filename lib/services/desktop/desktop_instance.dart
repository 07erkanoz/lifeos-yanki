import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:ffi/ffi.dart';

import '../../l10n/dil.dart';
import '../platform/app_directories.dart';
import '../platform/atomic_file.dart';
import '../voice/ajan_bridge.dart' show AjanBridge;

/// One index owner per user. Subsequent file launches are forwarded over a
/// loopback-only socket authenticated with a per-run random token.
class DesktopInstance {
  /// [message] told with no window of Yankı's own: Windows's message box,
  /// the desktop's notification on Linux and a Mac; never a reason to fail.
  static void tellStuck(String message) {
    stderr.writeln(message);
    try {
      if (Platform.isWindows) {
        final box = DynamicLibrary.open('user32.dll')
            .lookupFunction<
              Int32 Function(IntPtr, Pointer<Utf16>, Pointer<Utf16>, Uint32),
              int Function(int, Pointer<Utf16>, Pointer<Utf16>, int)
            >('MessageBoxW');
        final text = l(
          '{0} Görev Yöneticisi\'nden LifeOS Yankı\'yı kapatıp yeniden açın.',
          [message],
        ).toNativeUtf16();
        final title = 'LifeOS Yankı'.toNativeUtf16();
        // MB_OK | MB_ICONWARNING
        box(0, text, title, 0x30);
        malloc
          ..free(text)
          ..free(title);
      } else if (Platform.isLinux) {
        Process.runSync('notify-send', ['LifeOS Yankı', message]);
      } else if (Platform.isMacOS) {
        // The message given as an argument, never put into the script.
        Process.runSync('osascript', [
          '-e',
          'on run argv',
          '-e',
          'display notification (item 1 of argv) with title "LifeOS Yankı"',
          '-e',
          'end run',
          message,
        ]);
      }
    } catch (_) {}
  }

  final RandomAccessFile _lock;
  final ServerSocket _server;
  final String _token;
  final _requests = StreamController<List<String>>();
  Stream<List<String>> get requests => _requests.stream;
  DesktopInstance._(this._lock, this._server, this._token) {
    _server.listen((socket) async {
      try {
        var bytes = 0;
        final line = await socket
            .timeout(const Duration(seconds: 3))
            .map((chunk) {
              bytes += chunk.length;
              if (bytes > 65536) {
                throw const FormatException('İstek çok büyük.');
              }
              return chunk;
            })
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .first;
        final request = jsonDecode(line) as Map;
        if (request['token'] != _token) return;
        final args = (request['arguments'] as List).cast<String>();
        if (!_requests.isClosed) _requests.add(args);
        socket.write('ok\n');
        await socket.flush();
      } catch (_) {
        /* Ignore stale or unrelated local clients. */
      } finally {
        socket.destroy();
      }
    });
  }
  static Future<DesktopInstance?> acquire(
    List<String> arguments, {
    Directory? directory,
  }) async {
    final dir = directory ?? await supportDirectory();
    await dir.create(recursive: true);
    final lock = await File('${dir.path}/desktop.lock')
        .open(mode: FileMode.append);
    final info = File('${dir.path}/desktop-instance.json');
    try {
      await lock.lock(FileLock.exclusive);
    } on FileSystemException {
      await lock.close();
      // Owner may still be starting. Retry only transport, never document work.
      if (await send(
        withActivation(arguments, Platform.environment),
        directory: dir,
        tries: 20,
      )) {
        return null;
      }
      throw StateError(
        l('LifeOS Yankı arka planda çalışıyor ancak yanıt vermiyor.'),
      );
    }
    try {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final token = List.generate(
        32,
        (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      await replaceFileIfChanged(
        info,
        utf8.encode(jsonEncode({'port': server.port, 'token': token})),
      );
      if (!Platform.isWindows) await Process.run('chmod', ['600', info.path]);
      return DesktopInstance._(lock, server, token);
    } catch (_) {
      await lock.close();
      rethrow;
    }
  }

  /// [arguments] with the desktop's activation token for this launch, as
  /// the running Yankı reads it ([AjanBridge.tokenPrefix]): only the
  /// program the desktop started holds the token, and without it KDE's
  /// focus stealing prevention leaves the running window behind the others
  /// (Wayland's xdg-activation). Unchanged with no token, or one given.
  static List<String> withActivation(
    List<String> arguments,
    Map<String, String> environment,
  ) {
    final token = environment['XDG_ACTIVATION_TOKEN'] ?? '';
    if (token.isEmpty ||
        arguments.any((a) => a.startsWith(AjanBridge.tokenPrefix))) {
      return arguments;
    }
    return [...arguments, '${AjanBridge.tokenPrefix}$token'];
  }

  /// [arguments] handed to the program that holds [directory]'s lock,
  /// without taking it: Folio and Folio Ajan, two programs, tell each
  /// other this way. False when none answers within [tries] tries.
  static Future<bool> send(
    List<String> arguments, {
    Directory? directory,
    int tries = 1,
  }) async {
    final dir = directory ?? await supportDirectory();
    final info = File('${dir.path}/desktop-instance.json');
    for (var attempt = 0; attempt < tries; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      try {
        final data = jsonDecode(await info.readAsString()) as Map;
        final socket = await Socket.connect(
          InternetAddress.loopbackIPv4,
          data['port'] as int,
          timeout: const Duration(seconds: 1),
        );
        try {
          socket.write(
            '${jsonEncode({'token': data['token'], 'arguments': arguments})}\n',
          );
          await socket.flush();
          final reply = await socket
              .cast<List<int>>()
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .first
              .timeout(const Duration(seconds: 2));
          if (reply == 'ok') return true;
        } finally {
          socket.destroy();
        }
      } catch (_) {}
    }
    return false;
  }

  Future<void> close() async {
    await _server.close();
    await _requests.close();
    await _lock.unlock();
    await _lock.close();
  }
}
