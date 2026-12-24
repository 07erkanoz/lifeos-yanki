import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lifeos_yanki/services/platform/app_directories.dart';
import 'package:lifeos_yanki/services/voice/echo_canceller.dart';

/// The microphone with the loudspeaker's sound taken out. The second test
/// needs a sound server of its own, never the person's: YANKI_SES=1 there.
void main() {
  late Directory dir;
  setUp(() => supportGiven = dir = Directory.systemTemp.createTempSync('yg'));
  tearDown(() {
    supportGiven = null;
    dir.deleteSync(recursive: true);
  });

  test('where PipeWire is not, it says so and leaves nothing', () async {
    final e = EchoCanceller(program: '/yok/pipewire');
    expect(await e.open((_) {}), isFalse);
    expect(e.on, isFalse);
  });

  test(
    'gives sound, ends with the conversation',
    () async {
      Future<String> sources() async =>
          '${(await Process.run('pactl', ['list', 'short', 'sources'])).stdout}';
      for (var round = 0; round < 3; round++) {
        final e = EchoCanceller();
        var bytes = 0, loud = 0.0;
        final sizes = <int>{};
        final t = Stopwatch()..start();
        expect(
          await e.open((pcm) {
            bytes += pcm.length;
            sizes.add(pcm.length);
            for (final v in Int16List.sublistView(pcm)) {
              loud = math.max(loud, v.abs() / 32768);
            }
          }),
          isTrue,
        );
        final opened = t.elapsedMilliseconds;
        await Future<void>.delayed(const Duration(seconds: 3));
        expect(await sources(), contains(EchoCanceller.source));
        await e.close();
        // ignore: avoid_print
        print('$round: $opened ms, $bytes bayt, en yüksek $loud');
        expect(sizes, {1280});
        expect(bytes, greaterThan(16000 * 2 * 2));
        expect(await sources(), isNot(contains(EchoCanceller.source)));
        expect(opened, lessThan(1500));
      }
    },
    skip: Platform.environment['YANKI_SES'] != '1'
        ? 'kendi ses sunucusu ister'
        : false,
  );
}
