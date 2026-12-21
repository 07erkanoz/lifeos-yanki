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

/// The person's voice print: Yankı answers only them when they want it
/// (19.12.2026: "kullanıcının sesini tanımalı, başka sese cevap
/// vermemeli").
///
/// - A speaker model (3D-Speaker's CAM++, Chinese and English trained,
///   28 MB; voices, not words, so Turkish too) turns a stretch of speech
///   into 192 numbers. Downloaded once, checked by SHA-256, run on this
///   computer: no sound leaves it.
/// - Taught with a few sentences ([teach]); kept as their mean in
///   `ses-izi.json` (only the numbers, no sound; mode 0600).
/// - A stretch is the person's when its numbers point the same way as the
///   kept ones ([score] ≥ [threshold], cosine).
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

  /// Shorter than this, a stretch says too little of the voice: neither
  /// yes nor no ([check] gives null).
  static const shortest = Duration(milliseconds: 700);

  /// Cosine score from which a stretch is the person's. CAM++ puts one
  /// person's sentences around 0.6–0.85 and two people's under 0.35.
  double threshold = 0.6;

  sherpa.SpeakerEmbeddingExtractor? _extractor;
  Float32List? _kept;
  Future<void>? _loading;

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

  @visibleForTesting
  static (Float32List, double) decodePrint(String data) {
    final json = jsonDecode(data) as Map;
    final v = json['izi'] as List;
    final t = (json['esik'] as num?)?.toDouble() ?? 0.6;
    final vector = Float32List.fromList([
      for (final x in v) (x as num).toDouble(),
    ]);
    final norm = score(vector, vector);
    if (vector.length != 192 ||
        !norm.isFinite ||
        (norm - 1).abs() > 0.001 ||
        !t.isFinite ||
        t < 0.58 ||
        t > 0.72) {
      throw const FormatException('Invalid speaker profile');
    }
    return (vector, t);
  }

  Future<void> _load() async {
    try {
      final (vector, limit) = decodePrint(await (await _file()).readAsString());
      _kept = vector;
      threshold = limit;
    } catch (_) {
      _kept = null;
    }
    notifyListeners();
  }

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
      for (final s in sentences)
        if (s.length >= rate * shortest.inMilliseconds ~/ 1000) await embed(s),
    ];
    if (prints.length < 2) {
      throw Exception(l('Yeterince konuşma duyulmadı; yeniden deneyin.'));
    }
    final mean = Float32List(prints.first.length);
    for (final v in prints) {
      for (var i = 0; i < mean.length; i++) {
        mean[i] += v[i];
      }
    }
    _kept = unit(mean);
    threshold = thresholdFor([for (final v in prints) score(_kept!, v)]);
    final f = await _file();
    await f.writeAsString(
      jsonEncode({'izi': _kept!.toList(), 'esik': threshold}),
      flush: true,
    );
    try {
      await Process.run('chmod', ['600', f.path]);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> forget() async {
    _kept = null;
    try {
      await (await _file()).delete();
    } catch (_) {}
    notifyListeners();
  }

  /// Whether [samples] are the person's: null when nothing was taught or
  /// the stretch is too short to say.
  Future<bool?> check(Float32List samples) async {
    final kept = _kept;
    if (kept == null) return null;
    if (samples.length < rate * shortest.inMilliseconds ~/ 1000) return null;
    try {
      return score(kept, await embed(samples)) >= threshold;
    } catch (_) {
      return null;
    }
  }

  /// The threshold from how close the taught sentences came to their mean
  /// ([scores]): a little under the weakest of them, never so low that
  /// another voice passes (two voices of one speech synthesizer scored
  /// 0.54 in the test) nor so high that a tired voice fails.
  static double thresholdFor(List<double> scores) {
    final weakest = scores.reduce(math.min);
    return (weakest - 0.12).clamp(0.58, 0.72);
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
