import 'dart:async';
import 'dart:ffi' show Pointer, Void;
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_recorder/flutter_recorder.dart';
import 'package:flutter_soloud/flutter_soloud.dart';

import '../../l10n/dil.dart';
import '../platform/app_directories.dart';

import 'live_audio.dart';
import 'mic_watch.dart';
import 'voice_print.dart';
import 'vosk.dart';

const _model = 'vosk-model-small-tr-0.3';
const _modelUrl = 'https://alphacephei.com/vosk/models/$_model.zip';

/// The model's zip as it was checked (21 Kasım 2026): a different file is
/// not opened.
const _modelSha256 =
    '8c8d07cec1bce31add14967c16891c84152cdf76d391e33c08278119b9ea96e5';
const _rate = 16000;

enum WakeState { off, preparing, listening, paused, unsupported, failed }

/// "Ajan açıl": heard on this computer by Vosk, nothing leaves it. The
/// small Turkish model (~37 MB) comes down once, the first time it is
/// turned on. While Folio Ajan talks the conversation has the microphone:
/// [pause] / [resume]. AvukatOS Asistan's way, which worked well.
class WakeWord {
  WakeWord._();
  static final WakeWord instance = WakeWord._();

  final state = ValueNotifier<WakeState>(WakeState.off);
  final message = ValueNotifier<String>('');

  /// The last thing heard, its words' confidences and length (Settings).
  final lastHeard = ValueNotifier<String>('');

  /// What the person calls Yankı, as the model writes words (lower case).
  String _name = 'yankı';

  /// The phrases that wake it.
  List<String> phrases = phrasesFor('yankı');

  static List<String> phrasesFor(String name) => [
    'merhaba $name',
    'hey $name',
    '$name açıl',
  ];

