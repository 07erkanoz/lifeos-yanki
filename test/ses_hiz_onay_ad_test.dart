import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lifeos_yanki/services/mcp/mcp_client.dart';
import 'package:lifeos_yanki/services/mcp/mcp_servers.dart';
import 'package:lifeos_yanki/services/voice/sound_alike.dart';
import 'package:lifeos_yanki/services/voice/ajan_tools.dart';
import 'package:lifeos_yanki/services/voice/codex_app_server.dart';
import 'package:lifeos_yanki/services/voice/codex_conversation.dart';
import 'package:lifeos_yanki/services/voice/folio_ajan.dart';
import 'package:lifeos_yanki/services/voice/general_tools.dart';
import 'package:lifeos_yanki/services/voice/live_conversation.dart';
import 'package:lifeos_yanki/services/voice/live_session.dart';
import 'package:lifeos_yanki/services/voice/live_tools.dart';
import 'package:lifeos_yanki/services/voice/sentence_ear.dart';
import 'package:lifeos_yanki/services/voice/speaker_guard.dart';
import 'package:lifeos_yanki/services/voice/voice_print.dart';
import 'package:lifeos_yanki/services/voice/voice_settings.dart';
import 'package:lifeos_yanki/services/voice/vosk.dart';
import 'package:lifeos_yanki/services/voice/wake_word.dart';
import 'package:lifeos_yanki/services/voice/yanki_name.dart';

/// Tools that only write down what was called.
class _Tools implements ToolHost {
  final called = <String>[];
  @override
  Future<List<Map<String, Object?>>> tools() async => [
    for (final n in ['ajanda', 'lifeos_app_open', 'lifeos_screen_key'])
      {'name': n, 'description': n},
  ];
  @override
  Future<String> call(String name, Map<String, Object?> args) async {
    called.add(name);
    return 'yapıldı';
  }

  @override
  List<String> takeImages() => const ['data:image/png;base64,QUJD'];
  @override
  void conversationEnded() {}
  @override
  Future<void> close() async {}
}

/// A Live session that keeps what it was opened with; [refuse] the help a
/// model does not take.
class _Live extends LiveSession {
  _Live(super.events, this.log, {this.refuse = false});
  final List<Object> log;
  final bool refuse;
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
  }) async {
    log.add((model, language, plain));
    if (refuse && !plain) throw const LiveFailure('invalid', code: 1007);
  }

  @override
  void sendText(String text) => log.add('söz $text');
  @override
  void sendImage(String base64, String mime) => log.add('resim $mime $base64');
  @override
  void answerTools(List<Map<String, Object?>> answers) => log.add('cevap');
  @override
  Future<void> close() async {}
}

Float32List _tone(double seconds, [double loud = .3]) => Float32List.fromList([
  for (var i = 0; i < seconds * VoicePrint.rate; i++) math.sin(i * .3) * loud,
]);

