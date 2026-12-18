import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_recorder/flutter_recorder.dart';

import 'live_audio.dart';
import 'speech_gate.dart';
import 'voice_print.dart';

/// Only the person taught to [VoicePrint] talks to Yankı, when they want
/// it (Settings › Ses › Yalnız benim sesim): another voice in the room (a
/// guest, the television, a call on the loudspeaker) is not answered, and
/// its "evet" approves nothing.
///
/// - Gemini Live gets the microphone from Yankı: a stretch of speech is
///   held until a second of it is checked, then sent, or dropped
///   ([take]). Silence passes, so Live still hears a turn end.
/// - Codex's voice takes the microphone itself (WebRTC): Yankı listens
///   alongside ([listen]) and checks each turn as it ends ([turnEnded]);
///   another voice's turn is taken back from the conversation and its
///   answer stopped by the caller.
class SpeakerGuard {
  SpeakerGuard._();
  static final instance = SpeakerGuard._();

  /// Set from the settings (onlyMe).
  bool wanted = false;

  bool get active => wanted && VoicePrint.instance.taught;

  final _recent = RecentSound(keep: const Duration(seconds: 20));
  DateTime? _speechFrom;

  // ── Codex: Yankı's own ear beside WebRTC's ──────────────────────────

  StreamSubscription<AudioDataContainer>? _in;
  bool _opened = false;

  /// Opens the microphone for checking (PipeWire gives it to WebRTC and
  /// to Yankı at once). Nothing when the guard is off.
  Future<void> listen() async {
    if (!active || _in != null) return;
    try {
      final recorder = Recorder.instance;
      if (!recorder.isDeviceInitialized()) {
        await recorder.init(
          format: PCMFormat.s16le,
          sampleRate: VoicePrint.rate,
          channels: RecorderChannels.mono,
        );
        _opened = true;
      }
      recorder.start();
      _in = recorder.uint8ListStream.listen(
        (data) => _recent.addPcm(Uint8List.fromList(data.rawData)),
      );
      recorder.startStreamingData();
    } catch (e) {
      debugPrint('Yankı · ses izi dinlenemedi: $e');
    }
  }

  Future<void> stopListening() async {
    final sub = _in;
    _in = null;
    if (sub == null) return;
    await sub.cancel();
    if (_opened) {
      _opened = false;
      try {
        final recorder = Recorder.instance;
        if (recorder.isDeviceInitialized()) {
          recorder.stopStreamingData();
          recorder.deinit();
        }
      } catch (_) {}
    }
    _recent.clear();
  }

  /// The voice service heard speech begin.
  void turnStarted() => _speechFrom = DateTime.now();

  /// The voice service heard speech end: whether it was the person's
  /// (true while the guard is off; null when it cannot be told).
  Future<bool?> turnEnded() async {
    if (!active) return true;
    final from = _speechFrom;
    _speechFrom = null;
    // The service notices speech late and its end ~0.5 s late: a little
    // before is taken, the silence after is not.
    final spoken = from == null
        ? const Duration(seconds: 2)
        : DateTime.now().difference(from) + const Duration(milliseconds: 300);
    final ms = spoken.inMilliseconds.clamp(1000, 15000);
    return VoicePrint.instance.check(
      _recent.last(Duration(milliseconds: ms)),
    );
  }

  // ── Gemini: held until checked ──────────────────────────────────────

  SpeechDetector? _detector;
  final _held = <Uint8List>[];
  int _heldSpeech = 0;
  _Turn _turn = _Turn.quiet;
  void Function(Uint8List pcm)? _send;

  /// The detector [take] tells speech from silence with.
  set detector(SpeechDetector? d) => _detector = d;

  /// One piece of the microphone (16-bit mono at [VoicePrint.rate]),
  /// handed to [send] now, later (once checked) or never (another voice).
  void take(Uint8List pcm, void Function(Uint8List pcm) send) {
    final d = _detector;
    if (!active || d == null) return send(pcm);
    _send = send;
    _recent.addPcm(pcm);
    final speaking = d.hears(pcmFloats(pcm));
    switch (_turn) {
      case _Turn.quiet:
        if (!speaking) return send(pcm);
        _turn = _Turn.holding;
        _held
          ..clear()
          ..add(pcm);
        _heldSpeech = pcm.length ~/ 2;
      case _Turn.holding:
        _held.add(pcm);
        _heldSpeech += pcm.length ~/ 2;
        if (_heldSpeech >= VoicePrint.rate) {
          _turn = _Turn.checking;
          unawaited(_check());
        } else if (!speaking && _heldSpeech < VoicePrint.rate ~/ 3) {
          // A cough: let it go as it was.
          for (final p in _held) {
            send(p);
          }
          _held.clear();
          _turn = _Turn.quiet;
        }
      case _Turn.checking:
        _held.add(pcm);
      case _Turn.passing:
        send(pcm);
        if (!speaking) _turn = _Turn.quiet;
      case _Turn.dropping:
        if (!speaking) {
          _turn = _Turn.quiet;
          send(pcm);
        }
    }
  }

  Future<void> _check() async {
    final mine = await VoicePrint.instance.check(
      _recent.last(const Duration(milliseconds: 1500)),
    );
    if (_turn != _Turn.checking) return;
    if (mine == false) {
      _held.clear();
      _turn = _Turn.dropping;
      return;
    }
    final send = _send;
    for (final p in _held) {
      send?.call(p);
    }
    _held.clear();
    _turn = _Turn.passing;
  }

  void reset() {
    _held.clear();
    _heldSpeech = 0;
    _turn = _Turn.quiet;
    _speechFrom = null;
    _detector?.reset();
  }
}

enum _Turn { quiet, holding, checking, passing, dropping }
