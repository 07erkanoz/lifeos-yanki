import 'dart:async';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifeos_yanki/services/desktop/window_turns.dart';
import 'package:lifeos_yanki/services/voice/ajan_approval.dart';
import 'package:lifeos_yanki/services/voice/live_audio.dart';
import 'package:lifeos_yanki/services/voice/live_conversation.dart';
import 'package:lifeos_yanki/services/voice/live_session.dart';
import 'package:lifeos_yanki/services/voice/live_tools.dart';
import 'package:lifeos_yanki/services/voice/speech_gate.dart';

class _Mic extends LiveMicrophone {
  _Mic({this.clean = false});
  final bool clean;
  @override
  bool get echoFree => clean;
  late void Function(Uint8List) take;
  @override
  Future<void> open(void Function(Uint8List pcm) t) async => take = t;
  @override
  Future<void> close() async {}
}

class _Speaker extends LiveSpeaker {
  bool sounding = false, ducked = false;
  @override
  void duck(bool on) => ducked = on;
  @override
  bool get playing => sounding;
  @override
  void write(Uint8List pcm) => sounding = true;
  @override
  void finish() {}
  @override
  Future<void> clear() async => sounding = false;
}

class _Vad implements SpeechDetector {
  @override
  bool hears(Float32List samples) => true;
  @override
  void reset() {}
  @override
  void dispose() {}
}

class _Session extends LiveSession {
  _Session(super.events);
  int sent = 0, pauses = 0;
  bool shut = false;
  String? resumed;
  @override
  void pauseAudio() => pauses++;
  final answers = <Map<String, Object?>>[], texts = <String>[];
  @override
  bool get open => !shut;
  @override
  Future<void> connect({
    required String key,
    required String instruction,
    List<Map<String, Object?>> tools = const [],
    bool webSearch = false,
    String voice = '',
    String model = LiveSession.standard,
    String thinking = 'low',
    bool eager = false,
    String language = '',
    List<String> words = const [],
    bool plain = false,
    bool compress = true,
    String? resume,
  }) async => resumed = resume;
  @override
  void sendAudio(Uint8List pcm) => sent++;
  @override
  void sendText(String text) => texts.add(text);
  @override
  void answerTools(List<Map<String, Object?>> a) => answers.addAll(a);
  @override
  Future<void> close() async => shut = true;
}

