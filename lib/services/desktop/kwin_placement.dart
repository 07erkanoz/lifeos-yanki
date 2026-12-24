import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';

import '../platform/app_directories.dart';

/// Where the small Yankı sits: which corner of its window the orb is in.
/// The words open away from the screen's edge.
class OrbCorner {
  const OrbCorner({this.right = true, this.low = false});
  final bool right, low;

  @override
  bool operator ==(Object other) =>
      other is OrbCorner && other.right == right && other.low == low;
  @override
  int get hashCode => Object.hash(right, low);
}

/// What GTK cannot ask of a Wayland compositor for the floating orb: to
/// stay above other windows, out of the task manager and the switcher, and
/// where it was put. `setAlwaysOnTop`, `setSkipTaskbar` and `setPosition`
/// do nothing on Wayland (19.12.2026 review: the orb was an ordinary window
/// under the others).
///
/// KWin (KDE Plasma 6) runs a short script for it over D-Bus
/// (`org.kde.KWin /Scripting`) for as long as the orb is out: dragged, the
/// orb stays within the screen, its place is kept for the next time, and
/// Yankı is told which corner it is in ([corner]). Elsewhere (GNOME, X11
/// without KWin) it does nothing and window_manager's own calls are what
/// there is.
abstract final class KwinPlacement {
  static const _plugin = 'lifeos-yanki-kure', _focus = 'lifeos-yanki-odak';

  /// The window's size and how far the orb's middle is from its two edges.
  static const width = 424, height = 184, middle = 54;

  static final corner = ValueNotifier(const OrbCorner());

  static bool get _kde =>
      Platform.environment['XDG_CURRENT_DESKTOP']?.contains('KDE') == true;

  /// One request after another: the orb called and sent away at once must
  /// end as it was last asked.
  static Future<void> _queue = Future.value();
  static DBusClient? _ear;

  /// The orb's window above others and out of the way ([on]), or an
  /// ordinary window again. [handBack]: the window under it is given the
  /// keyboard, as Yankı is about to work there.
  static Future<void> orb(bool on, {bool handBack = false}) {
    if (!_kde) return Future.value();
    return _queue = _queue.then((_) => _orb(on, handBack));
  }

  static Future<void> _orb(bool on, bool handBack) async {
    try {
      if (!on) {
        await _ear?.close();
        _ear = null;
        await _run(_plugin, script(false));
        return;
      }
      final ear = _ear ??= await _listen();
      await _run(
        _plugin,
        script(
          true,
          spot: await _spot(),
          answer: ear.uniqueName,
          handBack: handBack,
        ),
        stays: true,
      );
    } catch (_) {
      // No KWin on the bus: the orb stays as GTK placed it.
    }
  }

  /// The keyboard back to the window under the orb: a click on it must not
  /// take the person (or Yankı's own typing) out of their document.
  static Future<void> handBack() {
    if (!_kde) return Future.value();
    return _queue = _queue.then((_) async {
      try {
        await _run(_focus, '$_ours$_yield\nyieldFocus();');
      } catch (_) {}
    });
  }

  static Future<DBusClient> _listen() async {
    final client = DBusClient.session();
    await client.registerObject(_Ear(_placed));
    // The name others call it by comes with the first answer.
    await client.getId();
    return client;
  }

  static void _placed(OrbCorner at, double x, double y) {
    corner.value = at;
    unawaited(() async {
      try {
        await (await _file()).writeAsString(jsonEncode({'x': x, 'y': y}));
      } catch (_) {}
    }());
  }

  static Future<File> _file() async =>
      File('${(await supportDirectory()).path}/kure-yeri.json');

  /// Where the orb was left, as parts of the screen's work area.
  static Future<(double, double)?> _spot() async {
    try {
      final j = jsonDecode(await (await _file()).readAsString()) as Map;
      final x = (j['x'] as num).toDouble(), y = (j['y'] as num).toDouble();
      if (x >= 0 && x <= 1 && y >= 0 && y <= 1) return (x, y);
    } catch (_) {}
    return null;
  }

