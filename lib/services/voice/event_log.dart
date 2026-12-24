import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../platform/app_directories.dart';

/// What Yankı did and when, on this computer alone (yanki/olaylar.log, its
/// last lines): the microphone opened, the person heard, a tool called, the
/// voice silent. Never a word of what was said.
abstract final class EventLog {
  static const _most = 600;
  static final _lines = <String>[];
  static Timer? _soon;
  static Future<void> _writing = Future.value();

  static void add(String what) {
    _lines.add('${DateTime.now().toIso8601String().substring(0, 23)} $what');
    _soon ??= Timer(const Duration(seconds: 1), () {
      _soon = null;
      _writing = _writing.then((_) => _write());
    });
  }

  static Future<void> _write() async {
    final fresh = _lines.toList();
    _lines.clear();
    try {
      final dir = Directory(p.join((await supportDirectory()).path, 'yanki'));
      await dir.create(recursive: true);
      final f = File(p.join(dir.path, 'olaylar.log'));
      final all = [if (await f.exists()) ...await f.readAsLines(), ...fresh];
      final kept = all.length > _most ? all.sublist(all.length - _most) : all;
      await f.writeAsString('${kept.join('\n')}\n');
    } catch (_) {}
  }
}
