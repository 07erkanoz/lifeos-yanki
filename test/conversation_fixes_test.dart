import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifeos_yanki/services/mcp/mcp_client.dart';
import 'package:lifeos_yanki/services/mcp/mcp_servers.dart';
import 'package:lifeos_yanki/services/voice/ajan_approval.dart';
import 'package:lifeos_yanki/services/voice/ajan_tools.dart';
import 'package:lifeos_yanki/services/voice/codex_conversation.dart';
import 'package:lifeos_yanki/services/voice/live_audio.dart';
import 'package:lifeos_yanki/services/voice/live_conversation.dart';
import 'package:lifeos_yanki/services/voice/live_session.dart';
import 'package:lifeos_yanki/services/voice/live_tools.dart';
import 'package:lifeos_yanki/services/voice/mic_watch.dart';
import 'package:lifeos_yanki/services/voice/speech_gate.dart';

/// What the review of 22.12.2026 found in 0.2.1.

McpServerConfig _server({String slow = '0'}) => McpServerConfig(
  id: 'lifeos',
  name: 'LifeOS Linux',
  command: 'python3',
  args: ['${Directory.current.path}/test/fixtures/sahte_mcp.py'],
  env: {'YAVAS': slow},
  builtIn: true,
);

class _Mic extends LiveMicrophone {
  late void Function(Uint8List) take;
  @override
  Future<void> open(void Function(Uint8List pcm) t) async => take = t;
  @override
  Future<void> close() async {}
}

class _Speaker extends LiveSpeaker {
  bool sounding = false;
  @override
  bool get playing => sounding;
  @override
  void write(Uint8List pcm) {}
  @override
  void finish() {}
  @override
  Future<void> clear() async {}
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
  int sent = 0;
  @override
  bool get open => true;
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
  }) async {}
  @override
  void pauseAudio() {}
  @override
  void sendAudio(Uint8List pcm) => sent++;
  @override
  void answerTools(List<Map<String, Object?>> answers) {}
  @override
  Future<void> close() async {}
}

/// One tool, which asks first.
class _AskingTools implements LiveToolBox {
  bool? answer;
  @override
  Future<List<Map<String, Object?>>> declarations() async => const [];
  @override
  Future<Map<String, Object?>> call(
    String name,
    Map<String, Object?> args, {
    String question = '',
  }) async {
    answer = await AjanApprovals.instance.request(
      'SMS gönder',
      '',
      tool: 'phone_sms',
    );
    return {'sonuc': '$answer'};
  }

  @override
  String get remembered => '';
  @override
  double get spent => 0;
  @override
  List<String> takeImages() => const [];
  @override
  void conversationEnded() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final approvals = AjanApprovals.instance;
  setUp(() => approvals.shown = 1);
  tearDown(() {
    approvals.cancel();
    approvals.shown = 0;
  });

  group('a yes as people say it', () {
    const sms = 'phone_sms LifeOS Linux · SMS gönder';
    test('with a courtesy, or with the asked act itself', () {
      for (final (said, about) in [
        ('Evet, gönder.', sms),
        ('evet lütfen', sms),
        ('evet evet', sms),
        ('Tamam, gönder', sms),
        ('onaylıyorum, mesajı gönder', sms),
        ('tabii ki', sms),
        ('aynen', sms),
        ('yes, send it', sms),
        ('evet ara', 'phone_dial LifeOS Linux · Telefonla ara'),
        ('evet ekle', 'agenda_add LifeOS Linux · Ajandaya kayıt ekle'),
        ('evet sil', 'agenda_remove LifeOS Linux · Ajanda kaydını sil'),
        ('evet kur', 'app_install LifeOS Linux · app_install'),
      ]) {
        expect(
          AjanApprovals.answerIn(said, about: about),
          isTrue,
          reason: said,
        );
      }
    });

    test('another act, a condition or the act alone is no yes', () {
      for (final said in [
        'evet sil',
        'evet ara',
        'evet ama bekle',
        'evet önce oku',
        'evet gönderme',
        'gönder',
        'lütfen',
        'evet dur',
        'evet?',
      ]) {
        expect(
          AjanApprovals.answerIn(said, about: sms),
          isNot(isTrue),
          reason: said,
        );
      }
      expect(AjanApprovals.answerIn('hayır gönderme', about: sms), isFalse);
    });
  });

