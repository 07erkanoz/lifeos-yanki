import 'dart:ui' show Rect;

import 'package:flutter/services.dart';

/// The window's native side (linux/runner/quick_search.cc): `activate`
/// brings the window forward with the desktop's activation token.
///
/// 19.12.2026: Folio's global shortcut (an X11 key grab and a portal
/// request under Folio's app id, labelled "LifeOS Folio hızlı arama") was
/// never started in Yankı and is gone. A key for Yankı is given in
/// Plasma's System Settings › Shortcuts (the menu entry and its
/// "Ayarlar" action are there).
abstract final class GlobalShortcut {
  static const channel = MethodChannel('tr.com.lifeos.yanki/quick_search');

  /// Only [area] of the window takes the mouse; what is under the rest of
  /// it is clicked as if the window were not there. Null: all of it.
  static Future<void> touchable(Rect? area) async {
    try {
      await channel.invokeMethod('inputRegion', [
        if (area != null) ...[
          area.left.floor(),
          area.top.floor(),
          area.width.ceil(),
          area.height.ceil(),
        ],
      ]);
    } catch (_) {}
  }
}
