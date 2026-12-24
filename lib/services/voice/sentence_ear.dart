import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'voice_print.dart';

/// Hears one sentence at a time while the voice is taught: from when
/// someone begins to speak until they have been quiet a while. (Each
/// sentence had a fixed 4.5 seconds until 0.2.2: a quick reader taught
/// silence, a slow one half a sentence.)
class SentenceEar {
  final _sound = RecentSound(keep: const Duration(seconds: 14));
  Completer<Float32List?>? _done;
  Duration _quiet = Duration.zero, _patience = Duration.zero;

  /// How long since the sentence was asked for, since speech began and
  /// since it was last heard: counted in sound, not on the clock.
  double _asked = 0, _spoken = 0, _still = 0;
  bool _began = false;

  /// The room's own loudness, from its quietest moments; the first piece
  /// says it until then, as nobody reads before the sentence is shown.
  double? _heardRoom;

  static const _longest = 12.0;

  /// The next sentence; null when nothing was said for [patience].
  Future<Float32List?> sentence({
    required Duration quiet,
    required Duration patience,
  }) {
    _sound.clear();
    _asked = _spoken = _still = 0;
    _began = false;
    _quiet = quiet;
    _patience = patience;
    return (_done = Completer<Float32List?>()).future;
  }

  /// One piece of the microphone; returns how loud it was, 0–1.
  double take(Uint8List pcm) {
    final f = Float32List(pcm.length ~/ 2);
    final b = ByteData.sublistView(pcm);
    var sum = 0.0, top = 0.0;
    for (var i = 0; i < f.length; i++) {
      final v = f[i] = b.getInt16(i * 2, Endian.little) / 32768;
      sum += v * v;
      top = math.max(top, v.abs());
    }
    final done = _done;
    if (f.isEmpty || done == null || done.isCompleted) return top;
    _sound.add(f);
    final loud = math.sqrt(sum / f.length);
    final long = f.length / VoicePrint.rate;
    // Falls at once, rises slowly: speech does not become the room.
    final before = _heardRoom ?? math.min(loud, .05);
    final room = _heardRoom = loud < before
        ? loud
        : before + (loud - before) * .004;
    _asked += long;
    if (loud > math.max(.01, room * 3)) {
      _spoken += long;
      _still = 0;
      if (_spoken > .2) _began = true;
    } else {
      _still += long;
      // A click or a cough before the sentence is not its beginning.
      if (!_began && _still > .4) _spoken = 0;
    }
    final ms = Duration.millisecondsPerSecond;
    if (_began && (_still * ms >= _quiet.inMilliseconds || _asked > _longest)) {
      done.complete(_sound.last(Duration(milliseconds: (_asked * ms).round())));
    } else if (!_began && _asked * ms >= _patience.inMilliseconds) {
      done.complete(null);
    }
    return top;
  }
}
