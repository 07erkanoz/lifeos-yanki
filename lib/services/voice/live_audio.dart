import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_recorder/flutter_recorder.dart';
import 'package:flutter_soloud/flutter_soloud.dart';

import 'echo_canceller.dart';
import 'live_session.dart';

/// The microphone for Live: 16-bit mono PCM at [LiveSession.inputRate], in
/// the pieces the recorder gives (Live wants 20–40 ms each).
///
/// What the loudspeaker plays is taken out of it by PipeWire
/// ([EchoCanceller]), so that the person may speak over Live. Where that
/// does not start, the recorder's plain sound is used and [echoFree] is
/// false: [LiveConversation] then sends nothing while Live speaks.
class LiveMicrophone {
  LiveMicrophone({EchoCanceller? canceller})
    : _canceller = canceller ?? EchoCanceller();
  final EchoCanceller _canceller;
  StreamSubscription<AudioDataContainer>? _in;
  final level = ValueNotifier<double>(0);

  bool get on => _in != null || _canceller.on;

  /// Live's own voice is not in the sound.
  bool get echoFree => _canceller.on;

  /// Headphones: there is no echo to take out.
  bool plain = false;

  /// Counts the openings and closings: one overtaken opens nothing.
  int _turn = 0;

  Future<void> open(void Function(Uint8List pcm) take) async {
    if (on) return;
    final mine = ++_turn;
    if (!plain &&
        await _canceller.open(
          (pcm) {
            level.value = pcmLevel(pcm);
            take(pcm);
          },
          lost: () {
            if (mine == _turn) unawaited(_openPlain(take).catchError((_) {}));
          },
        )) {
      return;
    }
    if (mine == _turn) await _openPlain(take);
  }

  Future<void> _openPlain(void Function(Uint8List pcm) take) async {
    if (_in != null) return;
    final recorder = Recorder.instance;
    await recorder.init(
      format: PCMFormat.s16le,
      sampleRate: LiveSession.inputRate,
      channels: RecorderChannels.mono,
    );
    recorder.start();
    _in = recorder.uint8ListStream.listen((data) {
      final pcm = Uint8List.fromList(data.rawData);
      level.value = pcmLevel(pcm);
      take(pcm);
    });
    recorder.startStreamingData();
  }

  Future<void> close() async {
    _turn++;
    await _canceller.close();
    final sub = _in;
    _in = null;
    // Recorder.instance is shared with the wake word, which takes the
    // microphone back once a conversation ends. Only a microphone this
    // object opened is let go of: a second stop() (the button, the session
    // closing) or one after a failed open must not shut the wake word's.
    if (sub != null) {
      try {
        final recorder = Recorder.instance;
        if (recorder.isDeviceInitialized()) {
          recorder.stopStreamingData();
          recorder.deinit();
        }
      } catch (_) {}
      await sub.cancel();
    }
    level.value = 0;
  }
}

/// Live's voice: one buffered stream a turn, fed as the pieces come, cut at
/// once when the lawyer speaks over it.
class LiveSpeaker {
  AudioSource? _source;
  SoundHandle? _handle;
  bool _ended = false;

  /// When what was written will have been heard, and what closes the
  /// stream then.
  DateTime _heardBy = DateTime(0);
  Timer? _closing;

  /// A pause this long in the sound is its end.
  static const _gap = Duration(milliseconds: 150);
  final level = ValueNotifier<double>(0);

  static Future<void> prepare() async {
    final soloud = SoLoud.instance;
    if (!soloud.isInitialized) await soloud.init(channels: Channels.mono);
  }

  /// Whether a voice comes from the loudspeaker now. An open stream counts
  /// as playing to SoLoud though it has run dry, so it is closed once heard
  /// ([_close]): "bakıyorum" before a tool kept the microphone shut for as
  /// long as the tools worked, and a spoken "evet" unheard (24.12.2026).
  bool get playing {
    final h = _handle;
    return h != null && SoLoud.instance.getIsValidVoiceHandle(h);
  }

  void write(Uint8List pcm) {
    final soloud = SoLoud.instance;
    if (!soloud.isInitialized) return;
    if (_source == null || _ended) {
      _source = soloud.setBufferStream(
        maxBufferSizeDuration: const Duration(minutes: 5),
        bufferingType: BufferingType.released,
        bufferingTimeNeeds: 0.3,
        sampleRate: LiveSession.outputRate,
        channels: Channels.mono,
        format: BufferType.s16le,
        autoDispose: true,
      );
      _ended = _ducked = false;
      _handle = soloud.play(_source!, volume: _gain);
    }
    soloud.addAudioDataStream(_source!, pcm);
    level.value = pcmLevel(pcm);
    final now = DateTime.now();
    if (_heardBy.isBefore(now)) _heardBy = now;
    _heardBy = _heardBy.add(
      Duration(
        microseconds: pcm.length ~/ 2 * 1000000 ~/ LiveSession.outputRate,
      ),
    );
    _closing?.cancel();
    _closing = Timer(_heardBy.difference(now) + _gap, _close);
  }

  bool _ducked = false;

  /// How much louder than it comes the voice is played
  /// ([VoiceSettings.gain]); a change is heard at once.
  double get gain => _gain;
  double _gain = 1;
  set gain(double v) {
    if (_gain == v) return;
    _gain = v;
    final h = _handle;
    if (h == null || _ducked) return;
    try {
      SoLoud.instance.setVolume(h, v);
    } catch (_) {}
  }

  /// Quieter while the person speaks over it, back when they were not
  /// heard to say anything.
  void duck(bool on) {
    final h = _handle;
    if (_ducked == on || h == null) return;
    _ducked = on;
    try {
      SoLoud.instance.fadeVolume(
        h,
        on ? .2 * _gain : _gain,
        Duration(milliseconds: on ? 60 : 300),
      );
    } catch (_) {}
  }

  /// The turn is over. Its stream closes by itself once heard; the next
  /// turn, begun before that, goes on in it rather than over it.
  void finish() => level.value = 0;

  void _close() {
    final s = _source;
    if (s != null && !_ended) {
      try {
        SoLoud.instance.setDataIsEnded(s);
      } catch (_) {}
      _ended = true;
    }
    level.value = 0;
  }

  /// Spoken over: quiet at once.
  Future<void> clear() async {
    final h = _handle, s = _source;
    _closing?.cancel();
    _heardBy = DateTime(0);
    _handle = null;
    _source = null;
    _ended = false;
    level.value = 0;
    try {
      if (h != null) await SoLoud.instance.stop(h);
      if (s != null) await SoLoud.instance.disposeSource(s);
    } catch (_) {}
  }
}

/// How loud 16-bit PCM is, 0–1 (root mean square, lifted for the eye).
double pcmLevel(Uint8List pcm) {
  final n = pcm.length ~/ 2;
  if (n == 0) return 0;
  final data = ByteData.sublistView(pcm);
  var sum = 0.0;
  for (var i = 0; i < n; i++) {
    final s = data.getInt16(i * 2, Endian.little) / 32768;
    sum += s * s;
  }
  return math.min(1, math.sqrt(sum / n) * 4);
}

/// 16-bit PCM as the floats a voice detector reads.
Float32List pcmFloats(Uint8List pcm) {
  final n = pcm.length ~/ 2;
  final data = ByteData.sublistView(pcm);
  return Float32List(n)..setAll(0, [
    for (var i = 0; i < n; i++) data.getInt16(i * 2, Endian.little) / 32768,
  ]);
}
