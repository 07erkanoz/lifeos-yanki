import 'dart:async';

/// Keeps the wake word's microphone alive (22.12.2026): one that could not
/// be opened (the sound server not up yet at login) is tried again, a
/// little later each time, and one that stopped giving sound (a headset
/// taken out, the computer back from sleep) is opened afresh. Before, both
/// left "Merhaba Yankı" deaf until the setting was turned off and on.
class MicWatch {
  MicWatch(this.reopen);

  /// Opens the microphone again; says so with [opened] or [failed].
  final Future<void> Function() reopen;

  static const firstWait = Duration(seconds: 5);
  static const longestWait = Duration(minutes: 1);

  /// A microphone gives pieces many times a second, silence too: none for
  /// this long is a dead one.
  static const silent = Duration(seconds: 12);

  Timer? _timer;
  Duration _wait = firstWait;
  bool _heard = false;

  /// Open: watched for its sound.
  void opened() {
    _heard = false;
    _timer?.cancel();
    _timer = Timer.periodic(silent, (_) {
      if (_heard) {
        _heard = false;
        _wait = firstWait;
      } else {
        _later();
      }
    });
  }

  /// A piece of sound came.
  void piece() => _heard = true;

  /// Could not be opened.
  void failed() => _later();

  void _later() {
    _timer?.cancel();
    _timer = Timer(_wait, () => unawaited(reopen()));
    final next = _wait * 2;
    _wait = next > longestWait ? longestWait : next;
  }

  /// Not wanted now: off, or a conversation has the microphone.
  void stop() {
    _timer?.cancel();
    _timer = null;
    _wait = firstWait;
  }
}