Uint8List _pcm(Float32List f) {
  final b = ByteData(f.length * 2);
  for (var i = 0; i < f.length; i++) {
    b.setInt16(i * 2, (f[i] * 32767).round(), Endian.little);
  }
  return b.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the voice check', () {
    test('silence around the speech is left out', () {
      final said = Float32List.fromList([
        ...Float32List(VoicePrint.rate * 2),
        ..._tone(1),
        ...Float32List(VoicePrint.rate),
      ]);
      expect(
        VoicePrint.voiced(said).length / VoicePrint.rate,
        closeTo(1.2, .05),
      );
      expect(VoicePrint.voiced(Float32List(VoicePrint.rate)), isEmpty);
    });

    // The scores of 24.12.2026 (one voice, clean, noisy and from afar;
    // other voices).
    test('the person is not refused, another voice is not let in', () {
      for (final (seconds, scores) in [
        (.4, [.07, .2, .38]),
        (.7, [.27, .4, .53]),
        (1.0, [.2, .41, .54]),
        (1.5, [.36, .6, .75]),
        (2.5, [.4, .6, .75]),
      ]) {
        for (final s in scores) {
          expect(
            VoicePrint.verdictFor(s, seconds),
            isNot(SpeakerVerdict.other),
            reason: '$s over $seconds s',
          );
        }
      }
      for (final (seconds, most) in [
        (.4, .22),
        (.7, .23),
        (1.0, .23),
        (1.5, .2),
        (2.5, .2),
      ]) {
        expect(
          VoicePrint.verdictFor(most, seconds),
          isNot(SpeakerVerdict.mine),
        );
      }
      expect(VoicePrint.verdictFor(.47, 1), SpeakerVerdict.mine);
      expect(VoicePrint.verdictFor(.1, 2), SpeakerVerdict.other);
      // Strict asks more of the same score, loose less.
      expect(
        VoicePrint.verdictFor(.4, 1, SpeakerStrictness.strict),
        SpeakerVerdict.unsure,
      );
      expect(
        VoicePrint.verdictFor(.32, 1, SpeakerStrictness.loose),
        SpeakerVerdict.mine,
      );
    });

    final guard = SpeakerGuard.instance;
    late SpeakerVerdict says;
    late _Tools tools;
    late CodexConversation voice;
    setUp(() async {
      guard
        ..verifyForTest = ((_) async => says)
        ..wanted = true
        ..opened()
        ..hearForTest(_tone(3));
      tools = _Tools();
      voice = CodexConversation(
        brain: (_, _) async => '',
        host: () async => tools,
      );
      await voice.declarationsForTest();
    });
    tearDown(() {
      guard
        ..wanted = false
        ..verifyForTest = null;
    });

    /// A turn as Codex's voice tells of it today: no `speech_started`, no
    /// `speech_stopped`.
    Future<void> turn(String text) async {
      voice.eventForTest({
        'type': 'turn.created',
        'turn': {'role': 'user'},
      });
      voice.eventForTest({
        'type': 'turn.done',
        'turn': {'role': 'user'},
      });
      voice.heardForTest(text);
      await pumpEventQueue();
    }

    Future<void> open() async {
      await voice.toolCallForTest('lifeos_app_open', {
        'name': '${tools.called.length}',
      });
    }

    test('a turn is judged though Codex says nothing of speech', () async {
      says = SpeakerVerdict.mine;
      await turn('mağazayı aç');
      expect(voice.lines.last.text, 'mağazayı aç');
      await open();
      expect(tools.called, hasLength(1));
    });

    test('another voice runs no tool; a short word after it neither', () async {
      says = SpeakerVerdict.other;
      await turn('mağazayı aç');
      expect(voice.lines.last.text, contains('başka bir ses'));
      await open();
      expect(tools.called, isEmpty);
      says = SpeakerVerdict.unsure;
      await turn('evet');
      await open();
      expect(tools.called, isEmpty);
      // The person speaks again: theirs once more, their "evet" too.
      says = SpeakerVerdict.mine;
      await turn('ajandamda neler var');
      says = SpeakerVerdict.unsure;
      await turn('evet');
      expect(voice.lines.last.text, 'evet');
      await open();
      expect(tools.called, hasLength(1));
    });

    test('a tool called before the turn is said to end waits for it', () async {
      says = SpeakerVerdict.other;
      voice.eventForTest({
        'type': 'turn.created',
        'turn': {'role': 'user'},
      });
      await open();
      expect(tools.called, isEmpty);
    });
  });

  test('one request handed on twice is done once', () async {
    final tools = _Tools();
    final voice = CodexConversation(
      brain: (_, _) async => '',
      host: () async => tools,
    );
    await voice.declarationsForTest();
    for (var i = 0; i < 2; i++) {
      await voice.toolCallForTest('lifeos_app_open', {'name': 'Mağaza'});
      await voice.toolCallForTest('lifeos_screen_key', {'keys': 'Down'});
    }
    expect(tools.called, [
      'lifeos_app_open',
      'lifeos_screen_key',
      'lifeos_screen_key',
    ]);
  });

  test('a yes is asked for what cannot be taken back, or goes out', () {
    const lifeos = McpServerConfig(
      id: McpServers.lifeosId,
      name: 'LifeOS',
      command: 'lifeos',
      builtIn: true,
    );
    const folio = McpServerConfig(
      id: McpServers.folioId,
      name: 'Folio',
      command: 'f',
      builtIn: true,
    );
    const other = McpServerConfig(id: 'baska', name: 'B', command: 'b');
    for (final t in [
      'app_open',
      'screen_click',
      'screen_batch',
      'brightness_set',
      'agenda_add',
      'tv_play',
    ]) {
      expect(McpClient.asks(lifeos, t), isFalse, reason: t);
    }
    for (final t in [
      'lifeos',
      'app_install',
      'app_remove',
      'updates_apply',
      'settings_change',
      'service_control',
      'power_action',
      'agenda_remove',
      'phone_dial',
      'phone_sms',
      'chat_write',
      'chat_send_files',
      'nearby_send',
      'support_admin_exec',
      'server_dns_change',
      'one_a_later_lifeos_adds',
    ]) {
      expect(McpClient.asks(lifeos, t), isTrue, reason: t);
    }
    expect(McpClient.asks(folio, 'ajanda_ekle'), isFalse);
    expect(McpClient.asks(folio, 'dosya_sil', destructive: true), isTrue);
    expect(McpClient.asks(other, 'x'), isFalse);
    expect(McpClient.asks(other, 'x', marked: false), isTrue);
    expect(McpClient.asks(other, 'x', destructive: true), isTrue);
    McpClient.everyChange = true;
    expect(McpClient.asks(lifeos, 'app_open'), isTrue);
    McpClient.everyChange = false;
  });

  group('a web site', () {
    test('only web addresses are opened', () async {
      final opened = <String>[];
      final t = AjanGeneralTools(open: (u) async => opened.add('$u'));
      Future<bool> open(String a, [String q = '']) async =>
          (await t.call('site_ac', {'adres': a, 'arama': q}))['hata'] == null;
      expect(await open('trthaber.com'), isTrue);
      expect(await open('http://localhost:8080/x'), isTrue);
      expect(await open('localhost:3000'), isTrue);
      expect(await open('', 'Antalya uçak'), isTrue);
      expect(await open('hava durumu'), isTrue);
      expect(opened, [
        'https://trthaber.com',
        'http://localhost:8080/x',
        'https://localhost:3000',
        'https://www.google.com/search?q=Antalya+u%C3%A7ak',
        'https://www.google.com/search?q=hava+durumu',
      ]);
      opened.clear();
      for (final a in [
        '',
        'file:///etc/passwd',
        'smb://sunucu/paylasim',
        'https://ad:parola@site.com',
      ]) {
        expect(await open(a), isFalse, reason: a);
      }
      // Not an address: searched for, never run.
      await open('javascript:alert(1)');
      expect(opened.every((u) => u.startsWith('https://www.google')), isTrue);
    });
  });

  test('the name alone, noise before it, and a pause within the phrase', () {
    bool wakes(String said, String phrase, double c, {bool mine = true}) =>
        isWakePhrase(
          said,
          true,
          phrase,
          voiced: 5.6,
          confidence: [for (final w in said.split(' ')) (w, c)],
          checked: mine,
        );
    expect(wakes('yankı', 'yankı', .99), isTrue);
    expect(wakes('[unk] yankı', 'yankı', .99), isTrue);
    expect(wakes('yankı', 'yankı', .6), isFalse);
    expect(wakes('merhaba yankı', 'merhaba yankı', .9), isTrue);
    expect(wakes('yankı ne', 'yankı', .99), isFalse);
    expect(wakes('yankı', 'yankı', .99, mine: false), isFalse, reason: 'long');
  });

  test('a name the dictionary lacks is listened for by its sound', () {
    const words = ['lu', 'na', 'una', 'masa', 'servis', 'yankı'];
    expect(SoundAlike.of('luna', words), containsAll(['lu na', 'una']));
    expect(SoundAlike.of('luna', words), isNot(contains('masa')));
    expect(SoundAlike.of('xyz', words), isEmpty);
  });

  test('a sentence that begins with the phrase wakes for a known voice', () {
    const heard = 'merhaba yankı bugün ne var';
    bool wakes(String said, {bool leads = true, double yanki = .95}) =>
        isWakePhrase(
          said,
          true,
          'merhaba yankı',
          voiced: 3.4,
          confidence: [
            for (final w in said.split(' ')) (w, w == 'yankı' ? yanki : .9),
          ],
          leads: leads,
        );
    expect(wakes(heard), isTrue);
    expect(wakes(heard, leads: false), isFalse, reason: 'voice not checked');
    expect(wakes('bugün merhaba yankı'), isFalse);
    expect(wakes(heard, yanki: .5), isFalse);
  });

  group('a name of its own', () {
    tearDown(() => YankiName.current = YankiName.own);

    test('is kept clean and listened for', () {
      expect(YankiName.clean('  ipek  '), 'İpek');
      expect(YankiName.clean('ışık 3!'), 'Işık');
      expect(YankiName.clean('Can Dost Üç'), 'Can Dost');
      expect(YankiName.clean('123'), '');
      expect(WakeWord.wordsOf('İpek'), 'ipek');
      expect(WakeWord.wordsOf('Işık'), 'ışık');
      expect(WakeWord.phrasesFor('ipek'), [
        'merhaba ipek',
        'hey ipek',
        'ipek açıl',
        'ipek',
      ]);
      final s = VoiceSettings.fromJson(
        const VoiceSettings(name: 'Zeynep').toJson(),
      );
      expect(s.name, 'Zeynep');
    });

    test('is the one both voices call themselves', () {
      YankiName.current = 'Zeynep';
      final now = DateTime(2026, 12, 24);
      expect(CodexConversation.voiceIdentity(now), contains('Adın Zeynep'));
      expect(CodexConversation.instructions(now), contains('Adın Zeynep'));
      expect(LiveConversation.instruction, contains('Adın Zeynep'));
    });
  });

  test('the voice is the one chosen', () {
    final ajan = FolioAjan()..codexReady = true;
    expect(ajan.voice, same(ajan.codex));
    ajan.settings = const VoiceSettings(provider: 'gemini');
    expect(ajan.voice, same(ajan.gemini));
    ajan
      ..codexReady = false
      ..settings = const VoiceSettings(provider: 'codex');
    expect(ajan.voice, same(ajan.codex));
    ajan.settings = const VoiceSettings();
    expect(ajan.voice, same(ajan.gemini));
  });

  group('Gemini', () {
    Map config(Map<String, Object?> setup, String part) =>
        ((setup['setup'] as Map)[part] as Map?) ?? const {};

    test('only the extended model is given a thinking level', () {
      final plain = LiveSession.setup(instruction: '', tools: const []);
      expect(
        config(plain, 'generationConfig'),
        isNot(contains('thinkingConfig')),
      );
      final deep = LiveSession.setup(
        instruction: '',
        tools: const [],
        model: LiveSession.thinker,
        thinking: 'high',
        language: 'tr-TR',
      );
      final g = config(deep, 'generationConfig');
      expect(g['thinkingConfig'], {'thinkingLevel': 'high'});
      expect((g['speechConfig'] as Map)['languageCode'], 'tr-TR');
    });

    test('a model that refuses the language is asked without it', () async {
      final log = <Object>[];
      final voice = LiveConversation(
        tools: BrainOnlyTools((_) async => ''),
        key: () async => 'k',
        session: (e) => _Live(e, log, refuse: true),
        prepare: () async {},
      );
      await voice.send('merhaba');
      // Whole, without the compression, then without the language.
      expect(log.take(3), [
        (LiveSession.standard, 'tr-TR', false),
        (LiveSession.standard, 'tr-TR', false),
        (LiveSession.standard, 'tr-TR', true),
      ]);
    });

    test(
      'has the screen at hand, and its answers and pictures whole',
      () async {
        final tools = _Tools();
        final box = FolioLiveTools(
          brain: (_) async => '',
          host: () async => tools,
          flash: (_, _) async => fail('the screen is not summarized'),
        );
        final names = [for (final d in await box.declarations()) d['name']];
        expect(names, containsAll(['lifeos_app_open', 'lifeos_screen_key']));
        expect(await box.call('lifeos_screen_key', {}), {'sonuc': 'yapıldı'});
        expect(box.takeImages(), ['data:image/png;base64,QUJD']);
        expect(box.takeImages(), isEmpty);
      },
    );
  });

  test('what Codex still says while it is closed harms nothing', () async {
    final dir = await Directory.systemTemp.createTemp('yanki-codex-');
    addTearDown(() => dir.delete(recursive: true));
    final fake = File('${dir.path}/codex');
    await fake.writeAsString(
      '#!/bin/bash\n'
      'trap "" TERM\n'
      'read -r _\n'
      r"""echo '{"id":1,"result":{}}'"""
      '\n'
      'for i in {1..20}; do\n'
      r"""  echo '{"method":"x","params":{}}'; sleep .05"""
      '\ndone\n',
    );
    await Process.run('chmod', ['+x', fake.path]);
    final server = await CodexAppServer.start(program: fake.path);
    await server.notifications.first;
    await server.close();
    await server.exited;
  });

  test('a sentence is heard to its end, a silence is said', () async {
    final ear = SentenceEar();
    void feed(Float32List f) {
      for (var i = 0; i + 800 <= f.length; i += 800) {
        ear.take(_pcm(Float32List.sublistView(f, i, i + 800)));
      }
    }

    const quiet = Duration(seconds: 1), patience = Duration(seconds: 5);
    final first = ear.sentence(quiet: quiet, patience: patience);
    feed(Float32List(16000));
    feed(_tone(1.5));
    feed(Float32List(8000)); // a breath between two words
    feed(_tone(.5));
    feed(Float32List(20000));
    final said = await first;
    expect(
      VoicePrint.voiced(said!).length / VoicePrint.rate,
      closeTo(2.4, .15),
    );
    final second = ear.sentence(quiet: quiet, patience: patience);
    feed(Float32List(16000 * 6));
    expect(await second, isNull);
  });
}