  test('two asks at once are answered one after the other', () async {
    final first = approvals.request('ilk', '');
    final second = approvals.request('ikinci', '');
    expect(approvals.asking?.title, 'ilk');
    approvals.approve(approvals.asking!);
    expect(await first, isTrue);
    await pumpEventQueue();
    expect(approvals.asking?.title, 'ikinci');
    approvals.cancel(approvals.asking);
    expect(await second, isFalse);
    expect(approvals.asking, isNull);
  });

  test('the end of a conversation refuses all that waits', () async {
    final asks = [for (final t in 'abc'.split('')) approvals.request(t, '')];
    approvals.cancel();
    expect(await Future.wait(asks), [false, false, false]);
    expect(approvals.asking, isNull);
  });

  group('MCP', () {
    late File kept;
    setUp(() async {
      final dir = await Directory.systemTemp.createTemp('yanki-test-');
      kept = File('${dir.path}/mcp.json');
      McpServers.file = () async => kept;
      addTearDown(() => dir.delete(recursive: true));
    });

    test('asked before every change, the screen asks once', () async {
      McpClient.everyChange = true;
      addTearDown(() => McpClient.everyChange = false);
      var asks = 0;
      final client = McpClient(
        _server(),
        approve: (_, _, {server, tool}) async {
          asks++;
          return true;
        },
      );
      final voice = CodexConversation(
        brain: (_, _) async => '',
        host: () async => AjanToolHost([client]),
      );
      addTearDown(client.close);
      await voice.declarationsForTest();
      await voice.toolCallForTest('lifeos_screen_click', {});
      await voice.toolCallForTest('lifeos_screen_click', {});
      expect(asks, 1, reason: 'one yes for the conversation');
      await voice.stop();
      await voice.declarationsForTest();
      await voice.toolCallForTest('lifeos_screen_click', {});
      expect(asks, 2);
    });

    test('"hep izin ver" is not offered for what it must not cover', () async {
      await kept.writeAsString(
        '{"yerlesik_izinli": {"lifeos": ["lifeos", "phone_sms", "agenda_add"]}}',
      );
      await McpServers.instance.load(again: true);
      final asked = <String, String?>{};
      final client = McpClient(
        _server(),
        approve: (_, _, {server, tool}) async {
          asked[tool!] = server;
          return false;
        },
      );
      addTearDown(client.close);
      for (final t in ['lifeos', 'phone_sms', 'screen_click', 'app_install']) {
        await client.call('lifeos_$t', {});
      }
      // Kept as allowed by an older Yankı, these two ask all the same.
      expect(asked, {
        'lifeos': null,
        'phone_sms': null,
        'app_install': 'lifeos',
      });
      if (McpServers.which('lifeos') != null) {
        await client.call('lifeos_agenda_add', {});
        expect(asked, isNot(contains('agenda_add')));
      }
    });

    test('a long change goes on, others are answered meanwhile', () async {
      final patience = McpClient.patience, finished = McpClient.finished;
      addTearDown(() {
        McpClient.patience = patience;
        McpClient.finished = finished;
      });
      McpClient.patience = const Duration(seconds: 1);
      final done = Completer<(String, bool)>();
      McpClient.finished = (title, ok, _) async => done.complete((title, ok));
      final client = McpClient(
        _server(slow: '2.5'),
        approve: (_, _, {server, tool}) async => true,
      );
      addTearDown(client.close);
      await client.declarations();
      final install = client.call('lifeos_app_install', {});
      // Queued behind the install on a server that takes one at a time.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final clock = client.call('lifeos_saat', {});
      expect(await install, contains('suruyor'));
      expect(await clock, 'saat bitti');
      expect(done.isCompleted, isFalse);
      expect(await done.future, ('app_install', true));
    });
  });

