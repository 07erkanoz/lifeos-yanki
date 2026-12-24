import 'dart:async';

/// The window's changes (full screen, orb, settings, none) one after
/// another, the last one asked for winning. Each is a dozen calls to GTK;
/// two at once left a full screen window shown with nothing in it, clear,
/// taking every click: opened and closed within a few hundredths of a
/// second, the opening went on after the closing (24.12.2026).
class WindowTurns {
  int _asked = 0;
  Future<void> _line = Future.value();

  /// The change under way, or the last one done.
  Future<void> get last => _line;

  /// [work] once the change before it has stopped; never, when another was
  /// asked for by then. It is given `mine`: false from the moment another
  /// change is asked for, after which it must do no more ([steps]).
  Future<void> run(Future<void> Function(bool Function() mine) work) {
    final me = ++_asked, before = _line;
    bool mine() => me == _asked;
    return _line = () async {
      try {
        // A call that does not answer must not hold the window for good.
        await before.timeout(const Duration(seconds: 2));
      } catch (_) {}
      if (mine()) await work(mine);
    }();
  }

  /// [all] in order while the change is still [mine].
  static Future<bool> steps(
    bool Function() mine,
    List<Future<void> Function()> all,
  ) async {
    for (final step in all) {
      if (!mine()) return false;
      await step();
    }
    return mine();
  }
}