  static Future<void> _run(
    String plugin,
    String text, {
    bool stays = false,
  }) async {
    final client = DBusClient.session();
    Directory? dir;
    try {
      dir = await Directory.systemTemp.createTemp('yanki-kwin-');
      final file = File('${dir.path}/kure.js');
      await file.writeAsString(text);
      final scripting = DBusRemoteObject(
        client,
        name: 'org.kde.KWin',
        path: DBusObjectPath('/Scripting'),
      );
      // One at a time: an old one of the same name is let go first.
      Future<void> unload() => scripting.callMethod(
        'org.kde.kwin.Scripting',
        'unloadScript',
        [DBusString(plugin)],
        replySignature: DBusSignature('b'),
      );
      await unload();
      final r = await scripting.callMethod(
        'org.kde.kwin.Scripting',
        'loadScript',
        [DBusString(file.path), DBusString(plugin)],
        replySignature: DBusSignature('i'),
      );
      final id = (r.values.first as DBusInt32).value;
      if (id < 0) return;
      await DBusRemoteObject(
        client,
        name: 'org.kde.KWin',
        path: DBusObjectPath('/Scripting/Script$id'),
      ).callMethod('org.kde.kwin.Script', 'run', const []);
      // Read and run by then; its file is no longer needed.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      if (!stays) await unload();
    } finally {
      await client.close();
      try {
        await dir?.delete(recursive: true);
      } catch (_) {}
    }
  }

  static const _ours = '''
function ours(w) {
  return String(w.resourceClass).toLowerCase() === "tr.com.lifeos.yanki";
}
''';

  /// The keyboard to the uppermost ordinary window, when Yankı has it.
  static const _yield = '''
function yieldFocus() {
  const now = workspace.activeWindow;
  if (now && !ours(now)) return;
  const all = workspace.stackingOrder;
  for (let i = all.length - 1; i >= 0; i--) {
    const w = all[i];
    if (ours(w) || !w.normalWindow || w.minimized || w.skipTaskbar) continue;
    if (w.desktops.length && w.desktops.indexOf(workspace.currentDesktop) < 0) continue;
    workspace.activeWindow = w;
    return;
  }
}
''';

  /// The KWin script: Yankı's window (its Wayland app id) kept above, on
  /// every desktop and out of the task manager, the orb where it was left
  /// or in the top right of its screen's work area; or all of it undone.
  static String script(
    bool on, {
    (double, double)? spot,
    String? answer,
    bool handBack = false,
  }) =>
      '''
const on = $on;
$_ours$_yield
function look(w) {
  w.keepAbove = on;
  w.skipTaskbar = on;
  w.skipPager = on;
  w.skipSwitcher = on;
  w.onAllDesktops = on;
}
${on ? '''
const W = $width, H = $height, C = $middle;
let spot = ${spot == null ? 'null' : '[${spot.$1}, ${spot.$2}]'};
let right = true, low = false;
function within(v, most) { return Math.max(C, Math.min(most - C, v)); }
function put(w) {
  const a = workspace.clientArea(KWin.PlacementArea, w);
  const cx = within(spot ? spot[0] * a.width : a.width, a.width);
  const cy = within(spot ? spot[1] * a.height : 48 + C, a.height);
  right = cx > a.width / 2;
  low = cy > a.height - (H - C);
  w.frameGeometry = {x: Math.round(a.x + cx - (right ? W - C : C)),
                     y: Math.round(a.y + cy - (low ? H - C : C)),
                     width: W, height: H};
  ${answer == null ? '' : 'callDBus("$answer", "${_Ear.where}", "${_Ear.face}", "Placed", right, low, String(cx / a.width), String(cy / a.height));'}
}
function dropped(w) {
  const a = workspace.clientArea(KWin.PlacementArea, w), g = w.frameGeometry;
  spot = [within(g.x - a.x + (right ? g.width - C : C), a.width) / a.width,
          within(g.y - a.y + (low ? g.height - C : C), a.height) / a.height];
  put(w);
  yieldFocus();
}
function take(w) {
  if (!ours(w)) return;
  look(w);
  put(w);
  w.interactiveMoveResizeFinished.connect(() => dropped(w));
}
workspace.windowList().forEach(take);
workspace.windowAdded.connect(take);
${handBack ? 'yieldFocus();' : ''}
''' : 'workspace.windowList().filter(ours).forEach(look);'}
''';
}

/// Where KWin's script says the orb is.
class _Ear extends DBusObject {
  _Ear(this.placed) : super(DBusObjectPath(where));
  static const where = '/kure', face = 'tr.com.lifeos.Yanki.Kure';
  final void Function(OrbCorner at, double x, double y) placed;

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface != face || call.name != 'Placed') {
      return DBusMethodErrorResponse.unknownMethod();
    }
    if (call.values case [
      DBusBoolean(value: final right),
      DBusBoolean(value: final low),
      DBusString(value: final x),
      DBusString(value: final y),
    ]) {
      placed(
        OrbCorner(right: right, low: low),
        (double.tryParse(x) ?? 1).clamp(0, 1),
        (double.tryParse(y) ?? 0).clamp(0, 1),
      );
      return DBusMethodSuccessResponse();
    }
    return DBusMethodErrorResponse.invalidArgs();
  }
}