  test('stopped while connecting, Codex goes no further', () async {
    final steps = <String>[];
    CodexConversation.trace = steps.add;
    addTearDown(() => CodexConversation.trace = null);
    final gate = Completer<ToolHost>();
    final voice = CodexConversation(
      brain: (_, _) async => '',
      host: () => gate.future,
    );
    final starting = voice.start();
    for (var i = 0; i < 100 && !steps.any((s) => s.contains('codex')); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (!voice.active && voice.error != null) break;
    }
    if (!steps.any((s) => s.contains('codex'))) return; // no Codex here
    await voice.stop();
    final before = steps.length;
    gate.complete(AjanToolHost([]));
    await starting;
    expect(steps.sublist(before), isEmpty);
    expect(voice.active, isFalse);
    expect(voice.error, isNull);
    voice.dispose();
  });

  test('stopping a conversation ends what was handed on for it', () async {
    final voice = CodexConversation(brain: (_, _) async => '');
    var ended = false;
    unawaited(voice.ended.then((_) => ended = true));
    await pumpEventQueue();
    expect(ended, isFalse);
    await voice.stop();
    expect(ended, isTrue);
  });

  group('Gemini without headphones', () {
    late _Session session;
    late _Mic mic;
    late _Speaker speaker;
    late _AskingTools tools;
    late LiveConversation live;

    Future<void> asked() async {
      mic = _Mic();
      speaker = _Speaker();
      tools = _AskingTools();
      live = LiveConversation(
        tools: tools,
        key: () async => 'x',
        session: (e) => session = _Session(e),
        microphone: mic,
        speaker: speaker,
        detector: () async => _Vad(),
        prepare: () async {},
      );
      addTearDown(live.stop);
      await live.start();
      session.events.heard!('Ayşe’ye mesaj ');
      session.events.audio!(Uint8List(320));
      session.events.tools!([const LiveToolCall('1', 'sms', {})]);
      await pumpEventQueue();
      expect(approvals.asking, isNotNull);
    }

    test(
      'the microphone is open for the answer, not for its own voice',
      () async {
        await asked();
        speaker.sounding = true;
        mic.take(Uint8List(320));
        expect(session.sent, 0, reason: 'its own voice does not come back');
        speaker.sounding = false;
        mic.take(Uint8List(320));
        expect(session.sent, 0, reason: 'nor its echo in the room');
        await Future<void>.delayed(const Duration(milliseconds: 300));
        mic.take(Uint8List(320));
        expect(session.sent, 1);
      },
    );

    test('a spoken yes is taken though the turn stays open', () async {
      await asked();
      // The tail of the request, written down late: no answer.
      session.events.heard!('gönder tamam');
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(approvals.asking, isNotNull);
      session.events.heard!('ev');
      session.events.heard!('et gönder');
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(tools.answer, isTrue);
      expect(live.lines.map((l) => l.text), contains('evet gönder'));
    });

    test('a second thought within the pause is heard', () async {
      await asked();
      await Future<void>.delayed(const Duration(milliseconds: 900));
      session.events.heard!('evet');
      await Future<void>.delayed(const Duration(milliseconds: 600));
      session.events.heard!(' ama bekle');
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      expect(approvals.asking, isNotNull);
      expect(tools.answer, isNull);
    });
  });

  test('the wake word’s microphone is tried again, and a dead one opened', () {
    fakeAsync((time) {
      var opens = 0;
      late MicWatch watch;
      watch = MicWatch(() async {
        opens++;
        opens < 3 ? watch.failed() : watch.opened();
      });
      watch.failed();
      time.elapse(const Duration(seconds: 5));
      expect(opens, 1);
      time.elapse(const Duration(seconds: 10));
      expect(opens, 2);
      time.elapse(const Duration(seconds: 20));
      expect(opens, 3);
      for (var i = 0; i < 60; i++) {
        watch.piece();
        time.elapse(const Duration(seconds: 1));
      }
      expect(opens, 3, reason: 'sound comes: left alone');
      time.elapse(const Duration(seconds: 40));
      expect(opens, greaterThan(3), reason: 'no sound: opened afresh');
      watch.stop();
      final then = opens;
      time.elapse(const Duration(minutes: 5));
      expect(opens, then);
    });
  });
}