  /// [name] as Vosk's words are written: Turkish lower case, letters only.
  static String wordsOf(String name) => name
      .replaceAll('İ', 'i')
      .replaceAll('I', 'ı')
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-zçğıöşüâîû ]'), ' ')
      .replaceAll('â', 'a')
      .replaceAll('î', 'i')
      .replaceAll('û', 'u')
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ');

  /// Yankı is called [name] from now on: listened for at once.
  set name(String name) {
    final words = wordsOf(name);
    if (words.isEmpty || words == _name) return;
    _name = words;
    phrases = phrasesFor(words);
    if (_recognizer == null) return;
    // Made again with the new words by the next start.
    unawaited(() async {
      final wanted = _wanted;
      await stop();
      if (wanted) await start();
    }());
  }

  /// Which words of [name] the model on this computer does not know, so
  /// that they can never be heard; null while the model is not here.
  Future<List<String>?> unknownWords(String name) async {
    final v = Vosk.load();
    if (v == null) return null;
    final d = await _dir();
    final path = '${d.path}${Platform.pathSeparator}$_model';
    if (_modelPtr == null && !await Directory(path).exists()) return null;
    final own = _modelPtr;
    final m = own ?? v.model(path);
    try {
      return [
        for (final w in wordsOf(name).split(' '))
          if (w.isNotEmpty && !v.knows(m, w)) w,
      ];
    } finally {
      if (own == null) v.freeModel(m);
    }
  }

  double threshold = voskThresholds['orta']!;
  VoidCallback? onWake;

  /// Wakes only for the voice taught to [VoicePrint] (Settings › Ses ›
  /// Yalnız benim sesim).
  bool onlyMe = false;

  /// The log keeps what was heard word by word; off (the default since
  /// 19.12.2026) it keeps only what Yankı did: others' words in the room
  /// are not written anywhere.
  bool keepHeard = false;

  /// The last seconds of the microphone, for [VoicePrint] to say whose the
  /// wake phrase was.
  final _recent = RecentSound();

  Pointer<Void>? _modelPtr;
  VoskRecognizer? _recognizer;
  StreamSubscription<AudioDataContainer>? _in;
  DateTime _lastWake = DateTime.fromMillisecondsSinceEpoch(0);
  bool _wanted = false;
  AudioSource? _chime;

  /// Pieces of sound come in: none for a while after listening began means
  /// the microphone gives nothing (said in the log and in Settings).
  int _pieces = 0;

  /// What it heard and did, on this computer alone (vosk/duyulan.log, its
  /// last lines): why a wake did not come is read there.
  Future<void> _logging = Future.value();

  /// Lines written one after another: two at once lost one of them.
  Future<void> _log(String line) =>
      _logging = _logging.then((_) => _write(line));

  Future<void> _write(String line) async {
    try {
      final f = File(
        '${(await _dir()).path}${Platform.pathSeparator}duyulan.log',
      );
      final now = DateTime.now().toIso8601String().substring(0, 19);
      var lines = await f.exists() ? await f.readAsLines() : <String>[];
      lines = [...lines, '$now $line'];
      if (lines.length > 200) lines = lines.sublist(lines.length - 200);
      await f.writeAsString('${lines.join('\n')}\n');
    } catch (_) {}
  }

  bool get on => _wanted;

  late final _watch = MicWatch(_reopen);

  Future<void> _reopen() async {
    if (!_wanted || state.value == WakeState.paused) return;
    unawaited(_log('mikrofon yeniden açılıyor'));
    await _closeMicrophone();
    await start();
  }

  Future<Directory> _dir() async {
    final d = Directory(
      '${(await supportDirectory()).path}'
      '${Platform.pathSeparator}vosk',
    );
    await d.create(recursive: true);
    return d;
  }

  Future<String> _modelPath() async {
    final d = await _dir();
    final sep = Platform.pathSeparator;
    final path = '${d.path}$sep$_model';
    // The small Turkish model keeps its files at its root (final.mdl).
    if (await File('$path${sep}final.mdl').exists() ||
        await File('$path${sep}am${sep}final.mdl').exists()) {
      return path;
    }
    message.value = l('Türkçe ses modeli indiriliyor…');
    final zip = File('${d.path}$sep$_model.zip');
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse(_modelUrl));
      final response = await request.close();
      if (response.statusCode != 200) {
        throw Exception(
          l('model indirilemedi (HTTP {0})', [response.statusCode]),
        );
      }
      final total = response.contentLength;
      var got = 0;
      final sink = zip.openWrite();
      await for (final part in response) {
        sink.add(part);
        got += part.length;
        if (total > 0) {
          message.value = l('Türkçe ses modeli indiriliyor… %{0}', [
            (got * 100 / total).floor(),
          ]);
        }
      }
      await sink.close();
    } finally {
      client.close();
    }
    message.value = l('Model denetleniyor…');
    final digest = await sha256.bind(zip.openRead()).first;
    if ('$digest' != _modelSha256) {
      await zip.delete();
      throw Exception(l('İnen ses modeli beklenen dosya değil; açılmadı.'));
    }
    message.value = l('Model açılıyor…');
    await extractFileToDisk(zip.path, d.path);
    await zip.delete();
    return path;
  }

  /// Words heard in the room, kept by older Yankı (before 19.12.2026) or
  /// while the log was on: taken out of the log once it is turned off.
  Future<void> _forgetHeard() => _logging = _logging.then((_) async {
    try {
      final f = File(
        '${(await _dir()).path}${Platform.pathSeparator}duyulan.log',
      );
      if (!await f.exists()) return;
      final lines = await f.readAsLines();
      final kept = [
        for (final x in lines)
          if (!x.contains(' duydu ')) x,
      ];
      if (kept.length != lines.length) {
        await f.writeAsString(kept.isEmpty ? '' : '${kept.join('\n')}\n');
      }
    } catch (_) {}
  });

  /// Starts listening (the model downloaded if it is not here yet).
  Future<void> start() async {
    _wanted = true;
    if (!keepHeard) unawaited(_forgetHeard());
    if (_recognizer != null) return resume();
    if (state.value == WakeState.preparing) return;
    final v = Vosk.load();
    if (v == null) {
      state.value = WakeState.unsupported;
      message.value = l(
        'Bu derlemede sesle açma yok (Vosk kitaplığı bulunamadı)',
      );
      return;
    }
    state.value = WakeState.preparing;
    try {
      final path = await _modelPath();
      if (!_wanted) return;
      final m = v.model(path);
      _modelPtr = m;
      final own = {for (final f in phrases) ...f.split(' ')};
      _recognizer = v.recognizer(m, [
        ...phrases,
        ...voskDecoys.where((k) => !own.contains(k)),
      ]);
      message.value = '';
      await resume();
    } catch (e) {
      state.value = WakeState.failed;
      message.value = '$e';
      unawaited(_log('başlamadı: $e'));
      // The model could not come down (no network yet at login).
      if (_wanted) _watch.failed();
    }
  }

  Future<void> stop() async {
    _wanted = false;
    _watch.stop();
    await _closeMicrophone();
    _recognizer?.close();
    _recognizer = null;
    if (_modelPtr != null) Vosk.load()?.freeModel(_modelPtr!);
    _modelPtr = null;
    state.value = WakeState.off;
  }

  /// A conversation takes the microphone: listening stops.
  Future<void> pause() async {
    // Also between two tries: a retry must not take the microphone from
    // the conversation.
    _watch.stop();
    if (_in == null) {
      if (_wanted && state.value == WakeState.failed) {
        state.value = WakeState.paused;
      }
      return;
    }
    await _closeMicrophone();
    state.value = WakeState.paused;
  }

  /// The conversation is over: back to listening.
  Future<void> resume() async {
    if (!_wanted || _recognizer == null || _in != null) return;
    _recognizer!.reset();
    _pieces = 0;
    try {
      final recorder = Recorder.instance;
      await recorder.init(
        format: PCMFormat.s16le,
        sampleRate: _rate,
        channels: RecorderChannels.mono,
      );
      recorder.start();
      _in = recorder.uint8ListStream.listen(
        (data) => _piece(Uint8List.fromList(data.rawData)),
      );
      recorder.startStreamingData();
      state.value = WakeState.listening;
      _watch.opened();
      unawaited(_log('dinliyor (eşik $threshold)'));
      // Nothing from the microphone after a few seconds: said, not silent.
      Timer(const Duration(seconds: 4), () {
        if (state.value == WakeState.listening && _pieces == 0) {
          message.value = l('Mikrofondan ses gelmiyor.');
          unawaited(_log('mikrofondan ses gelmiyor'));
        }
      });
    } catch (e) {
      state.value = WakeState.failed;
      message.value = l('Mikrofon açılamadı: {0}', [e]);
      unawaited(_log('mikrofon açılamadı: $e'));
      if (_wanted) _watch.failed();
    }
  }

  Future<void> _closeMicrophone() async {
    final sub = _in;
    _in = null;
    try {
      final recorder = Recorder.instance;
      if (recorder.isDeviceInitialized()) {
        recorder.stopStreamingData();
        recorder.deinit();
      }
    } catch (_) {}
    await sub?.cancel();
  }

  void _piece(Uint8List pcm) {
    final r = _recognizer;
    if (r == null) return;
    if (_pieces++ == 0) message.value = '';
    _watch.piece();
    _recent.addPcm(pcm);
    final (heard, ended, confidence, span) = r.feed(pcm);
    final wake = phrases.any(
      (f) => isWakePhrase(
        heard,
        ended,
        f,
        voiced: span,
        confidence: confidence,
        threshold: threshold,
        leads: onlyMe,
      ),
    );
    if (ended && heard.trim().isNotEmpty) {
      final c = confidence
          .map((k) => '${k.$1} ${k.$2.toStringAsFixed(2)}')
          .join(', ');
      lastHeard.value =
          '"${heard.trim()}" · $c · ${span.toStringAsFixed(1)} sn'
          '${wake ? ' → AÇILDI' : ''}';
      if (keepHeard && heard.trim() != '[unk]') {
        unawaited(_log('duydu ${lastHeard.value}'));
      }
    }
    if (!wake) return;
    r.reset();
    final now = DateTime.now();
    if (now.difference(_lastWake).inMilliseconds < 2000) return;
    _lastWake = now;
    // Vosk says the phrase ended only after the silence behind it: the
    // stretch is taken from well before it, and [VoicePrint] leaves the
    // silence out. (Until 0.2.2 the silence was judged and the phrase's
    // beginning was not.)
    final said = _recent.last(
      Duration(milliseconds: ((span + 1.6) * 1000).round().clamp(2000, 5000)),
    );
    _recent.clear();
    unawaited(_wakeIfMine(said));
  }

  /// A wake phrase it could not be told whose it was, and when.
  Float32List? _unsure;
  DateTime _unsureAt = DateTime.fromMillisecondsSinceEpoch(0);
  static const _again = Duration(seconds: 12);

  /// The wake phrase was said: by the person taught, when only they may
  /// wake Yankı. One that cannot be told is not refused for good: said
  /// again, both are judged together, twice as much of the voice.
  Future<void> _wakeIfMine(Float32List said) async {
    if (onlyMe) {
      final print = VoicePrint.instance;
      var verdict = await print.judge(said);
      final before = _unsure;
      _unsure = null;
      if (verdict == SpeakerVerdict.unsure) {
        if (before != null && DateTime.now().difference(_unsureAt) < _again) {
          verdict = await print.judge(
            Float32List.fromList([...before, ...said]),
          );
        }
        if (verdict == SpeakerVerdict.unsure) {
          _unsure = said;
          _unsureAt = DateTime.now();
        }
      }
      final score = print.last;
      final told = score == null
          ? ''
          : ' (${score.$1.toStringAsFixed(2)} · '
                '${score.$2.toStringAsFixed(1)} sn)';
      if (verdict != SpeakerVerdict.mine) {
        lastHeard.value = switch (verdict) {
          SpeakerVerdict.unsure => l(
            'Sesinizi tam seçemedim; bir kez daha söyleyin.',
          ),
          SpeakerVerdict.other => l('Başka bir ses: açılmadı.'),
          _ => l('Ses izi okunamadı. Ayarlar’dan sesinizi yeniden tanıtın.'),
        };
        unawaited(_log('${lastHeard.value}$told'));
        if (verdict == SpeakerVerdict.unsure) unawaited(chime(low: true));
        return;
      }
      unawaited(_log('ses izi tuttu$told'));
    }
    await _woken();
  }

  Future<void> _woken() async {
    unawaited(_log('AÇILDI'));
    await pause();
    await chime();
    onWake?.call();
  }

  AudioSource? _lowChime;

  /// A short two-tone "dıt-dıt": it heard and is listening. [low], the same
  /// falling: it heard but did not open, say it again.
  Future<void> chime({bool low = false}) async {
    try {
      await LiveSpeaker.prepare();
      if ((low ? _lowChime : _chime) == null) {
        const rate = 16000;
        final n = (rate * .09).round(), gap = (rate * .04).round();
        final b = ByteData((2 * n + gap) * 2);
        void tone(int start, double f) {
          for (var i = 0; i < n; i++) {
            final env = math.min(1.0, math.min(i, n - i) / rate * 60);
            b.setInt16(
              (start + i) * 2,
              (math.sin(2 * math.pi * f * i / rate) * env * .25 * 32767)
                  .round(),
              Endian.little,
            );
          }
        }

        tone(0, low ? 660 : 880);
        tone(n + gap, low ? 440 : 1320);
        final made = await SoLoud.instance.loadMem(
          low ? 'yanki-low-chime.wav' : 'folio-chime.wav',
          wav(b.buffer.asUint8List(), rate),
        );
        low ? _lowChime = made : _chime = made;
      }
      SoLoud.instance.play(low ? _lowChime! : _chime!);
      await Future<void>.delayed(const Duration(milliseconds: 260));
    } catch (_) {}
  }
}

/// 16-bit mono PCM in a WAV file.
Uint8List wav(Uint8List pcm, int rate) {
  final h = ByteData(44);
  void text(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      h.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  h.setUint32(4, 36 + pcm.length, Endian.little);
  text(8, 'WAVE');
  text(12, 'fmt ');
  h.setUint32(16, 16, Endian.little);
  h.setUint16(20, 1, Endian.little);
  h.setUint16(22, 1, Endian.little);
  h.setUint32(24, rate, Endian.little);
  h.setUint32(28, rate * 2, Endian.little);
  h.setUint16(32, 2, Endian.little);
  h.setUint16(34, 16, Endian.little);
  text(36, 'data');
  h.setUint32(40, pcm.length, Endian.little);
  return Uint8List.fromList([...h.buffer.asUint8List(), ...pcm]);
}