/// Each call waits until the test ends it.
class _Tools extends LiveToolBox {
  final calls = <(String, Completer<Map<String, Object?>>)>[];
  @override
  Future<List<Map<String, Object?>>> declarations() async => const [];
  @override
  Future<Map<String, Object?>> call(
    String name,
    Map<String, Object?> args, {
    String question = '',
  }) {
    final done = Completer<Map<String, Object?>>();
    calls.add((name, done));
    return done.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<_Session> sessions;
  late _Mic mic;
  late _Speaker speaker;
  late _Tools tools;
  late LiveConversation live;
  final pcm = Uint8List(640);

  /// A conversation under way, its clock [time]'s.
  void talking(void Function(FakeAsync time) body) => fakeAsync((time) {
    sessions = [];
    mic = _Mic();
    speaker = _Speaker();
    tools = _Tools();
    live = LiveConversation(
      tools: tools,
      key: () async => 'x',
      session: (e) {
        final s = _Session(e);
        sessions.add(s);
        return s;
      },
      microphone: mic,
      speaker: speaker,
      detector: () async => _Vad(),
      prepare: () async {},
    );
    unawaited(live.start());
    time.flushMicrotasks();
    expect(live.state, LiveState.listening);
    body(time);
    unawaited(live.stop());
    time.elapse(const Duration(seconds: 30));
  });

  void calls(String id, String name, [Map<String, Object?> args = const {}]) =>
      sessions.last.events.tools!([LiveToolCall(id, name, args)]);

  // The echo's wait is on the computer's own clock.
  Future<void> quiet() =>
      Future<void>.delayed(const Duration(milliseconds: 300));

  test('the person is heard while its tools work', () async {
    mic = _Mic();
    speaker = _Speaker();
    tools = _Tools();
    late _Session s;
    live = LiveConversation(
      tools: tools,
      key: () async => 'x',
      session: (e) => s = _Session(e),
      microphone: mic,
      speaker: speaker,
      detector: () async => _Vad(),
      prepare: () async {},
    );
    await live.start();
    addTearDown(live.stop);
    // "Bakıyorum", then a tool; the turn stays open.
    s.events.audio!(Uint8List(4800));
    s.events.tools!([const LiveToolCall('1', 'lifeos_screen_batch', {})]);
    mic.take(pcm);
    expect(s.sent, 0, reason: 'its own voice is not sent back');
    speaker.sounding = false;
    mic.take(pcm);
    await quiet();
    mic.take(pcm);
    expect(s.sent, 1, reason: 'quiet now, and at work: the person is heard');
    expect(live.workingForTest, 1);
  });

  test('a session is not closed on an answer it has yet to take up', () {
    talking((time) {
      calls('1', 'lifeos_app_open');
      time.flushMicrotasks();
      tools.calls.single.$2.complete({'sonuc': 'açıldı'});
      time.flushMicrotasks();
      expect(sessions.single.answers, hasLength(1));
      sessions.single.events.turnComplete!();
      time.elapse(const Duration(seconds: 1));
      expect(sessions, hasLength(1), reason: 'the next step is on its way');
      // The next step: the same session goes on.
      calls('2', 'lifeos_screen_elements');
      time.elapse(const Duration(seconds: 6));
      expect(sessions, hasLength(1));
      tools.calls.last.$2.complete({'sonuc': 'liste'});
      time.flushMicrotasks();
      sessions.single.events.audio!(Uint8List(4800));
      sessions.single.events.turnComplete!();
      time.elapse(const Duration(seconds: 4));
      expect(sessions, hasLength(1), reason: 'one session, one conversation');
      expect(live.active, isTrue);
    });
  });

  test('many steps, each a turn of its own, do not end the conversation', () {
    talking((time) {
      for (var i = 0; i < 6; i++) {
        calls('$i', 'lifeos_screen_batch', {'n': i});
        time.flushMicrotasks();
        sessions.last.events.turnComplete!();
        time.elapse(const Duration(seconds: 1));
        tools.calls.last.$2.complete({'sonuc': 'oldu'});
        time.elapse(const Duration(milliseconds: 500));
      }
      expect(live.active, isTrue);
      expect(sessions, hasLength(1));
    });
  });

  test('a call given up when the person spoke is told of, not answered', () {
    talking((time) {
      calls('1', 'folio_ajan_sor');
      calls('2', 'lifeos_screen_shot');
      time.flushMicrotasks();
      sessions.single.events.toolsCancelled!(['1', '2']);
      for (final (_, done) in tools.calls) {
        done.complete({'cevap': 'on iki dosya'});
      }
      time.flushMicrotasks();
      expect(sessions.single.answers, isEmpty);
      expect(sessions.single.texts, hasLength(1));
      expect(sessions.single.texts.single, contains('on iki dosya'));
    });
  });

  test('a message is not sent twice when its call is made again', () {
    talking((time) {
      const args = {'kime': 'Ayşe', 'metin': 'Geliyorum'};
      calls('1', 'lifeos_phone_sms', args);
      time.flushMicrotasks();
      sessions.single.events.toolsCancelled!(['1']);
      calls('2', 'lifeos_phone_sms', args);
      time.flushMicrotasks();
      expect(tools.calls, hasLength(1));
      tools.calls.single.$2.complete({'sonuc': 'gönderildi'});
      time.flushMicrotasks();
      expect(sessions.single.answers.single['id'], '2');
      expect(sessions.single.texts, isEmpty);
    });
  });

  test('the same step asked for twice on purpose is done twice', () {
    talking((time) {
      sessions.single.events.tools!([
        const LiveToolCall('1', 'lifeos_screen_key', {'tus': 'Tab'}),
        const LiveToolCall('2', 'lifeos_screen_key', {'tus': 'Tab'}),
      ]);
      time.flushMicrotasks();
      expect(tools.calls, hasLength(2));
      for (final (_, done) in tools.calls) {
        done.complete({});
      }
      time.flushMicrotasks();
      expect(sessions.single.answers, hasLength(2));
      expect(live.workingForTest, 0);
    });
  });

  test('a session lost in the middle of the work is opened again', () {
    talking((time) {
      calls('1', 'folio_ajan_sor');
      time.flushMicrotasks();
      sessions.single.events.closed!('süre doldu');
      // Found before the new session is there.
      tools.calls.single.$2.complete({'cevap': 'bulundu'});
      time.flushMicrotasks();
      expect(live.active, isTrue);
      expect(live.error, isNull);
      expect(sessions, hasLength(2));
      expect(sessions.last.texts.join(), contains('kaldığı yerden sürdür'));
      expect(sessions.last.texts.join(), contains('bulundu'));
    });
  });

  test('a session lost with nothing to do ends as before', () {
    talking((time) {
      sessions.single.events.closed!('bitti');
      time.flushMicrotasks();
      expect(sessions, hasLength(1));
      expect(live.active, isFalse);
      expect(live.error, 'bitti');
    });
  });

  test('stopped while the session opens, it stays stopped', () {
    fakeAsync((time) {
      final key = Completer<String?>();
      final opened = <_Session>[];
      final live = LiveConversation(
        tools: _Tools(),
        key: () => key.future,
        session: (e) {
          final s = _Session(e);
          opened.add(s);
          return s;
        },
        microphone: _Mic(),
        speaker: _Speaker(),
        detector: () async => _Vad(),
        prepare: () async {},
      );
      unawaited(live.start());
      time.flushMicrotasks();
      unawaited(live.stop());
      key.complete('x');
      time.elapse(const Duration(seconds: 1));
      expect(live.active, isFalse);
      expect(opened.every((s) => s.shut), isTrue);
    });
  });

  test('a yes cut in two by the end of the turn is still a yes', () async {
    late _Session s;
    final asking = _Asking();
    live = LiveConversation(
      tools: asking,
      key: () async => 'x',
      session: (e) => s = _Session(e),
      microphone: _Mic(),
      speaker: _Speaker(),
      detector: () async => _Vad(),
      prepare: () async {},
    );
    await live.start();
    addTearDown(live.stop);
    s.events.tools!([const LiveToolCall('1', 'sms', {})]);
    await pumpEventQueue();
    expect(AjanApprovals.instance.asking, isNotNull);
    await Future<void>.delayed(const Duration(milliseconds: 900));
    s.events.heard!('ev');
    s.events.interrupted!();
    s.events.turnComplete!();
    s.events.heard!('et');
    await Future<void>.delayed(const Duration(milliseconds: 1400));
    expect(asking.answer, isTrue);
  });

  test('pictures do not shorten a session; a model is asked without it', () {
    final setup =
        LiveSession.setup(instruction: '', tools: const [])['setup']! as Map;
    final letGo = setup['contextWindowCompression'] as Map;
    expect(letGo['triggerTokens'], lessThan(40000), reason: 're-billed');
    expect(
      (letGo['slidingWindow'] as Map)['targetTokens'],
      lessThan(letGo['triggerTokens'] as int),
    );
    expect(setup['sessionResumption'], isEmpty);
    expect(
      (LiveSession.setup(
            instruction: '',
            tools: const [],
            resume: 'h',
          )['setup']!
          as Map)['sessionResumption'],
      {'handle': 'h'},
    );
    final less =
        LiveSession.setup(
              instruction: '',
              tools: const [],
              language: 'tr-TR',
              compress: false,
            )['setup']!
            as Map;
    expect(less.containsKey('contextWindowCompression'), isFalse);
    expect(
      ((less['generationConfig'] as Map)['speechConfig']
          as Map)['languageCode'],
      'tr-TR',
    );
  });

  test('Live silent after a tool is asked to go on, not for ever', () {
    talking((time) {
      calls('1', 'bilgisayar_durumu');
      time.flushMicrotasks();
      tools.calls.single.$2.complete({'islemci': '%3'});
      time.flushMicrotasks();
      time.elapse(const Duration(seconds: 5));
      expect(sessions.single.texts, isEmpty, reason: 'given its time');
      time.elapse(const Duration(seconds: 3));
      expect(sessions.single.texts, hasLength(1));
      time.elapse(const Duration(seconds: 60));
      expect(sessions.single.texts, hasLength(2));
    });
  });

  test('Live that goes on is not asked to', () {
    talking((time) {
      calls('1', 'bilgisayar_durumu');
      time.flushMicrotasks();
      tools.calls.single.$2.complete({});
      time.flushMicrotasks();
      sessions.single.events.audio!(Uint8List(4800));
      time.elapse(const Duration(seconds: 15));
      expect(sessions.single.texts, isEmpty);
    });
  });

  test('question after question stays in one session', () {
    talking((time) {
      for (var i = 0; i < 5; i++) {
        sessions.single.events.heard!('soru');
        sessions.single.events.audio!(Uint8List(4800));
        sessions.single.events.turnComplete!();
        speaker.sounding = false;
        time.elapse(const Duration(seconds: 5));
      }
      expect(sessions, hasLength(1));
      expect(sessions.single.shut, isFalse);
    });
  });

  test('a connection about to end is taken up where it was', () {
    talking((time) {
      sessions.single.handle = 'kol';
      sessions.single.events.goingAway!();
      time.elapse(const Duration(seconds: 2));
      expect(sessions, hasLength(2));
      expect(sessions.last.resumed, 'kol');
      expect(sessions.first.shut, isTrue);
    });
  });

  test('not in the middle of the work', () {
    talking((time) {
      calls('1', 'folio_ajan_sor');
      sessions.single.events.goingAway!();
      time.elapse(const Duration(seconds: 10));
      expect(sessions, hasLength(1));
    });
  });

  group('the person speaks over Yankı', () {
    late _Session s;
    Future<void> begin(_Mic m) async {
      mic = m;
      speaker = _Speaker();
      live = LiveConversation(
        tools: _Tools(),
        key: () async => 'x',
        session: (e) => s = _Session(e),
        microphone: mic,
        speaker: speaker,
        detector: () async => _Vad(),
        prepare: () async {},
      );
      await live.start();
      addTearDown(live.stop);
      s.events.audio!(Uint8List(4800));
    }

    test('and is heard, its echo taken out', () async {
      await begin(_Mic(clean: true));
      mic.take(pcm);
      mic.take(pcm);
      expect(s.sent, 2);
      expect(s.pauses, 0);
      expect(speaker.ducked, isTrue, reason: 'quieter at once');
      s.events.interrupted!();
      expect(speaker.sounding, isFalse);
    });

    test('where it cannot be, Live is told the microphone is shut', () async {
      await begin(_Mic());
      mic.take(pcm);
      mic.take(pcm);
      expect(s.sent, 0);
      expect(s.pauses, 1);
    });
  });

  test('a session tells how it is taken up again, when it can be', () {
    final s = LiveSession(LiveEvents());
    s.take('{"sessionResumptionUpdate":{"newHandle":"a","resumable":true}}');
    expect(s.handle, 'a');
    s.take('{"sessionResumptionUpdate":{"resumable":false}}');
    expect(s.handle, isNull);
  });

  test('a turn that ends with the model still at work says so', () {
    final s = LiveSession(LiveEvents());
    s.take(
      '{"serverContent":{"turnComplete":true,'
      '"interactionStatus":"IN_PROGRESS"}}',
    );
    expect(s.inProgress, isTrue);
    s.take(
      '{"serverContent":{"turnComplete":true,"interactionStatus":"IDLE"}}',
    );
    expect(s.inProgress, isFalse);
  });

  group('the window', () {
    test('closed while it opens, it does no more of the opening', () {
      fakeAsync((time) {
        final turns = WindowTurns(), done = <String>[];
        Future<void> step(String name) async {
          done.add(name);
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }

        unawaited(
          turns.run(
            (mine) => WindowTurns.steps(mine, [
              () => step('göster'),
              () => step('tam ekran'),
              () => step('öne al'),
            ]),
          ),
        );
        time.elapse(const Duration(milliseconds: 5));
        unawaited(
          turns.run((mine) => WindowTurns.steps(mine, [() => step('gizle')])),
        );
        time.elapse(const Duration(seconds: 1));
        expect(done, ['göster', 'gizle']);
      });
    });

    test('only the last of many asked for is done; a stuck one lets go', () {
      fakeAsync((time) {
        final turns = WindowTurns(), done = <int>[];
        unawaited(turns.run((_) => Completer<void>().future));
        for (var i = 1; i < 4; i++) {
          unawaited(turns.run((_) async => done.add(i)));
        }
        time.elapse(const Duration(seconds: 10));
        expect(done, [3]);
      });
    });
  });
}

class _Asking extends _Tools {
  bool? answer;
  @override
  Future<Map<String, Object?>> call(
    String name,
    Map<String, Object?> args, {
    String question = '',
  }) async {
    answer = await AjanApprovals.instance.request('SMS gönder', '', tool: name);
    return {'sonuc': '$answer'};
  }
}
