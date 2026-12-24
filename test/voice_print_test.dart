import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lifeos_yanki/services/voice/voice_print.dart';
import 'package:lifeos_yanki/services/voice/speaker_guard.dart';
import 'package:lifeos_yanki/services/voice/speech_gate.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

Float32List _pcm(String path) {
  final b = File(path).readAsBytesSync();
  final d = ByteData.sublistView(b);
  return Float32List.fromList([
    for (var i = 0; i + 1 < b.length; i += 2)
      d.getInt16(i, Endian.little) / 32768.0,
  ]);
}

void main() {
  test('invalid speaker profiles are not treated as enrolled', () {
    final valid = [1, ...List.filled(191, 0)];
    String profile(List<int> v, double t) => jsonEncode({'izi': v, 'esik': t});
    // Yankı 0.2's file, its mean alone, is still the person's.
    expect(VoicePrint.decodePrint(profile(valid, 0.72)).single.length, 192);
    expect(
      VoicePrint.decodePrint(
        jsonEncode({
          'izi': valid,
          'esik': 0.6,
          'izler': [valid, valid],
        }),
      ).length,
      3,
    );
    for (final data in [
      profile([], 0.6),
      profile(List.filled(192, 0), 0.6),
      jsonEncode({
        'izi': valid,
        'izler': [
          [1, 2],
        ],
      }),
    ]) {
      expect(() => VoicePrint.decodePrint(data), throwsFormatException);
    }
  });

  test('cosine of unit prints', () {
    final a = VoicePrint.unit(Float32List.fromList([3, 4]));
    expect(a[0], closeTo(.6, 1e-6));
    expect(VoicePrint.score(a, a), closeTo(1, 1e-6));
    final b = VoicePrint.unit(Float32List.fromList([-4, 3]));
    expect(VoicePrint.score(a, b), closeTo(0, 1e-6));
  });

  test('the recent sound keeps the last seconds, oldest first', () {
    final r = RecentSound(keep: const Duration(seconds: 1));
    for (var i = 0; i < 40; i++) {
      r.add(Float32List.fromList(List.filled(1600, i.toDouble())));
    }
    final last = r.last(const Duration(milliseconds: 200));
    expect(last.length, 3200);
    expect(last.first, 38);
    expect(last.last, 39);
    expect(r.last(const Duration(seconds: 5)).length, lessThanOrEqualTo(17600));
  });

  // YANKI_SPEAKER=<folder with the model and voices' 16 kHz PCM
  // (<voice>_<n>.pcm)> YANKI_SHERPA_LIB=/opt/lifeos-yanki/lib
  final folder = Platform.environment['YANKI_SPEAKER'];
  test('one voice scores above another with the real model', () async {
    sherpa.initBindings(Platform.environment['YANKI_SHERPA_LIB']);
    final model = File(
      '$folder/3dspeaker_speech_campplus_sv_zh_en_16k-common_advanced.onnx',
    );
    final e = sherpa.SpeakerEmbeddingExtractor(
      config: sherpa.SpeakerEmbeddingExtractorConfig(
        model: model.path,
        debug: false,
      ),
    );
    Float32List embed(String f) {
      final s = e.createStream();
      s.acceptWaveform(samples: _pcm('$folder/$f'), sampleRate: 16000);
      s.inputFinished();
      final v = VoicePrint.unit(e.compute(s));
      s.free();
      return v;
    }

    final m = [
      for (final i in [1, 2, 3]) embed('tr+m3_$i.pcm'),
    ];
    final f = [
      for (final i in [4, 5, 6]) embed('tr+f2_$i.pcm'),
    ];
    expect(m.first.length, 192);
    final same = VoicePrint.score(m[0], m[1]);
    final other = VoicePrint.score(m[0], f[0]);
    // ignore: avoid_print
    print('same voice $same, another $other');
    expect(same, greaterThan(other));
    final mean = VoicePrint.unit(
      Float32List.fromList([
        for (var i = 0; i < 192; i++) m[0][i] + m[1][i] + m[2][i],
      ]),
    );
    for (final word in ['evet', 'hayır', 'evet onaylıyorum']) {
      final file = File('$folder/$word.pcm');
      if (!file.existsSync()) continue;
      final vad = SileroDetector.at(
        'assets/ses/silero_vad.onnx',
        library: Platform.environment['YANKI_SHERPA_LIB'],
      );
      final scores = <double>[];
      final guard =
          SpeakerGuard.forTest((samples) async {
              expect(samples.length, greaterThanOrEqualTo(11200));
              final stream = e.createStream();
              stream.acceptWaveform(samples: samples, sampleRate: 16000);
              stream.inputFinished();
              final score = VoicePrint.score(
                mean,
                VoicePrint.unit(e.compute(stream)),
              );
              stream.free();
              scores.add(score);
              return VoicePrint.verdictFor(
                score,
                VoicePrint.voiced(samples).length / VoicePrint.rate,
              );
            })
            ..detector = vad
            ..wanted = true;
      final pcm = Uint8List.fromList([
        ...Uint8List(16000),
        ...file.readAsBytesSync(),
        ...Uint8List(32000),
      ]);
      final sent = <Uint8List>[];
      for (var i = 0; i + 1024 <= pcm.length; i += 1024) {
        guard.take(Uint8List.sublistView(pcm, i, i + 1024), sent.add);
        await Future<void>.value();
      }
      vad.dispose();
      // ignore: avoid_print
      print('$word scores $scores');
      expect(scores, isNotEmpty);
      // The person's own words, however short, are never dropped.
      expect(sent.any((p) => p.any((x) => x != 0)), isTrue);
    }
    e.free();
  }, skip: folder == null ? 'YANKI_SPEAKER not set' : null);
}
