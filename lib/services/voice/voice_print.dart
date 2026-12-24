import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../../l10n/dil.dart';
import '../platform/app_directories.dart';

/// Whose voice a stretch of speech was.
enum SpeakerVerdict {
  /// The person taught.
  mine,

  /// Too short, too noisy or too far to say: neither the person for
  /// certain nor someone else. What is done with it depends on where it was
  /// said ([SpeakerGuard.settle]).
  unsure,

  /// Clearly another voice.
  other,

  /// Nothing was taught, or the model does not work: nobody can be told.
  unknown,
}

/// How strict the check is (Settings › Ses › Ses denetimi).
enum SpeakerStrictness {
  strict('siki', .08),
  balanced('denge', 0),
  loose('esnek', -.06);

  const SpeakerStrictness(this.id, this.shift);
  final String id;

  /// Added to both limits.
  final double shift;

  static SpeakerStrictness of(String id) =>
      values.where((v) => v.id == id).firstOrNull ?? balanced;
}

/// The person's voice print: Yankı answers only them when they want it
/// (19.12.2026: "kullanıcının sesini tanımalı, başka sese cevap
/// vermemeli").
///
/// - A speaker model (3D-Speaker's CAM++, Chinese and English trained,
///   28 MB; voices, not words, so Turkish too) turns a stretch of speech
///   into 192 numbers. Downloaded once, checked by SHA-256, run on this
///   computer: no sound leaves it.
/// - Taught with a few sentences and the wake phrase ([teach]); each one's
///   numbers and their mean kept in `ses-izi.json` (no sound; mode 0600).
/// - A stretch is judged by how far its numbers point the same way as the
///   kept ones (cosine) **for its length** ([limits]). One limit for every
///   length (0.58–0.72 until 0.2.2) refused the person almost always: the
///   same voice scores 0.6–0.75 in a two-second sentence, 0.4–0.55 in
///   "Merhaba Yankı" and 0.2–0.4 in "evet"; other voices stayed under 0.25
///   (24.12.2026, measured with recorded sentences, clean, in noise and
///   from afar; the other voices were synthesizers', and a person of a like
///   voice comes closer).
///
/// Not a lock: a recording of the person, or a very similar voice, can
/// pass, and a cold or a far microphone can fail. It keeps a television,
/// a guest or a call in the room from talking to Yankı.
class VoicePrint extends ChangeNotifier {
  VoicePrint._();
  static final instance = VoicePrint._();

  static const _model =
      '3dspeaker_speech_campplus_sv_zh_en_16k-common_advanced.onnx';
  static const _modelUrl =
      'https://github.com/k2-fsa/sherpa-onnx/releases/download/'
      'speaker-recongition-models/$_model';
  static const _modelSha256 =
      '53cab20ba8f2eb2f6e2d89ecc18e88ef3222169b61b4419cbc13666744a4574b';

  /// The sample rate every stretch is given at.
  static const rate = 16000;

  /// Speech shorter than this is no sentence to be taught from.
  static const shortest = Duration(milliseconds: 700);

  /// Speech shorter than this says nothing of the voice.
  static const _least = .25;

  /// Set from the settings.
  SpeakerStrictness strictness = SpeakerStrictness.balanced;

  /// The last stretch's score and length in seconds, for the settings page
  /// and the log.
  (double, double)? last;

  sherpa.SpeakerEmbeddingExtractor? _extractor;

  /// The mean of the taught sentences first, then each of them.
  List<Float32List>? _kept;
  Future<void>? _loading;

  /// Speech length in seconds → (from here the person's, under this
  /// another's); between the two it cannot be told.
  static const _limits = [
    (.3, .34, .02),
    (.7, .34, .13),
    (1.0, .36, .16),
    (1.5, .42, .21),
    (2.5, .46, .26),
  ];

  /// [_limits] for speech of [seconds], a line drawn between the lengths.
  static (double, double) limits(
    double seconds, [
    SpeakerStrictness strictness = SpeakerStrictness.balanced,
  ]) {
    final shift = strictness.shift;
    if (seconds <= _limits.first.$1) {
      return (_limits.first.$2 + shift, _limits.first.$3 + shift);
    }
    for (var i = 1; i < _limits.length; i++) {
      final a = _limits[i - 1], b = _limits[i];
      if (seconds > b.$1) continue;
      final t = (seconds - a.$1) / (b.$1 - a.$1);
      return (
        a.$2 + (b.$2 - a.$2) * t + shift,
        a.$3 + (b.$3 - a.$3) * t + shift,
      );
    }
    return (_limits.last.$2 + shift, _limits.last.$3 + shift);
  }

  /// What [score] over [seconds] of speech says.
  static SpeakerVerdict verdictFor(
    double score,
    double seconds, [
    SpeakerStrictness strictness = SpeakerStrictness.balanced,
  ]) {
    if (seconds < _least || !score.isFinite) return SpeakerVerdict.unsure;
    final (mine, other) = limits(seconds, strictness);
    return score >= mine
        ? SpeakerVerdict.mine
        : score < other
        ? SpeakerVerdict.other
        : SpeakerVerdict.unsure;
  }

