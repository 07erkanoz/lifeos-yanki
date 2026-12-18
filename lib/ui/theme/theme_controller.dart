import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../services/platform/app_directories.dart';

/// Yankı's light or dark theme, or the desktop's, kept in appearance.json.
class ThemeController extends ChangeNotifier {
  final String? settingsPath;
  ThemeMode mode;
  bool _disposed = false;
  int _revision = 0;
  Future<void> _writing = Future.value();
  String? _path;
  ThemeController({this.settingsPath, this.mode = ThemeMode.system});

  Future<void> load() async {
    final revision = _revision;
    try {
      _path =
          settingsPath ??
          p.join((await supportDirectory()).path, 'appearance.json');
      final file = File(_path!);
      if (await file.exists()) {
        final settings = jsonDecode(await file.readAsString());
        final value = settings['theme'];
        if (!_disposed && revision == _revision) {
          mode = ThemeMode.values.firstWhere(
            (m) => m.name == value,
            orElse: () => ThemeMode.system,
          );
          notifyListeners();
        }
      }
    } catch (_) {
      /* A missing preference must not prevent previewing files. */
    }
  }

  void setMode(ThemeMode next) {
    if (_disposed) return;
    _revision++;
    mode = next;
    notifyListeners();
    _persist();
  }

  void _persist() {
    final settings = {'theme': mode.name};
    _writing = _writing
        .then((_) async {
          _path ??=
              settingsPath ??
              p.join((await supportDirectory()).path, 'appearance.json');
          final file = File(_path!);
          await file.parent.create(recursive: true);
          await file.writeAsString(jsonEncode(settings), flush: true);
        })
        .catchError((Object _) {});
  }

  Future<void> get saved => _writing;
  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
