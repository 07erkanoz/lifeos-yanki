import 'dart:io';

import 'package:dbus/dbus.dart';

/// What GTK cannot ask of a Wayland compositor for the floating orb: to
/// stay above other windows, out of the task manager and the switcher, in
/// the top right corner. `setAlwaysOnTop`, `setSkipTaskbar` and
/// `setPosition` do nothing on Wayland (19.12.2026 review: the orb was an
/// ordinary window under the others).
///
/// KWin (KDE Plasma 6) runs a short script for it over D-Bus
/// (`org.kde.KWin /Scripting`). Elsewhere (GNOME, X11 without KWin) it
/// does nothing and window_manager's own calls are what there is.
abstract final class KwinPlacement {
  static const _plugin = 'lifeos-yanki-kure';

  /// The orb's window above others and out of the way ([on]), or an
  /// ordinary window again.
  static Future<void> orb(bool on) async {
    if (Platform.environment['XDG_CURRENT_DESKTOP']?.contains('KDE') != true) {
      return;
    }
    final client = DBusClient.session();
    Directory? dir;
    try {
      dir = await Directory.systemTemp.createTemp('yanki-kwin-');
      final file = File('${dir.path}/kure.js');
      await file.writeAsString(script(on));
      final scripting = DBusRemoteObject(
        client,
        name: 'org.kde.KWin',
        path: DBusObjectPath('/Scripting'),
      );
      // One at a time: an old one of the same name is let go first.
      await scripting.callMethod(
        'org.kde.kwin.Scripting',
        'unloadScript',
        [const DBusString(_plugin)],
        replySignature: DBusSignature('b'),
      );
      final r = await scripting.callMethod(
        'org.kde.kwin.Scripting',
        'loadScript',
        [DBusString(file.path), const DBusString(_plugin)],
        replySignature: DBusSignature('i'),
      );
      final id = (r.values.first as DBusInt32).value;
      if (id < 0) return;
      await DBusRemoteObject(
        client,
        name: 'org.kde.KWin',
        path: DBusObjectPath('/Scripting/Script$id'),
      ).callMethod('org.kde.kwin.Script', 'run', const []);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await scripting.callMethod(
        'org.kde.kwin.Scripting',
        'unloadScript',
        [const DBusString(_plugin)],
        replySignature: DBusSignature('b'),
      );
    } catch (_) {
      // No KWin on the bus: the orb stays as GTK placed it.
    } finally {
      await client.close();
      try {
        await dir?.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// The KWin script: Yankı's window (its Wayland app id) kept above and
  /// out of the task manager, put in the top right of its screen's work
  /// area; or all of it undone.
  static String script(bool on) =>
      '''
const on = $on;
for (const w of workspace.windowList()) {
  if (String(w.resourceClass).toLowerCase() !== "tr.com.lifeos.yanki") continue;
  w.keepAbove = on;
  w.skipTaskbar = on;
  w.skipPager = on;
  w.skipSwitcher = on;
  if (on) {
    const a = workspace.clientArea(KWin.PlacementArea, w);
    const g = w.frameGeometry;
    w.frameGeometry = {x: a.x + a.width - g.width - 24, y: a.y + 48,
                       width: g.width, height: g.height};
  }
}
''';
}
