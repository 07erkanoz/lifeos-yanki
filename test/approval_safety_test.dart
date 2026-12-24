import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lifeos_yanki/services/voice/ajan_approval.dart';
import 'package:lifeos_yanki/services/voice/codex_conversation.dart';
import 'package:lifeos_yanki/services/voice/speaker_guard.dart';
import 'package:lifeos_yanki/services/voice/speech_gate.dart';
import 'package:lifeos_yanki/services/voice/voice_print.dart';

class _Detector implements SpeechDetector {
  bool speaking = true;
  @override
  bool hears(Float32List samples) => speaking;
  @override
  void reset() {}
  @override
  void dispose() {}
}

class _FrameDetector extends _Detector {
  @override
  bool hears(Float32List samples) => samples.first != 0;
}

void main() {
  test(
    'speech after a boundary is queued and independently verified',
    () async {
      final first = Completer<SpeakerVerdict>();
      final second = Completer<SpeakerVerdict>();
      final results = [first, second];
      final guard = SpeakerGuard.forTest((_) => results.removeAt(0).future)
        ..wanted = true
        ..detector = _FrameDetector();
      final sent = <int>[];
      void feed(int value) =>
          guard.take(Uint8List(3200)..first = value, (p) => sent.add(p.first));
      for (var i = 0; i < 10; i++) {
        feed(1);
      }
      feed(0);
      for (var i = 0; i < 10; i++) {
        feed(2);
      }
      feed(0);
      expect(sent, isEmpty);
      first.complete(SpeakerVerdict.mine);
      await Future<void>.delayed(Duration.zero);
      expect(sent, [...List.filled(10, 1), 0]);
      expect(results, isEmpty);
      second.complete(SpeakerVerdict.mine);
      await Future<void>.delayed(Duration.zero);
      expect(sent, [...List.filled(10, 1), 0, ...List.filled(10, 2), 0]);
    },
  );

  test('short input waits for 700 ms, then is judged', () async {
    for (final match in SpeakerVerdict.values) {
      final lengths = <int>[];
      final guard =
          SpeakerGuard.forTest((samples) async {
              lengths.add(samples.length);
              return match;
            })
            ..wanted = true
            ..detector = _FrameDetector();
      final sent = <int>[];
      void feed(int value) =>
          guard.take(Uint8List(3200)..first = value, (p) => sent.add(p.first));
      for (final i in [1, 1, 1, 0, 0, 0]) {
        feed(i);
      }
      expect(lengths, isEmpty);
      feed(0);
      await Future<void>.delayed(Duration.zero);
      expect(lengths, [11200]);
      expect(
        sent.contains(1),
        // Too short to tell, in a conversation the person opened: taken.
        match == SpeakerVerdict.mine || match == SpeakerVerdict.unsure,
      );
    }
  });

  test('questions, negations and reported speech cannot approve', () {
    for (final phrase in [
      'Evet demedim',
      'Onay vermiyorum',
      'Evet dersem ne olur?',
      'Onay?',
      'Evet?',
      'Hayır, evet',
      'Tamam ama bekle',
      'Do not approve',
      'Not sure',
      'I said yes',
      'yes 2',
    ]) {
      expect(AjanApprovals.answerIn(phrase), isNot(isTrue), reason: phrase);
    }
  });

  test(
    'pending permission save and stale actions cannot answer a new ask',
    () async {
      final saved = Completer<void>();
      final a = AjanApprovals.forTest((_, _, _) => saved.future)..shown = 1;
      final first = a.request('a', '', server: 's', tool: 't');
      final old = a.asking!;
      final saving = a.allowAlways(old);
      final second = a.request('b', '');
      expect(a.asking, same(old), reason: 'the second waits its turn');
      saved.complete();
      await saving;
      expect(await first, isTrue);
      await pumpEventQueue();
      final current = a.asking!;
      a.approve(old);
      a.cancel(old);
      expect(a.heard('evet', old), isFalse);
      expect(a.asking, same(current));
      a.cancel(current);
      expect(await second, isFalse);
    },
  );

  final guard = SpeakerGuard.instance;
  tearDown(() {
    guard.wanted = false;
    guard.detector = null;
  });

  test('unverified Codex transcript cannot approve in only-me mode', () async {
    final a = AjanApprovals.instance;
    a.shown++;
    addTearDown(() {
      a.cancel();
      a.shown--;
    });
    final answer = a.request('test', '');
    final voice = CodexConversation(brain: (_, _) async => '');
    guard.wanted = true;
    voice.speechStartedForTest();
    voice.heardForTest('evet');
    expect(a.asking, isNotNull);
    guard.wanted = false;
    voice.speechStartedForTest();
    voice.heardForTest('evet');
    expect(await answer, isTrue);
  });

  test('a Codex yes answers the ask it was said to, not the next', () async {
    final a = AjanApprovals.instance;
    a.shown++;
    addTearDown(() {
      a.cancel();
      a.shown--;
    });
    final voice = CodexConversation(brain: (_, _) async => '');
    final first = a.request('first', '');
    voice.speechStartedForTest();
    final second = a.request('second', '');
    voice.heardForTest('evet');
    expect(await first, isTrue);
    await pumpEventQueue();
    expect(a.asking?.title, 'second');
    // Begun while the first was open, written down after it was answered.
    voice.heardForTest('evet');
    expect(a.asking?.title, 'second');
    a.cancel();
    expect(await second, isFalse);
  });

  test(
    'missing detector, short and unverifiable speech never send raw audio',
    () async {
      final sent = <Uint8List>[];
      final pcm = Uint8List(3200)..first = 99;
      guard.wanted = true;
      guard.take(pcm, sent.add);
      final detector = _Detector();
      guard.detector = detector;
      for (final count in [1, 12]) {
        guard.reset();
        detector.speaking = false;
        guard.take(pcm, sent.add);
        detector.speaking = true;
        for (var i = 0; i < count; i++) {
          guard.take(pcm, sent.add);
        }
        detector.speaking = false;
        guard.take(pcm, sent.add);
        await Future<void>.delayed(Duration.zero);
        expect(sent.expand((p) => p).every((b) => b == 0), isTrue);
      }
      guard.wanted = false;
      guard.take(pcm, sent.add);
      expect(sent.last, same(pcm));
    },
  );
}
