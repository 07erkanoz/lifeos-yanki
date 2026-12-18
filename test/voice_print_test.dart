import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lifeos_yanki/services/voice/voice_print.dart';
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
  test(
    'one voice scores above another with the real model',
    () async {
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

      final m = [for (final i in [1, 2, 3]) embed('tr+m3_$i.pcm')];
      final f = [for (final i in [4, 5, 6]) embed('tr+f2_$i.pcm')];
      final same = VoicePrint.score(m[0], m[1]);
      final other = VoicePrint.score(m[0], f[0]);
      // ignore: avoid_print
      print('same voice $same, another $other');
      expect(same, greaterThan(other));
      e.free();
    },
    skip: folder == null ? 'YANKI_SPEAKER not set' : null,
  );
}