  /// The speech in [samples] without the silence around it and its long
  /// pauses: silence taught or judged along with it pulled every score
  /// down. A little is kept on both sides of each word.
  static Float32List voiced(Float32List samples) {
    const frame = rate ~/ 50; // 20 ms
    final n = samples.length ~/ frame;
    if (n == 0) return Float32List(0);
    final loud = Float32List(n);
    var top = 0.0;
    for (var i = 0; i < n; i++) {
      var sum = 0.0;
      for (var j = i * frame; j < (i + 1) * frame; j++) {
        sum += samples[j] * samples[j];
      }
      loud[i] = math.sqrt(sum / frame);
      if (loud[i] > top) top = loud[i];
    }
    // The room's own hum, from the quietest tenth, is not speech either.
    final sorted = Float32List.fromList(loud)..sort();
    final hum = sorted[n ~/ 10];
    final limit = math.max(
      .004,
      math.max(top * .06, math.min(hum * 2, top * .3)),
    );
    const around = 5; // 100 ms
    final keep = List.filled(n, false);
    for (var i = 0; i < n; i++) {
      if (loud[i] < limit) continue;
      for (
        var j = math.max(0, i - around);
        j <= math.min(n - 1, i + around);
        j++
      ) {
        keep[j] = true;
      }
    }
    final out = Float32List(keep.where((k) => k).length * frame);
    var at = 0;
    for (var i = 0; i < n; i++) {
      if (!keep[i]) continue;
      out.setRange(at, at + frame, samples, i * frame);
      at += frame;
    }
    return out;
  }

  /// Said while the model downloads or fails, for the settings page.
  final message = ValueNotifier<String>('');

  bool get taught => _kept != null;

  static Future<Directory> _dir() async {
    final d = Directory(p.join((await supportDirectory()).path, 'ses-izi'));
    await d.create(recursive: true);
    return d;
  }

  static Future<File> _file() async =>
      File(p.join((await supportDirectory()).path, 'ses-izi.json'));

  /// The kept print, read once.
  Future<void> load() => _loading ??= _load();

  /// The kept prints out of the file: the mean, then each sentence's. A
  /// file of Yankı 0.2 has the mean alone, and is still the person's.
  @visibleForTesting
  static List<Float32List> decodePrint(String data) {
    final json = jsonDecode(data) as Map;
    Float32List one(Object? v) {
      final vector = Float32List.fromList([
        for (final x in v as List) (x as num).toDouble(),
      ]);
      final norm = score(vector, vector);
      if (vector.length != 192 || !norm.isFinite || (norm - 1).abs() > 0.001) {
        throw const FormatException('Invalid speaker profile');
      }
      return vector;
    }

    return [
      one(json['izi']),
      for (final v in (json['izler'] as List?) ?? const []) one(v),
    ];
  }

  Future<void> _load() async {
    try {
      _kept = decodePrint(await (await _file()).readAsString());
    } catch (_) {
      _kept = null;
    }
    notifyListeners();
  }

  /// Taught by Yankı 0.2, silence and all: it works, and taught again it
  /// works better.
  bool get old => _kept?.length == 1;

  Future<String> _modelPath() async {
    final d = await _dir();
    final file = File(p.join(d.path, _model));
    if (await file.exists()) return file.path;
    message.value = l('Ses tanıma modeli indiriliyor…');
    final part = File('${file.path}.yarim');
    final client = HttpClient();
    try {
      final response = await (await client.getUrl(Uri.parse(_modelUrl)))
          .close();
      if (response.statusCode != 200) {
        throw Exception(
          l('model indirilemedi (HTTP {0})', [response.statusCode]),
        );
      }
      final total = response.contentLength;
      var got = 0;
      final sink = part.openWrite();
      await for (final piece in response) {
        sink.add(piece);
        got += piece.length;
        if (total > 0) {
          message.value = l('Ses tanıma modeli indiriliyor… %{0}', [
            (got * 100 / total).floor(),
          ]);
        }
      }
      await sink.close();
    } finally {
      client.close();
    }
    final digest = await sha256.bind(part.openRead()).first;
    if ('$digest' != _modelSha256) {
      await part.delete();
      throw Exception(l('İnen ses tanıma modeli beklenen dosya değil.'));
    }
    await part.rename(file.path);
    message.value = '';
    return file.path;
  }

  Future<sherpa.SpeakerEmbeddingExtractor> _ready() async {
    if (_extractor case final e?) return e;
    final model = await _modelPath();
    sherpa.initBindings();
    return _extractor = sherpa.SpeakerEmbeddingExtractor(
      config: sherpa.SpeakerEmbeddingExtractorConfig(
        model: model,
        numThreads: 2,
        debug: false,
      ),
    );
  }

  /// [samples] (floats at [rate]) as the model's numbers, unit length.
  Future<Float32List> embed(Float32List samples) async {
    final e = await _ready();
    final stream = e.createStream();
    try {
      stream.acceptWaveform(samples: samples, sampleRate: rate);
      stream.inputFinished();
      return unit(e.compute(stream));
    } finally {
      stream.free();
    }
  }

