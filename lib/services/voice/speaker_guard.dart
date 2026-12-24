import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_recorder/flutter_recorder.dart';

import '../../l10n/dil.dart';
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
///   another voice's turn runs no tool and its answer is stopped by the
///   caller.
///
/// A word like "evet" is too short to tell a voice by: such speech is taken
/// when the conversation is the person's ([settle]) — it was opened by them
/// and nobody else has spoken in it since. Refusing whatever could not be
/// told made Yankı refuse the person themselves (24.12.2026).
class SpeakerGuard {
  SpeakerGuard._() : _verify = VoicePrint.instance.judge;

  @visibleForTesting
  SpeakerGuard.forTest(this._verify);

  Future<SpeakerVerdict> Function(Float32List) _verify;

  @visibleForTesting
  set verifyForTest(Future<SpeakerVerdict> Function(Float32List)? f) =>
      _verify = f ?? VoicePrint.instance.judge;
  static final instance = SpeakerGuard._();

  /// Set from the settings (onlyMe).
  bool _wanted = false;
  set wanted(bool value) {
    if (_wanted == value) return;
    _wanted = value;
    reset();
  }

  bool get active => _wanted;

  /// The conversation is the person's: they opened it (their voice woke
  /// Yankı, or they pressed its button), and no other voice was heard in it
  /// since they last spoke.
  bool _theirs = true;

  /// [verdict] as yes or no: null when nobody can be told at all (no voice
  /// taught, the model or the microphone not working), which is said to the
  /// person rather than taken for another's voice.
  bool? settle(SpeakerVerdict verdict) {
    switch (verdict) {
      case SpeakerVerdict.mine:
        return _theirs = true;
      case SpeakerVerdict.other:
        return _theirs = false;
      case SpeakerVerdict.unsure:
        return _theirs;
      case SpeakerVerdict.unknown:
        return null;
    }
  }

  static void Function(String what)? trace;

  /// Yankı speaks through the loudspeaker now: what is left of its voice in
  /// the microphone is not another person in the room ([_check]).
  bool overVoice = false;

  /// Speech is being held, checked or passed on: not a voice already told
  /// to be another's.
  bool get hearing => _turn != _Turn.quiet && _turn != _Turn.dropping;

  /// A new conversation, opened by the person.
  void opened() => _theirs = true;

  final _recent = RecentSound(keep: const Duration(seconds: 20));
  DateTime? _speechFrom;

  // ── Codex: Yankı's own ear beside WebRTC's ──────────────────────────

  StreamSubscription<AudioDataContainer>? _in;
  bool _opened = false;

  /// Why Yankı's own ear could not be opened, as the person reads it; null
  /// when it listens.
  String? trouble;

