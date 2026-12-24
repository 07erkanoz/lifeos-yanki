import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../platform/app_directories.dart';
import 'live_session.dart';

/// The microphone without what the loudspeaker plays: PipeWire's own echo
/// canceller (WebRTC's, as browsers and Codex's voice use), run for the
/// length of a conversation. Everything the computer plays is taken out,
/// Yankı's voice and music alike, so that the person is heard over them.
///
/// It is a small program of its own beside the sound server: nothing in the
/// person's sound settings changes, and it is gone when the conversation
/// ends or Yankı does (its standard input closes). The other programs'
/// microphone and the loudspeaker stay as they are.
class EchoCanceller {
  EchoCanceller({this.program = 'pipewire'});
  final String program;

  Process? _server, _ear;
  StreamSubscription<List<int>>? _in;
  int _opens = 0;

  bool get on => _in != null;

  /// How long its microphone is waited for; it takes some 50 ms.
  static const _patience = Duration(milliseconds: 1500);

  /// 40 ms pieces: what Live wants.
  static const _piece = LiveSession.inputRate * 2 * 40 ~/ 1000;

  static String get source => 'lifeos-yanki-mikrofon-$pid';

  /// PipeWire's settings for it. The new microphone's priority is the
  /// lowest: it never becomes the computer's own.
  static String settings() =>
      '''
context.properties = { log.level = 0 }
context.spa-libs = {
    audio.convert.* = audioconvert/libspa-audioconvert
    support.*       = support/libspa-support
}
context.modules = [
    { name = libpipewire-module-rt args = {} flags = [ ifexists nofail ] }
    { name = libpipewire-module-protocol-native }
    { name = libpipewire-module-client-node }
    { name = libpipewire-module-adapter }
    { name = libpipewire-module-echo-cancel
      args = {
        library.name = aec/libspa-aec-webrtc
        monitor.mode = true
        audio.rate = 48000
        audio.channels = 1
        audio.position = [ MONO ]
        capture.props = { node.name = "lifeos-yanki-kulak-$pid" node.description = "LifeOS Yankı" }
        source.props = {
          node.name = "$source"
          node.description = "LifeOS Yankı"
          priority.session = 1
          priority.driver = 1
        }
        sink.props = { node.name = "lifeos-yanki-hoparlor-$pid" }
        aec.args = { webrtc.noise_suppression = true webrtc.gain_control = false }
      }
    }
]
''';

  /// Opens it, 16-bit mono at [LiveSession.inputRate] to [take]; false where
  /// it cannot be had. [lost]: it ended by itself.
  Future<bool> open(
    void Function(Uint8List pcm) take, {
    VoidCallback? lost,
  }) async {
    if (!Platform.isLinux) return false;
    if (on) return true;
    final mine = ++_opens;
    try {
      final dir = Directory(p.join((await supportDirectory()).path, 'ses'));
      await dir.create(recursive: true);
      final conf = File(p.join(dir.path, 'yanki-giderme.conf'));
      await conf.writeAsString(settings(), flush: true);
      // The shell ends it when Yankı is gone, however it went.
      final server = await Process.start('sh', [
        '-c',
        r'"$0" -c "$1" >/dev/null 2>&1 & s=$!; cat >/dev/null; kill $s',
        program,
        conf.path,
      ]);
      server.stdin.done.ignore();
      if (mine != _opens) {
        await _end(server);
        return false;
      }
      _server = server;
      unawaited(server.stdout.drain<void>());
      unawaited(server.stderr.drain<void>());
      if (!await _there(mine) || mine != _opens) {
        if (mine == _opens) await close();
        return false;
      }
      final ear = await Process.start('parec', [
        '--raw',
        '--device=$source',
        '--format=s16le',
        '--rate=${LiveSession.inputRate}',
        '--channels=1',
        '--latency-msec=30',
        '--client-name=LifeOS Yankı',
      ]);
      if (mine != _opens) {
        ear.kill();
        return false;
      }
      _ear = ear;
      unawaited(ear.stderr.drain<void>());
      final first = Completer<bool>();
      var held = BytesBuilder(copy: false);
      _in = ear.stdout.listen(
        (data) {
          if (!first.isCompleted) first.complete(true);
          held.add(data);
          if (held.length < _piece) return;
          final all = held.takeBytes();
          final whole = all.length - all.length % 2;
          for (var at = 0; at < whole; at += _piece) {
            final to = at + _piece > whole ? whole : at + _piece;
            if (to - at < _piece) {
              held.add(all.sublist(at));
              return;
            }
            take(Uint8List.fromList(all.sublist(at, to)));
          }
          if (whole < all.length) held.add(all.sublist(whole));
        },
        onDone: () {
          if (!first.isCompleted) return first.complete(false);
          if (mine != _opens) return;
          unawaited(close().whenComplete(() => lost?.call()));
        },
      );
      // A microphone that gives nothing is none.
      final sounds = await first.future.timeout(
        const Duration(seconds: 2),
        onTimeout: () => false,
      );
      if (mine != _opens) return false;
      if (!sounds) await close();
      return sounds;
    } catch (e) {
      debugPrint('Yankı · yankı giderici açılamadı: $e');
      if (mine == _opens) await close();
      return false;
    }
  }

  /// Whether the sound server has the new microphone yet. It is never read
  /// before: asked for one that is not there, the server gives another.
  Future<bool> _there(int mine) async {
    final until = DateTime.now().add(_patience);
    while (mine == _opens && DateTime.now().isBefore(until)) {
      final r = await Process.run('pactl', [
        'list',
        'short',
        'sources',
      ], stdoutEncoding: utf8);
      if (r.exitCode == 0 && '${r.stdout}'.contains(source)) return true;
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    return false;
  }

  Future<void> close() async {
    _opens++;
    final sub = _in, ear = _ear, server = _server;
    _in = null;
    _ear = _server = null;
    ear?.kill();
    try {
      await sub?.cancel().timeout(const Duration(seconds: 1));
    } catch (_) {}
    if (server != null) await _end(server);
  }

  static Future<void> _end(Process server) async {
    try {
      await server.stdin.close();
      await server.exitCode.timeout(const Duration(seconds: 1));
    } catch (_) {
      server.kill();
    }
  }
}