  /// Taught from [sentences] (each a stretch of the person's speech).
  Future<void> teach(List<Float32List> sentences) async {
    final prints = [
      for (final s in sentences.map(voiced))
        if (s.length >= rate * shortest.inMilliseconds ~/ 1000) await embed(s),
    ];
    if (prints.length < 3) {
      throw Exception(l('Yeterince konuşma duyulmadı; yeniden deneyin.'));
    }
    // One that is nothing like the rest (a cough, someone else's word) is
    // left out; when they do not agree at all, it is said.
    final own = [
      for (final v in prints)
        if (score(
              mean([
                for (final o in prints)
                  if (!identical(o, v)) o,
              ]),
              v,
            ) >=
            .35)
          v,
    ];
    if (own.length < 3) {
      throw Exception(
        l(
          'Cümleler birbirine benzemiyor. Sessiz bir yerde, mikrofona yakın '
          've hep aynı kişi okuyarak yeniden deneyin.',
        ),
      );
    }
    _kept = [mean(own), ...own];
    final f = await _file();
    await f.writeAsString(
      // `esik` is what Yankı 0.2 reads beside the mean.
      jsonEncode({
        'izi': _kept!.first.toList(),
        'esik': 0.6,
        'izler': [for (final v in own) v.toList()],
      }),
      flush: true,
    );
    try {
      await Process.run('chmod', ['600', f.path]);
    } catch (_) {}
    notifyListeners();
  }

  @visibleForTesting
  static Float32List mean(List<Float32List> prints) {
    final sum = Float32List(prints.first.length);
    for (final v in prints) {
      for (var i = 0; i < sum.length; i++) {
        sum[i] += v[i];
      }
    }
    return unit(sum);
  }

  Future<void> forget() async {
    _kept = null;
    try {
      await (await _file()).delete();
    } catch (_) {}
    notifyListeners();
  }

  /// Whose voice [samples] are.
  Future<SpeakerVerdict> judge(Float32List samples) async {
    final kept = _kept;
    if (kept == null) return SpeakerVerdict.unknown;
    final speech = voiced(samples);
    final seconds = speech.length / rate;
    if (seconds < _least) return SpeakerVerdict.unsure;
    try {
      final got = likeness(kept, await embed(speech));
      last = (got, seconds);
      return verdictFor(got, seconds, strictness);
    } catch (e) {
      debugPrint('Yankı · ses izi: $e');
      return SpeakerVerdict.unknown;
    }
  }

  /// How like the kept prints [v] is: their mean's score, or, when one
  /// sentence comes closer (the wake phrase said again), halfway to it.
  static double likeness(List<Float32List> kept, Float32List v) {
    final whole = score(kept.first, v);
    var best = whole;
    for (final k in kept.skip(1)) {
      best = math.max(best, score(k, v));
    }
    return (whole + best) / 2;
  }

  @visibleForTesting
  static Float32List unit(Float32List v) {
    var n = 0.0;
    for (final x in v) {
      n += x * x;
    }
    n = math.sqrt(n);
    if (n == 0) return v;
    return Float32List.fromList([for (final x in v) x / n]);
  }

  /// Cosine of two unit-length prints.
  static double score(Float32List a, Float32List b) {
    if (a.length != b.length) return 0;
    var s = 0.0;
    for (var i = 0; i < a.length; i++) {
      s += a[i] * b[i];
    }
    return s;
  }
}

/// The last few seconds of the microphone, to ask [VoicePrint] about the
/// stretch a word or a turn was in.
class RecentSound {
  RecentSound({this.keep = const Duration(seconds: 8)});

  final Duration keep;
  final _pieces = <Float32List>[];
  int _length = 0;

  int get _most => VoicePrint.rate * keep.inMilliseconds ~/ 1000;

  /// 16-bit little-endian mono PCM at [VoicePrint.rate].
  void addPcm(Uint8List pcm) {
    final b = ByteData.sublistView(pcm);
    final f = Float32List(pcm.length ~/ 2);
    for (var i = 0; i < f.length; i++) {
      f[i] = b.getInt16(i * 2, Endian.little) / 32768.0;
    }
    add(f);
  }

  void add(Float32List samples) {
    _pieces.add(samples);
    _length += samples.length;
    while (_pieces.length > 1 && _length - _pieces.first.length >= _most) {
      _length -= _pieces.removeAt(0).length;
    }
  }

  /// The last [span] of sound, oldest first.
  Float32List last(Duration span) {
    final want = math.min(
      _length,
      VoicePrint.rate * span.inMilliseconds ~/ 1000,
    );
    final out = Float32List(want);
    var at = want;
    for (var i = _pieces.length - 1; i >= 0 && at > 0; i--) {
      final piece = _pieces[i];
      final take = math.min(at, piece.length);
      out.setRange(at - take, at, piece, piece.length - take);
      at -= take;
    }
    return out;
  }

  void clear() {
    _pieces.clear();
    _length = 0;
  }
}