  /// Opens the microphone for checking (PipeWire gives it to WebRTC and
  /// to Yankı at once). Nothing when the guard is off.
  Future<void> listen() async {
    trouble = null;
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
      trouble = l('Sesiniz denetlenemiyor: mikrofon ikinci kez açılamadı.');
    }
  }

  Future<void> stopListening() async {
    final sub = _in;
    _in = null;
    reset();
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

  /// Speech the service tells of late began up to this long before.
  static const _late = Duration(milliseconds: 1300);

  /// The voice service heard speech end: whether it was the person's
  /// (true while the guard is off; null when nobody can be told).
  /// [overVoice]: Yankı was speaking then, and its own voice from the
  /// loudspeaker may be in the sound; such a stretch is never taken for
  /// another person's.
  Future<bool?> turnEnded({bool overVoice = false}) async {
    if (!active) return true;
    final from = _speechFrom;
    _speechFrom = null;
    final spoken =
        (from == null
            ? const Duration(seconds: 2)
            : DateTime.now().difference(from)) +
        _late;
    final ms = spoken.inMilliseconds.clamp(1500, 12000);
    // Nothing recorded: the ear is shut, which is not a voice unsure of.
    final sound = _recent.last(Duration(milliseconds: ms));
    if (sound.isEmpty) return null;
    final verdict = await _verify(sound);
    return settle(
      overVoice && verdict == SpeakerVerdict.other
          ? SpeakerVerdict.unsure
          : verdict,
    );
  }

  /// Sound for [turnEnded], for the tests.
  @visibleForTesting
  void hearForTest(Float32List samples) => _recent.add(samples);

  // ── Gemini: held until checked ──────────────────────────────────────

  SpeechDetector? _detector;
  final _held = <Uint8List>[];
  int _heldSpeech = 0;
  _Turn _turn = _Turn.quiet;
  int _generation = 0;
  int _leadBytes = 0;
  static final _minimum =
      VoicePrint.rate * VoicePrint.shortest.inMilliseconds ~/ 1000;

  /// How much speech is held before it is judged: at a second and a half a
  /// voice is told much better than at one.
  static const _enough = VoicePrint.rate * 3 ~/ 2;
  final _next = <(Uint8List, void Function(Uint8List))>[];
  // 400 ms of mono 16-bit audio.
  static const _maxLeadBytes = VoicePrint.rate * 2 * 400 ~/ 1000;

  /// The detector [take] tells speech from silence with.
  set detector(SpeechDetector? d) => _detector = d;

  /// One piece of the microphone (16-bit mono at [VoicePrint.rate]),
  /// handed to [send] now, later (once checked) or never (another voice).
  void take(Uint8List pcm, void Function(Uint8List pcm) send) {
    final d = _detector;
    if (!active) return send(pcm);
    if (d == null) return;
    // Replay post-boundary frames through the detector in order. Never
    // let one speaker's verdict authorize the next stretch.
    if (_turn == _Turn.checking && _ended) {
      _next.add((pcm, send));
      return;
    }
    final speaking = d.hears(pcmFloats(pcm));
    switch (_turn) {
      case _Turn.quiet:
        // VAD detects speech late. Keep the onset locally and send only
        // synthetic silence until the speaker has been verified.
        _held.add(pcm);
        _leadBytes += pcm.length;
        if (!speaking) {
          while (_held.length > 1 &&
              _leadBytes - _held.first.length >= _maxLeadBytes) {
            _leadBytes -= _held.removeAt(0).length;
          }
          return send(Uint8List(pcm.length));
        }
        _heldSpeech = _leadBytes ~/ 2;
        _leadBytes = 0;
        _turn = _Turn.holding;
      case _Turn.holding:
        // Collect real trailing silence for a short first word. Never
        // borrow a second utterance to meet the minimum sample length.
        if (_ended && speaking) {
          _held.clear();
          _ended = false;
          _heldSpeech = 0;
        }
        _held.add(pcm);
        _heldSpeech += pcm.length ~/ 2;
        _ended = !speaking;
        if (_heldSpeech >= _enough || (_ended && _heldSpeech >= _minimum)) {
          _turn = _Turn.checking;
          _overOwn = overVoice;
          unawaited(_check(send, _generation));
        }
      case _Turn.checking:
        _held.add(pcm);
      case _Turn.passing:
        send(pcm);
        if (!speaking) _turn = _Turn.quiet;
      case _Turn.dropping:
        if (!speaking) {
          _turn = _Turn.quiet;
          send(Uint8List(pcm.length));
        }
    }
    if (!speaking && _turn == _Turn.checking) _ended = true;
  }

  bool _ended = false, _overOwn = false;

  Future<void> _check(void Function(Uint8List) send, int generation) async {
    final samples = RecentSound();
    for (final p in _held) {
      samples.addPcm(p);
    }
    final verdict = await _verify(samples.last(const Duration(seconds: 3)));
    if (generation != _generation || _turn != _Turn.checking) return;
    if (_overOwn) trace?.call('Yankı konuşurken ses: ${verdict.name}');
    // Another voice under Yankı's own is likely its own: not sent, but it
    // does not make the person's next "evet" a stranger's either.
    final mine = _overOwn && verdict == SpeakerVerdict.other
        ? false
        : settle(verdict);
    if (mine == true) {
      for (final p in _held) {
        send(p);
      }
    }
    _held.clear();
    _turn = _ended
        ? _Turn.quiet
        : mine == true
        ? _Turn.passing
        : _Turn.dropping;
    _ended = false;
    if (_next.isNotEmpty) {
      final pending = _next.toList();
      _next.clear();
      for (final (pcm, sink) in pending) {
        take(pcm, sink);
      }
    }
  }

  void reset() {
    _generation++;
    _next.clear();
    _recent.clear();
    _leadBytes = 0;
    _ended = false;
    _held.clear();
    _heldSpeech = 0;
    _turn = _Turn.quiet;
    _speechFrom = null;
    _detector?.reset();
  }
}

enum _Turn { quiet, holding, checking, passing, dropping }
